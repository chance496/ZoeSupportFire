package.path = "./?.lua;./?/init.lua;" .. package.path

local Async = require("zsf.async_registry")
local Result = require("zsf.result")
local H = require("zsf.helicopter.service")
local file = assert(io.open("tests/p3_helicopter_service_test.lua", "rb"))
local source = file:read("*a"); file:close()
local boundary = assert(source:find("local function bind_proxy_cleanup_identity", 1, true))
local fixture = assert(load(source:sub(1, boundary - 1)
    .. "\nreturn new_fixture"))()

-- A temporary native loop registration failure falls back to a one-shot.
-- A second lifecycle wake before that action fires must preserve its mode:
-- otherwise tick() believes a native loop owns the next tick and stops rearming.
local function fallback_wake_case(loop_failure)
    local service, root = fixture()
    local callbacks, next_id, loop_calls = {}, 0, 0
    local api = {}
    local function schedule(_, callback)
        next_id = next_id + 1
        callbacks[next_id] = callback
        return next_id
    end
    api.ExecuteInGameThreadWithDelay = schedule
    api.LoopInGameThreadWithDelay = function(delay, callback)
        loop_calls = loop_calls + 1
        if loop_calls == 1 then
            if loop_failure == "throw" then error("temporary native loop failure") end
            return nil
        end
        return schedule(delay, callback)
    end
    api.CancelDelayedAction = function(id) callbacks[id] = nil; return true end
    local logger = { emit = function() end, result = function() end }
    local actions = Async.new(root, api, logger)
    service.actions, service.logger = actions, logger
    service.active, service.state = true, H.STATES.MOUNTED
    service.needs_tick_driver = function() return true end
    local ticks = 0
    service.tick = function(self)
        ticks = ticks + 1
        -- The production tick follows exactly this mode-dependent tail.
        if self.tick_driver == "legacy_one_shot" then return self:schedule_tick(100) end
        return Result.ok(true)
    end
    assert(service:schedule_tick_driver().ok)
    local key, pending = next(actions.entries)
    assert(pending and pending.looping ~= true)
    assert(service.tick_driver == "legacy_one_shot")
    assert(service:wake_tick_driver("same_frame_lifecycle").ok)
    assert(actions.entries[key] == pending, "wake unnecessarily replaced the pending tick")
    callbacks[pending.handle]()
    local next_tick = assert(actions.entries[key],
        "lifecycle wake mislabeled a one-shot as a loop and permanently stopped ticking")
    callbacks[next_tick.handle]()
    assert(ticks == 2 and actions.entries[key] ~= nil)
    assert(service.tick_driver == "legacy_one_shot")
end

fallback_wake_case("throw")
fallback_wake_case("nil")

-- A repeated wake of a real loop still reuses the native owner.
do
    local service, root = fixture()
    local registrations = 0
    local api = {
        LoopInGameThreadWithDelay = function()
            registrations = registrations + 1
            return registrations
        end,
        CancelDelayedAction = function() return true end,
    }
    service.actions = Async.new(root, api, service.logger)
    service.active, service.state = true, H.STATES.MOUNTED
    service.needs_tick_driver = function() return true end
    assert(service:schedule_tick_driver().ok)
    assert(service:wake_tick_driver("duplicate_native_loop_wake").ok)
    assert(registrations == 1 and service.tick_driver == "native_loop")
end

print("PASS p3_self_review_lifetime_test (3 tick driver ownership scenarios)")
