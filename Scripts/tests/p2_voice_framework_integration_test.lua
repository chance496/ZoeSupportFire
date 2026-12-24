package.path = "./?.lua;./?/init.lua;" .. package.path

local shared = {}
ModRef = {
    GetSharedVariable = function(_, key) return shared[key] end,
    SetSharedVariable = function(_, key, value) shared[key] = value end,
}

package.loaded["VoiceFrameworkClient"] = nil
package.loaded["zsf.runtime"] = nil
local Runtime = require("zsf.runtime")

local function assert_equal(actual, expected, message)
    if actual ~= expected then
        error((message or "values differ") .. ": expected=" .. tostring(expected)
            .. " actual=" .. tostring(actual))
    end
end

local function assert_true(value, message)
    if value ~= true then error(message or "expected true") end
end

local root = assert(Runtime.acquire({}, {}))
root.features.voice_enabled = true
local builtin_calls = 0
root.voice_director_service = {
    queue_runtime_event = function()
        builtin_calls = builtin_calls + 1
        return { ok = true, code = "builtin" }
    end,
}

local inactive = root:queue_voice_event("missile_salvo", { serial = 1 }, "test")
assert_true(inactive.ok, "inactive framework fallback failed")
assert_equal(inactive.code, "builtin", "inactive framework did not keep built-in audio")
assert_equal(builtin_calls, 1, "inactive framework did not invoke built-in director")

shared["VoiceFramework.V1.Status"] = table.concat({
    '{"active_pack_id":"test.zoe","adapter_id":"palworld.zoe",',
    '"api_version":1,"enabled":true,"framework_version":"1.0.0",',
    '"running":"client"}',
})
local external = root:queue_voice_event("missile_salvo", { serial = 2 }, "test")
assert_true(external.ok and external.value == true, "external missile event was not emitted")
assert_equal(builtin_calls, 1, "external voice pack also invoked built-in audio")
local queue = shared["VoiceFramework.V1.Queue.zoe_support_fire"]
assert_true(type(queue) == "string" and queue:find('"event_id":"missile_salvo"', 1, true) ~= nil,
    "external missile queue payload is missing")

local partial = root:queue_voice_event("hurt", { damage_callbacks = 3 }, "test")
assert_true(partial.ok and partial.value == false, "non-exclusive event was not suppressed")
assert_equal(builtin_calls, 1, "missing external event incorrectly fell back to built-in audio")

root.features.voice_enabled = false
local toggle_independent = root:queue_voice_event("dodge_counter", { rolls_started = 4 }, "test")
assert_true(toggle_independent.ok and toggle_independent.value == true,
    "built-in voice toggle disabled external event delivery")

shared["VoiceFramework.V1.Status"] = table.concat({
    '{"active_pack_id":"none","adapter_id":null,"api_version":1,',
    '"enabled":true,"framework_version":"1.0.0","running":"idle"}',
})
root.features.voice_enabled = true
local none_selected = root:queue_voice_event("missile_salvo", { serial = 5 }, "test")
assert_true(none_selected.ok, "None selection fallback failed")
assert_equal(none_selected.code, "builtin", "None selection did not restore built-in audio")
assert_equal(builtin_calls, 2, "None selection did not invoke built-in director")

io.write("p2_voice_framework_integration_test: PASS\n")
