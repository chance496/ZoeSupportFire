package.path = table.concat({
    package.path,
    "./?.lua",
    "./?/init.lua",
    "./tests/?.lua",
}, ";")

local Bootstrap = require("zsf.bootstrap")
local FireAuditState = require("zsf.combat.fire_audit_state")
local MockUE4SS = require("tests.mock_ue4ss")
local ShotEvidence = require("zsf.combat.shot_evidence")
local WeaponState = require("zsf.combat.weapon_state")

local tests = {}

local PULL = "/Script/Pal.PalShooterComponent:PullTrigger"
local RELEASE = "/Script/Pal.PalShooterComponent:ReleaseTrigger"
local HOLD = "/Script/Pal.PalShooterComponent:SetShootingHold"
local SHOOTER_SHOT = "/Script/Pal.PalShooterComponent:OnShootBullet"
local WEAPON_SHOT = "/Script/Pal.PalMonsterEquipWeaponBase:ShootOneBullet"

local S = FireAuditState.STATES
local OWNERSHIP = FireAuditState.OWNERSHIP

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
    local needle = "|event=" .. event .. "|"
    for _, line in ipairs(logs) do
        if line:find(needle, 1, true) then
            count = count + 1
        end
    end
    return count
end

local function log_contains(logs, text)
    for _, line in ipairs(logs) do
        if line:find(text, 1, true) then
            return true
        end
    end
    return false
end

local function options(overrides)
    local settings = {
        active_flag = true,
        combat = {
            candidate_sources = { zoe_native_action = true },
            target_active = true,
            target_dead = false,
            target_enemy = true,
            target_friend = false,
            target_present = false,
        },
        weapon = {
            generator_weapon = true,
            generator_weapon_address = 9301,
            generator_weapon_type = 3,
            shooter_weapon = "generator",
        },
    }
    for key, value in pairs(overrides or {}) do
        if key == "combat" or key == "weapon" or key == "trigger_audit" then
            for nested_key, nested_value in pairs(value) do
                settings[key] = settings[key] or {}
                settings[key][nested_key] = nested_value
            end
        else
            settings[key] = value
        end
    end
    return settings
end

local function new_runtime(settings, shared)
    local environment = shared and shared.environment or {}
    local api, mock
    if shared ~= nil then
        api = shared.api
        mock = shared.mock
    else
        api, mock = MockUE4SS.new(settings or options())
    end
    local logs = shared and shared.logs or {}
    local started = Bootstrap.start({
        api = api,
        environment = environment,
        sink = function(line)
            logs[#logs + 1] = line
        end,
        trigger_audit_enabled = true,
        weapon_preparation_enabled = true,
    })
    assert_true(started.ok, "P1C0 bootstrap")
    return started.value, mock, logs, environment, api
end

local function tick(mock)
    local handle, action = mock:current_action()
    assert_true(handle ~= nil and action ~= nil, "observer action missing")
    return mock:invoke(handle)
end

local function ticks(mock, count)
    for _ = 1, count do
        tick(mock)
    end
end

local function assert_zero_mutations(root, mock, label)
    assert_equal(mock.weapon_generation_requests, 0, label .. " generation")
    assert_equal(mock.weapon_change_requests, 0, label .. " change")
    assert_equal(mock.weapon_equip_requests, 0, label .. " equip")
    assert_equal(root.weapon.approved_weapon_mutation_count, 0, label .. " approved")
    assert_equal(root.weapon.unexpected_gameplay_mutation_count, 0, label .. " unexpected")
end

local function reach_quiet(settings)
    local root, mock, logs = new_runtime(settings or options())
    ticks(mock, 4)
    assert_equal(root.weapon.state, WeaponState.STATES.READY, "exact rifle ready")
    assert_equal(root.weapon.readiness_path, "ADOPTED_EXISTING", "readiness path")
    assert_equal(root.fire_audit.state, S.QUIET_BASELINE, "quiet baseline")
    assert_zero_mutations(root, mock, "quiet")
    return root, mock, logs
end

local function select_target(root, mock)
    mock:set_target_present(true)
    tick(mock)
    assert_equal(root.combat.selected_target_address, "9101", "selected target")
    assert_equal(root.fire_audit.state, S.OBSERVING_TARGET, "observe target")
end

local function begin_native_fire(root, mock, shot_path)
    mock:set_fire_state(true, true, true, true)
    mock:invoke_hook(PULL, "before", mock.objects.shooter)
    local path = shot_path or SHOOTER_SHOT
    local receiver = path == WEAPON_SHOT
        and mock.objects.weapon or mock.objects.shooter
    mock:invoke_hook(path, "before", receiver)
    assert_equal(root.fire_audit.state, S.OBSERVING_NATIVE_FIRE, "native fire")
end

local function complete_target_dead_episode(root, mock)
    mock:set_target_dead(true)
    mock:set_fire_state(false, false, false, false)
    tick(mock)
    assert_equal(root.fire_audit.state, S.VERIFYING_NATIVE_STOP, "verify death stop")
    ticks(mock, 2)
    assert_equal(root.fire_audit.target_dead_stop_episodes, 1, "death episode")
    assert_equal(root.fire_audit.state, S.AUDIT_COMPLETE, "death complete")
end

function tests.a_recalled_zoe_is_dormant_and_nonmutating()
    local root, mock = new_runtime(options({ active_flag = false }))
    ticks(mock, 3)
    assert_equal(root.fire_audit.state, S.DORMANT, "recalled audit state")
    assert_zero_mutations(root, mock, "recalled")
    root:teardown("test")
end

function tests.b_unready_exact_rifle_waits_without_mutation()
    local root, mock = new_runtime(options({
        weapon = { shooter_missing = true },
    }))
    ticks(mock, 2)
    assert_equal(root.fire_audit.state, S.WAITING_FOR_WEAPON_READY, "waiting state")
    assert_zero_mutations(root, mock, "unready")
    root:teardown("test")
end

function tests.c_quiet_baseline_has_no_trigger_or_shot_evidence()
    local root, mock = reach_quiet()
    assert_equal(root.fire_audit.quiet_baseline_shots, 0, "quiet shots")
    assert_equal(root.fire_audit.quiet_baseline_trigger_entries, 0, "quiet triggers")
    root:teardown("test")
end

function tests.d_matching_zoe_trigger_is_native_external()
    local root, mock, logs = reach_quiet()
    select_target(root, mock)
    mock:invoke_hook(PULL, "before", mock.objects.shooter)
    assert_equal(root.fire_audit.matching_trigger_entries, 1, "matching trigger")
    assert_true(log_contains(logs, "|origin=native_external|"), "native origin log")
    root:teardown("test")
end

function tests.e_other_npc_trigger_is_ignored()
    local root, mock = reach_quiet()
    select_target(root, mock)
    mock:invoke_hook(PULL, "before", mock.objects.active_party_actor)
    assert_equal(root.fire_audit.matching_trigger_entries, 0, "other trigger")
    assert_equal(root.fire_audit.unrelated_trigger_events_ignored, 1, "other ignored")
    root:teardown("test")
end

function tests.f_player_weapon_shot_is_ignored()
    local root, mock = reach_quiet()
    select_target(root, mock)
    local player_weapon = mock:make_weapon(9999, 3)
    mock:invoke_hook(WEAPON_SHOT, "before", player_weapon)
    assert_equal(root.fire_audit.observed_shots, 0, "player shots")
    assert_equal(root.fire_audit.unrelated_trigger_events_ignored, 1, "player ignored")
    root:teardown("test")
end

function tests.g_matching_trigger_and_countable_shot_begin_episode()
    local root, mock, logs = reach_quiet()
    select_target(root, mock)
    begin_native_fire(root, mock, WEAPON_SHOT)
    assert_true(root.fire_audit.active_episode ~= nil, "active episode")
    assert_equal(count_event(logs, "native_fire_episode_started"), 1, "episode log")
    root:teardown("test")
end

function tests.h_trigger_without_shot_is_conflict()
    local root, mock, logs = reach_quiet()
    select_target(root, mock)
    mock:invoke_hook(PULL, "before", mock.objects.shooter)
    mock:set_target_present(false)
    tick(mock)
    assert_equal(root.fire_audit.state, S.BOUNDARY, "trigger-only boundary")
    assert_equal(root.fire_audit.ownership_result, OWNERSHIP.TRIGGER_EVIDENCE_CONFLICT, "conflict")
    tick(mock)
    assert_equal(root.fire_audit.state, S.BOUNDARY, "stable boundary")
    assert_equal(count_event(logs, "trigger_audit_tick_failed"), 0, "boundary tick errors")
    root:teardown("test")
end

function tests.i_shot_without_hooked_trigger_is_unhooked_path()
    local root, mock = reach_quiet()
    select_target(root, mock)
    mock:invoke_hook(SHOOTER_SHOT, "before", mock.objects.shooter)
    assert_equal(root.fire_audit.state, S.BOUNDARY, "unhooked boundary")
    assert_equal(root.fire_audit.ownership_result, OWNERSHIP.UNHOOKED_NATIVE_FIRE_PATH, "unhooked")
    root:teardown("test")
end

function tests.j_animation_and_sound_are_not_countable_routes()
    local root, mock = reach_quiet()
    assert_equal(root.trigger_audit.shot_evidence:is_countable_route("animation"), false, "animation")
    assert_equal(root.trigger_audit.shot_evidence:is_countable_route("sound"), false, "sound")
    assert_equal(root.fire_audit.observed_shots, 0, "weak evidence shots")
    root:teardown("test")
end

function tests.k_target_death_with_exact_false_samples_completes()
    local root, mock = reach_quiet()
    select_target(root, mock)
    begin_native_fire(root, mock)
    complete_target_dead_episode(root, mock)
    assert_equal(root.fire_audit.ownership_result, OWNERSHIP.NATIVE_AI_TRIGGER_OWNER_CONFIRMED, "ownership")
    root:teardown("test")
end

function tests.l_recall_with_exact_false_samples_completes()
    local root, mock = reach_quiet()
    select_target(root, mock)
    begin_native_fire(root, mock)
    mock:set_active_flag(false)
    mock:set_fire_state(false, false, false, false)
    tick(mock)
    assert_equal(root.fire_audit.state, S.VERIFYING_NATIVE_STOP, "recall verifying")
    ticks(mock, 2)
    assert_equal(root.fire_audit.recall_stop_episodes, 1, "recall episode")
    assert_equal(root.fire_audit.post_stop_shot_violations, 0, "post recall shots")
    root:teardown("test")
end

function tests.l2_prior_death_does_not_stop_next_live_target_episode()
    local root, mock = reach_quiet()
    select_target(root, mock)
    begin_native_fire(root, mock)
    complete_target_dead_episode(root, mock)
    assert_equal(root.trigger_audit.pending_trigger_entries, 0, "completed pending triggers")

    mock:set_target_dead(false)
    tick(mock)
    assert_equal(root.combat.selected_target_address, "9101", "second target selected")
    assert_equal(root.combat.last_cleared_reason, nil, "prior clear reason reset")
    begin_native_fire(root, mock)
    tick(mock)
    assert_equal(root.fire_audit.state, S.OBSERVING_NATIVE_FIRE, "second target still live")
    assert_equal(root.fire_audit.target_dead_stop_episodes, 1, "no false second death")
    root:teardown("test")
end

function tests.m_shot_after_stop_verification_begins_is_conflict()
    local root, mock = reach_quiet()
    select_target(root, mock)
    begin_native_fire(root, mock)
    mock:set_target_dead(true)
    mock:set_fire_state(false, false, false, false)
    tick(mock)
    mock:invoke_hook(SHOOTER_SHOT, "before", mock.objects.shooter)
    assert_equal(root.fire_audit.state, S.BOUNDARY, "post-stop boundary")
    assert_equal(root.fire_audit.post_stop_shot_violations, 1, "post-stop violation")
    root:teardown("test")
end

function tests.n_world_transition_clears_without_fabricated_completion()
    local root, mock = reach_quiet()
    select_target(root, mock)
    begin_native_fire(root, mock)
    mock.world_ready = false
    mock:set_actor_available(false)
    tick(mock)
    assert_equal(root.fire_audit.state, S.DORMANT, "world dormant")
    assert_equal(root.fire_audit.completed_episodes, 0, "world completion")
    assert_equal(root.fire_audit.active_episode, nil, "world token clear")
    root:teardown("test")
end

function tests.o_old_actor_or_weapon_receiver_is_ignored()
    local root, mock = reach_quiet()
    select_target(root, mock)
    local old_weapon = mock.objects.weapon
    root.weapon.weapon_address = "9998"
    mock:invoke_hook(WEAPON_SHOT, "before", old_weapon)
    assert_equal(root.fire_audit.unrelated_trigger_events_ignored, 1, "old weapon ignored")
    assert_equal(root.fire_audit.active_episode, nil, "no old episode")
    root:teardown("test")
end

function tests.p_stale_runtime_actor_weapon_target_and_episode_tokens_noop()
    local root, mock = reach_quiet()
    local audit = root.trigger_audit
    local variants = {
        { runtime_generation = root.runtime_generation + 1 },
        { actor_generation = root.actor_generation + 1 },
        { weapon_action_id = root.weapon.weapon_action_id + 1 },
        { weapon_address = "stale" },
        { target_epoch = root.combat.target_epoch + 1 },
        { fire_episode_id = 777 },
    }
    for _, variant in ipairs(variants) do
        local token = audit:capture_event_token()
        for key, value in pairs(variant) do
            token[key] = value
        end
        assert_equal(audit:validate_event_token(token).ok, false, "stale " .. next(variant))
    end
    root:teardown("test")
end

function tests.q_reload_has_one_effective_hook_per_exact_path()
    local settings = options()
    local environment = {}
    local api, mock = MockUE4SS.new(settings)
    local logs = {}
    local root = new_runtime(nil, {
        api = api,
        environment = environment,
        logs = logs,
        mock = mock,
    })
    local reloaded = new_runtime(nil, {
        api = api,
        environment = environment,
        logs = logs,
        mock = mock,
    })
    assert_equal(root.active, false, "old root inactive")
    assert_equal(reloaded.hooks:count("hook"), 5, "effective hook count")
    assert_equal(mock:count(mock.hooks), 5, "mock hook count")
    reloaded:teardown("test")
end

function tests.r_hold_false_and_release_are_stop_observations_only()
    local root, mock = reach_quiet()
    select_target(root, mock)
    begin_native_fire(root, mock)
    mock:invoke_hook(HOLD, "before", mock.objects.shooter, false)
    mock:invoke_hook(RELEASE, "before", mock.objects.shooter)
    assert_equal(root.fire_audit.matching_release_entries, 2, "stop entries")
    assert_zero_mutations(root, mock, "stop observation")
    root:teardown("test")
end

function tests.s_runtime_status_exposes_observation_only_contract()
    local root, mock = reach_quiet()
    local status = root:status()
    assert_equal(status.runtime_mode, "P1C0_TRIGGER_OWNERSHIP_AUDIT", "mode")
    assert_equal(status.gameplay_scope, "OBSERVATION_ONLY", "scope")
    assert_equal(status.gameplay_enabled, false, "gameplay")
    assert_equal(status.trigger_audit_enabled, true, "audit")
    assert_equal(status.weapon_preparation_policy, "ADOPT_EXISTING_ONLY", "policy")
    assert_equal(status.weapon_generation_enabled, false, "generation")
    assert_equal(status.weapon_equip_enabled, false, "equip")
    assert_equal(status.weapon_fire_enabled, false, "fire")
    assert_equal(status.aim_control_enabled, false, "aim")
    assert_equal(status.reload_control_enabled, false, "reload")
    assert_equal(status.movement_control_enabled, false, "movement")
    assert_equal(status.native_ai_suppression_enabled, false, "suppression")
    root:teardown("test")
end

function tests.t_identical_boundary_probe_ten_times_emits_once()
    local root, mock, logs = reach_quiet()
    ticks(mock, 10)
    assert_equal(
        count_event(logs, "native_candidate_boundary_probe"),
        1,
        "identical boundary probe"
    )
    root:teardown("test")
end

function tests.u_boundary_signature_a_a_b_b_a_emits_three_times()
    local root, mock, logs = reach_quiet()
    tick(mock)
    mock:set_route_value(
        "zoe_native_action",
        "current_action.TargetActor",
        "unstable"
    )
    tick(mock)
    tick(mock)
    mock:set_route_value(
        "zoe_native_action",
        "current_action.TargetActor",
        false
    )
    tick(mock)
    assert_equal(
        count_event(logs, "native_candidate_boundary_probe"),
        3,
        "boundary A A B B A"
    )
    root:teardown("test")
end

function tests.v_runtime_reload_reemits_same_boundary_and_clears_signature()
    local settings = options()
    local environment = {}
    local api, mock = MockUE4SS.new(settings)
    local logs = {}
    local root = new_runtime(nil, {
        api = api,
        environment = environment,
        logs = logs,
        mock = mock,
    })
    ticks(mock, 4)
    assert_equal(count_event(logs, "native_candidate_boundary_probe"), 1, "first runtime")
    root:teardown("test")
    local reloaded = new_runtime(nil, {
        api = api,
        environment = environment,
        logs = logs,
        mock = mock,
    })
    ticks(mock, 4)
    assert_equal(count_event(logs, "native_candidate_boundary_probe"), 2, "reloaded runtime")
    reloaded:teardown("test")
end

function tests.w_identical_deployment_tuple_ten_times_emits_once()
    local root, mock, logs = reach_quiet()
    ticks(mock, 10)
    assert_equal(
        count_event(logs, "zoe_deployment_evidence"),
        1,
        "identical deployment tuple"
    )
    root:teardown("test")
end

function tests.x_deployment_true_false_true_emits_all_transitions()
    local root, mock, logs = reach_quiet()
    mock:set_active_flag(false)
    tick(mock)
    mock:set_active_flag(true)
    tick(mock)
    assert_equal(
        count_event(logs, "zoe_deployment_evidence"),
        3,
        "deployment true false true"
    )
    root:teardown("test")
end

function tests.y_actor_address_and_generation_change_reemits_deployment()
    local root, mock, logs = reach_quiet()
    local generation = root.actor_generation
    mock:replace_actor(9401)
    tick(mock)
    assert_true(root.actor_generation > generation, "actor generation unchanged")
    assert_equal(
        count_event(logs, "zoe_deployment_evidence"),
        2,
        "replacement deployment evidence"
    )
    root:teardown("test")
end

function tests.z_trigger_shot_and_stop_evidence_is_not_deduped()
    local root, mock, logs = reach_quiet()
    select_target(root, mock)
    mock:set_fire_state(true, true, true, true)
    mock:invoke_hook(PULL, "before", mock.objects.shooter)
    mock:invoke_hook(PULL, "before", mock.objects.shooter)
    mock:invoke_hook(SHOOTER_SHOT, "before", mock.objects.shooter)
    mock:invoke_hook(SHOOTER_SHOT, "before", mock.objects.shooter)
    assert_equal(count_event(logs, "trigger_entry_observed"), 2, "trigger records")
    assert_equal(root.fire_audit.active_episode.shot_counts[
        "PalShooterComponent.OnShootBullet"
    ], 2, "shot records")
    mock:set_target_dead(true)
    mock:set_fire_state(false, false, false, false)
    tick(mock)
    ticks(mock, 2)
    assert_equal(root.fire_audit.target_dead_stop_episodes, 1, "stop completion")
    assert_equal(count_event(logs, "native_fire_episode_completed"), 1, "completion record")
    root:teardown("test")
end

local names = {}
for name in pairs(tests) do
    names[#names + 1] = name
end
table.sort(names)

local passed = 0
for _, name in ipairs(names) do
    local ok, failure = xpcall(tests[name], debug.traceback)
    if not ok then
        io.stderr:write("FAIL " .. name .. ": " .. tostring(failure) .. "\n")
        os.exit(1)
    end
    passed = passed + 1
    io.write("PASS " .. name .. "\n")
end

io.write(string.format("P1C0 Mock UE4SS tests passed: %d\n", passed))
