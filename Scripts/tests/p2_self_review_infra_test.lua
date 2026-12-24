package.path = "./?.lua;./?/init.lua;" .. package.path

local Api = require("zsf.api")
local Async = require("zsf.async_registry")
local Result = require("zsf.result")

local logger = {
    emit = function() end,
    result = function() end,
    is_enabled = function() return false end,
}

local function fixture()
    local root = { active = true, runtime_generation = 1 }
    function root:validate_token()
        return Result.ok(true)
    end
    local native, sequence = {}, 0
    local environment = {}
    function environment.LoopInGameThreadWithDelay(_, callback)
        sequence = sequence + 1
        native[sequence] = callback
        return sequence
    end
    environment.ExecuteInGameThreadWithDelay =
        environment.LoopInGameThreadWithDelay
    function environment.CancelDelayedAction(handle)
        local existed = native[handle] ~= nil
        native[handle] = nil
        return existed
    end
    function environment.IsValidDelayedActionHandle(handle)
        return native[handle] ~= nil
    end
    return Async.new(root, Api.capture(environment), logger), native
end

local function token(id)
    return { runtime_generation = 1, action_id = id }
end

local cases = {}

function cases.captured_api_releases_already_removed_action()
    local actions, native = fixture()
    assert(actions:schedule_loop("loop", 20, token(1), function() end).ok)
    native[actions.entries.loop.handle] = nil
    assert(actions:cancel("loop").ok,
        "captured API must confirm that an already removed native action is gone")
    assert(actions.pending_cancel_count == 0)
    assert(actions:schedule_loop("loop", 20, token(2), function() end).ok,
        "an already removed handle must not permanently block this key")
    assert(actions:clear().ok)
end

function cases.failed_old_callback_preserves_replacement_loop()
    for _, failure in ipairs({ "throw", "result" }) do
        local actions, native = fixture()
        local replacement_calls = 0
        assert(actions:schedule_loop("loop", 20, token(1), function()
            assert(actions:cancel("loop").ok)
            assert(actions:schedule_loop("loop", 20, token(2), function()
                replacement_calls = replacement_calls + 1
            end).ok)
            if failure == "throw" then
                error("old callback failed after replacement")
            end
            return Result.err("old_callback_failed", "injected failure")
        end).ok)
        local old_callback = actions.entries.loop.callback
        old_callback()
        local replacement = actions.entries.loop
        assert(replacement and replacement.action_id == 2,
            "failure from the old callback cancelled the replacement loop")
        assert(native[replacement.handle] == replacement.callback)
        replacement.callback()
        old_callback()
        assert(replacement_calls == 1 and actions.entries.loop == replacement,
            "late delivery of the retired callback must leave the replacement intact")
        assert(actions:clear().ok and next(native) == nil)
    end
end

function cases.failed_current_callback_still_stops()
    for _, failure in ipairs({ "throw", "result" }) do
        local actions, native = fixture()
        assert(actions:schedule_loop("loop", 20, token(1), function()
            if failure == "throw" then error("current callback failed") end
            return Result.err("current_callback_failed", "injected failure")
        end).ok)
        actions.entries.loop.callback()
        assert(actions.entries.loop == nil and next(native) == nil,
            "a failed current loop must still be cancelled")
    end
end

local failures = {}
for _, name in ipairs({
    "captured_api_releases_already_removed_action",
    "failed_old_callback_preserves_replacement_loop",
    "failed_current_callback_still_stops",
}) do
    local ok, failure = pcall(cases[name])
    if not ok then
        failures[#failures + 1] = name .. ": " .. tostring(failure)
    end
end
assert(#failures == 0, table.concat(failures, "\n"))
print("PASS p2_self_review_infra_test captured_cleanup=true replacement_survives=true")
