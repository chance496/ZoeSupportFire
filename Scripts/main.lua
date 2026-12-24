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
    -- Local opt-in, bounded read-only party/glider snapshots; never a repair.
    glider_probe_enabled = false,
    -- Production keeps only actionable safety signals. INFO/DEBUG remain
    -- filtered so ordinary combat and lifecycle callbacks do not build their
    -- diagnostic context, while WARN/ERROR can still explain fail-closed
    -- recovery after a user report.
    log_level = "WARN",
    -- Keep the stock party-slot function unwrapped. The existing 500ms
    -- observer preserves Zoe UI preparation without the glider regression.
    party_watchdog_profile = "CONTROL",
    party_roster_hook_enabled = false,
    -- CP0 성능 계측. 측정할 때만 true 로 바꾸고, 측정이 끝나면 false 로
    -- 되돌린다. true 여도 production log_level 은 WARN 그대로 둔다.
    -- 보고는 ZSFPERF| 로 시작하는 줄로 UE4SS 콘솔에 출력된다.
    performance_profiler_enabled = false,
    -- 스코프별 할당량(KB)까지 재려면 true. 측정 비용이 늘어나므로
    -- 호출 횟수와 시간만으로 판단이 안 될 때만 켠다.
    performance_profiler_gc_probe = false,
    performance_profiler_report_seconds = 15,
    voice_enabled = true,
    missile_salvo_enabled = true,
})
