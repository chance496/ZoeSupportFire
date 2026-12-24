-- Run from the repository root with a Before directory containing the exact
-- pre-change ue.lua and result.lua. This measures Lua wrappers, not game FPS.
package.path = "./Scripts/?.lua;./Scripts/?/init.lua;" .. package.path
local before = assert(arg[1], "usage: lua Tools/Test-InteropPerformance.lua <Before directory>")
local Profiler = require("zsf.profiler")
Profiler.configure({ enabled = false })

local old_result = assert(loadfile(before .. "/result.lua"))()
local old_environment = setmetatable({ require = function(name)
    if name == "zsf.result" then return old_result end
    return require(name)
end }, { __index = _G })
local old_ue = assert(loadfile(before .. "/ue.lua", "t", old_environment))().new({})
local new_ue = require("zsf.ue").new({})
local owner = { Value = 7, IsValid = function() return true end }
owner.Read = function(self, input, absent, tail)
    assert(self == owner and input == 42 and absent == nil and tail == false)
    return input, absent, tail
end
local function accepted(value, absent, tail)
    return value == 42 and absent == nil and tail == false
end
local cases = {
    { name = "member_live", run = function(ue) return ue:member(owner, "Value") end },
    { name = "method_live", run = function(ue) return ue:method(owner, "Read", nil, 42, nil, false) end },
    { name = "method_verified", run = function(ue) return ue:method(owner, "Read", accepted, 42, nil, false) end },
    { name = "public_is_valid", run = function(ue) return ue:is_valid(owner) end },
}
local iterations, trials = 20000, 7
local function median(values)
    table.sort(values)
    return values[math.floor(#values / 2) + 1]
end
local function sample(run, ue)
    for _ = 1, 2000 do assert(run(ue).ok) end
    collectgarbage("restart")
    collectgarbage("collect")
    collectgarbage("stop")
    local heap_before = collectgarbage("count")
    local started = os.clock()
    for _ = 1, iterations do assert(run(ue).ok) end
    local seconds = os.clock() - started
    local bytes = (collectgarbage("count") - heap_before) * 1024
    collectgarbage("restart")
    collectgarbage("collect")
    return seconds * 1e6 / iterations, bytes / iterations
end

print("INTEROP_BENCH Lua=" .. _VERSION .. " iterations=" .. iterations .. " trials=" .. trials
    .. " engine=false gc_stopped_during_sample=true")
for _, case in ipairs(cases) do
    local times, allocations = { {}, {} }, { {}, {} }
    for trial = 1, trials do
        -- Alternate order to limit persistent old-first timing bias.
        for position = 1, 2 do
            local index = trial % 2 == 0 and (3 - position) or position
            local micros, bytes = sample(case.run, index == 1 and old_ue or new_ue)
            times[index][trial], allocations[index][trial] = micros, bytes
        end
    end
    print(string.format("INTEROP_BENCH case=%s before_us=%.3f after_us=%.3f before_bytes=%.1f after_bytes=%.1f",
        case.name, median(times[1]), median(times[2]), median(allocations[1]), median(allocations[2])))
end
