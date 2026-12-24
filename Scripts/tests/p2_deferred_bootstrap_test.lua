package.path = "./?.lua;./?/init.lua;" .. package.path

local DeferredBootstrap = require("zsf.deferred_bootstrap")

local function assert_equal(actual, expected, message)
    if actual ~= expected then
        error((message or "values differ") .. ": expected="
            .. tostring(expected) .. " actual=" .. tostring(actual))
    end
end

local function assert_true(value, message)
    if value ~= true then
        error(message or "expected true")
    end
end

local function new_environment(world_ready)
    local environment = {
        world_ready = world_ready,
        delayed = {},
        post_hooks = {},
        post_registrations = 0,
    }
    function environment.FindFirstOf(class_name)
        assert_equal(class_name, "PalPlayerCharacter", "world probe class")
        if not environment.world_ready then
            return nil
        end
        return { IsValid = function() return true end }
    end
    function environment.ExecuteInGameThreadWithDelay(delay_ms, callback)
        environment.delayed[#environment.delayed + 1] = {
            callback = callback,
            delay_ms = delay_ms,
        }
        return #environment.delayed
    end
    function environment.RegisterLoadMapPostHook(callback)
        environment.post_registrations = environment.post_registrations + 1
        environment.post_hooks[#environment.post_hooks + 1] = callback
        return #environment.post_hooks
    end
    return environment
end

local function new_loader(state)
    return function()
        state.loads = state.loads + 1
        return {
            start = function(options)
                state.starts = state.starts + 1
                state.options = options
                return { ok = true, value = { active = true } }
            end,
        }
    end
end

do
    local environment = new_environment(true)
    local state = { loads = 0, starts = 0 }
    local controller = DeferredBootstrap.start({ voice_enabled = true }, {
        bootstrap_loader = new_loader(state),
        delay_ms = 100,
        environment = environment,
    })
    assert_equal(environment.post_registrations, 1,
        "one reusable map-post hook")
    assert_equal(#environment.delayed, 1,
        "existing world schedules one deferred start")
    assert_equal(environment.delayed[1].delay_ms, 100,
        "heavy modules move outside the Lua load frame")
    assert_equal(state.loads, 0, "heavy modules are not parsed immediately")
    environment.delayed[1].callback()
    assert_equal(state.loads, 1, "heavy module graph loads once")
    assert_equal(state.starts, 1, "runtime starts once")
    assert_equal(state.options.voice_enabled, true,
        "production options reach Bootstrap unchanged")
    environment.post_hooks[1]()
    assert_equal(#environment.delayed, 1,
        "map-post callback does not duplicate a started runtime")
    assert_true(controller.start_result.ok, "deferred runtime result")
end

do
    local environment = new_environment(false)
    local state = { loads = 0, starts = 0 }
    DeferredBootstrap.start({}, {
        bootstrap_loader = new_loader(state),
        environment = environment,
    })
    assert_equal(#environment.delayed, 0,
        "title screen remains dormant without polling")
    environment.post_hooks[1]()
    assert_equal(#environment.delayed, 1,
        "map completion wakes deferred initialization once")
    assert_equal(environment.delayed[1].delay_ms, 100,
        "map completion preserves the safe 100 ms bootstrap yield")
    assert_equal(state.loads, 0,
        "map-post hook does not parse the heavy module graph")
    assert_equal(state.starts, 0,
        "map-post hook does not start the runtime inline")
    environment.world_ready = true
    environment.delayed[1].callback()
    assert_equal(state.starts, 1, "map completion starts the runtime")
end

do
    local environment = new_environment(true)
    local first_state = { loads = 0, starts = 0 }
    local first = DeferredBootstrap.start({}, {
        bootstrap_loader = new_loader(first_state),
        environment = environment,
    })
    local stale_callback = environment.delayed[1].callback
    local previous_teardowns = 0
    environment.ZoeSupportFireRuntimeV1 = {
        active = true,
        teardown = function(self, reason)
            previous_teardowns = previous_teardowns + 1
            self.active = false
            assert_equal(reason, "deferred_hot_reload", "reload teardown reason")
            return { ok = true }
        end,
    }
    local second_state = { loads = 0, starts = 0 }
    DeferredBootstrap.start({}, {
        bootstrap_loader = new_loader(second_state),
        environment = environment,
    })
    assert_equal(previous_teardowns, 1,
        "hot reload suspends the previous runtime immediately")
    assert_equal(environment.post_registrations, 1,
        "hot reload reuses the map-post bridge")
    stale_callback()
    assert_equal(first_state.starts, 0,
        "stale deferred callback is a no-op")
    environment.delayed[2].callback()
    assert_equal(second_state.starts, 1,
        "current hot-reload generation starts once")
    assert_equal(first.started, false,
        "stale controller never enters started state")
end

do
    local environment = new_environment(true)
    local state = { loads = 0, starts = 0 }
    local clock_values = { 1.000, 1.022, 1.030 }
    local clock_index = 0
    local profile = nil
    DeferredBootstrap.start({}, {
        bootstrap_loader = new_loader(state),
        clock = function()
            clock_index = clock_index + 1
            return clock_values[clock_index]
        end,
        environment = environment,
        profile_callback = function(snapshot)
            profile = snapshot
        end,
    })
    environment.delayed[1].callback()
    assert_equal(math.floor(profile.module_require_ms + 0.5), 22,
        "test profile measures heavy module parsing")
    assert_equal(math.floor(profile.runtime_start_ms + 0.5), 8,
        "test profile measures runtime construction")
    assert_equal(math.floor(profile.total_deferred_ms + 0.5), 30,
        "test profile measures total deferred initialization")
end

print("P2_DEFERRED_BOOTSTRAP_TEST PASS world_ready=true title_idle=true "
    .. "hot_reload_stale_noop=true map_hook_reused=true profile=true")

-- A title-map completion is not permission to register partner rows. A later
-- player world reuses the same bridge without loading anything at the title.
do
    local environment = new_environment(false)
    local state = { loads = 0, starts = 0 }
    local controller = DeferredBootstrap.start({}, {
        bootstrap_loader = new_loader(state), environment = environment,
    })
    environment.post_hooks[1]()
    for index = 1, 4 do environment.delayed[index].callback() end
    assert_equal(state.loads, 0, "title never loads gameplay graph")
    assert_equal(#environment.delayed, 4, "world readiness wait is bounded")
    assert_equal(controller.scheduled, false, "exhausted title wait is idle")
    environment.world_ready = true
    environment.post_hooks[1]()
    environment.delayed[5].callback()
    assert_equal(state.starts, 1, "real world may start after title waits expire")
end

-- Waiting at the title must not use up the wait of the world loaded next.
do
    local environment = new_environment(false)
    local state = { loads = 0, starts = 0 }
    DeferredBootstrap.start({}, {
        bootstrap_loader = new_loader(state), environment = environment,
    })
    environment.post_hooks[1]()
    for index = 1, 4 do environment.delayed[index].callback() end
    environment.post_hooks[1]()
    environment.delayed[5].callback()
    assert_equal(#environment.delayed, 6,
        "a world whose player is late is checked again")
    environment.world_ready = true
    environment.delayed[6].callback()
    assert_equal(state.starts, 1, "the late player world starts the runtime")
end

do
    local environment = new_environment(true)
    environment.ExecuteInGameThreadWithDelay = nil
    local logs, state = {}, { loads = 0, starts = 0 }
    local controller = DeferredBootstrap.start({sink = function(line)
        logs[#logs + 1] = line
    end}, { bootstrap_loader = new_loader(state), environment = environment })
    assert_equal(state.loads, 0, "missing dispatcher must not start inline")
    assert_equal(controller.start_result.code, "game_thread_dispatch_unavailable")
    assert_equal(controller.scheduled, false)
    assert_equal(#logs, 1, "unavailable dispatcher is visible")
end

do
    local environment = new_environment(true)
    environment.ExecuteInGameThreadWithDelay = nil
    local queued, state = nil, { loads = 0, starts = 0 }
    environment.ExecuteInGameThread = function(callback) queued = callback end
    DeferredBootstrap.start({}, {
        bootstrap_loader = new_loader(state), environment = environment,
    })
    assert_equal(state.loads, 0, "immediate game-thread API still dispatches")
    assert_true(type(queued) == "function")
    queued()
    assert_equal(state.starts, 1, "verified game-thread fallback starts")
end
print("P2_DEFERRED_WORLD_DATA_GATE PASS title_write_route=0 inline_fallback=0")
