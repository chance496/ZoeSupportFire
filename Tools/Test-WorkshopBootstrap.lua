local stage_scripts = assert(arg[1], "staged Scripts path is required")
local mock_path = assert(arg[2], "explicit mock fixture path is required")
package.path = stage_scripts .. "/?.lua;" .. stage_scripts .. "/?/init.lua"
package.cpath = ""
local MockUE4SS = assert(loadfile(mock_path))()
local Bootstrap = require("zsf.bootstrap")

assert(package.searchpath("zsf.commands", package.path) == nil)
assert(package.searchpath("zsf.diagnostics", package.path) == nil)
for _, diagnostics in ipairs({ true, false }) do
    local api = MockUE4SS.new()
    local logs = {}
    local result = Bootstrap.start({
        api = api, environment = {}, diagnostics_enabled = diagnostics,
        log_level = "WARN", missile_salvo_enabled = false,
        sink = function(line) logs[#logs + 1] = line end,
    })
    assert(result.ok and result.value.active, "published payload failed startup")
    assert(result.value.actions:count() > 0, "published payload did not schedule observation")
    local text = table.concat(logs, "\n")
    if diagnostics then
        assert(text:find("diagnostic_command_install_failed", 1, true))
        assert(text:find("diagnostic_status_unavailable", 1, true))
    else
        assert(not text:find("diagnostic_command_install_failed", 1, true))
        assert(not text:find("diagnostic_status_unavailable", 1, true))
    end
    assert(result.value:teardown("release_test").ok, "published payload failed teardown")
end
print("WORKSHOP_BOOTSTRAP PASS diagnostics=on,off source_fallback=false")
