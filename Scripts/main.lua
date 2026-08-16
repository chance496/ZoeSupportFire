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
    voice_enabled = true,
    weapon_director_enabled = true,
    weapon_preparation_enabled = true,
})
