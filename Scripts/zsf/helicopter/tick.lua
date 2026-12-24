-- The loop that runs ten times a second as long as there is something to do, and its step.
local Result = require("zsf.result")
local Constants = require("zsf.helicopter.constants")
local CONFIG, STATES = Constants.CONFIG, Constants.STATES
local TICK_KEY = Constants.TICK_KEY

local Tick = {}

local COMPLETE = Result.ok(true, "helicopter_tick_complete", "helicopter_tick")
local INACTIVE = Result.ok(false, "service_inactive", "helicopter_tick")

local STATE_UPDATES = {
    [STATES.APPROACHING] = "update_approach",
    [STATES.BOARDING] = "confirm_boarding",
    [STATES.MOUNTED] = "update_mounted",
    [STATES.DISMOUNTING] = "update_dismount",
    [STATES.DESTROYED] = "update_destroyed_visual",
}

function Tick:tick()
    if not self.active then
        return INACTIVE
    end
    if self.recalled == true and self.retiring ~= true then
        return self:suspend_tick_driver("zoe_recalled")
    end
    self.tick_serial = (self.tick_serial or 0) + 1
    if self.root.performance_metrics_enabled == true then
        self.root.helicopter.tick_count = self.root.helicopter.tick_count + 1
    end
    if self.retiring == true then
        self:update_retirement()
        return self:end_tick("zoe_recalled")
    end
    self:retire_stale_partner_preparation()
    if not self:needs_tick_driver() then
        return self:suspend_tick_driver("absent_without_zoe")
    end
    local now = self:clock_now()
    if self:update_teleport_guard(now) then
        return self:end_tick("native_sync_teleport")
    end
    -- The game is asked once per tick whether the player rides. Everything below uses the answer.
    local riding = nil
    if self.state == STATES.BOARDING or self.state == STATES.MOUNTED then
        riding = self:is_native_ride_active()
    end
    self:update_proxy_cleanup()
    self:update_deployment(now, riding)
    if self.state == STATES.MOUNTED then
        -- A death ends the ride. It comes before anything the player asked for in this tick.
        self:check_mounted_health(now, riding)
    end
    self:dispatch_pending_native_partner_request(riding)
    self:update_partner_summon_hold_fallback(now, riding)
    local update = STATE_UPDATES[self.state]
    if update ~= nil then
        self[update](self, now, riding)
    end
    if type(self.resummon_request) == "table" then
        local resummon = self:try_dispatch_resummon()
        if not resummon.ok then
            self.logger:result("WARN", "helicopter_resummon_failed", resummon)
        end
    end
    return self:end_tick("work_completed")
end

-- Every tick ends here: the loop sleeps when there is nothing left to do.
function Tick:end_tick(idle_reason)
    if not self:needs_tick_driver() then
        return self:suspend_tick_driver(idle_reason)
    end
    if self.tick_driver == "legacy_one_shot" then
        return self:schedule_tick(CONFIG.tick_ms)
    end
    return COMPLETE
end

-- Whether a periodic task is due. The next time is noted at once.
function Tick:is_due(field, now, seconds)
    if now < (self[field] or 0.0) then
        return false
    end
    self[field] = now + seconds
    return true
end

function Tick:is_ride_intact()
    return self:is_valid(self.player)
        and self:is_valid(self.zoe)
        and self:is_valid(self.controller_actor)
        and self:is_valid(self.helicopter_actor)
end

function Tick:update_mounted(now, riding)
    if not self:is_ride_intact() then
        self:force_teardown("mounted_object_lost")
        return
    end
    if riding ~= true then
        if self:is_ride_over(now) then
            self:force_teardown("native_ride_lost")
        end
        return
    end
    self.native_ride_lost_since = nil
    -- The game may start her AI again during the ride.
    if self:is_component_stopped("ai_actions") then
        self:stop_component("ai_actions", "ride")
    end
    self:sync_mounted_pawn_heading(now)
    if now >= (self.next_mounted_combat_context_refresh_at or 0.0) then
        self:try_prepare_mounted_combat_context(now)
    end
    -- The stock ride does not pass its fire action on to the helicopter's gun.
    self:update_mounted_machinegun_input(now)
    self:update_mounted_interact_adapter(now)
    if self:is_due("next_mounted_interact_enable_check_at", now, 0.5) then
        -- Picking up in flight needs the interaction to stay on between two presses of the key.
        self:clear_mounted_interact_disable_flags("mounted_watchdog")
        self:ensure_ride_interact_enabled()
    end
    self:maybe_emit_mounted_interact_census(now)
end

-- Keeps Zoe's partner component ready and ends a session she is no longer there for.
function Tick:update_deployment(now, riding)
    local context = self.root.observation_context
    local seen = type(context) == "table" and self:is_valid(context.zoe_actor)
    local deployed = seen and self:is_zoe_available_for_session(riding)
    if seen and self.partner_preparation == nil
        and (now >= (self.next_context_check_at or 0.0)
            or self.context_actor_generation ~= self.root.actor_generation
            or self.context_deployment_serial ~= self.root.deployment_serial
            or (self:is_valid(self.partner_component)
                and self.partner_component_deployment_active ~= deployed))
    then
        -- Right after a summon only the preparation that is already scheduled may do this.
        self:ensure_partner_component(context)
        self.next_context_check_at = now + CONFIG.context_check_seconds
    end
    if deployed then
        return
    end
    if self.state ~= STATES.ABSENT then
        if self:session_goes_on_without_zoe(riding, seen) then
            return
        end
        self:force_teardown(seen and "zoe_recalled" or "zoe_recalled_or_world_lost")
    end
    if seen then
        self.root.helicopter.partner_skill_ready = false
    else
        self:destroy_session_partner_component()
    end
end

-- The game itself clears Zoe's place at the player's side while the ride begins and ends, and a
-- destroyed helicopter does not need her. `seen`: her actor is still known.
function Tick:session_goes_on_without_zoe(riding, seen)
    local state = self.state
    if state == STATES.DISMOUNTING then
        return seen
    end
    if state == STATES.DESTROYED then
        return self:is_valid(self.controller_actor)
    end
    return (state == STATES.MOUNTED or riding == true)
        and (seen or (self.context_actor_generation == self.root.actor_generation
            and self.context_deployment_serial == self.root.deployment_serial))
end

-- The party observer tells where Zoe is. What that means for a session the next tick decides.
function Tick:observe(context)
    if not self.active then
        return Result.ok(false, "service_inactive", "helicopter_observe")
    end
    if self.recalled == true or self.retiring == true then
        return Result.ok(false, "helicopter_recalled", "helicopter_observe")
    end
    self:retire_stale_partner_preparation()
    if type(context) == "table" and self:is_valid(context.zoe_actor) then
        if self.partner_preparation ~= nil then
            local scheduled = self:schedule_partner_preparation()
            return scheduled.ok
                and Result.ok(false, "partner_preparation_pending", "helicopter_observe")
                or scheduled
        end
        self:wake_tick_driver("zoe_context_observed")
        return self:ensure_partner_component(context)
    end
    if self.state ~= STATES.ABSENT then
        self:wake_tick_driver("zoe_context_absent")
        return Result.ok(true, "helicopter_session_open", "helicopter_observe")
    end
    self:destroy_session_partner_component()
    if not self:needs_tick_driver() then
        self:suspend_tick_driver("zoe_context_absent")
    end
    return Result.ok(false, "zoe_not_deployed", "helicopter_observe")
end

function Tick:needs_tick_driver()
    if not self.active or self.root.map_loading == true then
        return false
    end
    if self.retiring == true then
        -- The session of a recalled deployment still has to be ended.
        return true
    end
    if self.recalled == true then
        return false
    end
    -- Zoe at the player's side means that the interaction key has to be watched.
    return self.state ~= STATES.ABSENT
        or self.proxy_cleanup_pending == true
        or type(self.resummon_request) == "table"
        or type(self.pending_native_partner_request) == "table"
        or self:is_zoe_available_for_session()
end

function Tick:suspend_tick_driver(reason)
    if self.tick_driver == "dormant" then
        return Result.ok(false, "helicopter_tick_already_dormant", "helicopter_tick")
    end
    local previous_driver = self.tick_driver
    local cancelled = self.actions:cancel(TICK_KEY, reason or "helicopter_tick_dormant")
    self:set_tick_driver("dormant")
    if previous_driver ~= "unstarted" and previous_driver ~= "stopped"
        and self.root.performance_metrics_enabled == true
    then
        self.root.helicopter.tick_halt_count = self.root.helicopter.tick_halt_count + 1
    end
    if not cancelled.ok then
        self.logger:result("WARN", "helicopter_tick_cancel_failed", cancelled, {
            reason = reason or "unspecified",
        })
    end
    return Result.ok(true, "helicopter_tick_dormant", "helicopter_tick")
end

function Tick:wake_tick_driver(reason)
    if not self:needs_tick_driver() then
        return Result.ok(false, "helicopter_tick_wake_not_needed", "helicopter_tick")
    end
    local scheduled = self:schedule_tick_driver()
    if scheduled.ok and scheduled.value ~= false
        and self.root.performance_metrics_enabled == true
    then
        self.root.helicopter.tick_wake_count = self.root.helicopter.tick_wake_count + 1
    end
    return scheduled
end

function Tick:set_tick_driver(driver)
    self.tick_driver = driver
    self.root.helicopter.tick_driver = driver
end

-- The step as the loop calls it: a fault in it must not end the loop.
function Tick:dispatch_tick()
    if not self.active or self.root.active ~= true or self.root.map_loading == true then
        return INACTIVE
    end
    local dispatched, result = pcall(self.tick, self)
    if dispatched and type(result) == "table" and result.ok == true then
        self.tick_exception_streak = 0
        return result
    end
    self.tick_exception_streak = (self.tick_exception_streak or 0) + 1
    -- A lasting fault is not written ten times a second.
    if self.tick_exception_streak <= 2 or self.tick_exception_streak % 100 == 0 then
        self.logger:emit("ERROR", "helicopter_tick_failed", {
            error = dispatched and type(result) == "table"
                and result.code or tostring(result),
            consecutive_failures = self.tick_exception_streak,
            state = self.state,
        })
    end
    if self.tick_driver == "legacy_one_shot" and self.active
        and self.root.active == true and self.root.map_loading ~= true
    then
        return self:schedule_tick(CONFIG.tick_ms)
    end
    return COMPLETE
end

-- One single tick, used only while the game does not grant a loop.
function Tick:schedule_tick(delay_ms)
    if not self.active or self.root.map_loading == true then
        return Result.ok(false, "tick_not_scheduled", "helicopter_schedule")
    end
    local token = self.root:make_runtime_token(self.root:next_action_id())
    return self.actions:schedule_unique(TICK_KEY, delay_ms, token, function()
        return self:dispatch_tick()
    end)
end

function Tick:schedule_tick_driver()
    if not self.active or self.root.map_loading == true then
        return Result.ok(false, "tick_not_scheduled", "helicopter_schedule")
    end
    if not self:needs_tick_driver() then
        self:set_tick_driver("dormant")
        return Result.ok(false, "helicopter_tick_dormant", "helicopter_schedule")
    end
    -- schedule_loop() keeps whatever is already waiting under the key, so its success would not
    -- tell a loop from a single tick, and a single tick that is taken for a loop is the last one.
    local pending = type(self.actions.entries) == "table"
        and self.actions.entries[TICK_KEY] or nil
    if type(pending) == "table" and pending.looping ~= true then
        self:set_tick_driver("legacy_one_shot")
        return Result.ok(false, "helicopter_tick_once_pending", "helicopter_schedule")
    end
    -- The token carries no deployment: the same loop goes on over a recall.
    local token = self.root:make_runtime_token(self.root:next_action_id())
    local loop = self.actions:schedule_loop(TICK_KEY, CONFIG.tick_ms, token, function()
        return self:dispatch_tick()
    end)
    if loop.ok then
        self:set_tick_driver("native_loop")
        if loop.value ~= false then
            self.root.helicopter.tick_loop_registrations =
                self.root.helicopter.tick_loop_registrations + 1
        end
        return loop
    end
    self:set_tick_driver("legacy_one_shot")
    self.root.helicopter.tick_driver_fallbacks =
        self.root.helicopter.tick_driver_fallbacks + 1
    self.logger:emit("WARN", "helicopter_tick_loop_fallback", {
        code = loop.code or "unknown",
        delay_ms = CONFIG.tick_ms,
    })
    return self:schedule_tick(CONFIG.tick_ms)
end

return Tick
