package.path = "./?.lua;./?/init.lua;" .. package.path

local Bootstrap = require("zsf.bootstrap")
local Mock = require("tests.mocks.integrated_weapon_runtime_mock")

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

local function find_event(logs, event, attempt)
    local event_text = "|event=" .. event .. "|"
    local attempt_text = attempt and ("|attempt=" .. tostring(attempt) .. "|")
        or nil
    for index, line in ipairs(logs) do
        if line:find(event_text, 1, true)
            and (attempt_text == nil or line:find(attempt_text, 1, true))
        then
            return index, line
        end
    end
    return nil, nil
end

local function count_event(logs, event)
    local count = 0
    local event_text = "|event=" .. event .. "|"
    for _, line in ipairs(logs) do
        if line:find(event_text, 1, true) then
            count = count + 1
        end
    end
    return count
end

local function deploy(root, mock)
    for _ = 1, 3 do
        local observer_handle = mock:current_action()
        assert_true(observer_handle ~= nil, "initial observer action")
        assert_true(mock:invoke(observer_handle).ok, "initial observer tick")
        if root.zoe.deployment_active == true then
            break
        end
    end
    assert_equal(root.zoe.deployment_active, true, "Zoe deployed")
end

local function bind_enemy_target(root, mock, target)
    local actor = target or mock.objects.target
    local address = actor:GetAddress()
    root.combat.target_verdict = "ALLOW"
    root.combat.selected_target_object = actor
    root.combat.selected_target_address = tostring(address)
    root.combat.target_runtime_generation = root.runtime_generation
    root.combat.target_actor_generation = root.actor_generation
end

local samples = { 0.75, 0.25, 0.1 }
local sample_index = 0
local api, mock = Mock.new({
    combat = { target_present = false },
    mode = "shotgun",
    distance_m = 8,
})
local logs = {}
local started = Bootstrap.start({
    api = api,
    dodge_random = function()
        sample_index = sample_index + 1
        return samples[sample_index]
    end,
    environment = {},
    sink = function(line)
        logs[#logs + 1] = line
    end,
})
assert_true(started.ok, "dodge startup")
local root = started.value
deploy(root, mock)

assert_true(mock.hooks[Mock.DAMAGE_PATH] ~= nil,
    "AddHP proof/functional hook registered")
assert_equal(
    mock.hooks[
        "/Script/Pal.PalUtility:ProcessDamageAndPlayEffectsByDamageInfo"
    ],
    nil,
    "live-contradicted PalUtility damage hook is absent"
)
assert_equal(
    mock.hooks["/Script/Pal.PalCharacterParameterComponent:OnDamage"],
    nil,
    "post-HP OnDamage hook is absent"
)

for _ = 1, 13 do
    mock:invoke_damage({ defender = mock.objects.target })
end
assert_equal(root:status().damage_process_probe_exact_zoe, 0,
    "foreign AddHP calls never become exact-Zoe evidence")

local hook = mock.hooks[Mock.DAMAGE_PATH]
hook.before(mock.objects.parameter_component, { Value = -240000 })
hook.after(mock.objects.foreign_parameter_component, { Value = -240000 })
assert_equal(#root.dodge_counter_service.probe_stack, 0,
    "after-phase component mismatch pops its timing frame")

local proof_hp_before = mock.objects.parameter_component.hp_value
local proof_delta = mock:invoke_damage()
local proof_hp_after = mock.objects.parameter_component.hp_value
assert_equal(proof_delta.Value, -240000,
    "proof hit preserves the negative AddHP delta")
assert_equal(proof_hp_before - proof_hp_after, 240000,
    "proof hit loses exactly the incoming FixedPoint64 delta")
assert_equal(sample_index, 0, "proof hit does not sample RNG")
assert_equal(mock.roll_play_requests, 0,
    "proof hit does not request roll")
assert_equal(mock.hp_delta_set_calls, 0,
    "proof hit does not mutate the AddHP wrapper")
assert_equal(#mock.spawned_bullets, 0,
    "proof hit does not spawn a grenade")

local probe_status = root:status()
assert_equal(probe_status.damage_process_probe_callbacks, 15,
    "foreign, mismatched, and proof callbacks counted")
assert_equal(probe_status.damage_process_probe_exact_zoe, 2,
    "mismatched-after and proof calls are exact before frames")
assert_equal(probe_status.damage_process_probe_positive, 2,
    "both exact before frames carry negative HP deltas")
assert_equal(probe_status.damage_process_probe_after_callbacks, 15,
    "all paired after callbacks counted")
assert_equal(probe_status.damage_process_probe_timing_pairs, 1,
    "only the valid proof call becomes a timing pair")
assert_equal(probe_status.damage_process_probe_hp_decreases, 1,
    "the valid proof pair observes one HP decrease")
assert_equal(probe_status.damage_process_probe_timing_failures, 1,
    "the after-phase component mismatch is explicit")
assert_equal(probe_status.damage_process_probe_identity_failures, 13,
    "foreign component callbacks fail exact identity")
assert_equal(probe_status.damage_boundary_proven, true,
    "the exact read-only AddHP hit promotes the boundary")
assert_equal(probe_status.damage_boundary_proof_events, 1,
    "the AddHP boundary is promoted exactly once")
assert_equal(probe_status.dodge_counter_damage_callbacks, 0,
    "proof does not enter the functional callback")
assert_equal(#root.dodge_counter_service.probe_stack, 0,
    "all proof timing frames are released")

local probe_index, probe_log = find_event(
    logs,
    "damage_process_probe_observed"
)
assert_true(probe_index ~= nil, "probe before evidence event")
assert_true(probe_log:find(
    "|route=PAL_CHARACTER_PARAMETER_COMPONENT_ADD_HP|",
    1,
    true
) ~= nil, "AddHP route evidence")
assert_true(probe_log:find("|plus_hp=-240000|", 1, true) ~= nil,
    "negative AddHP evidence")
assert_true(probe_log:find("|observe_only=true|", 1, true) ~= nil,
    "proof hit is explicitly read-only")
assert_equal(count_event(logs, "damage_process_probe_observed"), 2,
    "foreign calls cannot consume the exact-Zoe detail budget")

local timing_index, timing_log = find_event(
    logs,
    "damage_process_probe_timing_observed"
)
assert_true(timing_index ~= nil, "same-call timing evidence event")
assert_true(timing_log:find("|hp_at_entry=4900000|", 1, true) ~= nil,
    "same-call entry HP evidence")
assert_true(timing_log:find("|hp_at_exit=4660000|", 1, true) ~= nil,
    "same-call exit HP evidence")
assert_true(timing_log:find("|hp_delta=240000|", 1, true) ~= nil,
    "same-call HP delta evidence")
assert_true(timing_log:find("|exact_hp_delta_match=true|", 1, true)
    ~= nil, "FixedPoint64 delta match evidence")
assert_true(timing_log:find("|payload_unchanged=true|", 1, true)
    ~= nil, "proof preserves the AddHP payload")

local proven_index, proven_log = find_event(
    logs,
    "damage_process_boundary_proven"
)
assert_true(proven_index ~= nil, "native boundary proof event")
assert_true(proven_log:find("|proof_hit_read_only=true|", 1, true)
    ~= nil, "promotion records a read-only proof hit")
assert_true(proven_log:find("|functional_from_next_hit=true|", 1, true)
    ~= nil, "only later hits may become functional")

local zero_hp_before = mock.objects.parameter_component.hp_value
local zero_delta = mock:invoke_damage({ plus_hp = 0 })
assert_equal(zero_delta.Value, 0, "zero AddHP remains unchanged")
assert_equal(mock.objects.parameter_component.hp_value, zero_hp_before,
    "zero AddHP does not change HP")
assert_equal(sample_index, 0,
    "non-negative AddHP is rejected before random sampling")

bind_enemy_target(root, mock)
local normal_hp_before = mock.objects.parameter_component.hp_value
local normal_delta = mock:invoke_damage()
local normal_hp_after = mock.objects.parameter_component.hp_value
assert_equal(normal_delta.Value, -240000,
    "non-selected hit keeps the native AddHP delta")
assert_equal(normal_hp_before - normal_hp_after, 240000,
    "non-selected hit applies native HP loss")
assert_equal(mock.roll_play_requests, 0,
    "non-selected hit does not roll")
assert_equal(sample_index, 1,
    "first functional AddHP hit samples once")

local dodge_hp_before = mock.objects.parameter_component.hp_value
local dodged_delta = mock:invoke_damage()
local dodge_hp_after = mock.objects.parameter_component.hp_value
assert_equal(dodged_delta.Value, 0,
    "selected hit zeroes the AddHP delta")
assert_equal(dodge_hp_after, dodge_hp_before,
    "selected hit is zeroed before native HP loss")
assert_equal(mock.roll_play_requests, 1,
    "native rolling action dispatched")
assert_equal(mock.roll_active, true, "rolling action observed active")
assert_equal(mock.hp_delta_set_calls, 1,
    "selected native hit writes the wrapper once")
assert_equal(#mock.spawned_bullets, 0,
    "grenade creation is deferred out of the AddHP callback")
assert_equal(sample_index, 2,
    "selected incoming AddHP route samples once")

local grenade_handle = mock:find_delayed_by_delay(0)
assert_true(grenade_handle ~= nil,
    "HP zero schedules one zero-delay grenade task")
assert_true(mock:invoke(grenade_handle).ok,
    "deferred grenade callback completes")
assert_equal(#mock.spawned_bullets, 1,
    "one deferred grenade is spawned during the active roll")

local decision_index, decision_log = find_event(
    logs,
    "dodge_counter_decision",
    2
)
local normal_decision_index, normal_decision_log = find_event(
    logs,
    "dodge_counter_decision",
    1
)
local roll_index, roll_log = find_event(
    logs,
    "dodge_roll_active_before_damage_zero",
    2
)
local zero_index, zero_log = find_event(
    logs,
    "dodge_damage_zeroed_before_return",
    2
)
local schedule_index, schedule_log = find_event(
    logs,
    "dodge_grenade_scheduled_after_damage_zero",
    2
)
local grenade_index, grenade_log = find_event(
    logs,
    "dodge_grenade_spawned_and_moving",
    2
)
local triggered_index = find_event(logs, "dodge_counter_triggered", 2)
assert_true(normal_decision_index ~= nil, "false-branch decision event")
assert_true(normal_decision_log:find(
    "|route=PAL_CHARACTER_PARAMETER_COMPONENT_ADD_HP|",
    1,
    true
) ~= nil, "functional AddHP route evidence")
assert_true(decision_index ~= nil and roll_index ~= nil
    and zero_index ~= nil and schedule_index ~= nil
    and grenade_index ~= nil and triggered_index ~= nil,
    "selected-branch evidence events")
assert_true(
    decision_index < roll_index
        and roll_index < zero_index
        and zero_index < schedule_index
        and schedule_index < grenade_index
        and grenade_index < triggered_index,
    "pre-hit roll/zero and deferred grenade ordering"
)
assert_true(decision_log:find("|chance=0.5|", 1, true) ~= nil,
    "50 percent chance evidence")
assert_true(decision_log:find("|incoming_hp_loss=240000|", 1, true)
    ~= nil, "incoming HP-loss evidence")
assert_true(roll_log:find("|roll_active=true|", 1, true) ~= nil,
    "roll active evidence")
assert_true(zero_log:find("|plus_hp_after=0|", 1, true) ~= nil,
    "zero AddHP readback")
assert_true(zero_log:find("|set_readback_verified=true", 1, true)
    ~= nil, "set readback verified")
assert_true(schedule_log:find("|schedule_is_not_completion=true", 1, true)
    ~= nil, "schedule is not reported as grenade completion")
assert_true(grenade_log:find("|grenade_speed=2200.0|", 1, true) ~= nil,
    "grenade velocity evidence")
assert_true(grenade_log:find("|roll_active_before_spawn=true|", 1, true)
    ~= nil, "grenade during roll evidence")

local bullet = mock.spawned_bullets[1]
assert_equal(bullet.owner, mock.objects.actor, "grenade owner is Zoe")
assert_equal(bullet.instigator, mock.objects.actor,
    "grenade instigator is Zoe")
assert_equal(bullet.ignored_actor, mock.objects.actor,
    "grenade ignores spawn owner")
assert_equal(bullet.weapon_damage, 120, "grenade damage initialized")
assert_equal(bullet.ProjectileMovement.Velocity.X, 2200.0,
    "grenade launched")
assert_equal(bullet.ProjectileMovement.activated, true,
    "movement activated")

local status = root:status()
assert_equal(status.dodge_counter_owner_count, 1, "roll owner active")
assert_equal(status.dodge_counter_damage_ignored, 1, "ignored count")
assert_equal(status.dodge_counter_grenades_scheduled, 1,
    "one grenade task scheduled")
assert_equal(status.dodge_counter_grenades_spawned, 1,
    "one moving grenade completed")

local busy_hp_before = mock.objects.parameter_component.hp_value
local busy_delta = mock:invoke_damage()
local busy_hp_after = mock.objects.parameter_component.hp_value
assert_equal(busy_delta.Value, 0,
    "active-roll selected hit remains zero")
assert_equal(busy_hp_after, busy_hp_before,
    "active-roll retrigger is zeroed before HP loss")
assert_equal(mock.roll_play_requests, 1,
    "active roll is not restarted")
local busy_grenade_handle = mock:find_delayed_by_delay(0)
assert_true(busy_grenade_handle ~= nil,
    "active-roll retrigger schedules its grenade")
assert_true(mock:invoke(busy_grenade_handle).ok,
    "active-roll grenade callback completes")
assert_equal(#mock.spawned_bullets, 2,
    "active roll can counter another hit")

mock:finish_roll()
local roll_handle = mock:find_delayed_by_delay(50)
assert_true(roll_handle ~= nil, "roll observer action")
assert_true(mock:invoke(roll_handle).ok, "roll completion observation")
status = root:status()
assert_equal(status.dodge_counter_owner_count, 0, "roll owner released")
assert_equal(status.dodge_counter_state, "DORMANT", "counter dormant")
assert_equal(status.dodge_counter_last_terminal, "COMPLETED",
    "roll terminal")

assert_true(root:teardown("dodge_counter_test").ok, "dodge teardown")
assert_equal(mock:count(mock.hooks), 0, "all hooks removed")
assert_equal(mock:count(mock.delayed), 0, "all delayed actions removed")

local failed_api, failed_mock = Mock.new({
    combat = { target_present = false },
    damage_set_ignored = true,
    distance_m = 8,
    mode = "shotgun",
})
local failed_started = Bootstrap.start({
    api = failed_api,
    dodge_random = function() return 0.1 end,
    environment = {},
    sink = function() end,
})
assert_true(failed_started.ok, "readback failure runtime startup")
local failed_root = failed_started.value
deploy(failed_root, failed_mock)
failed_mock:invoke_damage()
bind_enemy_target(failed_root, failed_mock)
local failed_hp_before = failed_mock.objects.parameter_component.hp_value
local unmodified_delta = failed_mock:invoke_damage()
local failed_hp_after = failed_mock.objects.parameter_component.hp_value
assert_equal(unmodified_delta.Value, -240000,
    "ignored set is not reported as HP zero")
assert_equal(failed_hp_before - failed_hp_after, 240000,
    "unverified zero leaves native HP loss intact")
assert_equal(#failed_mock.spawned_bullets, 0,
    "no grenade after unverified HP zero")
assert_equal(failed_root:status().dodge_counter_grenades_scheduled, 0,
    "unverified zero cannot schedule a grenade")
assert_equal(failed_mock.roll_cancel_requests, 1,
    "roll cancelled after unverified HP zero")
assert_equal(failed_root:status().dodge_counter_last_terminal, "FAILED",
    "unverified zero fails action")
assert_true(failed_root:teardown("dodge_readback_failure").ok,
    "readback failure teardown")

local stopped_logs = {}
local stopped_api, stopped_mock = Mock.new({
    combat = { target_present = false },
    distance_m = 8,
    mode = "shotgun",
    roll_active_sequence = { true, true, false },
})
local stopped_started = Bootstrap.start({
    api = stopped_api,
    dodge_random = function() return 0.1 end,
    environment = {},
    sink = function(line)
        stopped_logs[#stopped_logs + 1] = line
    end,
})
assert_true(stopped_started.ok, "stopped-roll runtime startup")
local stopped_root = stopped_started.value
deploy(stopped_root, stopped_mock)
stopped_mock:invoke_damage()
bind_enemy_target(stopped_root, stopped_mock)
local stopped_hp_before = stopped_mock.objects.parameter_component.hp_value
local stopped_delta = stopped_mock:invoke_damage()
assert_equal(stopped_delta.Value, 0,
    "hit is zeroed after the live roll observation")
assert_equal(stopped_mock.objects.parameter_component.hp_value,
    stopped_hp_before, "stopped-before-grenade hit remains zeroed")
local stopped_grenade_handle = stopped_mock:find_delayed_by_delay(0)
assert_true(stopped_grenade_handle ~= nil,
    "stopped-roll case has a pending grenade callback")
assert_true(stopped_mock:invoke(stopped_grenade_handle).ok,
    "stopped-roll grenade callback fails closed")
assert_equal(#stopped_mock.spawned_bullets, 0,
    "grenade is not spawned after the roll stops")
assert_equal(stopped_root:status().dodge_counter_grenade_failures, 1,
    "stopped roll increments grenade failure evidence")
assert_true(find_event(stopped_logs, "dodge_grenade_spawned_and_moving")
    == nil, "stopped roll cannot emit moving-grenade evidence")
assert_true(stopped_root:teardown("dodge_stopped_before_grenade").ok,
    "stopped-roll teardown")

local stale_logs = {}
local stale_api, stale_mock = Mock.new({
    combat = { target_present = false },
    distance_m = 8,
    mode = "shotgun",
})
local stale_started = Bootstrap.start({
    api = stale_api,
    dodge_random = function() return 0.1 end,
    environment = {},
    sink = function(line)
        stale_logs[#stale_logs + 1] = line
    end,
})
assert_true(stale_started.ok, "stale grenade runtime startup")
local stale_root = stale_started.value
deploy(stale_root, stale_mock)
stale_mock:invoke_damage()
bind_enemy_target(stale_root, stale_mock)
local stale_delta = stale_mock:invoke_damage()
assert_equal(stale_delta.Value, 0,
    "teardown case zeroes the selected hit")
local stale_handle, stale_action = stale_mock:find_delayed_by_delay(0)
assert_true(stale_handle ~= nil and stale_action ~= nil,
    "teardown captures the pending grenade callback")
assert_true(stale_root:teardown("dodge_pending_grenade_teardown").ok,
    "pending grenade teardown")
assert_equal(stale_mock:count(stale_mock.hooks), 0,
    "pending grenade teardown removes hooks")
assert_equal(stale_mock:count(stale_mock.delayed), 0,
    "pending grenade teardown removes actions")
assert_equal(stale_root:status().dodge_counter_owner_count, 0,
    "pending grenade teardown releases the owner")
local late = stale_action.callback()
assert_true(late.ok and late.value == false,
    "late cancelled grenade callback is a stale no-op")
assert_equal(#stale_mock.spawned_bullets, 0,
    "late stale callback cannot spawn a grenade")
assert_true(find_event(stale_logs, "dodge_grenade_spawned_and_moving")
    == nil, "late stale callback cannot emit moving evidence")

io.write(
    "P2_DODGE_COUNTER_TEST PASS chance_sequence=true prehit_zero=true ",
    "negative_add_hp_gate=true proof_bridge_read_only_first_hit=true ",
    "exact_probe_budget=true after_mismatch_stack_recovery=true ",
    "hp_delta_zero_readback=true native_boundary_functional=true ",
    "deferred_grenade=true roll_recheck_before_grenade=true ",
    "rolling_action=14 grenade_spawn_near_zoe=true launched_at_target=true ",
    "active_roll_retrigger=true exclusive_owner=true owner_max=1 ",
    "teardown_pending_grenade_stale_noop=true teardown_clean=true\n"
)
