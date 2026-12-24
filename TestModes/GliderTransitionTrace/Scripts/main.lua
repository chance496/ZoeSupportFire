local DeferredBootstrap = require("zsf.deferred_bootstrap")

-- Local diagnostic overlay only. Do not put this main.lua in a Workshop ZIP.
-- First run observes one Blueprint visibility event, leaving native slot
-- entries unchanged. Enable selection_hooks only in a separate clean run.
local function install_trace()
    local bridge = rawget(_G, DeferredBootstrap.BRIDGE_NAME)
    local controller = type(bridge) == "table" and bridge.controller or nil
    local started = type(controller) == "table" and controller.start_result or nil
    if type(started) ~= "table" or started.ok ~= true then return end
    local Api = require("zsf.api")
    local UE = require("zsf.ue")
    local Trace = require("zsf_test.glider_transition_trace")
    local root = started.value
    root.glider_probe = Trace.new(root, UE.new(Api.capture(_G)), root.hooks,
        root.logger, { enabled = true, selection_hooks = false })
end

DeferredBootstrap.start({
    asset_warmup_enabled = true,
    diagnostics_enabled = false,
    dodge_applicability_fallback_enabled = false,
    dodge_counter_enabled = true,
    helicopter_enabled = true,
    glider_probe_enabled = true,
    log_level = "WARN",
    party_watchdog_profile = "CONTROL",
    party_roster_hook_enabled = false,
    performance_profiler_enabled = false,
    performance_profiler_gc_probe = false,
    performance_profiler_report_seconds = 15,
    voice_enabled = true,
    missile_salvo_enabled = true,
}, { profile_callback = install_trace })
