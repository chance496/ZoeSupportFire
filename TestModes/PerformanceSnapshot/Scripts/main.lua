local DeferredBootstrap = require("zsf.deferred_bootstrap")
local PerformanceSnapshot = require("zsf_test.performance_snapshot")

-- This entry point is copied only into the local performance-test profile.
-- Production keeps Scripts/main.lua, diagnostics_enabled=false and log_level=OFF.
-- F8 emits a snapshot. F9 is an explicit test-only 1.2-second mounted
-- WeaponUse hold and must stay outside shipping-parity timing windows.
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
    -- CP0 성능 계측. 측정할 때만 true 로 바꾸고, 측정이 끝나면 false 로
    -- 되돌린다. true 여도 log_level 은 그대로 OFF 로 두면 된다.
    -- 보고는 ZSFPERF| 로 시작하는 줄로 UE4SS 콘솔에 출력된다.
    performance_profiler_enabled = false,
    -- 스코프별 할당량(KB)까지 재려면 true. 측정 비용이 늘어나므로
    -- 호출 횟수와 시간만으로 판단이 안 될 때만 켠다.
    performance_profiler_gc_probe = false,
    performance_profiler_report_seconds = 15,
    -- Counters stay active. PerformanceSnapshot independently forces only the
    -- expensive helicopter diagnostic gates off for shipping-parity timing.
    performance_metrics_enabled = true,
    voice_enabled = true,
    missile_salvo_enabled = true,
}, {
    -- Installation is intentionally silent. If the console API is unavailable,
    -- the profile simply exposes no command and does not add a fallback logger.
    profile_callback = install_after_deferred_start,
})
