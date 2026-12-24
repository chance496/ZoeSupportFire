package.path = "./?.lua;./?/init.lua;" .. package.path

local Bootstrap = require("zsf.bootstrap")
local MockUE4SS = require("tests.mock_ue4ss")

-- Simulate the published payload even when the source checkout contains the
-- developer modules. Neither package.path nor package.loaded may rescue them.
local names = { "zsf.commands", "zsf.diagnostics" }
local saved = {}
for _, name in ipairs(names) do
    saved[name] = { loaded = package.loaded[name], preload = package.preload[name] }
    package.loaded[name] = nil
    package.preload[name] = function() error("optional module omitted from release") end
end
local ok, failure = pcall(function()
    for _, enabled in ipairs({ true, false }) do
        local api = MockUE4SS.new()
        local logs = {}
        local started = Bootstrap.start({
            api = api,
            environment = {},
            diagnostics_enabled = enabled,
            missile_salvo_enabled = false,
            sink = function(line) logs[#logs + 1] = line end,
        })
        assert(started.ok, "missing optional diagnostics must not abort boot")
        assert(started.value.active, "runtime must remain active")
        assert(started.value.actions:count() > 0, "party observation must be scheduled")
        local text = table.concat(logs, "\n")
        if enabled then
            assert(text:find("diagnostic_command_install_failed", 1, true))
            assert(text:find("diagnostic_status_unavailable", 1, true))
        else
            assert(not text:find("diagnostic_command_install_failed", 1, true))
        end
        assert(started.value:teardown("test_end").ok)
    end
end)
for _, name in ipairs(names) do
    package.loaded[name] = saved[name].loaded
    package.preload[name] = saved[name].preload
end
assert(ok, failure)
print("PASS p2_optional_diagnostics_test")
