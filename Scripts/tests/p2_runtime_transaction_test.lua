package.path = "./?.lua;./?/init.lua;" .. package.path

local HookRegistry = require("zsf.hook_registry")
local Result = require("zsf.result")
local Runtime = require("zsf.runtime")

local function assert_equal(actual, expected, message)
    if actual ~= expected then
        error((message or "values differ") .. ": expected="
            .. tostring(expected) .. " actual=" .. tostring(actual))
    end
end

local function assert_true(value, message)
    if value ~= true then
        error(message or "expected true")
    end
end

local logger = { emit = function() end, result = function() end }

do
    local compensated = 0
    local registry = HookRegistry.new({}, {}, logger)
    local rejected = registry:register_resource(
        "invalid_after_install",
        "test",
        function() return "invalid" end,
        function()
            compensated = compensated + 1
            return true
        end,
        function() return false, "rejected" end,
        function(value) return value == true end
    )
    assert_equal(rejected.ok, false, "invalid install is rejected")
    assert_equal(compensated, 1,
        "a side-effectful rejected install receives compensation")
    assert_equal(registry:count(), 0,
        "a rejected install is never published")
end

do
    local uninstall_ok = false
    local registry = HookRegistry.new({}, {}, logger)
    assert_true(registry:register_resource(
        "retryable",
        "test",
        function() return true end,
        function() return uninstall_ok end,
        function(value) return value == true end,
        function(value) return value == true, "not removed" end
    ).ok, "resource registers")
    local failed = registry:unregister("retryable", "first")
    assert_equal(failed.ok, false, "first uninstall fails")
    assert_equal(registry:count(), 1,
        "failed uninstall remains tracked")
    uninstall_ok = true
    assert_true(registry:unregister("retryable", "retry").ok,
        "tracked uninstall can be retried")
    assert_equal(registry:count(), 0, "successful retry removes entry")
end

do
    local environment = {}
    local previous = {
        active = true,
        runtime_generation = 9,
        teardown = function()
            return Result.err(
                "expected_teardown_failure",
                "mounted UObject is still owned",
                "test"
            )
        end,
    }
    environment[Runtime.ROOT_NAME] = previous
    local replacement, result = Runtime.acquire(environment, logger)
    assert_equal(replacement, nil,
        "a failed previous teardown publishes no replacement root")
    assert_equal(result.ok, false, "teardown failure is returned")
    assert_equal(environment[Runtime.ROOT_NAME], previous,
        "the previous root remains the sole global owner")
end

-- Actor identity alone is not a safe callback lifetime: Palworld can retain
-- the same Zoe address across recall and redeploy while destroying every
-- attached component.  Deployment tokens must retire at that boundary.
do
    local root = assert((Runtime.acquire({}, logger)))
    local actor_token = root:make_actor_token(root:next_action_id())
    local target_token = root:make_token(root:next_action_id())
    local runtime_token = root:make_runtime_token(root:next_action_id())
    assert_equal(actor_token.deployment_serial, 0,
        "fresh actor token captures the initial deployment lifetime")
    assert_true(root:validate_token(actor_token).ok,
        "fresh actor token is current")

    assert_equal(root:advance_deployment_serial(false, "test_recall"), 1,
        "recall advances the deployment lifetime")
    assert_equal(root.zoe.deployment_serial, 1,
        "published Zoe state exposes the deployment lifetime")
    assert_equal(root:validate_token(actor_token).code,
        "stale_deployment_serial",
        "recall retires actor-scoped work without actor-address churn")
    assert_equal(root:validate_token(target_token).code,
        "stale_deployment_serial",
        "recall retires target-scoped work as well")
    assert_true(root:validate_token(runtime_token).ok,
        "process-scoped cleanup work survives a deployment change")
    assert_true(root:validate_token(
        root:make_actor_token(root:next_action_id())
    ).ok, "new deployment work captures the current lifetime")
end

do
    local root = assert((Runtime.acquire({}, logger)))
    local order = {}
    local helicopter = {
        start = function()
            order[#order + 1] = "helicopter_start"
            return Result.ok(true, "started", "test")
        end,
        clear = function()
            order[#order + 1] = "helicopter_clear"
            return Result.ok(true, "cleared", "test")
        end,
    }
    local combat = {
        start = function()
            order[#order + 1] = "combat_start"
            return Result.err("expected_start_failure", "test", "test")
        end,
        clear = function()
            order[#order + 1] = "combat_clear"
            return Result.ok(true, "cleared", "test")
        end,
    }
    root.features.helicopter_enabled = true
    root.features.combat_observation_enabled = true
    root:bind({
        helicopter = helicopter,
        combat_observer = combat,
    })
    local started = root:start_services()
    assert_equal(started.ok, false, "service failure aborts startup")
    assert_equal(table.concat(order, ","),
        "helicopter_start,combat_start,combat_clear,helicopter_clear",
        "the partial service and prior services roll back in reverse order")
end

do
    local root = assert((Runtime.acquire({}, logger)))
    root.clear_world_services = function()
        return Result.err("expected_world_clear_failure", "test", "test")
    end
    local pre = root:on_load_map_pre()
    assert_equal(pre.ok, false, "map-pre exposes cleanup failure")
    assert_equal(root.map_loading, true, "runtime remains fail-closed")
    assert_equal(root.map_retirement_active, false,
        "failed map-pre closes the retirement transaction")
    assert_equal(root.map_retirement_epoch, nil,
        "failed map-pre clears the retirement epoch")
    local post = root:on_load_map_post()
    assert_equal(post.ok, false, "map-post refuses unsafe resume")
    assert_equal(post.code, "map_pre_cleanup_failed",
        "map-post reports the exact blocked boundary")
    assert_equal(root.map_loading, true,
        "failed transition never schedules against the new world")
    assert_equal(root.map_retirement_active, false,
        "blocked map-post never reopens old-world retirement")
end

do
    local root = assert((Runtime.acquire({}, logger)))
    root.map_loading = true
    root.map_cleanup_complete = true
    root.map_transition_serial = 7
    root.resume_world_services = function()
        return Result.err("expected_resume_failure", "test", "test")
    end
    local post = root:on_load_map_post()
    assert_equal(post.ok, false, "map-post exposes resume failure")
    assert_equal(root.map_loading, true,
        "resume failure preserves the scheduling gate")
    assert_equal(root.map_retirement_active, false,
        "resume failure cannot authorize old-world lease retirement")
    assert_equal(root.map_retirement_epoch, nil,
        "resume failure has no retirement epoch")
end

do
    local root = assert((Runtime.acquire({}, logger)))
    assert_true(root:configure_features({
        voice_enabled = true,
        voice_event_only = true,
        missile_salvo_enabled = false,
    }, "unused").ok, "event-only runtime configures")

    local scheduled_keys = {}
    local actions = {}
    function actions:schedule_unique(key)
        scheduled_keys[#scheduled_keys + 1] = key
        return Result.ok(true, "scheduled", key)
    end
    local voice_observations = 0
    local voice_pending_asset = false
    local voice = {}
    function voice:observe()
        voice_observations = voice_observations + 1
        return Result.ok(true, "voice_observed", "test")
    end
    function voice:has_pending_asset_work()
        return voice_pending_asset
    end
    local observer = {}
    function observer:scan()
        return Result.ok({ zoe_actor = {} }, "observed", "test")
    end
    local combat = {}
    function combat:observe()
        return Result.ok(false, "combat_idle", "test")
    end
    root:bind({
        actions = actions,
        combat_observer = combat,
        observer = observer,
        voice_director = voice,
    })

    local idle = root:schedule_voice_observation(0)
    assert_true(idle.ok and idle.value == false,
        "event-only mode rejects ordinary voice polling as a no-op")
    assert_equal(#scheduled_keys, 0,
        "ordinary voice polling registers no callback")
    assert_true(root:schedule_voice_observation(0, true).ok,
        "an exact voice event can schedule")
    assert_equal(scheduled_keys[1], "zoe_voice_observer",
        "the exact event owns the sole voice callback")

    assert_true(root:observe_voice_tick({}).ok,
        "exact event voice callback observes once")
    assert_equal(voice_observations, 1,
        "the exact event reaches the voice director once")
    assert_equal(#scheduled_keys, 1,
        "the exact event callback never starts a periodic voice loop")

    root.observation_context = { zoe_actor = {} }
    assert_true(root:observe_tick({}).ok,
        "watchdog remains healthy in event-only mode")
    assert_equal(voice_observations, 1,
        "the five-second watchdog performs no voice observation")
    local voice_schedules = 0
    for _, key in ipairs(scheduled_keys) do
        if key == "zoe_voice_observer" then
            voice_schedules = voice_schedules + 1
        end
    end
    assert_equal(voice_schedules, 1,
        "watchdog never schedules an event-only voice poll")

    voice_pending_asset = true
    assert_true(root:observe_voice_tick({}).ok,
        "event-only asset retry observes once")
    voice_schedules = 0
    for _, key in ipairs(scheduled_keys) do
        if key == "zoe_voice_observer" then
            voice_schedules = voice_schedules + 1
        end
    end
    assert_equal(voice_schedules, 2,
        "a pending exact asset schedules one bounded retry")
    voice_pending_asset = false
    assert_true(root:observe_voice_tick({}).ok,
        "completed asset retry performs its final observation")
    voice_schedules = 0
    for _, key in ipairs(scheduled_keys) do
        if key == "zoe_voice_observer" then
            voice_schedules = voice_schedules + 1
        end
    end
    assert_equal(voice_schedules, 2,
        "completed asset retry returns event-only voice to sleep")
end

do
    local root = assert((Runtime.acquire({}, logger)))
    root.performance_metrics_enabled = true
    local scheduled = {}
    local actions = {}
    function actions:schedule_unique(key, delay_ms)
        scheduled[#scheduled + 1] = {
            key = key,
            delay_ms = delay_ms,
        }
        return Result.ok(true, "scheduled", key)
    end

    local scan_count = 0
    local observed_context = { zoe_actor = {} }
    local observer = {}
    function observer:scan()
        scan_count = scan_count + 1
        return Result.ok(observed_context, "observed", "test")
    end

    local combat = {}
    function combat:observe()
        return Result.ok(false, "combat_idle", "test")
    end

    local helicopter = {
        state = "MOUNTED",
        party_observation_current = true,
    }
    function helicopter:is_native_ride_party_observation_current()
        return self.party_observation_current == true
    end
    local cached_context = { zoe_actor = {} }
    root.observation_context = cached_context
    root.zoe.deployment_baseline_committed = false
    root:bind({
        actions = actions,
        combat_observer = combat,
        helicopter = helicopter,
        observer = observer,
        target_probe_interval_ms = 5000,
    })

    assert_true(root:observe_tick({}).ok,
        "mounted watchdog defers successfully")
    assert_equal(scan_count, 0,
        "mounted watchdog performs no full party scan")
    assert_equal(root.party_scan_count, 0,
        "mounted watchdog does not count a deferred party scan")
    assert_equal(root.observation_context, cached_context,
        "mounted watchdog preserves the cached Zoe context")
    assert_equal(#scheduled, 0,
        "mounted watchdog leaves no party observation owner")
    assert_equal(root.party_watchdog_halted, true,
        "mounted watchdog enters the explicit idle state")

    helicopter.state = "BOARDING"
    assert_true(root:observe_tick({}).ok,
        "current accepted BOARDING session also defers the party scan")
    assert_equal(scan_count, 0,
        "accepted BOARDING gap cannot consume holder false evidence")

    -- A true recall advances the deployment serial, making the scalar session
    -- contract stale even while the state machine has not left MOUNTED yet.
    helicopter.state = "MOUNTED"
    helicopter.party_observation_current = false
    assert_true(root:observe_tick({}).ok,
        "party watchdog resumes for a stale mounted session")
    assert_equal(scan_count, 1,
        "a stale mounted session performs a full party scan")
    assert_equal(root.party_scan_count, 1,
        "the resumed full party scan is counted once")
end

-- The scan-performance A/B profile changes only the no-Zoe recovery tail.
-- Control preserves the current 500 ms reschedule behavior, while the bounded
-- profile performs ten initial observations and then leaves the watchdog idle
-- until an exact lifecycle wake schedules it again.
do
    local default_profile = assert((Runtime.acquire({}, logger)))
    assert_true(default_profile:configure_features({
        missile_salvo_enabled = false,
    }, "unused").ok, "default party watchdog profile configures")
    assert_equal(default_profile.party_watchdog_profile,
        Runtime.PARTY_WATCHDOG_PROFILES.IDLE_AFTER_INITIAL_RECOVERY,
        "omitted library options retain the bounded watchdog fallback")

    local invalid = assert((Runtime.acquire({}, logger)))
    local invalid_result = invalid:configure_features({
        party_watchdog_profile = "NOT_A_PROFILE",
        missile_salvo_enabled = false,
    }, "unused")
    assert_equal(invalid_result.ok, false,
        "unknown party watchdog profiles fail closed")
    assert_equal(invalid_result.code, "invalid_party_watchdog_profile",
        "unknown profile reports the exact validation boundary")

    local function make_no_zoe_root(profile)
        local root = assert((Runtime.acquire({}, logger)))
        assert_true(root:configure_features({
            party_watchdog_profile = profile,
            performance_metrics_enabled = true,
            missile_salvo_enabled = false,
        }, "unused").ok, "party watchdog profile configures")

        local scheduled = {}
        local actions = {}
        function actions:schedule_unique(key, delay_ms)
            scheduled[#scheduled + 1] = {
                key = key,
                delay_ms = delay_ms,
            }
            return Result.ok(true, "scheduled", key)
        end
        local observer = { state = "NO_PARTY_ZOE" }
        function observer:scan()
            return Result.ok(nil, "zoe_absent", "test")
        end
        local combat = {}
        function combat:observe()
            return Result.ok(false, "combat_idle", "test")
        end
        root:bind({
            actions = actions,
            combat_observer = combat,
            observer = observer,
            party_recovery_interval_ms = 500,
            party_recovery_limit = 10,
            target_probe_interval_ms = 5000,
        })
        return root, scheduled
    end

    local control, control_scheduled = make_no_zoe_root(
        Runtime.PARTY_WATCHDOG_PROFILES.CONTROL
    )
    for _ = 1, 10 do
        assert_true(control:observe_tick({}).ok,
            "control watchdog observation succeeds")
    end
    assert_equal(#control_scheduled, 10,
        "control keeps scheduling after the initial recovery budget")
    assert_equal(control_scheduled[10].delay_ms, 500,
        "control preserves the current endless 500 ms cadence")
    assert_equal(control.party_watchdog_halted, false,
        "control watchdog never enters the A/B idle state")

    local bounded, bounded_scheduled = make_no_zoe_root(
        Runtime.PARTY_WATCHDOG_PROFILES.IDLE_AFTER_INITIAL_RECOVERY
    )
    for _ = 1, 10 do
        assert_true(bounded:observe_tick({}).ok,
            "bounded watchdog observation succeeds")
    end
    assert_equal(bounded.party_scan_count, 10,
        "bounded profile performs the complete initial sample budget")
    assert_equal(#bounded_scheduled, 9,
        "bounded profile leaves no eleventh watchdog callback")
    assert_equal(bounded.party_watchdog_halted, true,
        "bounded profile publishes its idle state")
    assert_equal(bounded.party_watchdog_halt_count, 1,
        "bounded profile records one transition into idle")
    local bounded_status = bounded:status()
    assert_equal(bounded_status.party_watchdog_profile,
        Runtime.PARTY_WATCHDOG_PROFILES.IDLE_AFTER_INITIAL_RECOVERY,
        "status identifies the active A/B profile")
    assert_equal(bounded_status.party_watchdog_halted, true,
        "status exposes the A/B idle state")

    assert_true(bounded:wake_party_recovery("test_lifecycle", 1).ok,
        "an exact lifecycle wake can restart the bounded watchdog")
    assert_equal(bounded.party_watchdog_halted, false,
        "an exact wake clears the bounded idle marker")
    assert_equal(#bounded_scheduled, 10,
        "the exact wake owns one new callback")
    assert_equal(bounded.party_recovery_attempts, 9,
        "the exact lifecycle wake grants one repair scan only")

    -- If either native party hook is unavailable, bounded idle would miss a
    -- future roster edit. Composite readiness therefore keeps a low-frequency
    -- correctness poll after the fast initial budget instead of halting.
    local degraded, degraded_scheduled = make_no_zoe_root(
        Runtime.PARTY_WATCHDOG_PROFILES.IDLE_AFTER_INITIAL_RECOVERY
    )
    degraded:set_party_lifecycle_hook_ready(false, "roster_hook_unavailable")
    for _ = 1, 10 do
        assert_true(degraded:observe_tick({}).ok,
            "degraded watchdog observation succeeds")
    end
    assert_equal(degraded.party_watchdog_halted, false,
        "missing roster wake capability cannot enter bounded idle")
    assert_equal(#degraded_scheduled, 10,
        "degraded watchdog retains one correctness callback")
    assert_equal(degraded_scheduled[10].delay_ms, 10000,
        "degraded watchdog switches to the low-frequency cadence")
    assert_equal(degraded:status().party_lifecycle_hook_ready, false,
        "status exposes composite lifecycle degradation")
end

-- A cold world can create PalPlayerController before its otomo holder. The
-- finite five-second burst must slow down after its budget, not permanently
-- halt before any settled party state has ever been observed.
do
    local root = assert((Runtime.acquire({}, logger)))
    assert_true(root:configure_features({
        party_watchdog_profile =
            Runtime.PARTY_WATCHDOG_PROFILES.IDLE_AFTER_INITIAL_RECOVERY,
        performance_metrics_enabled = true,
        missile_salvo_enabled = false,
    }, "unused").ok, "cold-start watchdog configures")

    local scheduled = {}
    local actions = {}
    function actions:schedule_unique(key, delay_ms)
        scheduled[#scheduled + 1] = { key = key, delay_ms = delay_ms }
        return Result.ok(true, "scheduled", key)
    end
    local ready = false
    local context = { zoe_actor = {} }
    local observer = { state = "WAITING_FOR_HOLDER" }
    function observer:scan()
        if not ready then
            self.state = "WAITING_FOR_HOLDER"
            return Result.ok(false, "holder_not_ready", "test")
        end
        self.state = "PARTY_ZOE_DEPLOYED"
        root.zoe.state = "PARTY_ZOE_DEPLOYED"
        root.zoe.deployment_active = true
        root.zoe.deployment_baseline_committed = true
        root.zoe.context_authorized = true
        root.zoe.context_quarantined = false
        return Result.ok(context, "observed", "test")
    end
    local combat = {}
    function combat:observe()
        return Result.ok(false, "combat_idle", "test")
    end
    root:bind({
        actions = actions,
        combat_observer = combat,
        observer = observer,
        party_recovery_interval_ms = 500,
        party_recovery_limit = 10,
    })

    for _ = 1, 10 do
        assert_true(root:observe_tick({}).ok,
            "unsettled cold-start observation succeeds")
    end
    assert_equal(#scheduled, 10,
        "the tenth unresolved scan still owns a recovery callback")
    assert_equal(scheduled[10].delay_ms, 10000,
        "unresolved discovery switches to the low-frequency cadence")
    assert_equal(root.party_watchdog_halted, false,
        "unresolved holder discovery never enters permanent idle")
    assert_equal(root.party_watchdog_discovery_degraded, true,
        "status records the cold-start degraded retry")

    ready = true
    assert_true(root:observe_tick({}).ok,
        "the delayed holder and Zoe context are eventually accepted")
    assert_equal(root.observation_context, context,
        "the delayed context becomes the active observation")
    assert_equal(root.party_watchdog_halted, true,
        "a settled lifecycle baseline can safely return to idle")
    assert_equal(root.party_watchdog_discovery_degraded, false,
        "settlement clears the cold-start degraded marker")
end

-- The former integrated watchdog fanned every service out on each scan. A
-- stable party snapshot now notifies those services once and subsequent
-- recovery samples remain scan-only.
do
    local root = assert((Runtime.acquire({}, logger)))
    assert_true(root:configure_features({
        helicopter_enabled = true,
        party_watchdog_profile =
            Runtime.PARTY_WATCHDOG_PROFILES.IDLE_AFTER_INITIAL_RECOVERY,
        missile_salvo_enabled = true,
    }, "unused").ok, "context-dispatch runtime configures")
    root:set_party_lifecycle_hook_ready(true, "test")

    local scheduled = {}
    local actions = {}
    function actions:schedule_unique(key, delay_ms)
        scheduled[#scheduled + 1] = { key = key, delay_ms = delay_ms }
        return Result.ok(true, "scheduled", key)
    end
    local context = { zoe_actor = {} }
    local observer = {}
    function observer:scan()
        root.zoe.state = "PARTY_ZOE_DEPLOYED"
        root.zoe.deployment_active = true
        root.zoe.deployment_baseline_committed = true
        root.zoe.context_authorized = true
        root.zoe.context_quarantined = false
        return Result.ok(context, "observed", "test")
    end
    local calls = { combat = 0, helicopter = 0, target = 0 }
    local combat = { start = function()
        return Result.ok(true, "started", "test")
    end }
    function combat:observe()
        calls.combat = calls.combat + 1
        return Result.ok(false, "idle", "test")
    end
    local helicopter = { state = "ABSENT" }
    function helicopter:observe()
        calls.helicopter = calls.helicopter + 1
        return Result.ok(false, "idle", "test")
    end
    local target = {}
    function target:observe()
        calls.target = calls.target + 1
        return Result.ok(false, "idle", "test")
    end
    local salvo_service = {}
    function salvo_service:decorate_callback_token() end
    function salvo_service:validate_callback_token()
        return Result.ok(true, "current", "test")
    end
    function salvo_service:observe()
        return Result.ok(false, "idle", "test")
    end
    function salvo_service:has_active_salvo()
        return false
    end
    root.zoe.actor_address = "0x1"
    root.zoe.deployment_active = true
    root.zoe.deployment_baseline_committed = false
    root.zoe.state = "WAITING_FOR_INITIAL_DEPLOYMENT_BASELINE"
    root:bind({
        actions = actions,
        combat_observer = combat,
        helicopter = helicopter,
        native_target_observer = target,
        observer = observer,
        party_recovery_limit = 10,
        missile_salvo = salvo_service,
    })

    assert_true(root:observe_tick({}).ok, "first recovery sample succeeds")
    assert_true(root:observe_tick({}).ok, "second recovery sample succeeds")
    assert_equal(calls.combat, 1,
        "stable recovery samples dispatch combat once")
    assert_equal(calls.helicopter, 1,
        "stable recovery samples dispatch helicopter once")
    assert_equal(calls.target, 1,
        "stable recovery samples dispatch native target once")
    assert_equal(root.party_context_dispatch_count, 1,
        "only one party context fan-out is published")
end

-- E1' 이후 헬기 세션은 무기 인계를 기다리지 않는다. 세션 내내 살보
-- 관찰은 통째로 유예되고, 100 ms 전이 관찰자는 살보 기록이 살아 있을
-- 때만 유지된다.
do
    local root = assert((Runtime.acquire({}, logger)))
    local helicopter = { state = "APPROACHING" }
    local observations = 0
    local salvo_active = false
    local salvo_service = {}
    function salvo_service:decorate_callback_token() end
    function salvo_service:validate_callback_token()
        return Result.ok(true, "current", "test")
    end
    function salvo_service:observe()
        observations = observations + 1
        return Result.ok(true, "observed", "test")
    end
    function salvo_service:has_active_salvo()
        return salvo_active
    end
    root.features.missile_salvo_enabled = true
    root:bind({
        helicopter = helicopter,
        missile_salvo = salvo_service,
    })

    assert_equal(root:is_helicopter_weapon_handoff_active(), false,
        "no weapon handoff exists after E1-prime")
    local idle = root:observe_weapon_service({}, "test_idle_approach")
    assert_equal(idle.code, "weapon_service_suspended_for_helicopter",
        "approach suspends salvo observation entirely")
    assert_equal(observations, 0,
        "approach never reaches the missile salvo service")
    assert_equal(root:is_transition_active(), false,
        "an idle salvo keeps no 100 ms observer")

    salvo_active = true
    assert_true(root:is_transition_active(),
        "an active salvo record keeps the 100 ms observer")
    salvo_active = false

    helicopter.state = "MOUNTED"
    assert_equal(root:is_helicopter_weapon_handoff_active(), false,
        "mounted gameplay owns no weapon handoff either")
    local mounted = root:observe_weapon_service({}, "test_mounted")
    assert_equal(mounted.code, "weapon_service_suspended_for_helicopter",
        "ordinary mounted weapon observation stays suspended")
    assert_equal(observations, 0,
        "mounted state performs no salvo observation")

    helicopter.state = "ABSENT"
    assert_true(root:observe_weapon_service({}, "test_ground").ok,
        "ground observation reaches the salvo service")
    assert_equal(observations, 1,
        "one ground observation is dispatched")

    root.features.missile_salvo_enabled = false
    local disabled = root:observe_weapon_service({}, "test_disabled")
    assert_equal(disabled.code, "missile_salvo_disabled",
        "an explicitly disabled salvo returns the established idle result")
    assert_equal(observations, 1,
        "a disabled salvo performs no service observation")

    root.features.missile_salvo_enabled = true
    root.missile_salvo_service = nil
    local unavailable = root:observe_weapon_service({}, "test_unavailable")
    assert_equal(unavailable.code, "missile_salvo_disabled",
        "an unavailable salvo service keeps the established idle result")
    assert_equal(observations, 1,
        "an unavailable service performs no observation")

    root.missile_salvo_service = salvo_service
    salvo_service.validate_callback_token = function()
        return Result.err("stale", "test stale token", "test")
    end
    local stale = root:observe_weapon_service({}, "test_stale")
    assert_equal(stale.code, "stale_missile_salvo_callback_noop",
        "a stale enabled callback keeps the established fail-closed result")
    assert_equal(observations, 1,
        "a stale callback performs no service observation")
end

-- Production voice work has three independent owners.  The 1 s ambient owner
-- may read HP/idle only; exact gameplay wakes and combat deadlines cannot
-- restart or replace that periodic callback.
do
    local root = assert((Runtime.acquire({}, logger)))
    assert_true(root:configure_features({
        voice_enabled = true,
        missile_salvo_enabled = false,
    }, "unused").ok, "split voice runtime configures")

    local scheduled = {}
    local cancelled = {}
    local actions = {}
    function actions:schedule_unique(key, delay_ms)
        scheduled[#scheduled + 1] = { key = key, delay_ms = delay_ms }
        return Result.ok(true, "scheduled", key)
    end
    function actions:cancel(key)
        cancelled[#cancelled + 1] = key
        return Result.ok(true, "cancelled", key)
    end

    local calls = {
        ambient = 0,
        deadline = 0,
        event = 0,
        initialize = 0,
    }
    local voice = {}
    function voice:initialize_context()
        calls.initialize = calls.initialize + 1
        return Result.ok(true, "initialized", "test")
    end
    function voice:observe_ambient()
        calls.ambient = calls.ambient + 1
        return Result.ok(true, "ambient", "test")
    end
    function voice:observe_deadline()
        calls.deadline = calls.deadline + 1
        return Result.ok(true, "deadline", "test")
    end
    function voice:observe_event()
        calls.event = calls.event + 1
        return Result.ok(true, "event", "test")
    end
    function voice:has_pending_asset_work()
        return false
    end

    local context = { zoe_actor = {} }
    root.zoe.state = "PARTY_ZOE_DEPLOYED"
    root.zoe.deployment_active = true
    root.zoe.context_authorized = true
    root.observation_context = context
    root:bind({ actions = actions, voice_director = voice })

    assert_true(root:sync_voice_context(context, "test_deploy").ok,
        "deployed context starts ambient service")
    assert_equal(calls.initialize, 1,
        "context initialization is a one-shot lifecycle operation")
    assert_equal(scheduled[#scheduled].key, "zoe_voice_ambient",
        "ambient work owns a dedicated callback")

    assert_true(root:observe_voice_ambient_tick({}).ok,
        "ambient callback succeeds")
    assert_equal(calls.ambient, 1, "ambient callback runs only ambient work")
    assert_equal(calls.event, 0, "ambient callback never fans out to events")
    assert_equal(calls.deadline, 0,
        "ambient callback never polls combat deadlines")

    assert_true(root:schedule_voice_observation(0, true,
        "test_event").ok, "exact event schedules")
    assert_equal(scheduled[#scheduled].key, "zoe_voice_observer",
        "exact events retain the compatibility event key")
    assert_true(root:observe_voice_tick({}).ok,
        "exact event callback succeeds")
    assert_equal(calls.event, 1, "exact callback runs only event work")
    assert_equal(calls.ambient, 1,
        "exact callback does not restart ambient observation")

    assert_true(root:schedule_voice_deadline(3000, "test_deadline").ok,
        "combat deadline schedules")
    assert_equal(scheduled[#scheduled].key, "zoe_voice_deadline",
        "combat timing owns a one-shot deadline callback")
    assert_true(root:observe_voice_deadline_tick({}).ok,
        "deadline callback succeeds")
    assert_equal(calls.deadline, 1,
        "deadline callback runs only deadline work")

    root.zoe.state = "PARTY_ZOE_RECALLED"
    root.zoe.deployment_active = false
    root.observation_context = nil
    assert_true(root:halt_voice_periodic("test_recall").ok,
        "recall stops periodic voice owners")
    assert_equal(cancelled[#cancelled - 1], "zoe_voice_ambient",
        "recall cancels ambient owner")
    assert_equal(cancelled[#cancelled], "zoe_voice_deadline",
        "recall cancels deadline owner")
end

-- UNKNOWN preserves the scalar deployment verdict but must revoke every raw
-- context and actor callback exactly once.  A poison wrapper makes accidental
-- reuse observable; a later complete sample reauthorizes only its fresh table.
do
    local root = assert((Runtime.acquire({}, logger)))
    local poison_reads = 0
    local poison = setmetatable({}, {
        __index = function(_, key)
            poison_reads = poison_reads + 1
            error("quarantined wrapper read: " .. tostring(key))
        end,
    })
    local old_context = { zoe_actor = poison }
    local fresh_context = { zoe_actor = {} }
    root.zoe.state = "PARTY_ZOE_DEPLOYED"
    root.zoe.actor_address = "9001"
    root.zoe.deployment_active = true
    root.zoe.deployment_baseline_committed = true
    root.zoe.context_authorized = true
    root.observation_context = old_context

    local actions = {}
    function actions:retire_stale_actor_callbacks() return 0 end
    function actions:cancel_stale_lifetime_actions()
        return Result.ok(true, "cancelled", "test")
    end
    function actions:schedule_unique()
        return Result.ok(true, "scheduled", "test")
    end
    local phase = "unknown"
    local observer = {
        scan_retry_pending = true,
        consecutive_inconclusive_scans = 1,
        state = "PARTY_ZOE_DEPLOYED",
    }
    function observer:scan()
        if phase == "unknown" then
            root.zoe.context_authorized = false
            root.zoe.context_quarantined = true
            root.zoe.context_quarantine_reason = "test_probe_unknown"
            root.zoe.context_quarantine_id = 1
            root.observation_context = nil
            return Result.ok(nil, "observation_inconclusive", "test")
        end
        self.scan_retry_pending = false
        self.consecutive_inconclusive_scans = 0
        root.zoe.context_authorized = true
        root.zoe.context_quarantined = false
        root.zoe.context_quarantine_reason = nil
        return Result.ok(fresh_context, "observed", "test")
    end
    local quarantines = 0
    local authorizations = 0
    local service = {}
    function service:on_context_quarantined()
        quarantines = quarantines + 1
        return Result.ok(true, "quarantined", "test")
    end
    function service:authorize_context()
        authorizations = authorizations + 1
        return Result.ok(true, "authorized", "test")
    end
    root:bind({
        actions = actions,
        dodge_counter = service,
        missile_salvo = service,
        observer = observer,
        party_recovery_limit = 10,
    })
    local serial = root.deployment_serial
    local generation = root.actor_generation
    assert_true(root:observe_tick({}).ok, "UNKNOWN scan is controlled")
    assert_equal(root.deployment_serial, serial,
        "UNKNOWN is not a recall or deployment lifetime change")
    assert_equal(root.zoe.deployment_active, true,
        "UNKNOWN preserves the committed deployed scalar")
    assert_equal(root.observation_context, nil,
        "UNKNOWN drops the raw observation context")
    assert_equal(root.actor_generation, generation + 1,
        "UNKNOWN retires actor-scoped callbacks once")
    assert_equal(quarantines, 2,
        "both context-owning combat services are quarantined")
    assert_true(root:observe_tick({}).ok,
        "repeated UNKNOWN remains controlled")
    assert_equal(root.actor_generation, generation + 1,
        "repeated UNKNOWN does not redispatch retirement")
    phase = "fresh"
    assert_true(root:observe_tick({}).ok,
        "fresh confirmed context recovers")
    assert_equal(root.observation_context, fresh_context,
        "only the fresh context is published")
    assert_equal(authorizations, 2,
        "both combat services resolve dirty leases before fan-out")
    assert_equal(poison_reads, 0,
        "quarantine never dereferences the retired wrapper")
end

-- A conclusive recalled scan is routed only to the helicopter's minimal
-- predeployment boundary. It is never published as the active observation
-- context or fanned out to ordinary service observation.
do
    local root = assert((Runtime.acquire({}, logger)))
    assert_true(root:configure_features({
        helicopter_enabled = true,
        missile_salvo_enabled = false,
    }, "unused").ok, "recalled predeployment runtime configures")
    local actions = {}
    function actions:schedule_unique(key)
        return Result.ok(true, "scheduled", key)
    end
    local context = {
        controller = {},
        trainer = {},
        zoe_actor = {},
        zoe_primary_handle = "recalled_handle",
    }
    local phase = "recalled"
    local observer = {
        scan_retry_pending = false,
        state = "PARTY_ZOE_RECALLED",
    }
    function observer:scan()
        root.zoe.actor_address = "recalled_actor"
        root.zoe.context_quarantine_applied_id = 0
        root.zoe.context_quarantine_id = 0
        root.zoe.context_quarantined = false
        root.zoe.deployment_baseline_committed = true
        root.zoe.primary_handle = context.zoe_primary_handle
        if phase == "deployed" then
            self.state = "PARTY_ZOE_DEPLOYED"
            root.zoe.state = "PARTY_ZOE_DEPLOYED"
            root.zoe.deployment_active = true
            root.zoe.context_authorized = true
        else
            self.state = "PARTY_ZOE_RECALLED"
            root.zoe.state = "PARTY_ZOE_RECALLED"
            root.zoe.deployment_active = false
            root.zoe.context_authorized = false
        end
        return Result.ok(context, "observed", "test")
    end
    local prime_calls = 0
    local prime_context = nil
    local observed_contexts = {}
    local helicopter = { state = "ABSENT" }
    function helicopter:is_native_ride_party_observation_current()
        return false
    end
    function helicopter:prepare_partner_component_before_deploy(value)
        prime_calls = prime_calls + 1
        prime_context = value
        return Result.ok(true, "primed", "test")
    end
    function helicopter:observe(value)
        observed_contexts[#observed_contexts + 1] = value or false
        return Result.ok(false, "idle", "test")
    end
    root:bind({
        actions = actions,
        helicopter = helicopter,
        observer = observer,
        party_recovery_limit = 10,
    })

    assert_true(root:observe_tick({}).ok,
        "conclusive recalled observation stays healthy")
    assert_equal(prime_calls, 1,
        "conclusive recalled context primes exactly once per scan")
    assert_equal(prime_context, context,
        "prime receives the fresh fully assembled scan context")
    assert_equal(root.observation_context, nil,
        "recalled context is never published as active")
    assert_equal(observed_contexts[1], false,
        "ordinary helicopter observation receives nil while recalled")

    observer.scan_retry_pending = true
    assert_true(root:observe_tick({}).ok,
        "inconclusive retry remains fail-open")
    assert_equal(prime_calls, 1,
        "an UNKNOWN/retry-pending scan cannot prime UObjects")

    observer.scan_retry_pending = false
    phase = "deployed"
    assert_true(root:observe_tick({}).ok,
        "deployed observation remains healthy")
    assert_equal(prime_calls, 1,
        "active Zoe is never sent through recalled predeployment")
    assert_equal(root.observation_context, context,
        "only the deployed context becomes active")
end

-- A late cold-start baseline may consume the initial scan budget on the same
-- tick that recall retirement begins. Keep exactly enough watchdog ownership
-- for that bounded cleanup to finish and the next scan to prime the component.
do
    local root = assert((Runtime.acquire({}, logger)))
    assert_true(root:configure_features({
        helicopter_enabled = true,
        missile_salvo_enabled = false,
        party_watchdog_profile =
            Runtime.PARTY_WATCHDOG_PROFILES.IDLE_AFTER_INITIAL_RECOVERY,
    }, "unused").ok, "late recalled baseline runtime configures")
    root:set_party_lifecycle_hook_ready(true, "test")
    local schedules = 0
    local actions = {}
    function actions:schedule_unique(key)
        schedules = schedules + 1
        return Result.ok(true, "scheduled", key)
    end
    local context = {
        controller = {},
        trainer = {},
        zoe_actor = {},
        zoe_primary_handle = "late_recalled_handle",
    }
    local observer = {
        scan_retry_pending = false,
        state = "PARTY_ZOE_RECALLED",
    }
    function observer:scan()
        root.zoe.actor_address = "late_recalled_actor"
        root.zoe.context_quarantine_applied_id = 0
        root.zoe.context_quarantine_id = 0
        root.zoe.context_quarantined = false
        root.zoe.deployment_active = false
        root.zoe.deployment_baseline_committed = true
        root.zoe.primary_handle = context.zoe_primary_handle
        root.zoe.state = "PARTY_ZOE_RECALLED"
        return Result.ok(context, "observed", "test")
    end
    local prime_calls = 0
    local helicopter = { state = "ABSENT" }
    function helicopter:is_native_ride_party_observation_current()
        return false
    end
    function helicopter:prepare_partner_component_before_deploy()
        prime_calls = prime_calls + 1
        if prime_calls == 1 then
            return Result.ok(
                false,
                "partner_predeployment_retirement_pending",
                "test"
            )
        end
        return Result.ok(true, "partner_component_predeployed", "test")
    end
    function helicopter:observe()
        return Result.ok(false, "idle", "test")
    end
    root:bind({
        actions = actions,
        helicopter = helicopter,
        observer = observer,
        party_recovery_limit = 10,
    })
    root.party_recovery_attempts = root.party_recovery_limit - 1

    assert_true(root:observe_tick({}).ok,
        "late baseline cleanup-pending sample stays healthy")
    assert_equal(root.party_watchdog_halted, false,
        "cleanup-pending predeployment postpones watchdog halt")
    assert_equal(schedules, 1,
        "cleanup-pending predeployment owns one follow-up scan")
    assert_true(root:observe_tick({}).ok,
        "follow-up predeployment sample stays healthy")
    assert_equal(prime_calls, 2,
        "the follow-up scan gets the first safe prime opportunity")
    assert_equal(root.party_watchdog_halted, true,
        "successful predeployment lets the bounded watchdog sleep")
    assert_equal(schedules, 1,
        "successful predeployment schedules no extra scan")
end

print("PASS p2_runtime_transaction_test")
