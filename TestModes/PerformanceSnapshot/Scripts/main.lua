local DeferredBootstrap = require("zsf.deferred_bootstrap")
local PerformanceSnapshot = require("zsf_test.performance_snapshot")

-- This entry point is copied only into the local performance-test profile.
-- Production keeps Scripts/main.lua, diagnostics_enabled=false and log_level=OFF.
local probe = PerformanceSnapshot.prepare(_G)

local function install_after_deferred_start(profile)
    probe:set_deferred_profile(profile)
    local bridge = rawget(_G, DeferredBootstrap.BRIDGE_NAME)
    local controller = type(bridge) == "table" and bridge.controller or nil
    local started = type(controller) == "table" and controller.start_result or nil
    if type(started) == "table" and started.ok == true then
        -- zsf.api is required only after DeferredBootstrap has finished timing
        -- the same lazy production module load and runtime startup path.
        local Api = require("zsf.api")
        probe:install(started.value, Api.capture(_G), print)
    end
end

DeferredBootstrap.start({
    asset_warmup_enabled = true,
    diagnostics_enabled = false,
    dodge_applicability_fallback_enabled = false,
    dodge_counter_enabled = true,
    helicopter_enabled = true,
    log_level = "OFF",
    party_watchdog_profile = "IDLE_AFTER_INITIAL_RECOVERY",
    performance_metrics_enabled = true,
    voice_enabled = true,
    weapon_director_enabled = true,
    weapon_preparation_enabled = true,
}, {
    -- Installation is intentionally silent. If the console API is unavailable,
    -- the profile simply exposes no command and does not add a fallback logger.
    profile_callback = install_after_deferred_start,
})
