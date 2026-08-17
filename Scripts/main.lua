local DeferredBootstrap = require("zsf.deferred_bootstrap")

DeferredBootstrap.start({
    asset_warmup_enabled = true,
    diagnostics_enabled = false,
    -- The native bridge is pinned to the current shipping binary. Keep the
    -- historical Lua IsApplicableDamage fallback disabled because it is a
    -- second, unsafe interception route and is no longer needed.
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
    voice_enabled = true,
    weapon_director_enabled = true,
    weapon_preparation_enabled = true,
})
