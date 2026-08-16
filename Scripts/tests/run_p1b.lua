package.path = table.concat({
    package.path,
    "./?.lua",
    "./?/init.lua",
    "./tests/?.lua",
}, ";")

local Bootstrap = require("zsf.bootstrap")
local MockUE4SS = require("tests.mock_ue4ss")
local WeaponPreparation = require("zsf.combat.weapon_preparation")
local WeaponState = require("zsf.combat.weapon_state")

local tests = {}

local function assert_equal(actual, expected, label)
    if actual ~= expected then
        error(string.format(
            "%s: expected %s, got %s",
            label,
            tostring(expected),
            tostring(actual)
        ))
    end
end

local function assert_true(value, label)
    if value ~= true then
        error(label .. ": expected true, got " .. tostring(value))
    end
end

local function count_event(logs, event)
    local count = 0
    for _, line in ipairs(logs) do
        if line:find("|event=" .. event .. "|", 1, true)
            or line:find("|event=" .. event .. "\n", 1, true)
        then
            count = count + 1
        end
    end
    return count
end

local function base_options(weapon)
    return {
        active_flag = true,
        combat = {
            candidate_sources = {},
            target_present = false,
        },
        weapon = weapon or {},
    }
end

local function new_runtime(options)
    local environment = {}
    local api, mock = MockUE4SS.new(options or base_options())
    local logs = {}
    local started = Bootstrap.start({
        api = api,
        environment = environment,
        sink = function(line)
            logs[#logs + 1] = line
        end,
        trigger_audit_enabled = false,
        weapon_preparation_enabled = true,
    })
    assert_true(started.ok, "P1B bootstrap")
    return started.value, mock, logs
end

local function invoke_tick(mock)
    local handle, action = mock:current_action()
    assert_true(handle ~= nil and action ~= nil, "observer action missing")
    return mock:invoke(handle)
end

local function invoke_ticks(mock, count)
    for _ = 1, count do
        invoke_tick(mock)
    end
end

local function invoke_registered_action(root, mock, key)
    local entry = root.actions.entries[key]
    assert_true(entry ~= nil and entry.handle ~= nil, key .. " action missing")
    return mock:invoke(entry.handle)
end

local function observe_target_and_weapon(root, reason)
    local observed = root.combat_observer:observe(
        root.observation_context,
        root:make_token(root:next_action_id())
    )
    assert_true(observed.ok, (reason or "target") .. " combat observation")
    local weapon = root:observe_weapon_service(
        root.observation_context,
        reason or "test_target_event"
    )
    assert_true(weapon.ok, (reason or "target") .. " weapon wake")
    return weapon
end

local function assert_zero_mutations(root, mock, label)
    assert_equal(mock.weapon_generation_requests, 0, label .. " generation")
    assert_equal(mock.weapon_change_requests, 0, label .. " change")
    assert_equal(mock.weapon_equip_requests, 0, label .. " equip")
    assert_equal(
        root.weapon.approved_weapon_mutation_count,
        0,
        label .. " approved ledger"
    )
    assert_equal(
        root.weapon.unexpected_gameplay_mutation_count,
        0,
        label .. " unexpected ledger"
    )
end

local function existing_ready_options(extra)
    local weapon = {
        generator_weapon = true,
        generator_weapon_address = 9301,
        generator_weapon_type = 3,
        shooter_weapon = "generator",
    }
    for key, value in pairs(extra or {}) do
        weapon[key] = value
    end
    return base_options(weapon)
end

local function reach_existing_ready()
    local root, mock, logs = new_runtime(existing_ready_options())
    invoke_ticks(mock, 3)
    assert_equal(root.weapon.state, WeaponState.STATES.READY, "existing ready")
    return root, mock, logs
end

function tests.recalled_zoe_is_dormant_without_mutation()
    local options = existing_ready_options()
    options.active_flag = false
    local root, mock = new_runtime(options)
    invoke_ticks(mock, 3)
    assert_equal(root.weapon.state, WeaponState.STATES.DORMANT, "recalled state")
    assert_zero_mutations(root, mock, "recalled")
    root:teardown("test")
end

function tests.selected_target_waits_for_quiet_window()
    local options = base_options({})
    options.combat = {
        candidate_sources = { zoe_native_action = true },
        target_present = true,
    }
    local root, mock = new_runtime(options)
    invoke_ticks(mock, 3)
    assert_equal(
        root.weapon.state,
        WeaponState.STATES.WAITING_FOR_QUIET_WINDOW,
        "quiet-window state"
    )
    assert_zero_mutations(root, mock, "active target")
    root:teardown("test")
end

function tests.missing_components_retry_read_only()
    local root, mock = new_runtime(base_options({ shooter_missing = true }))
    invoke_ticks(mock, 4)
    assert_equal(
        root.weapon.state,
        WeaponState.STATES.WAITING_FOR_COMPONENTS,
        "missing component state"
    )
    assert_zero_mutations(root, mock, "missing components")
    root:teardown("test")
end

function tests.existing_exact_rifle_is_adopted_without_mutation()
    local root, mock, logs = reach_existing_ready()
    assert_equal(root.weapon.readiness_path, "ADOPTED_EXISTING", "adoption path")
    assert_zero_mutations(root, mock, "adopt existing")
    assert_equal(count_event(logs, "weapon_ready"), 1, "ready event")
    root:teardown("test")
end

function tests.existing_generator_rifle_is_equipped_once()
    local root, mock = new_runtime(existing_ready_options({
        shooter_weapon = false,
    }))
    invoke_ticks(mock, 4)
    assert_equal(root.weapon.state, WeaponState.STATES.READY, "equipped existing")
    assert_equal(root.weapon.readiness_path, "EQUIPPED_EXISTING", "equip path")
    assert_equal(mock.weapon_generation_requests, 0, "unexpected generation")
    assert_equal(mock.weapon_change_requests, 1, "change count")
    assert_equal(mock.weapon_equip_requests, 1, "equip count")
    root:teardown("test")
end

function tests.generation_dispatch_failure_fails_without_retry()
    local root, mock = new_runtime(base_options({ generation_throws = true }))
    invoke_ticks(mock, 2)
    assert_equal(root.weapon.state, WeaponState.STATES.FAILED, "generation dispatch state")
    assert_equal(
        root.weapon.failure_reason,
        "WEAPON_GENERATION_DISPATCH_FAILED",
        "generation dispatch reason"
    )
    assert_equal(mock.weapon_generation_requests, 1, "generation dispatch count")
    invoke_ticks(mock, 3)
    assert_equal(mock.weapon_generation_requests, 1, "generation dispatch retry")
    assert_equal(mock.weapon_change_requests, 0, "generation failure change")
    assert_equal(mock.weapon_equip_requests, 0, "generation failure equip")
    root:teardown("test")
end

function tests.change_dispatch_failure_never_equips_or_retries()
    local root, mock = new_runtime(existing_ready_options({
        change_throws = true,
        shooter_weapon = false,
    }))
    invoke_ticks(mock, 3)
    assert_equal(root.weapon.state, WeaponState.STATES.FAILED, "change dispatch state")
    assert_equal(
        root.weapon.failure_reason,
        "WEAPON_CHANGE_DISPATCH_FAILED",
        "change dispatch reason"
    )
    assert_equal(mock.weapon_change_requests, 1, "change dispatch count")
    assert_equal(mock.weapon_equip_requests, 0, "change failure equip")
    invoke_ticks(mock, 3)
    assert_equal(mock.weapon_change_requests, 1, "change dispatch retry")
    root:teardown("test")
end

function tests.equip_dispatch_failure_fails_without_retry()
    local root, mock = new_runtime(existing_ready_options({
        equip_throws = true,
        shooter_weapon = false,
    }))
    invoke_ticks(mock, 3)
    assert_equal(root.weapon.state, WeaponState.STATES.FAILED, "equip dispatch state")
    assert_equal(
        root.weapon.failure_reason,
        "WEAPON_EQUIP_DISPATCH_FAILED",
        "equip dispatch reason"
    )
    assert_equal(mock.weapon_change_requests, 1, "equip failure change")
    assert_equal(mock.weapon_equip_requests, 1, "equip dispatch count")
    invoke_ticks(mock, 3)
    assert_equal(mock.weapon_equip_requests, 1, "equip dispatch retry")
    root:teardown("test")
end

function tests.absent_weapon_generates_then_equips_once()
    local root, mock = new_runtime(base_options({}))
    invoke_ticks(mock, 2)
    assert_equal(mock.weapon_generation_requests, 1, "generation count")
    local generated = mock:set_generator_weapon(3, 9302)
    invoke_tick(mock)
    assert_equal(mock.weapon_change_requests, 1, "generated change count")
    assert_equal(mock.weapon_equip_requests, 1, "generated equip count")
    mock:set_shooter_weapon(generated)
    invoke_ticks(mock, 2)
    assert_equal(root.weapon.state, WeaponState.STATES.READY, "generated ready")
    assert_equal(
        root.weapon.readiness_path,
        "GENERATED_AND_EQUIPPED",
        "generated path"
    )
    root:teardown("test")
end

function tests.generation_timeout_fails_without_retry()
    local root, mock = new_runtime(base_options({}))
    invoke_ticks(mock, WeaponPreparation.MAX_WAIT_SAMPLES + 2)
    assert_equal(root.weapon.state, WeaponState.STATES.FAILED, "timeout state")
    assert_equal(
        root.weapon.failure_reason,
        "WEAPON_ACTOR_NOT_OBSERVED",
        "timeout reason"
    )
    assert_equal(mock.weapon_generation_requests, 1, "generation retried")
    invoke_ticks(mock, 3)
    assert_equal(mock.weapon_generation_requests, 1, "post-failure generation")
    root:teardown("test")
end

function tests.generated_unknown_identity_never_equips()
    local root, mock = new_runtime(base_options({
        generate_immediately = true,
        generated_identity_mode = "unknown",
        generated_weapon_type = 3,
    }))
    invoke_ticks(mock, 3)
    assert_equal(root.weapon.state, WeaponState.STATES.FAILED, "unknown identity state")
    assert_equal(root.weapon.failure_reason, "UNKNOWN_WEAPON_IDENTITY", "unknown reason")
    assert_equal(mock.weapon_change_requests, 0, "unknown change")
    assert_equal(mock.weapon_equip_requests, 0, "unknown equip")
    root:teardown("test")
end

function tests.missing_exact_object_or_class_name_never_equips()
    for _, mode in ipairs({ "missing_full_name", "missing_class_name" }) do
        local root, mock = new_runtime(existing_ready_options({
            generator_identity_mode = mode,
        }))
        invoke_ticks(mock, 2)
        assert_equal(root.weapon.state, WeaponState.STATES.FAILED, mode .. " state")
        assert_equal(root.weapon.failure_reason, "UNKNOWN_WEAPON_IDENTITY", mode .. " reason")
        assert_equal(mock.weapon_generation_requests, 0, mode .. " generation")
        assert_equal(mock.weapon_change_requests, 0, mode .. " change")
        assert_equal(mock.weapon_equip_requests, 0, mode .. " equip")
        root:teardown("test")
    end
end

function tests.shooter_reference_mismatch_times_out_never_ready()
    local root, mock = new_runtime(existing_ready_options({
        change_updates_reference = false,
        equip_updates_reference = false,
        shooter_weapon = false,
    }))
    invoke_ticks(mock, WeaponPreparation.MAX_WAIT_SAMPLES + 2)
    assert_equal(root.weapon.state, WeaponState.STATES.FAILED, "equip mismatch state")
    assert_equal(
        root.weapon.failure_reason,
        "EQUIPPED_REFERENCE_NOT_OBSERVED",
        "equip mismatch reason"
    )
    assert_equal(mock.weapon_change_requests, 1, "mismatch change count")
    assert_equal(mock.weapon_equip_requests, 1, "mismatch equip count")
    root:teardown("test")
end

function tests.one_complete_stable_sample_is_ready()
    local root, mock = new_runtime(existing_ready_options())
    invoke_ticks(mock, 2)
    assert_equal(
        root.weapon.state,
        WeaponState.STATES.READY,
        "single sample state"
    )
    assert_equal(root.weapon.verification_consecutive, 1, "single sample count")
    root:teardown("test")
end

function tests.ready_state_does_not_poll_reference_changes()
    local root, mock = new_runtime(existing_ready_options())
    invoke_ticks(mock, 2)
    assert_equal(root.actions.entries["zoe_combat_transition"], nil,
        "ready weapon transition loop did not stop")
    local replacement = mock:set_generator_weapon(3, 9305)
    mock:set_shooter_weapon(replacement)
    invoke_tick(mock)
    assert_equal(
        root.weapon.state,
        WeaponState.STATES.READY,
        "unrelated fallback work polled a terminal weapon state"
    )
    assert_equal(root.weapon.failure_reason, nil,
        "terminal weapon state was spuriously invalidated")
    assert_equal(root.actions.entries["zoe_combat_transition"], nil,
        "terminal weapon transition loop restarted without a lifecycle event")
    root:teardown("test")
end

function tests.ready_ticks_do_not_repeat_mutations()
    local root, mock, logs = reach_existing_ready()
    invoke_ticks(mock, 10)
    assert_zero_mutations(root, mock, "ready repeat")
    assert_equal(count_event(logs, "weapon_ready"), 1, "ready duplicate log")
    root:teardown("test")
end

function tests.recall_after_generation_cancels_before_equip()
    local root, mock = new_runtime(base_options({}))
    invoke_ticks(mock, 2)
    local action_id = root.weapon.weapon_action_id
    mock:set_active_flag(false)
    mock:set_generator_weapon(3, 9302)
    invoke_registered_action(root, mock, root.observation_key)
    assert_equal(root.weapon.state, WeaponState.STATES.DORMANT, "recall state")
    assert_equal(mock.weapon_change_requests, 0, "stale change")
    assert_equal(mock.weapon_equip_requests, 0, "stale equip")
    assert_true(root.weapon.cancelled_weapon_actions >= 1, "cancel count")
    assert_true(action_id ~= nil, "generation action id")
    root:teardown("test")
end

function tests.target_after_generation_defers_equip_then_recall_cancels()
    local options = base_options({})
    options.combat = {
        candidate_sources = { zoe_native_action = true },
        target_present = false,
    }
    local root, mock = new_runtime(options)
    invoke_ticks(mock, 2)
    mock:set_generator_weapon(3, 9302)
    mock:set_target_present(true)
    observe_target_and_weapon(root, "post_generation_target")
    assert_equal(
        root.weapon.state,
        WeaponState.STATES.WAITING_FOR_QUIET_WINDOW,
        "post-generation target state"
    )
    assert_equal(mock.weapon_change_requests, 0, "target-window change")
    assert_equal(mock.weapon_equip_requests, 0, "target-window equip")
    mock:set_active_flag(false)
    invoke_registered_action(root, mock, root.observation_key)
    assert_equal(root.weapon.state, WeaponState.STATES.DORMANT, "target recall state")
    assert_equal(mock.weapon_change_requests, 0, "recall deferred change")
    root:teardown("test")
end

function tests.actor_replacement_invalidates_old_action()
    local root, mock = new_runtime(base_options({}))
    invoke_ticks(mock, 2)
    local old_action = root.weapon.weapon_action_id
    local old_generation = root.actor_generation
    mock:replace_actor(9002)
    -- The 100 ms transition loop intentionally uses the already observed
    -- actor. Actor replacement is discovered by the independent watchdog, so
    -- invoke that registered service explicitly instead of whichever timer
    -- currently has the shortest delay.
    invoke_registered_action(root, mock, root.observation_key)
    assert_true(root.actor_generation > old_generation, "actor generation unchanged")
    assert_equal(root.weapon.state, WeaponState.STATES.DORMANT, "replacement stale state")
    assert_equal(mock.weapon_change_requests, 0, "replacement stale change")
    invoke_ticks(mock, 2)
    assert_true(root.weapon.weapon_action_id ~= old_action, "action id reused")
    assert_equal(mock.weapon_generation_requests, 2, "new action generation count")
    root:teardown("test")
end

function tests.target_change_while_ready_causes_no_mutation()
    local root, mock = reach_existing_ready()
    local generation = mock.weapon_generation_requests
    local change = mock.weapon_change_requests
    local equip = mock.weapon_equip_requests
    mock:set_route_value(
        "zoe_native_action",
        "current_action.TargetActor",
        "target"
    )
    observe_target_and_weapon(root, "ready_target_change")
    assert_equal(root.weapon.state, WeaponState.STATES.READY, "ready target state")
    assert_equal(mock.weapon_generation_requests, generation, "target generation")
    assert_equal(mock.weapon_change_requests, change, "target change")
    assert_equal(mock.weapon_equip_requests, equip, "target equip")
    root:teardown("test")
end

function tests.native_evidence_loss_does_not_drive_weapon_mutation()
    local root, mock = reach_existing_ready()
    mock:set_route_value(
        "zoe_native_action",
        "current_action.TargetActor",
        "target"
    )
    observe_target_and_weapon(root, "native_target_appeared")
    local approved = root.weapon.approved_weapon_mutation_count
    mock:set_route_value(
        "zoe_native_action",
        "current_action.TargetActor",
        false
    )
    observe_target_and_weapon(root, "native_target_lost")
    assert_equal(
        root.weapon.approved_weapon_mutation_count,
        approved,
        "native evidence loss mutation"
    )
    root:teardown("test")
end

function tests.fast_travel_and_teardown_leave_no_pending_work()
    local root, mock, logs = new_runtime(base_options({}))
    invoke_ticks(mock, 2)
    mock.world_ready = false
    invoke_registered_action(root, mock, root.observation_key)
    assert_equal(root.weapon.state, WeaponState.STATES.DORMANT, "world boundary state")
    local world_cancelled = false
    for _, line in ipairs(logs) do
        if line:find("|event=weapon_action_cancelled|", 1, true)
            and line:find("|reason=world_unavailable|", 1, true)
        then
            world_cancelled = true
        end
    end
    assert_true(world_cancelled, "world cancellation reason")
    local torn = root:teardown("fast_travel_test")
    assert_true(torn.ok, "teardown")
    assert_equal(root.actions:count(), 0, "pending actions")
    assert_equal(root.weapon.state, WeaponState.STATES.DORMANT, "teardown weapon state")
end

function tests.runtime_status_exposes_exact_p1b_contract()
    local root, mock = reach_existing_ready()
    local status = root:status()
    assert_equal(status.runtime_mode, "P1B_WEAPON_PREPARATION_ONLY", "runtime mode")
    assert_equal(status.gameplay_enabled, true, "gameplay enabled")
    assert_equal(status.gameplay_scope, "WEAPON_PREPARATION_ONLY", "gameplay scope")
    assert_equal(status.combat_control_enabled, false, "combat control")
    assert_equal(status.weapon_preparation_enabled, true, "preparation flag")
    assert_equal(status.weapon_generation_enabled, true, "generation flag")
    assert_equal(status.weapon_equip_enabled, true, "equip flag")
    assert_equal(status.weapon_fire_enabled, false, "fire flag")
    assert_equal(status.aim_control_enabled, false, "aim flag")
    assert_equal(status.aiming_enabled, false, "aim alias")
    assert_equal(status.firing_enabled, false, "fire alias")
    assert_equal(status.reload_control_enabled, false, "reload flag")
    assert_equal(status.movement_control_enabled, false, "movement flag")
    assert_equal(status.unexpected_gameplay_mutation_count, 0, "unexpected mutation")
    assert_equal(status.weapon_action_pending_count, 0, "ready pending count")
    root:teardown("test")
end

function tests.shooter_verification_route_missing_fails_closed()
    local root, mock = new_runtime(existing_ready_options({
        shooter_route = "missing",
        shooter_member_unavailable = true,
    }))
    invoke_ticks(mock, 2)
    assert_equal(root.weapon.state, WeaponState.STATES.FAILED, "route boundary state")
    assert_equal(
        root.weapon.failure_reason,
        "EQUIP_VERIFICATION_BOUNDARY",
        "route boundary reason"
    )
    assert_equal(mock.weapon_change_requests, 0, "route boundary change")
    assert_equal(mock.weapon_equip_requests, 0, "route boundary equip")
    root:teardown("test")
end

function tests.stale_weapon_token_performs_no_work()
    local root, mock = new_runtime(base_options({}))
    invoke_ticks(mock, 2)
    local token = root:make_actor_token(root:next_action_id())
    root.weapon_preparation:decorate_callback_token(token)
    root.weapon.weapon_action_id = root.weapon.weapon_action_id + 1
    local generation = mock.weapon_generation_requests
    local current = root.weapon_preparation:validate_callback_token(token)
    assert_equal(current.code, "stale_weapon_action", "weapon action token")
    root.weapon_preparation:callback_noop(current)
    assert_equal(mock.weapon_generation_requests, generation, "stale token work")
    assert_true(root.weapon.stale_callback_noops >= 1, "stale noop count")
    root:teardown("test")
end

function tests.stale_expected_component_and_weapon_tokens_perform_no_work()
    local root, mock = new_runtime(existing_ready_options({
        shooter_weapon = false,
    }))
    invoke_ticks(mock, 2)

    -- The shared transition timer intentionally acquires its weapon-owner
    -- token when it executes. Exercise the WeaponPreparation lease token
    -- itself here; a queued service wake is not an old weapon token anymore.
    local componentToken = root:make_actor_token(root:next_action_id())
    root.weapon_preparation:decorate_callback_token(componentToken)
    local beforeChange = mock.weapon_change_requests
    root.weapon.expected_generator_address = "different-generator"
    local componentCurrent =
        root.weapon_preparation:validate_callback_token(componentToken)
    assert_equal(componentCurrent.code, "stale_generator_address", "generator token")
    root.weapon_preparation:callback_noop(componentCurrent)
    assert_equal(mock.weapon_change_requests, beforeChange, "stale generator work")

    local weaponToken = root:make_actor_token(root:next_action_id())
    root.weapon_preparation:decorate_callback_token(weaponToken)
    root.weapon.expected_weapon_address = "different-weapon"
    local beforeEquip = mock.weapon_equip_requests
    local weaponCurrent =
        root.weapon_preparation:validate_callback_token(weaponToken)
    assert_equal(weaponCurrent.code, "stale_weapon_address", "weapon token")
    root.weapon_preparation:callback_noop(weaponCurrent)
    assert_equal(mock.weapon_equip_requests, beforeEquip, "stale weapon work")
    assert_true(root.weapon.stale_callback_noops >= 2, "expected-address stale noops")
    root:teardown("test")
end

local names = {}
for name in pairs(tests) do
    names[#names + 1] = name
end
table.sort(names)

for _, name in ipairs(names) do
    tests[name]()
    io.write("P1B_MOCK_TEST PASS ", name, "\n")
end
io.write("P1B_MOCK_SUMMARY PASS count=", tostring(#names), "\n")
