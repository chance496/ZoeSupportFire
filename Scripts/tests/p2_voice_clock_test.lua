package.path = "./?.lua;./?/init.lua;" .. package.path

local VoiceDirector = require("zsf.voice.director")
local original_clock = os.clock
local original_time = os.time
local elapsed = 100.9
os.clock = function() return elapsed end
os.time = function() return math.floor(elapsed) end
local ok, failure = pcall(function()
    local root = {
        active = true, actor_generation = 1, deployment_serial = 1,
        zoe = { deployment_active = true },
    }
    local director = VoiceDirector.new(root, {}, {})
    director.active = true
    assert(director:queue_runtime_event("hurt").value == true)
    elapsed = 100.93
    assert(director:queue_runtime_event("hurt").code == "voice_runtime_event_duplicate")
    elapsed = 100.97
    assert(director:queue_runtime_event("hurt").value == true,
        "70 ms within one wall-clock second must clear the 50 ms dedup")
    assert(director:queue_hook_event("capture_success").value == true)
    elapsed = 101.01
    assert(director:queue_hook_event("capture_success").code == "voice_gameplay_duplicate",
        "crossing an integer second must not bypass the 500 ms dedup")
    elapsed = 101.48
    assert(director:queue_hook_event("capture_success").value == true)
end)
os.clock = original_clock
os.time = original_time
assert(ok, failure)
print("PASS p2_voice_clock_test")
