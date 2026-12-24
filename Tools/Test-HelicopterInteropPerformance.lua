-- Run from the repository root. This isolates Lua overhead, not engine/FPS.
package.path = './Scripts/?.lua;./Scripts/?/init.lua;' .. package.path
local before = assert(arg[1], 'usage: lua Tools/Test-HelicopterInteropPerformance.lua <before service.lua>')
local function reflected_call_of(module)
    local seen = {}
    local function visit(fn)
        if seen[fn] then return nil end
        seen[fn] = true
        for i = 1, 200 do
            local name, value = debug.getupvalue(fn, i)
            if name == nil then break end
            if name == 'reflected_call' then return value end
            if type(value) == 'function' then
                local found = visit(value)
                if found then return found end
            end
        end
    end
    for _, method in pairs(module) do
        if type(method) == 'function' then
            local found = visit(method)
            if found then return found end
        end
    end
    error('reflection helper not found')
end
local calls = {
    reflected_call_of(assert(loadfile(before))()),
    reflected_call_of(require('zsf.helicopter.service')),
}
local validity_checks = 0
local owner
owner = { IsValid = function()
    validity_checks = validity_checks + 1
    return true
end, Read = function(self, input, absent, tail)
    assert(self == owner and input == 42 and absent == nil and tail == false)
    return input, nil, false
end }
local iterations, trials = 20000, 7
local function median(values)
    table.sort(values)
    return values[math.floor(#values / 2) + 1]
end
local times, allocations = {{}, {}}, {{}, {}}
for trial = 1, trials do
    for position = 1, 2 do
        local index = trial % 2 == 0 and (3 - position) or position
        local call = calls[index]
        for _ = 1, 2000 do assert(call(owner, 'Read', 42, nil, false)) end
        collectgarbage('collect')
        collectgarbage('stop')
        local heap_before, checks_before = collectgarbage('count'), validity_checks
        local started = os.clock()
        for _ = 1, iterations do
            local ok, value, err = call(owner, 'Read', 42, nil, false)
            assert(ok and value == 42 and err == nil)
        end
        times[index][trial] = (os.clock() - started) * 1e6 / iterations
        allocations[index][trial] = (collectgarbage('count') - heap_before) * 1024 / iterations
        collectgarbage('restart')
        collectgarbage('collect')
        assert(validity_checks - checks_before == iterations, 'fresh validity checks lost')
    end
end
print(string.format('HELICOPTER_INTEROP_BENCH Lua=%s engine=false iterations=%d trials=%d fresh_validity=true before_us=%.3f after_us=%.3f before_bytes=%.1f after_bytes=%.1f',
    _VERSION, iterations, trials, median(times[1]), median(times[2]), median(allocations[1]), median(allocations[2])))
assert(median(allocations[2]) < median(allocations[1]), 'allocation improvement missing')
print('HELICOPTER_INTEROP_BENCH PASS')
