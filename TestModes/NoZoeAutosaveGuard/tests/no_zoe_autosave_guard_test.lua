package.path = "../Scripts/?.lua;" .. package.path

local Guard = require("no_zoe_autosave_guard")

local TARGET = "23F28B874FC25B71A0340A811A8B9D91"
local OTHER = "AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA"

local function assert_equal(actual, expected, message)
    if actual ~= expected then
        error(
            (message or "values differ")
                .. ": expected=" .. tostring(expected)
                .. " actual=" .. tostring(actual)
        )
    end
end

local function new_object(fields)
    local object = fields or {}
    function object:IsValid()
        return self.valid ~= false
    end
    return object
end

local function new_environment(save_directory, initial_flag)
    local callbacks = {}
    local logs = {}
    local game_state = new_object({ save_directory = save_directory })
    function game_state:GetWorldSaveDirectoryName()
        return self.save_directory
    end
    local manager = new_object({ bIsForceDisableAutoSave = initial_flag })
    local env = {}
    function env.FindFirstOf(class_name)
        if class_name == "PalGameStateInGame" then
            return game_state
        end
        if class_name == "PalSaveGameManager" then
            return manager
        end
        return nil
    end
    function env.ExecuteInGameThreadWithDelay(delay_ms, callback)
        callbacks[#callbacks + 1] = {
            delay_ms = delay_ms,
            callback = callback,
        }
    end
    function env.RegisterLoadMapPreHook(callback)
        env.pre_hook = callback
    end
    function env.RegisterLoadMapPostHook(callback)
        env.post_hook = callback
    end
    function env.print(line)
        logs[#logs + 1] = line
    end
    function env.run_next()
        local entry = table.remove(callbacks, 1)
        if entry == nil then
            error("no scheduled callback")
        end
        entry.callback()
        return entry.delay_ms
    end
    return env, game_state, manager, callbacks, logs
end

do
    local env, game_state, manager = new_environment(TARGET, false)
    local controller = Guard.install(env, {
        target_save_directory = TARGET,
        retry_interval_ms = 1000,
        guard_interval_ms = 5000,
    })
    assert_equal(env.run_next(), 2000, "late-load probe delay")
    assert_equal(manager.bIsForceDisableAutoSave, true, "target save disabled")
    assert_equal(controller.status().target_active, true, "target active")
    assert_equal(controller.status().owns_change, true, "guard owns change")

    env.pre_hook()
    game_state.save_directory = nil
    env.post_hook()
    assert_equal(manager.bIsForceDisableAutoSave, true, "exit save remains blocked")
    assert_equal(env.run_next(), 5000, "stale target probe was invalidated")
    assert_equal(env.run_next(), 500, "title probe delay")
    assert_equal(manager.bIsForceDisableAutoSave, true, "title keeps protection")

    game_state.save_directory = OTHER
    assert_equal(env.run_next(), 1000, "title retry delay")
    assert_equal(manager.bIsForceDisableAutoSave, false, "other save restored")
    assert_equal(controller.status().target_active, false, "target inactive")
end

do
    local env, _, manager, callbacks = new_environment(OTHER, false)
    Guard.install(env, { target_save_directory = TARGET })
    env.run_next()
    assert_equal(manager.bIsForceDisableAutoSave, false, "other save unchanged")
    assert_equal(#callbacks, 0, "other save does not poll")
end

do
    local env, game_state, manager = new_environment(TARGET:lower(), true)
    Guard.install(env, { target_save_directory = TARGET })
    env.run_next()
    assert_equal(manager.bIsForceDisableAutoSave, true, "pre-disabled stays disabled")
    env.pre_hook()
    game_state.save_directory = OTHER
    env.post_hook()
    env.run_next()
    assert_equal(manager.bIsForceDisableAutoSave, true, "foreign owner preserved")
end

print("no_zoe_autosave_guard_test: PASS")
