-- Weapons of player and Zoe while they ride: only the helicopter's gun shoots then.
local Result = require("zsf.result")
local Constants = require("zsf.helicopter.constants")
local SHOOTER_COMPONENT_CLASS = Constants.SHOOTER_COMPONENT_CLASS
local STATES = Constants.STATES

local Shooters = {}

-- Some calls into the game end the ride or the deployment before they return. Then nothing that
-- was known before the call is looked at any more.
function Shooters:capture_shooter_operation_context()
    return {
        root = self.root,
        runtime_generation = self.root.runtime_generation,
        actor_generation = self.root.actor_generation,
        deployment_serial = self:session_deployment(),
        map_transition_serial = self.root.map_transition_serial,
        map_loading = self.root.map_loading,
        active = self.root.active,
        zoe = self.zoe,
        state = self.state,
        session_token = self.session_token,
    }
end

function Shooters:is_shooter_operation_context_current(context)
    return self.root == context.root
        and self.root.runtime_generation == context.runtime_generation
        and self.root.actor_generation == context.actor_generation
        and self:session_deployment() == context.deployment_serial
        and self.root.map_transition_serial == context.map_transition_serial
        and self.root.map_loading == context.map_loading
        and self.root.active == context.active
        and self.zoe == context.zoe
        and self.state == context.state
        and self.session_token == context.session_token
end

-- A weapon is blocked by a flag with a name of our own. Whatever else blocks it is not touched,
-- and taking our flag back is right at any time, however the ride ended.
local WEAPONS = {
    player = { flag = "ZSFHelicopterMounted", event = "helicopter_player_weapon_" },
    zoe = { flag = "ZSFHelicopterMountedBaseWeapon", event = "helicopter_zoe_base_weapon_" },
}

function Shooters:set_weapon_block(who, shooter, blocked)
    local flag = self.ue:fname(WEAPONS[who].flag)
    if not flag.ok then
        return flag
    end
    if who == "zoe" then
        -- Aiming slows every way of moving down to a fifth, flying too, and her AI, which stands
        -- still during a ride, never ends its aim. The game goes on with it afterwards.
        local aim = self.ue:method(shooter, "SetDisableAimFlag", nil, flag.value, blocked)
        if not aim.ok then
            return aim
        end
    end
    return self.ue:method(shooter, "SetDisableShootFlag", nil, flag.value, blocked)
end

-- Before a ride and twice a second during it: the game opens Zoe's weapon again as it starts.
function Shooters:block_weapon(who, reason)
    local context = self:capture_shooter_operation_context()
    local blocked, held = self.blocked_weapons[who], false
    local owner = who == "zoe" and self.zoe or self.player
    for _, shooter in ipairs(self:get_components(owner, SHOOTER_COMPONENT_CLASS)) do
        -- Noted first, so that it is released whatever happens during the call.
        local address = self:address(shooter)
        local known = blocked[address] ~= nil
        blocked[address] = shooter
        local changed = self:set_weapon_block(who, shooter, true)
        local detail = { reason = reason, shooter_address = address }
        if not changed.ok then
            self.logger:result("WARN", WEAPONS[who].event .. "block_failed", changed, detail)
        elseif not known then
            self.logger:emit("INFO", WEAPONS[who].event .. "blocked", detail)
        end
        held = held or changed.ok
        if who == "zoe" and self:is_shooter_operation_context_current(context) then
            self:quiesce_zoe_shooter_trigger(shooter, reason)
        end
        if not self:is_shooter_operation_context_current(context) then
            return false
        end
    end
    return held
end

-- What could not be released stays noted for the next time.
function Shooters:release_weapon(who, reason)
    local context = self:capture_shooter_operation_context()
    local blocked = self.blocked_weapons[who]
    for address, shooter in pairs(blocked) do
        if not self:is_valid(shooter) then
            blocked[address] = nil
        else
            local changed = self:set_weapon_block(who, shooter, false)
            local detail = { reason = reason, shooter_address = address }
            if changed.ok then
                blocked[address] = nil
                self.logger:emit("INFO", WEAPONS[who].event .. "restored", detail)
            else
                self.logger:result("WARN", WEAPONS[who].event .. "restore_failed", changed, detail)
            end
            if not self:is_shooter_operation_context_current(context) then
                return
            end
        end
    end
end

-- Both calls are needed: one ends the request of the weapon, the other the state that her
-- component keeps itself. With only the first she fired on after a get-off (2026-08-26).
function Shooters:quiesce_zoe_shooter_trigger(shooter, reason)
    local context = self:capture_shooter_operation_context()
    local released = self.ue:method(shooter, "ReleaseTrigger")
    if not self:is_shooter_operation_context_current(context) then
        return false
    end
    local reset = self.ue:method(shooter, "ChangeIsShooting", nil, false, false)
    if not self:is_shooter_operation_context_current(context) then
        return false
    end
    local shooting = self.ue:method(shooter, "IsShooting").value
    if released.ok and reset.ok and shooting == false then
        return true
    end
    self.logger:emit("WARN", "helicopter_zoe_shooter_trigger_quiesce_failed", {
        change_is_shooting_ok = reset.ok,
        is_shooting_after = shooting == nil and "unavailable" or shooting,
        reason = reason,
        release_trigger_ok = released.ok,
    })
    return false
end

function Shooters:quiesce_all_zoe_shooter_triggers(reason)
    local context = self:capture_shooter_operation_context()
    local shooters = self:get_components(self.zoe, SHOOTER_COMPONENT_CLASS)
    local quiet = #shooters > 0
    for _, shooter in ipairs(shooters) do
        quiet = self:quiesce_zoe_shooter_trigger(shooter, reason) and quiet
        if not self:is_shooter_operation_context_current(context) then
            return false, #shooters
        end
    end
    return quiet, #shooters
end

-- Every way out of a ride releases her trigger. Still, her weapon was once seen firing where the
-- helicopter had aimed last, from five seconds after the get-off on, while she only followed the
-- player (2026-08-26). So it is looked at a few times more.
local WEAPON_CHECK_KEY = "zsf_zoe_weapon_after_ride"
local WEAPON_CHECKS_MS = { 1000, 1500, 2500, 4000, 6000 }

-- The timer ends with a recall, and the next ride's end replaces it.
function Shooters:watch_weapon_after_ride(check)
    check = check or 1
    if WEAPON_CHECKS_MS[check] == nil then
        return
    end
    local zoe_address = self:address(self.zoe)
    self.actions:schedule(
        WEAPON_CHECK_KEY,
        WEAPON_CHECKS_MS[check],
        self.root:make_actor_token(self.root:next_action_id()),
        function()
            if self.state ~= STATES.ABSENT or zoe_address == nil
                or self:address(self.zoe) ~= zoe_address
            then
                return Result.ok(false, "another_helicopter_or_zoe", "weapon_after_ride")
            end
            if not self:is_zoe_firing_without_a_fight() or not self:stop_stray_fire(check) then
                self:watch_weapon_after_ride(check + 1)
            end
            return Result.ok(true, "weapon_checked", "weapon_after_ride")
        end
    )
end

function Shooters:is_zoe_firing_without_a_fight()
    local shooter = self:get_component(self.zoe, SHOOTER_COMPONENT_CLASS)
    if self.ue:method(shooter, "IsShooting").value ~= true
        or self.ue:method_object(self:zoe_action_component(), "GetCurrentAction").ok
    then
        return false
    end
    local controller = self.ue:method_object(self.zoe, "GetController")
    local actions = self:zoe_ai_action_component(controller.value)
    local action = self.ue:method_object(actions, "GetCurrentAction_BP")
    local class = self.ue:describe_object(action.value).class
    return class:find("OtomoFollow", 1, true) ~= nil
        or class:find("OtomoStandby", 1, true) ~= nil
end

function Shooters:stop_stray_fire(check)
    local stopped, count = self:quiesce_all_zoe_shooter_triggers("weapon_after_ride")
    self.logger:emit(
        stopped and "WARN" or "ERROR",
        "helicopter_post_dismount_idle_shooter_reset",
        { check = check, reset = stopped == true, shooter_count = count }
    )
    return stopped
end

return Shooters
