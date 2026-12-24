-- Getting off before the player is teleported.
local Constants = require("zsf.helicopter.constants")
local Support = require("zsf.helicopter.support")
local STATES = Constants.STATES
local reflected_call, unwrap = Support.reflected_call, Support.unwrap

local TeleportGuard = {}

local HOMEWARD_ACTION_CLASS = "/Game/Pal/Blueprint/Action/Common/"
    .. "BP_ActionReturnToBaseCamp.BP_ActionReturnToBaseCamp_C"

-- The rider's own Homeward action, if one is running. The controller's pawn is Zoe during a ride, so
-- the player is asked directly. The class comes first: as long as the game has not loaded it, nobody
-- can be on the way home. It is looked up each time because the game may unload it again.
function TeleportGuard:homeward_action_address()
    local class = self.ue:static_find(HOMEWARD_ACTION_CLASS)
    if not class.ok then return nil end
    local component = self.ue:method_object(self.player, "GetActionComponent")
    local action = self.ue:method_object(component.value, "GetCurrentAction")
    if self.ue:method(action.value, "IsA", nil, class.value).value ~= true then return nil end
    local character = self.ue:method_object(action.value, "GetActionCharacter")
    if self.ue:member(action.value, "bIsEndAction").value ~= false
        or not self:is_same(character.value, self.player)
    then
        return nil
    end
    return self:address(action.value)
end

-- Homeward can stall BEFORE SyncTeleport starts (live phase=0). Detect its
-- owned action as well as the native teleport phase, then stop renewing Ride
-- leases and use the existing bounded GetOff. Never consume another charge.
function TeleportGuard:update_teleport_guard(now)
    if self.root.map_loading == true
        or self.context_actor_generation ~= self.root.actor_generation
        or self.context_deployment_serial ~= self.root.deployment_serial then
        return false
    end
    if self.teleport_guard_session ~= self.session_token then
        self.teleport_guard_session = self.session_token
        self.teleport_teardown_pending = false
        self.teleport_teardown_reason = nil
        self.next_teleport_check_at = 0
    end
    local pending = self.teleport_teardown_pending == true
    if not pending then
        if self.state ~= STATES.MOUNTED
            and self.state ~= STATES.BOARDING then
            return false
        end
        if now < (self.next_teleport_check_at or 0) then return false end
        self.next_teleport_check_at = now + 0.1
        if not self:is_valid(self.player_controller) then return false end
        local read, teleporting = pcall(function()
            local state = unwrap(self.player_controller.PlayerState)
            if not self:is_valid(state) then return false end
            local component = unwrap(state.SyncTeleportComp)
            if not self:is_valid(component) then return false end
            local phase = unwrap(component.SyncTeleportState)
            if type(phase) == "number" then
                return phase >= 1 and phase <= 3
            end
            local called, value = reflected_call(component, "IsTeleporting")
            return called and unwrap(value) == true
        end)
        local homeward = self:homeward_action_address()
        if homeward == nil and (not read or teleporting ~= true) then return false end
        self.teleport_teardown_reason = homeward ~= nil
            and "native_homeward_action" or "native_sync_teleport"
        self.teleport_teardown_pending = true
        self.pending_native_partner_request = nil
        self.resummon_request = nil
        self.logger:emit("WARN", "helicopter_teleport_teardown_started", {
            state = self.state, reason = self.teleport_teardown_reason,
            homeward_action = homeward or "none", sync_teleport_started = read and teleporting == true,
        })
    end
    -- This branch owns the tick even if GetOff needs another frame. Falling
    -- through would re-disable AI and restart gun/input work during teleport.
    if self.state == STATES.DISMOUNTING then
        self:update_dismount(now)
    elseif self.state ~= STATES.ABSENT then
        self:force_teardown(self.teleport_teardown_reason or "native_sync_teleport")
    end
    if self.state == STATES.ABSENT then
        self.teleport_teardown_pending = false
        self.logger:emit("WARN", "helicopter_teleport_teardown_complete", {
            reason = self.teleport_teardown_reason or "native_sync_teleport", item_replayed = false,
        })
    end
    return true
end

return TeleportGuard
