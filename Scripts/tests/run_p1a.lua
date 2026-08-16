package.path = "./?.lua;./?/init.lua;" .. package.path

local Bootstrap = require("zsf.bootstrap")
local Candidates = require("zsf.combat.candidates")
local CombatState = require("zsf.combat.state")
local Logger = require("zsf.logger")
local MockUE4SS = require("tests.mock_ue4ss")
local Result = require("zsf.result")
local Safety = require("zsf.combat.safety")
local UE = require("zsf.ue")

local tests = {}

local function assert_equal(actual, expected, message)
    if actual ~= expected then
        error(
            (message or "values differ")
                .. ": expected=" .. tostring(expected)
                .. " actual=" .. tostring(actual)
        )
    end
end

local function assert_true(value, message)
    if value ~= true then
        error(message or "expected true")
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

local function event_field_values(logs, event, field_name)
    local values = {}
    local event_needle = "|event=" .. event .. "|"
    local field_needle = "|" .. field_name .. "="
    for _, line in ipairs(logs) do
        if line:find(event_needle, 1, true) then
            local start_index = line:find(field_needle, 1, true)
            if start_index then
                local value_start = start_index + #field_needle
                local value_end = line:find("|", value_start, true)
                    or line:find("\n", value_start, true)
                    or (#line + 1)
                values[#values + 1] = line:sub(value_start, value_end - 1)
            end
        end
    end
    return values
end

local function table_count(values)
    local count = 0
    for _ in pairs(values or {}) do
        count = count + 1
    end
    return count
end

local function base_combat(overrides)
    local options = {
        candidate_sources = { zoe_native_action = true },
        target_active = true,
        target_dead = false,
        target_enemy = true,
        target_friend = false,
        target_present = true,
    }
    for key, value in pairs(overrides or {}) do
        options[key] = value
    end
    return options
end

local function safety_case(overrides, context_overrides)
    local api, mock = MockUE4SS.new({
        combat = base_combat(overrides),
    })
    local context = {
        active_party_pal_address = nil,
        party_scan_complete = true,
        trainer = mock.objects.trainer,
        trainer_address = "5001",
        zoe_address = "9001",
    }
    for key, value in pairs(context_overrides or {}) do
        context[key] = value
    end
    local candidate = {
        source = "zoe_native_action",
        target = mock.objects.target,
        target_address = tostring(mock.target_address),
    }
    local evaluated = Safety.new(UE.new(api)):evaluate(candidate, context)
    assert_true(evaluated.ok, "safety evaluation dispatch failed")
    return evaluated.value, mock
end

local function assert_verdict(
    name,
    overrides,
    expected_verdict,
    expected_reason,
    context_overrides
)
    local evaluated = safety_case(overrides, context_overrides)
    assert_equal(evaluated.verdict, expected_verdict, name .. " verdict")
    assert_equal(evaluated.reason, expected_reason, name .. " reason")
end

local function new_runtime(combat_options)
    local environment = {}
    local api, mock = MockUE4SS.new({
        active_flag = true,
        combat = base_combat(combat_options),
    })
    local logs = {}
    local started = Bootstrap.start({
        api = api,
        environment = environment,
        weapon_preparation_enabled = false,
        sink = function(line)
            logs[#logs + 1] = line
        end,
    })
    assert_true(started.ok, "P1A mock startup failed")
    return started.value, mock, logs
end

local function invoke_observer(mock)
    local handle = mock:current_action()
    assert_true(handle ~= nil, "observer action is missing")
    return mock:invoke(handle)
end

local function observe_combat(root)
    return root.combat_observer:observe(
        root.observation_context,
        root:make_token(root:next_action_id())
    )
end

local function deploy_and_select(root, mock)
    invoke_observer(mock)
    invoke_observer(mock)
    assert_true(observe_combat(root).ok, "stable combat observation")
    assert_equal(root.zoe.state, "PARTY_ZOE_DEPLOYED", "Zoe deploy baseline")
    assert_equal(root.combat.state, CombatState.STATES.MOVE_OR_AIM, "combat state")
    assert_equal(root.combat.selected_target_address, "9101", "selected target")
end

function tests.safety_active_living_enemy_allows()
    assert_verdict(
        "valid enemy",
        {},
        Safety.VERDICTS.ALLOW,
        "VALID_ENEMY"
    )
end

function tests.safety_friend_denies()
    assert_verdict(
        "friend",
        { target_friend = true, target_enemy = false },
        Safety.VERDICTS.DENY,
        "FRIEND"
    )
end

function tests.safety_neutral_denies()
    assert_verdict(
        "neutral",
        { target_friend = false, target_enemy = false },
        Safety.VERDICTS.DENY,
        "NEUTRAL"
    )
end

function tests.safety_relation_conflict_unknown()
    assert_verdict(
        "conflict",
        { target_friend = true, target_enemy = true },
        Safety.VERDICTS.UNKNOWN,
        "RELATION_CONFLICT"
    )
end

function tests.safety_missing_pal_utility_unknown()
    assert_verdict(
        "missing utility",
        { pal_utility_missing = true },
        Safety.VERDICTS.UNKNOWN,
        "FRIEND_EVIDENCE_UNAVAILABLE"
    )
end

function tests.safety_friend_dispatch_failure_unknown()
    assert_verdict(
        "friend dispatch",
        { friend_mode = "throws" },
        Safety.VERDICTS.UNKNOWN,
        "FRIEND_EVIDENCE_UNAVAILABLE"
    )
end

function tests.safety_enemy_dispatch_failure_unknown()
    assert_verdict(
        "enemy dispatch",
        { enemy_mode = "throws" },
        Safety.VERDICTS.UNKNOWN,
        "ENEMY_EVIDENCE_UNAVAILABLE"
    )
end

function tests.safety_nonboolean_friend_unknown()
    assert_verdict(
        "friend nonboolean",
        { friend_mode = "nonboolean" },
        Safety.VERDICTS.UNKNOWN,
        "FRIEND_EVIDENCE_NONBOOLEAN"
    )
end

function tests.safety_nonboolean_enemy_unknown()
    assert_verdict(
        "enemy nonboolean",
        { enemy_mode = "nonboolean" },
        Safety.VERDICTS.UNKNOWN,
        "ENEMY_EVIDENCE_NONBOOLEAN"
    )
end

function tests.safety_inactive_denies()
    assert_verdict(
        "inactive",
        { target_active = false },
        Safety.VERDICTS.DENY,
        "INACTIVE"
    )
end

function tests.safety_dead_denies()
    assert_verdict(
        "dead",
        { target_dead = true },
        Safety.VERDICTS.DENY,
        "DEAD"
    )
end

function tests.safety_missing_active_unknown()
    assert_verdict(
        "missing active",
        { active_mode = "missing" },
        Safety.VERDICTS.UNKNOWN,
        "ACTIVE_EVIDENCE_UNAVAILABLE"
    )
end

function tests.safety_nonboolean_active_unknown()
    assert_verdict(
        "nonboolean active",
        { active_mode = "nonboolean" },
        Safety.VERDICTS.UNKNOWN,
        "ACTIVE_EVIDENCE_NONBOOLEAN"
    )
end

function tests.safety_missing_death_unknown()
    assert_verdict(
        "missing death",
        {
            parameter_class_missing = true,
            parameter_mode = "component_missing",
        },
        Safety.VERDICTS.UNKNOWN,
        "DEATH_EVIDENCE_UNAVAILABLE"
    )
end

function tests.safety_nonboolean_death_unknown()
    assert_verdict(
        "nonboolean death",
        { dead_mode = "nonboolean" },
        Safety.VERDICTS.UNKNOWN,
        "DEATH_EVIDENCE_NONBOOLEAN"
    )
end

function tests.safety_trainer_denies_without_selection()
    assert_verdict(
        "trainer identity",
        { target_address = 5001 },
        Safety.VERDICTS.DENY,
        "TRAINER"
    )
end

function tests.safety_zoe_denies_without_selection()
    assert_verdict(
        "Zoe identity",
        { target_address = 9001 },
        Safety.VERDICTS.DENY,
        "SELF"
    )
end

function tests.safety_active_party_member_denies_without_selection()
    assert_verdict(
        "party identity",
        { target_address = 9201 },
        Safety.VERDICTS.DENY,
        "PARTY_MEMBER",
        { active_party_pal_address = "9201" }
    )
end

function tests.safety_incomplete_party_scan_uses_exact_relation_evidence()
    assert_verdict(
        "incomplete party scan",
        {},
        Safety.VERDICTS.ALLOW,
        "VALID_ENEMY",
        { party_scan_complete = false }
    )
end

function tests.safety_address_change_unknown()
    local api, mock = MockUE4SS.new({ combat = base_combat() })
    mock.target_address_reads = 0
    mock:set_target_address_change_at(2, 9102)
    local evaluated = Safety.new(UE.new(api)):evaluate({
        source = "zoe_native_action",
        target = mock.objects.target,
        target_address = "9101",
    }, {
        party_scan_complete = true,
        trainer = mock.objects.trainer,
        trainer_address = "5001",
        zoe_address = "9001",
    })
    assert_equal(evaluated.value.verdict, Safety.VERDICTS.UNKNOWN, "address change")
    assert_equal(
        evaluated.value.reason,
        "ACTOR_CHANGED_DURING_EVALUATION",
        "address change reason"
    )
end

function tests.candidates_deduplicate_with_deterministic_priority()
    local api, mock = MockUE4SS.new({
        combat = base_combat({
            candidate_sources = {
                trainer = true,
                active_party_pal = true,
                zoe_native_action = true,
            },
            include_active_party_pal = true,
        }),
    })
    local collected = Candidates.new(UE.new(api)):collect({
        controller = mock.objects.controller,
        holder = mock.objects.holder,
        trainer = mock.objects.trainer,
        zoe_actor = mock.objects.actor,
    })
    assert_true(collected.ok, "candidate collection failed")
    assert_equal(#collected.value.candidates, 1, "candidate was not deduplicated")
    local candidate = collected.value.candidates[1]
    assert_equal(candidate.source, "trainer", "candidate priority")
    assert_equal(#candidate.all_sources, 3, "candidate source metadata")
end

function tests.candidates_off_profile_skips_target_description()
    local api, mock = MockUE4SS.new({ combat = base_combat({}) })
    local ue = UE.new(api)
    local describe_calls = 0
    local describe_object = ue.describe_object
    function ue:describe_object(object)
        describe_calls = describe_calls + 1
        return describe_object(self, object)
    end
    local collected = Candidates.new(ue, false):collect({
        controller = mock.objects.controller,
        holder = mock.objects.holder,
        trainer = mock.objects.trainer,
        zoe_actor = mock.objects.actor,
    })
    assert_true(collected.ok, "OFF-profile candidate collection failed")
    assert_equal(#collected.value.candidates, 1,
        "OFF-profile candidate was not collected")
    assert_equal(describe_calls, 0,
        "OFF profile performed log-only UObject description work")
    assert_equal(collected.value.candidates[1].target_class, "unavailable",
        "OFF profile fabricated diagnostic target metadata")
end

function tests.candidates_no_current_native_target()
    local api, mock = MockUE4SS.new({ combat = base_combat({ target_present = false }) })
    local collected = Candidates.new(UE.new(api)):collect({
        controller = mock.objects.controller,
        holder = mock.objects.holder,
        trainer = mock.objects.trainer,
        zoe_actor = mock.objects.actor,
    })
    assert_true(collected.ok, "empty candidate collection failed")
    assert_equal(#collected.value.candidates, 0, "invented native target")
end

function tests.candidates_addressless_routes_never_enter_candidate_set()
    local api, mock = MockUE4SS.new({
        combat = base_combat({
            route_values = {
                zoe_native_action = {
                    ["current_action.TargetActor"] = "unstable",
                    ["top_action.TargetActor"] = "unstable",
                    ["controller.R1AttackTarget"] = "unstable",
                },
            },
        }),
    })
    local collected = Candidates.new(UE.new(api)):collect({
        controller = mock.objects.controller,
        holder = mock.objects.holder,
        trainer = mock.objects.trainer,
        zoe_actor = mock.objects.actor,
    })
    assert_true(collected.ok, "addressless collection failed")
    assert_equal(#collected.value.candidates, 0, "addressless candidate admitted")
    local unstable = 0
    for _, record in ipairs(collected.value.route_observations) do
        if record.source == "zoe_native_action"
            and record.status == Candidates.ROUTE_STATUSES.UNSTABLE_REFERENCE
        then
            unstable = unstable + 1
        end
    end
    assert_equal(unstable, 3, "addressless routes did not stay independent")
end

function tests.candidates_valid_late_route_survives_earlier_placeholders()
    local api, mock = MockUE4SS.new({
        combat = base_combat({
            route_values = {
                zoe_native_action = {
                    ["current_action.TargetActor"] = "unstable",
                    ["top_action.TargetActor"] = "unstable",
                    ["controller.R1AttackTarget"] = "target",
                },
            },
        }),
    })
    local collected = Candidates.new(UE.new(api)):collect({
        controller = mock.objects.controller,
        holder = mock.objects.holder,
        trainer = mock.objects.trainer,
        zoe_actor = mock.objects.actor,
    })
    assert_true(collected.ok, "mixed route collection failed")
    assert_equal(#collected.value.candidates, 1, "valid late route was lost")
    assert_equal(
        collected.value.candidates[1].canonical_route,
        "controller.R1AttackTarget",
        "late route metadata"
    )
end

function tests.candidates_all_sources_are_deterministically_sorted()
    local route_values = {
        zoe_native_action = {
            ["controller.R1AttackTarget"] = "target",
            ["top_action.TargetActor"] = "target",
            ["current_action.TargetActor"] = "target",
        },
    }
    local function collect_once()
        local api, mock = MockUE4SS.new({
            combat = base_combat({ route_values = route_values }),
        })
        local result = Candidates.new(UE.new(api)):collect({
            controller = mock.objects.controller,
            holder = mock.objects.holder,
            trainer = mock.objects.trainer,
            zoe_actor = mock.objects.actor,
        })
        assert_true(result.ok, "multi-route collection failed")
        return result.value.candidates[1]
    end
    local first = collect_once()
    local second = collect_once()
    local expected = table.concat({
        "zoe_native_action/current_action.TargetActor",
        "zoe_native_action/top_action.TargetActor",
        "zoe_native_action/controller.R1AttackTarget",
    }, ",")
    assert_equal(table.concat(first.all_sources, ","), expected, "route sort")
    assert_equal(
        table.concat(second.all_sources, ","),
        expected,
        "route sort repeat"
    )
    assert_equal(first.canonical_route, "current_action.TargetActor", "canonical route")
end

function tests.state_machine_rejects_illegal_transition()
    local logs = {}
    local root = {}
    local state = CombatState.new(root, Logger.new(function(line)
        logs[#logs + 1] = line
    end))
    local illegal = state:transition(CombatState.STATES.MOVE_OR_AIM, "test")
    assert_equal(illegal.ok, false, "illegal transition allowed")
    assert_equal(root.combat.state, CombatState.STATES.DORMANT, "illegal state changed")
    assert_equal(#logs, 0, "illegal transition was logged as success")
end

function tests.state_machine_legal_observation_path()
    local root = {}
    local state = CombatState.new(root, Logger.new(function() end))
    assert_true(state:transition(CombatState.STATES.READY, "test").ok, "ready")
    assert_true(
        state:transition(CombatState.STATES.ACQUIRE_TARGET, "test").ok,
        "acquire"
    )
    assert_equal(root.combat.state, CombatState.STATES.ACQUIRE_TARGET, "path")
end

function tests.observer_allow_selects_without_control()
    local root, mock, logs = new_runtime()
    deploy_and_select(root, mock)
    assert_equal(count_event(logs, "target_verdict"), 1, "ALLOW verdict log")
    assert_equal(count_event(logs, "target_selected"), 1, "selection log")
    assert_equal(root.features.combat_control_enabled, false, "combat control")
    assert_equal(root.combat.gameplay_mutation_count, 0, "mutation count")
    root:teardown("test")
end

function tests.observer_allow_target_disappears_and_clears()
    local root, mock = new_runtime()
    deploy_and_select(root, mock)
    mock:set_target_present(false)
    local observed = observe_combat(root)
    assert_true(observed.ok, "direct combat observation")
    assert_equal(root.combat.state, CombatState.STATES.ACQUIRE_TARGET, "clear state")
    assert_equal(root.combat.selected_target_address, nil, "stale selected target")
    root:teardown("test")
end

function tests.observer_recall_is_dormant_and_clear()
    local root, mock = new_runtime()
    deploy_and_select(root, mock)
    mock:set_active_flag(false)
    invoke_observer(mock)
    assert_equal(root.combat.state, CombatState.STATES.DORMANT, "recall state")
    assert_equal(root.combat.selected_target_address, nil, "recall target")
    assert_equal(root.combat.gameplay_mutation_count, 0, "recall mutation")
    root:teardown("test")
end

function tests.observer_actor_replacement_invalidates_target()
    local root, mock = new_runtime()
    deploy_and_select(root, mock)
    local generation = root.actor_generation
    mock:replace_actor(9002)
    invoke_observer(mock)
    assert_equal(root.actor_generation, generation + 1, "actor generation")
    assert_equal(root.combat.state, CombatState.STATES.DORMANT, "replacement state")
    assert_equal(root.combat.selected_target_address, nil, "replacement target")
    root:teardown("test")
end

function tests.observer_world_teardown_is_dormant_without_duplicate_clear()
    local root, mock, logs = new_runtime()
    deploy_and_select(root, mock)
    mock.world_ready = false
    invoke_observer(mock)
    local clears = count_event(logs, "target_cleared")
    assert_equal(root.combat.state, CombatState.STATES.DORMANT, "world state")
    assert_equal(root.combat.selected_target_address, nil, "world target")
    invoke_observer(mock)
    assert_equal(count_event(logs, "target_cleared"), clears, "fake clear log")
    root:teardown("test")
end

function tests.observer_repeated_verdict_is_change_only()
    local root, mock, logs = new_runtime()
    deploy_and_select(root, mock)
    assert_true(observe_combat(root).ok, "repeat observation 1")
    assert_true(observe_combat(root).ok, "repeat observation 2")
    assert_equal(count_event(logs, "target_verdict"), 1, "verdict log flood")
    assert_equal(count_event(logs, "target_selected"), 1, "selection log flood")
    root:teardown("test")
end

function tests.observer_addressless_routes_do_not_flood_info_for_1000_ticks()
    local root, mock, logs = new_runtime({
        route_values = {
            zoe_native_action = {
                ["current_action.TargetActor"] = "unstable",
                ["top_action.TargetActor"] = "unstable",
                ["controller.R1AttackTarget"] = "unstable",
            },
        },
    })
    invoke_observer(mock)
    invoke_observer(mock)
    assert_true(observe_combat(root).ok, "addressless baseline observation")
    for _ = 1, 1000 do
        assert_true(observe_combat(root).ok, "addressless observation")
    end
    assert_equal(count_event(logs, "target_candidate_observed"), 0, "addressless candidate log")
    assert_equal(count_event(logs, "target_verdict"), 0, "addressless verdict log")
    assert_equal(count_event(logs, "native_candidate_boundary_probe"), 1, "empty boundary flood")
    assert_equal(table_count(root.combat_observer.route_cache), 14, "route channel cache")
    root:teardown("test")
end

function tests.observer_dead_reason_beats_earlier_unstable_routes()
    local root, mock, logs = new_runtime({
        route_values = {
            zoe_native_action = {
                ["current_action.TargetActor"] = "unstable",
                ["top_action.TargetActor"] = "unstable",
                ["controller.R1AttackTarget"] = "target",
            },
        },
    })
    deploy_and_select(root, mock)
    mock:set_target_dead(true)
    assert_true(observe_combat(root).ok, "dead-target observation")
    local reasons = event_field_values(logs, "target_cleared", "reason")
    assert_equal(reasons[#reasons], "DEAD", "dead clear precedence")
    assert_equal(root.combat.selected_target_address, nil, "dead target retained")
    root:teardown("test")
end

function tests.observer_continuous_address_survives_route_change()
    local root, mock, logs = new_runtime({
        route_values = {
            zoe_native_action = {
                ["controller.R1AttackTarget"] = "target",
            },
        },
    })
    deploy_and_select(root, mock)
    local presence = root.combat.selected_target_presence_epoch
    local target_epoch = root.combat.target_epoch
    mock:set_route_value(
        "zoe_native_action",
        "current_action.TargetActor",
        "target"
    )
    mock:set_route_value(
        "zoe_native_action",
        "controller.R1AttackTarget",
        false
    )
    assert_true(observe_combat(root).ok, "route-change observation")
    assert_equal(root.combat.selected_target_presence_epoch, presence, "presence changed")
    assert_equal(root.combat.target_epoch, target_epoch, "target episode changed")
    assert_equal(count_event(logs, "target_selected"), 1, "target reselected")
    assert_equal(count_event(logs, "target_cleared"), 0, "target cleared on route change")
    root:teardown("test")
end

function tests.observer_disappearance_and_return_create_new_presence_epoch()
    local root, mock, logs = new_runtime({
        route_values = {
            zoe_native_action = {
                ["current_action.TargetActor"] = "target",
            },
        },
    })
    deploy_and_select(root, mock)
    local first_presence = root.combat.selected_target_presence_epoch
    mock:set_route_value(
        "zoe_native_action",
        "current_action.TargetActor",
        false
    )
    assert_true(observe_combat(root).ok, "target-disappearance observation")
    assert_equal(root.combat.selected_target_address, nil, "disappeared target retained")
    mock:set_route_value(
        "zoe_native_action",
        "current_action.TargetActor",
        "target"
    )
    assert_true(observe_combat(root).ok, "target-return observation")
    assert_true(
        root.combat.selected_target_presence_epoch > first_presence,
        "new presence epoch was not allocated"
    )
    assert_equal(count_event(logs, "target_candidate_lost"), 1, "candidate loss log")
    assert_equal(count_event(logs, "target_selected"), 2, "return selection")
    assert_equal(count_event(logs, "target_verdict"), 2, "return verdict")
    root:teardown("test")
end

function tests.observer_selected_allow_target_beats_new_higher_priority_target()
    local logs = {}
    local root = {
        actor_generation = 1,
        runtime_generation = 1,
        zoe = {
            deployment_active = true,
            deployment_baseline_committed = true,
            state = "PARTY_ZOE_DEPLOYED",
        },
    }
    local logger = Logger.new(function(line)
        logs[#logs + 1] = line
    end)
    local dummy_ue = {}
    local observer = require("zsf.combat.observer").new(root, dummy_ue, logger)
    local low = {
        all_sources = { "zoe_native_action/current_action.TargetActor" },
        canonical_route = "current_action.TargetActor",
        canonical_source = "zoe_native_action",
        route = "current_action.TargetActor",
        source = "zoe_native_action",
        target = {},
        target_address = "9101",
        target_class = "MockLow",
    }
    local high = {
        all_sources = { "trainer/current_action.TargetActor" },
        canonical_route = "current_action.TargetActor",
        canonical_source = "trainer",
        route = "current_action.TargetActor",
        source = "trainer",
        target = {},
        target_address = "9202",
        target_class = "MockHigh",
    }
    local payloads = {
        { low },
        { high, low },
    }
    local index = 0
    observer.candidates = {
        collect = function()
            index = index + 1
            return Result.ok({
                candidates = payloads[index],
                route_matrix = "fixture",
                route_observations = {},
            }, "fixture", "fixture_collect")
        end,
    }
    observer.safety = {
        evaluate = function(_, candidate)
            return Result.ok({
                evidence = {
                    active = true,
                    dead = false,
                    enemy = true,
                    friend = false,
                },
                reason = "VALID_ENEMY",
                target_address = candidate.target_address,
                verdict = Safety.VERDICTS.ALLOW,
            }, "fixture", "fixture_safety")
        end,
    }
    observer:start()
    assert_true(observer:observe({}, { action_id = 1 }).ok, "first fixture tick")
    assert_equal(root.combat.selected_target_address, "9101", "initial low target")
    assert_true(observer:observe({}, { action_id = 2 }).ok, "second fixture tick")
    assert_equal(root.combat.selected_target_address, "9101", "selected target replaced")
    assert_equal(count_event(logs, "target_selected"), 1, "higher priority reselection")
end

function tests.observer_recall_clears_all_diagnostic_caches_without_candidate_loss()
    local root, mock, logs = new_runtime({
        route_values = {
            zoe_native_action = {
                ["current_action.TargetActor"] = "target",
            },
        },
    })
    deploy_and_select(root, mock)
    mock:set_active_flag(false)
    invoke_observer(mock)
    assert_equal(table_count(root.combat_observer.route_cache), 0, "route cache")
    assert_equal(table_count(root.combat_observer.candidate_cache), 0, "candidate cache")
    assert_equal(table_count(root.combat_observer.verdict_cache), 0, "verdict cache")
    assert_equal(table_count(root.combat_observer.presence_by_address), 0, "presence cache")
    assert_equal(count_event(logs, "target_candidate_lost"), 0, "fabricated recall loss")
    root:teardown("test")
end

function tests.observer_runtime_reset_keeps_presence_epoch_monotonic()
    local root, mock = new_runtime({
        route_values = {
            zoe_native_action = {
                ["current_action.TargetActor"] = "target",
            },
        },
    })
    deploy_and_select(root, mock)
    local first_presence = root.combat.selected_target_presence_epoch
    local reset = root:reset("test_presence_epoch")
    assert_true(reset.ok, "runtime reset failed")
    for _ = 1, 4 do
        invoke_observer(mock)
        if root.combat.selected_target_address ~= nil then
            break
        end
    end
    assert_true(
        root.combat.selected_target_presence_epoch > first_presence,
        "runtime reset reused candidate presence epoch"
    )
    root:teardown("test")
end

function tests.observer_stale_actor_token_is_noop()
    local root, mock = new_runtime()
    deploy_and_select(root, mock)
    local handle, action = mock:current_action()
    local scans = root.observer.scan_count
    local combat_scans = root.combat.observer_scan_count
    -- The watchdog owns an actor-generation token, deliberately not a target
    -- token: it must survive ordinary target changes so it can observe the
    -- next target. Replacing the actor generation is what makes this callback
    -- stale under the current runtime contract.
    root.actor_generation = root.actor_generation + 1
    mock.delayed[handle] = nil
    action.callback()
    assert_equal(root.observer.scan_count, scans, "stale actor callback worked")
    assert_equal(root.combat.observer_scan_count, combat_scans,
        "combat stale callback worked")
    root:teardown("test")
end

function tests.runtime_status_is_observation_only()
    local root, mock = new_runtime()
    deploy_and_select(root, mock)
    local status = root:status()
    assert_equal(status.combat_observation_enabled, true, "observation flag")
    assert_equal(status.combat_control_enabled, false, "combat control flag")
    assert_equal(status.weapon_control_enabled, false, "weapon flag")
    assert_equal(status.automatic_revive_enabled, false, "revive flag")
    assert_equal(status.helicopter_enabled, false, "helicopter flag")
    assert_equal(status.mounting_enabled, false, "mounting flag")
    assert_equal(status.gameplay_mutation_count, 0, "runtime mutation count")
    assert_equal(
        status.selected_target_presence_epoch,
        root.combat.selected_target_presence_epoch,
        "selected presence status"
    )
    assert_equal(
        status.selected_target_route,
        root.combat.selected_target_route,
        "selected route status"
    )
    assert_equal(status.target_runtime_generation, root.runtime_generation, "target runtime binding")
    assert_equal(status.target_actor_generation, root.actor_generation, "target actor binding")
    root:teardown("test")
end

local names = {}
for name in pairs(tests) do
    names[#names + 1] = name
end
table.sort(names)

for _, name in ipairs(names) do
    tests[name]()
    io.write("P1A_MOCK_TEST PASS ", name, "\n")
end
io.write("P1A_MOCK_SUMMARY PASS count=", tostring(#names), "\n")
