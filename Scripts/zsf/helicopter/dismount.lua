-- Getting off and the destroyed helicopter.
local Result = require("zsf.result")
local Constants = require("zsf.helicopter.constants")
local Support = require("zsf.helicopter.support")
local CONFIG = Constants.CONFIG
local DISMOUNT_RIDER_OBSERVATION = Constants.DISMOUNT_RIDER_OBSERVATION
local STATES = Constants.STATES
local reflected_call = Support.reflected_call
local reflected_value_text = Support.reflected_value_text
local unwrap = Support.unwrap

local Dismount = {}

-- The game is asked to end a ride only once, and what that call touched is not looked at again
-- before the next tick: the game may still be in the middle of it.
function Dismount:is_native_getoff_retry_fenced()
    local transaction = self.native_getoff_transaction
    return type(transaction) == "table"
        and (self.tick_serial or 0) < (tonumber(transaction.confirmation_eligible_tick) or 0)
end

function Dismount:is_passenger_restore_retry_fenced()
    return (self.tick_serial or 0)
        < (tonumber(self.passenger_restore_eligible_tick) or 0)
end

-- Whether something of the ride is not put back yet. Zoe's walking values from an earlier ride
-- do not count: they are kept until they can be put back.
function Dismount:has_ride_residuals()
    local flight_snapshot = self.zoe_movement_snapshot
    local current_flight_snapshot = type(flight_snapshot) == "table"
        and flight_snapshot.owner_session_token == tostring(self.session_token)
    return current_flight_snapshot
        or self.zoe_receive_damage_rate_snapshot ~= nil
        or self.ride_aim_speed_rate_snapshot ~= nil
        or self.zoe_state_snapshot ~= nil
        or self.player_visual_snapshot ~= nil
        or self.zoe_visual_snapshot ~= nil
        or self.mounted_damage_reaction_lease ~= nil
end

-- Without a readable marker the game's plain "not riding" counts only in the second tick.
function Dismount:observe_confirmed_native_getoff(transaction, observation)
    if observation == DISMOUNT_RIDER_OBSERVATION.OFF then
        return true
    end
    if observation ~= DISMOUNT_RIDER_OBSERVATION.OFF_COMPAT then
        transaction.compatibility_off_tick = nil
        return false
    end
    local tick = self.tick_serial or 0
    local first = transaction.compatibility_off_tick
    transaction.compatibility_off_tick = first or tick
    return first ~= nil and first < tick
end

-- True once the player is off. Until then this is called again in later ticks.
function Dismount:native_get_off(reason)
    local transaction = self.native_getoff_transaction
    if transaction == nil then
        transaction = {
            homeward_action_address = reason == "native_homeward_action"
                and self:homeward_action_address() or nil,
        }
        self.native_getoff_transaction = transaction
    end
    if transaction.confirmed_off == true then
        return true
    end
    if self:is_native_getoff_retry_fenced() then
        return false
    end
    local observation, observation_reason = self:dismount_rider_observation()
    if self:observe_confirmed_native_getoff(transaction, observation) then
        transaction.confirmed_off = true
        self:report_native_getoff(transaction, reason)
        return true
    end
    transaction.confirmation_eligible_tick = (self.tick_serial or 0) + 1
    if observation == DISMOUNT_RIDER_OBSERVATION.ACTIVE then
        self:dispatch_native_getoff(transaction, reason)
    else
        self.logger:emit("DEBUG", "helicopter_native_getoff_confirmation_pending", {
            observation = observation,
            observation_reason = observation_reason,
            reason = reason or "unspecified",
        })
    end
    return false
end

function Dismount:report_native_getoff(transaction, reason)
    if transaction.fallback_state == "DISPATCHED" then
        self.logger:emit("WARN", "helicopter_getoff_fallback_completed", {
            path = "rider_component",
            reason = reason or "unspecified",
        })
    elseif transaction.stock_state == "DISPATCHED" then
        self.logger:emit("INFO", "helicopter_native_getoff_completed", {
            path = "pal_utility",
            reason = reason or "unspecified",
        })
    end
end

-- Ends the ride the way the game's own controller does. The way of the rider component is used
-- only when the first one was not there at all.
function Dismount:dispatch_native_getoff(transaction, reason)
    if transaction.stock_state == nil then
        local rider_actor = self.ue:method_object(self.player_controller, "GetRiderCharacter").value
            or self.player
        local utility = self:pal_utility_default()
        if not self:is_valid(utility) or not self:is_valid(rider_actor) then
            transaction.stock_state = "UNAVAILABLE"
            self.logger:emit("WARN", "helicopter_native_getoff_unavailable", {
                reason = reason or "unspecified",
            })
            return
        end
        transaction.stock_state = self:call_native_getoff(
            transaction, reason, "WARN", "helicopter_native_getoff_unconfirmed",
            utility, "GetOffFromPal", rider_actor, true
        )
    elseif transaction.stock_state == "UNAVAILABLE"
        and transaction.fallback_state == nil
        and self:is_valid(self.rider_component)
    then
        transaction.fallback_state = self:call_native_getoff(
            transaction, reason, "ERROR", "helicopter_getoff_failed",
            self.rider_component, "GetOff", true
        )
    end
end

-- A call that failed may have ended the ride all the same, so it is never repeated.
function Dismount:call_native_getoff(transaction, reason, level, event, owner, method, ...)
    local arguments = table.pack(...)
    local completed, called, returned, failure =
        self:call_with_native_ride_lifecycle_transition(function()
            -- A teleport home that is already running keeps its cloud. Otherwise the game ends
            -- the player's animation.
            local homeward = transaction.homeward_action_address
            arguments.n = arguments.n + 1
            arguments[arguments.n] = homeward ~= nil
                and homeward == self:homeward_action_address()
            return reflected_call(owner, method, table.unpack(arguments, 1, arguments.n))
        end)
    if completed and called then
        return "DISPATCHED"
    end
    self.logger:emit(level, event, {
        dispatch_error = completed and (failure or "<none>") or reflected_value_text(called),
        reason = reason or "unspecified",
        returned = completed and reflected_value_text(unwrap(returned)) or "<none>",
        riding_after = "deferred",
    })
    return "AMBIGUOUS"
end

function Dismount:continue_after_dismount()
    local next_state = self.dismount_next_state
    local reason = self.dismount_reason or "dismount_completed"
    self.dismount_next_state = nil
    self.dismount_reason = nil
    if next_state == STATES.DESTROYED then
        self:start_destroyed_visual(reason)
        return Result.ok(true, "helicopter_destroy_started", "helicopter_destroy")
    end
    self:finish_session(reason)
    return Result.ok(true, "helicopter_dismount_completed", "helicopter_dismount")
end

function Dismount:restart_dismount_attempts()
    self.dismount_contained = false
    self.dismount_attempts = 0
    self.next_dismount_retry_at = 0.0
end

function Dismount:retry_dismount_later()
    self.next_dismount_retry_at = self:clock_now()
        + (self.dismount_contained == true and 1.0 or CONFIG.dismount_retry_seconds)
end

-- The game has not let the player off in time. The player may still sit there, so what they sit
-- on stays. Everything else is put back, or an invisible player and a helicopter would remain.
function Dismount:contain_unconfirmed_dismount(reason)
    if self.dismount_contained == true then
        return
    end
    self.dismount_contained = true
    reason = reason or "dismount_unconfirmed"
    self:start_ride_components()
    self:put_passengers_back("seated", reason)
    self:begin_proxy_cleanup(self.controller_actor, reason)
    self.dismount_next_state = STATES.ABSENT
    self.logger:emit("ERROR", "helicopter_dismount_contained", {
        attempts = self.dismount_attempts,
        reason = reason,
    })
end

-- Goes on after giving up as well: the player may get off some other way, and then the helicopter
-- can be called again.
function Dismount:update_dismount(now)
    if self.state ~= STATES.DISMOUNTING or now < (self.next_dismount_retry_at or 0.0) then
        return false
    end
    if self.dismount_contained ~= true
        and self.dismount_attempts >= CONFIG.dismount_retry_limit
    then
        self:contain_unconfirmed_dismount(self.dismount_reason)
        return false
    end
    if self:restore_passengers(self.dismount_reason) then
        self:continue_after_dismount()
        return true
    end
    return false
end

-- The player sends the helicopter away, out of their seat or while it is on its way to them.
function Dismount:dismiss_helicopter(reason)
    local dismissed, code = false, "helicopter_dismiss_pending"
    if self.state == STATES.ABSENT then
        code = "already_absent"
    elseif self.state ~= STATES.DISMOUNTING and self.state ~= STATES.DESTROYED then
        -- Otherwise the ride is ending already.
        dismissed = self:force_teardown(reason)
        code = dismissed and "helicopter_dismissed" or code
    end
    return Result.ok(dismissed, code, "helicopter_dismiss")
end

-- Zoe is knocked out: the helicopter is gone at once, its session ends a moment later.
function Dismount:start_destroyed_visual(reason)
    if self.session_token == nil or not self:is_valid(self.controller_actor) then
        self:finish_session("zoe_hp_zero_without_helicopter")
        return
    end
    self.destroyed_visual_until = self:clock_now() + CONFIG.destroyed_visual_ms / 1000.0
    self:set_bp_state(STATES.DESTROYED, reason or "zoe_hp_zero")
    pcall(function()
        self.controller_actor:SetActorHiddenInGame(true)
        self.controller_actor:SetActorEnableCollision(false)
    end)
end

function Dismount:update_destroyed_visual(now)
    if now >= (self.destroyed_visual_until or now) then
        self:finish_session("zoe_hp_zero")
    end
end

-- True when the ride ends because of it.
function Dismount:on_zoe_zero_hp()
    if self.state ~= STATES.MOUNTED or self:is_native_getoff_retry_fenced() then
        return false
    end
    self.pending_native_partner_request = nil
    self.resummon_request = nil
    self.dismount_next_state = STATES.DESTROYED
    self.dismount_reason = "zoe_hp_zero"
    self:set_partner_toggle_ui_state(false, "zoe_hp_zero")
    if self:restore_passengers("zoe_hp_zero") then
        self:continue_after_dismount()
    end
    return true
end

-- Knocked out, she is the game's: it lets her body fall and puts her away a few seconds later.
-- Until then nothing here may move her or make her do something.
function Dismount:is_zoe_knocked_out()
    local hp = self:read_hp_raw(self:cached_parameter(self.zoe, "zoe_parameter"))
    return hp ~= nil and hp <= 0
end

-- Only reads: the damage of a ride is reduced where it arrives, and nobody is made immortal here.
-- The game ends the ride in the same moment, so once it is over the answer cannot wait.
function Dismount:check_mounted_health(now, riding)
    if riding == true
        and not self:is_due("next_health_check_at", now, CONFIG.health_check_seconds)
    then
        return
    end
    local player_hp = self:read_hp_raw(self:cached_parameter(self.player, "player_parameter"))
    if player_hp ~= nil and player_hp <= 0 then
        self.pending_native_partner_request = nil
        self.resummon_request = nil
        self:force_teardown("player_dead")
    elseif self:is_zoe_knocked_out() then
        self:on_zoe_zero_hp()
    end
end

return Dismount
