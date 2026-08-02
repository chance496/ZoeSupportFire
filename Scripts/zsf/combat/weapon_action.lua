local Result = require("zsf.result")
local WeaponIdentity = require("zsf.combat.weapon_identity")

local WeaponAction = {}
WeaponAction.__index = WeaponAction

WeaponAction.STATES = {
    DORMANT = "DORMANT",
    WAITING_FOR_RELEASE = "WAITING_FOR_RELEASE",
    WAITING_FOR_SHOT = "WAITING_FOR_SHOT",
    WAITING_FOR_DAMAGE = "WAITING_FOR_DAMAGE",
}

local OWNER = "WEAPON_ACTION"
local HOOK_KEY = "p2_weapon_shot_boundary"
local HOOK_PATH = "/Script/Pal.PalShooterComponent:OnShootBullet"
local MAX_SHOT_SAMPLES = 8
local MAX_DAMAGE_SAMPLES = 8
local ID = WeaponIdentity.STATUS

local SUPPORTED = {
    [ID.SHOTGUN] = true,
    [ID.SNIPER_RIFLE] = true,
    [ID.GRENADE] = true,
    [ID.ROCKET_LAUNCHER] = true,
}

local EXPLOSIVE = {
    [ID.GRENADE] = true,
    [ID.ROCKET_LAUNCHER] = true,
}

local function exact_boolean(value)
    return type(value) == "boolean", "expected an exact boolean"
end

function WeaponAction:stable_address(object, operation)
    local first = self.ue:address(object)
    local second = self.ue:address(object)
    if not first.ok or not second.ok then
        return Result.err("weapon_action_address_unavailable", operation, operation)
    end
    local first_text = tostring(first.value)
    local second_text = tostring(second.value)
    if first_text ~= second_text then
        return Result.err(
            "weapon_action_address_unstable",
            first_text .. " -> " .. second_text,
            operation
        )
    end
    return Result.ok(first_text, "weapon_action_address_stable", operation)
end

function WeaponAction.new(root, ue, logger, hooks, damage_protection)
    root.weapon_action = {
        action_id = nil,
        completed_actions = 0,
        damage_events = 0,
        last_terminal = "NONE",
        owner = nil,
        owner_count = 0,
        pull_requests = 0,
        release_requests = 0,
        shot_events = 0,
        state = WeaponAction.STATES.DORMANT,
        weapon = nil,
    }
    return setmetatable({
        damage_protection = damage_protection,
        hooks = hooks,
        logger = logger,
        record = nil,
        root = root,
        ue = ue,
    }, WeaponAction)
end

function WeaponAction:start()
    local state = self.root.weapon_action
    if state.active == true then
        return Result.ok(false, "weapon_action_already_started", "weapon_action_start")
    end
    local boundary = self.ue:static_find(HOOK_PATH)
    if not boundary.ok then
        return Result.err(
            "shot_boundary_unavailable",
            boundary.message or boundary.code,
            "weapon_action_start",
            { cause = boundary }
        )
    end
    local registered = self.hooks:register_hook(
        HOOK_KEY,
        HOOK_PATH,
        nil,
        function(shooter)
            return self:on_shot(shooter)
        end
    )
    if not registered.ok then
        return registered
    end
    state.active = true
    self.logger:emit("INFO", "weapon_action_started", {
        boundary = HOOK_PATH,
        owner = OWNER,
        supported = "SHOTGUN,SNIPER_RIFLE,GRENADE,ROCKET_LAUNCHER",
    })
    return Result.ok(true, "weapon_action_started", "weapon_action_start")
end

function WeaponAction:core_current(record)
    if self.root.active ~= true
        or type(record) ~= "table"
        or self.record ~= record
        or record.runtime_generation ~= self.root.runtime_generation
        or record.actor_generation ~= self.root.actor_generation
        or self.root.weapon_action.action_id ~= record.action_id
        or self.root.weapon_action.owner ~= OWNER
        or self.root.weapon_action.owner_count ~= 1
    then
        return Result.err("stale_weapon_action", "action ownership differs", "weapon_action_validate")
    end
    return Result.ok(true, "weapon_action_current", "weapon_action_validate")
end

function WeaponAction:target_current(record)
    local current = self:core_current(record)
    if not current.ok then
        return current
    end
    local combat = self.root.combat
    if type(combat) ~= "table"
        or combat.target_epoch ~= record.target_epoch
        or tostring(combat.selected_target_address or "none")
            ~= record.target_address
    then
        return Result.err("stale_weapon_action_target", "target differs", "weapon_action_validate")
    end
    return current
end

function WeaponAction:validate_damage_record(record)
    local current = self:core_current(record)
    if not current.ok or record.shot_observed ~= true
        or EXPLOSIVE[record.weapon] ~= true
    then
        return Result.err("stale_damage_action", "damage action is not current", "weapon_action_damage_validate")
    end
    return Result.ok(true, "damage_action_current", "weapon_action_damage_validate")
end

function WeaponAction:release(record, reason)
    if record == nil or record.released == true then
        return Result.ok(false, "weapon_action_already_released", "weapon_action_release")
    end
    local released = self.ue:method(record.shooter, "ReleaseTrigger", nil)
    if not released.ok then
        local recovered = self.ue:method(
            record.shooter,
            "ChangeIsShooting",
            nil,
            false,
            false
        )
        if recovered.ok then
            released = recovered
        end
    end
    if released.ok then
        record.released = true
        self.root.weapon_action.release_requests =
            self.root.weapon_action.release_requests + 1
    end
    self.logger:result(
        released.ok and "INFO" or "ERROR",
        "weapon_action_release",
        released,
        { action_id = record.action_id, reason = reason or "unspecified" }
    )
    return released
end

function WeaponAction:finish(terminal, reason)
    local state = self.root.weapon_action
    local record = self.record
    if record == nil then
        return Result.ok(false, "weapon_action_not_active", "weapon_action_finish")
    end
    local released = self:release(record, reason)
    if not released.ok then
        return released
    end
    local disarmed = self.damage_protection:disarm(reason)
    if terminal == "COMPLETED" then
        state.completed_actions = state.completed_actions + 1
    end
    state.last_terminal = terminal
    self.logger:emit("INFO", "weapon_action_terminal", {
        action_id = record.action_id,
        damage_events = record.damage_events,
        owner_count_after = 0,
        reason = reason,
        shot_observed = record.shot_observed,
        terminal = terminal,
        weapon = record.weapon,
    })
    state.action_id = nil
    state.owner = nil
    state.owner_count = 0
    state.state = WeaponAction.STATES.DORMANT
    state.weapon = nil
    self.record = nil
    return Result.combine("weapon_action_finish", { released, disarmed })
end

function WeaponAction:begin(context)
    local state = self.root.weapon_action
    if state.active ~= true or self.record ~= nil or state.owner_count ~= 0 then
        return Result.err("weapon_action_unavailable", "action service is inactive or busy", "weapon_action_begin")
    end
    if type(context) ~= "table"
        or SUPPORTED[context.weapon] ~= true
        or context.actor == nil
        or context.shooter == nil
        or type(context.shooter_address) ~= "string"
        or type(context.target_address) ~= "string"
        or type(context.target_epoch) ~= "number"
    then
        return Result.err("weapon_action_context_invalid", "context is incomplete", "weapon_action_begin")
    end
    local actor_valid = self.ue:is_valid(context.actor)
    local shooter_valid = self.ue:is_valid(context.shooter)
    local actor_address = self:stable_address(
        context.actor,
        "weapon_action_actor_address"
    )
    local shooter_address = self:stable_address(
        context.shooter,
        "weapon_action_shooter_address"
    )
    local can_shoot = self.ue:method(context.shooter, "CanShoot", exact_boolean)
    if not actor_valid.ok or not shooter_valid.ok
        or not actor_address.ok or not shooter_address.ok
        or actor_address.value ~= tostring(context.actor_address)
        or shooter_address.value ~= context.shooter_address
        or not can_shoot.ok or can_shoot.value ~= true
    then
        return Result.err("weapon_action_capability_blocked", "actor, shooter, or CanShoot evidence failed", "weapon_action_begin")
    end
    local action_id = self.root:next_action_id()
    local record = {
        action_id = action_id,
        actor_generation = self.root.actor_generation,
        attacker = context.actor,
        attacker_address = actor_address.value,
        damage_events = 0,
        damage_samples = 0,
        released = false,
        runtime_generation = self.root.runtime_generation,
        shooter = context.shooter,
        shooter_address = shooter_address.value,
        shot_observed = false,
        shot_samples = 0,
        target_address = context.target_address,
        target_epoch = context.target_epoch,
        weapon = context.weapon,
    }
    self.record = record
    state.action_id = action_id
    state.owner = OWNER
    state.owner_count = 1
    state.state = WeaponAction.STATES.WAITING_FOR_SHOT
    state.weapon = context.weapon
    if EXPLOSIVE[context.weapon] == true then
        local armed = self.damage_protection:arm(record)
        if not armed.ok then
            self:finish("BLOCKED", armed.code)
            return armed
        end
    end
    state.pull_requests = state.pull_requests + 1
    local pulled = self.ue:method(context.shooter, "PullTrigger", nil)
    self.logger:result(
        pulled.ok and "INFO" or "ERROR",
        "weapon_action_pull",
        pulled,
        { action_id = action_id, weapon = context.weapon }
    )
    if not pulled.ok then
        self:finish("FAILED", pulled.code)
        return pulled
    end
    return Result.ok(action_id, "weapon_action_dispatched", "weapon_action_begin")
end

function WeaponAction:on_shot(shooter_param)
    local record = self.record
    if record == nil then
        return nil
    end
    local current = self:target_current(record)
    local shooter = self.ue:unwrap_once(shooter_param)
    if not current.ok or not shooter.ok then
        return nil
    end
    local address = self.ue:address(shooter.value)
    local valid = self.ue:is_valid(shooter.value)
    local second_address = self.ue:address(shooter.value)
    if not valid.ok or not address.ok or not second_address.ok
        or tostring(address.value) ~= record.shooter_address
        or tostring(second_address.value) ~= record.shooter_address
    then
        return nil
    end
    if record.shot_observed == true then
        self.logger:emit("DEBUG", "weapon_action_duplicate_shot_noop", {
            action_id = record.action_id,
        })
        return nil
    end
    record.shot_observed = true
    local state = self.root.weapon_action
    state.shot_events = state.shot_events + 1
    self.logger:emit("INFO", "weapon_action_shot_observed", {
        action_id = record.action_id,
        weapon = record.weapon,
    })
    local released = self:release(record, "shot_observed")
    if not released.ok then
        state.state = WeaponAction.STATES.WAITING_FOR_RELEASE
        return nil
    end
    if EXPLOSIVE[record.weapon] == true then
        state.state = WeaponAction.STATES.WAITING_FOR_DAMAGE
    else
        self:finish("COMPLETED", "SHOT_OBSERVED")
    end
    return nil
end

function WeaponAction:record_damage_event(record, disposition, protected)
    local current = self:validate_damage_record(record)
    if not current.ok then
        return current
    end
    record.damage_events = record.damage_events + 1
    record.damage_samples = 0
    self.root.weapon_action.damage_events =
        self.root.weapon_action.damage_events + 1
    return Result.ok({
        disposition = disposition,
        protected = protected,
    }, "weapon_action_damage_observed", "weapon_action_damage")
end

function WeaponAction:observe()
    local record = self.record
    if record == nil then
        return Result.ok(false, "weapon_action_dormant", "weapon_action_observe")
    end
    local core = self:core_current(record)
    if not core.ok then
        return self:finish("CANCELLED", core.code)
    end
    local actor_valid = self.ue:is_valid(record.attacker)
    local shooter_valid = self.ue:is_valid(record.shooter)
    if not actor_valid.ok or not shooter_valid.ok then
        return self:finish("CANCELLED", "ACTION_OBJECT_INVALID")
    end
    if record.shot_observed ~= true then
        local target = self:target_current(record)
        if not target.ok then
            return self:finish("CANCELLED", target.code)
        end
        record.shot_samples = record.shot_samples + 1
        if record.shot_samples >= MAX_SHOT_SAMPLES then
            return self:finish("TIMED_OUT", "SHOT_NOT_OBSERVED")
        end
        return Result.ok(false, "weapon_action_waiting_for_shot", "weapon_action_observe")
    end
    if record.released ~= true then
        local released = self:release(record, "release_recovery")
        if not released.ok then
            self.root.weapon_action.state =
                WeaponAction.STATES.WAITING_FOR_RELEASE
            return released
        end
        if EXPLOSIVE[record.weapon] ~= true then
            return self:finish("COMPLETED", "SHOT_OBSERVED_RELEASE_RECOVERED")
        end
        self.root.weapon_action.state = WeaponAction.STATES.WAITING_FOR_DAMAGE
    end
    record.damage_samples = record.damage_samples + 1
    if record.damage_events > 0 and record.damage_samples >= 1 then
        return self:finish("COMPLETED", "SHOT_AND_DAMAGE_BOUNDARY_OBSERVED")
    end
    if record.damage_samples >= MAX_DAMAGE_SAMPLES then
        return self:finish("COMPLETED", "SHOT_OBSERVED_DAMAGE_WINDOW_EXPIRED")
    end
    return Result.ok(false, "weapon_action_waiting_for_damage", "weapon_action_observe")
end

function WeaponAction:cancel(reason)
    if self.record == nil then
        return Result.ok(false, "weapon_action_not_active", "weapon_action_cancel")
    end
    return self:finish("CANCELLED", reason or "weapon_action_cancel")
end

function WeaponAction:clear(reason)
    local finished = self:cancel(reason or "weapon_action_clear")
    self.root.weapon_action.active = false
    local unregistered = self.hooks:unregister(
        HOOK_KEY,
        reason or "weapon_action_clear"
    )
    return Result.combine("weapon_action_clear", { finished, unregistered })
end

WeaponAction.HOOK_PATH = HOOK_PATH
WeaponAction.MAX_DAMAGE_SAMPLES = MAX_DAMAGE_SAMPLES
WeaponAction.MAX_SHOT_SAMPLES = MAX_SHOT_SAMPLES
WeaponAction.OWNER = OWNER

return WeaponAction
