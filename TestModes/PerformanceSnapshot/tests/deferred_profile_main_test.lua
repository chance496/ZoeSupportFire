local repo = assert(arg[1], "repository root argument is required")
package.path = table.concat({
    repo .. "/TestModes/PerformanceSnapshot/Scripts/?.lua",
    repo .. "/TestModes/PerformanceSnapshot/Scripts/?/init.lua",
    package.path,
}, ";")

local function equal(actual, expected, label)
    if actual ~= expected then
        error(string.format(
            "%s: expected %s, got %s",
            label,
            tostring(expected),
            tostring(actual)
        ))
    end
end

local bridge_name = "ZoeSupportFireDeferredBootstrapV1"
local root = {
    active = true,
    hooks = {},
}
local captured = {
    prepare_count = 0,
    deferred_start_count = 0,
    profile_count = 0,
    install_count = 0,
}
local probe = {}

function probe:set_deferred_profile(profile)
    captured.profile_count = captured.profile_count + 1
    captured.profile = profile
    return true
end

function probe:install(installed_root, api, sink)
    captured.install_count = captured.install_count + 1
    captured.root = installed_root
    captured.api = api
    captured.sink = sink
    return { ok = true, value = true }
end

package.preload["zsf_test.performance_snapshot"] = function()
    return {
        prepare = function(environment)
            equal(environment, _G, "snapshot environment")
            captured.prepare_count = captured.prepare_count + 1
            return probe
        end,
    }
end

package.preload["zsf.api"] = function()
    return {
        capture = function(environment)
            equal(environment, _G, "API capture environment")
            return { console = true }
        end,
    }
end

package.preload["zsf.bootstrap"] = function()
    error("profile main must not require zsf.bootstrap directly")
end

package.preload["zsf.deferred_bootstrap"] = function()
    return {
        BRIDGE_NAME = bridge_name,
        start = function(options, controls)
            captured.deferred_start_count = captured.deferred_start_count + 1
            captured.options = options
            local controller = {
                start_result = { ok = true, value = root },
            }
            rawset(_G, bridge_name, { controller = controller })
            controls.profile_callback({
                module_require_ms = 3,
                runtime_start_ms = 9,
                total_deferred_ms = 12,
                deferred_trigger = "test_sync",
            })
            return controller
        end,
    }
end

dofile(repo .. "/TestModes/PerformanceSnapshot/Scripts/main.lua")

equal(captured.prepare_count, 1, "snapshot prepare count")
equal(captured.deferred_start_count, 1, "deferred start count")
equal(captured.profile_count, 1, "profile callback count")
equal(captured.install_count, 1, "snapshot install count")
equal(captured.options.performance_metrics_enabled, true, "metrics option")
equal(captured.options.missile_salvo_enabled, true, "missile option")
equal(captured.options.diagnostics_enabled, false, "diagnostics option")
equal(captured.options.log_level, "WARN", "log level option")
equal(captured.options.party_watchdog_profile, "CONTROL", "party cadence option")
equal(captured.options.party_roster_hook_enabled, false, "roster hook option")
equal(captured.options.glider_probe_enabled, false, "glider probe option")
equal(captured.profile.module_require_ms, 3, "module timing forwarded")
equal(captured.profile.runtime_start_ms, 9, "runtime timing forwarded")
equal(captured.profile.total_deferred_ms, 12, "total timing forwarded")
equal(captured.root, root, "started runtime forwarded")
equal(captured.api.console, true, "captured API forwarded")
equal(captured.sink, print, "one-line sink forwarded")

rawset(_G, bridge_name, nil)
print("PERFORMANCE_SNAPSHOT_DEFERRED_MAIN_TEST PASS")
