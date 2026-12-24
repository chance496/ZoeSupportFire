package.path = "./?.lua;./?/init.lua;" .. package.path

local Bootstrap = require("zsf.bootstrap")
local Mock = require("tests.mocks.native_target_runtime_mock")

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

local now = 1000
local structured_logs = {}
local api, mock = Mock.new({
    combat = {
        candidate_sources = {},
        target_present = false,
    },
    auto_shot = true,
    auto_shots_per_pull = 1,
    distance_m = 250,
    weapon = {
        generate_immediately = true,
        generation_native_equips = true,
    },
})
local started = Bootstrap.start({
    api = api,
    clock = function()
        return now
    end,
    environment = {},
    performance_metrics_enabled = true,
    sink = function(line)
        structured_logs[#structured_logs + 1] = line
    end,
})
assert_true(started.ok, "native target startup")
local root = started.value

local recalled_observation = root.native_target_observer:observe({
    zoe_actor = mock.objects.actor,
})
assert_true(recalled_observation.ok,
    "recalled Zoe is a benign no-target observation")
assert_equal(root.native_target_observer.context, nil,
    "recalled Zoe is never cached as an active hook context")

local function tick()
    local handle = mock:current_action()
    assert_true(handle ~= nil, "pending action")
    assert_true(mock:invoke(handle).ok, "pending action callback")
end

local function observer_tick()
    local entry = root.actions.entries[root.observation_key]
    assert_true(entry ~= nil, "pending observer action")
    assert_true(mock:invoke(entry.handle).ok, "observer action callback")
end

-- 배치 루프는 관찰 키를 직접 겨눈다. "가장 최근 예약" 헬퍼(tick)는
-- 근접 억제 감시견(150ms 자가 재예약 사슬)이 항상 최신이 되면서 관찰
-- 루프를 굶긴다.
for _ = 1, 6 do
    observer_tick()
    if root.zoe.state == "PARTY_ZOE_DEPLOYED" then
        break
    end
end
assert_equal(root.zoe.state, "PARTY_ZOE_DEPLOYED", "Zoe deployed")
for _, boundary in ipairs(Mock.BOUNDARIES) do
    assert_true(
        mock.hooks[boundary.path] ~= nil,
        "native target hook registered: " .. boundary.route
    )
end

mock:invoke_native_target(
    "otomo_default.FindTrainerBattleEnemy",
    mock.objects.foreign_target_action
)
assert_equal(
    root.combat.selected_target_address,
    nil,
    "non-Zoe native action ignored"
)
mock:invoke_native_target(
    "otomo_controller.AttackForEnemy",
    mock.objects.active_party_controller
)
assert_equal(
    root.combat.selected_target_address,
    nil,
    "non-Zoe native controller ignored"
)

mock.target_friend = true
mock.target_enemy = false
mock:invoke_native_target("npc_otomo.FindTrainerKillEnemy")
assert_equal(root.combat.selected_target_address, nil, "friendly target rejected")

mock.target_friend = false
mock.target_enemy = true
now = now + 15
-- E1': 첫 적대 관측의 초기 쿨다운 페이싱은 p2_actual_missile_salvo_test 가
-- 검증한다. 이 테스트는 경계 자체(사전 훅 예약·이벤트 병합·훅 수명)를
-- 검증하므로 쿨다운을 미리 무장해 첫 이벤트가 곧장 예약되게 한다.
root.missile_salvo.missile_ready_at = now - 1
mock:set_weapon_busy(true, false)
mock:set_fire_state(true, true, true, true)
local native_attack_body_calls_before = mock.native_attack_body_calls
mock:invoke_native_target("otomo_controller.AttackForEnemy")
-- 예약은 훅 밖 0ms 액션으로 이관되었다(훅 안 hate 판독 금지 교리).
-- 훅은 표적 수락·wake 예약까지만 하고 본 예약은 여기서 펌프한다.
local reserve_entry = root.actions.entries["zsf_native_target_reserve"]
assert_true(reserve_entry ~= nil,
    "the reserve action is scheduled outside the hook")
assert_true(mock:invoke(reserve_entry.handle).ok,
    "the deferred reserve runs")
assert_equal(
    root.combat.selected_target_route,
    "otomo_controller.AttackForEnemy",
    "native target route selected"
)
assert_equal(
    root.combat.selected_target_address,
    tostring(mock.target_address),
    "native hostile target selected"
)
assert_equal(
    mock.release_requests,
    0,
    "attack pre-hook does not release the native trigger"
)
assert_equal(
    #mock.generated_weapon_types,
    0,
    "attack pre-hook does not mutate the weapon"
)
assert_true(root.missile_salvo.action_id ~= nil,
    "missile reserved in pre-hook")
assert_equal(
    mock.native_attack_body_calls,
    native_attack_body_calls_before + 1,
    "native attack body remains reachable"
)
local first_target_status = root:status()
assert_equal(first_target_status.native_target_events_validated, 1,
    "the first target event performs one full validation")
local initial_wake = root.actions.entries[root.transition_key]
assert_true(initial_wake ~= nil, "the first target event schedules one wake")
local initial_wake_handle = initial_wake.handle
for _ = 1, 99 do
    mock:invoke_native_target("otomo_controller.AttackForEnemy")
end
local merged_target_status = root:status()
assert_equal(merged_target_status.native_target_events_validated, 1,
    "one hundred identical target events validate only once")
assert_equal(merged_target_status.native_target_events_merged, 99,
    "the remaining ninety-nine target events are merged")
assert_equal(
    root.actions.entries[root.transition_key].handle,
    initial_wake_handle,
    "merged target events do not cancel and re-register the wake"
)

-- 장착 사슬. 소총이 사격 중이므로 첫 표본은 조용 게이트가 트리거를
-- 내리고 재관측만 한다. 두 번째 표본이 생성 -> 장착 -> 검증 -> 첫
-- 펄스로 이어진다. 쿡드 BP는 호출당 부모 발사 1회만, Lua는 확인된
-- 실제 발사마다 500ms 뒤 다음 펄스를 소유한다.
local release_before = mock.release_requests
local equip_entry = root.actions.entries["missile_salvo:equip_step"]
assert_true(equip_entry ~= nil, "the equip chain is scheduled")
assert_true(mock:invoke(equip_entry.handle).ok, "the quiet gate samples")
assert_equal(mock.missile_pull_requests, 0,
    "no trigger pull while the rifle is still shooting")
assert_true(mock.release_requests > release_before,
    "the quiet gate lowers the rifle trigger before any weapon mutation")
equip_entry = root.actions.entries["missile_salvo:equip_step"]
assert_true(equip_entry ~= nil, "the quiet gate rescheduled itself")
assert_true(mock:invoke(equip_entry.handle).ok, "the equip chain runs")
assert_equal(mock.missile_pull_requests, 1,
    "the first pulse requests exactly one cooked parent shot")
for shot = 2, 4 do
    assert_true(root.actions.entries["missile_salvo:shot_timeout"] == nil,
        "confirmed shot " .. tostring(shot - 1)
            .. " cancels its 450ms timeout")
    local next_pulse = root.actions.entries["missile_salvo:next_pulse"]
    assert_true(next_pulse ~= nil,
        "confirmed shot schedules pulse " .. tostring(shot))
    assert_equal(next_pulse.delay_ms, 500,
        "confirmed shots are separated by 500ms")
    assert_true(mock:invoke(next_pulse.handle).ok,
        "pulse " .. tostring(shot) .. " runs")
end
local deferred_terminal =
    root.actions.entries["missile_salvo:burst_terminal"]
assert_true(deferred_terminal ~= nil and deferred_terminal.delay_ms == 0,
    "the fourth shot defers weapon restoration out of OnShootBullet")
assert_true(root.actions.entries["missile_salvo:restore_step"] == nil,
    "no restore mutation runs in the shot hook")
assert_true(mock:invoke(deferred_terminal.handle).ok,
    "the deferred salvo terminal runs")
assert_equal(mock.missile_pull_requests, 4,
    "four actual-confirmed pulses complete one salvo")
assert_equal(mock.missile_cooldown_reset_requests, 4,
    "every pulse resets inherited launcher cooldown")
local restore_entry = root.actions.entries["missile_salvo:restore_step"]
assert_true(restore_entry ~= nil, "the restore verification is scheduled")
assert_true(mock:invoke(restore_entry.handle).ok, "the restore verifies")
assert_equal(mock.spawn_bullet_requests, 0,
    "the retired unequipped bullet-creator route stays unused")
assert_equal(#mock.generated_weapon_types, 2,
    "mutations stay paired: launcher generate + rifle regeneration")
assert_equal(mock.weapon_reload_requests, 0,
    "the salvo never requests a reload")
assert_equal(mock.aim_requests, 0,
    "the salvo does not start a competing generic aim action")
assert_equal(root.missile_salvo.shots_fired_total, 4,
    "four actual missile shots are recorded")
assert_equal(root.missile_salvo.last_terminal, "COMPLETED",
    "the salvo completes")
assert_equal(
    root:status().missile_salvo_cooldown_seconds,
    15,
    "fifteen second missile cooldown"
)
assert_true(
    root.combat.selected_target_object ~= nil,
    "the salvo keeps ordinary combat evidence for native assault"
)
assert_true(
    root.combat_observer.native_candidate ~= nil,
    "the salvo keeps the native attack candidate"
)
assert_equal(
    mock.native_attack_body_calls,
    native_attack_body_calls_before + 100,
    "native attack command preserved"
)
mock:set_target_dead(true)
assert_true(root:wake_target_probe("test_dead_target").ok,
    "dead target requests one fallback probe")
assert_true(root:observe_target_probe_tick({}).ok,
    "dead target fallback probe executes")
assert_equal(
    root.combat.selected_target_address,
    nil,
    "dead native target cleared"
)
assert_equal(
    root.combat.selected_target_object,
    nil,
    "dead native target UObject released"
)
assert_equal(
    root.combat_observer.native_candidate,
    nil,
    "native hook candidate does not survive the failed verdict"
)
mock.objects.target.valid = false
assert_true(root:observe_target_probe_tick({}).ok,
    "invalid target fallback probe executes")
assert_equal(
    root.combat_observer.native_candidate,
    nil,
    "later ticks do not retain the stale target UObject"
)
now = now + 10
assert_true(root:observe_target_probe_tick({}).ok,
    "expired cooldown fallback probe executes")
assert_equal(
    root.combat.selected_target_address,
    nil,
    "expired cooldown treats an invalid current-action target as absent"
)

-- 근접 억제 감시견(0.7.5): 총 든 채 근접 액션이 캐릭터의 현재 액션이면
-- 150ms 사슬이 실증된 CancelAllAction 으로 제거하고, 다른 클래스는
-- 건드리지 않는다.
local suppressor = root.actions.entries["zsf_zoe_melee_suppressor"]
assert_true(suppressor ~= nil, "the melee suppressor chain is armed")
assert_equal(suppressor.delay_ms, 150,
    "the suppressor holds the proven 150ms cadence")
local melee_class_name =
    "BlueprintGeneratedClass /Game/Pal/Blueprint/Action/NPC/"
        .. "BP_Action_NPC_MeleeAttackWithGun."
        .. "BP_Action_NPC_MeleeAttackWithGun_C"
local montage_name =
    "AnimMontage /Game/Pal/Animation/Character/NPC/Female/"
        .. "Melee/AM_NPC_NormalAttack_Melee."
        .. "AM_NPC_NormalAttack_Melee"
local census_montage = { address = 9957, valid = true }
function census_montage:IsValid()
    return self.valid == true
end
function census_montage:GetAddress()
    return self.address
end
function census_montage:GetFullName()
    return montage_name
end
function mock.objects.zoe_anim_instance:GetCurrentActiveMontage()
    return census_montage
end

-- Shipping uses log_level=OFF. Diagnostic census tables and their 30-second
-- sort/string pass must stay absent without changing the actual suppressor.
local native_target = root.native_target_observer
native_target.logger.minimum_level = "OFF"
mock:force_current_action(melee_class_name)
mock.playing_montages[census_montage] = true
local preempts_before = mock.owner_action_preempt_requests
assert_true(mock:invoke(suppressor.handle).ok, "the suppressor tick runs")
assert_equal(mock.owner_action_preempt_requests, preempts_before + 1,
    "a gun-holding melee action is cancelled")
assert_equal(root.combat.melee_preempts, 1, "the preempt is counted")
assert_equal(native_target.action_class_counts, nil,
    "log OFF skips action census allocation")
assert_equal(native_target.montage_class_counts, nil,
    "log OFF skips montage census allocation")
assert_equal(native_target.next_action_census_at, nil,
    "log OFF skips the census clock")
assert_equal(native_target.same_montage_ticks, 1,
    "log OFF preserves functional montage tracking")
assert_equal(mock.playing_montages[census_montage], nil,
    "log OFF still stops an active melee montage")
suppressor = root.actions.entries["zsf_zoe_melee_suppressor"]
assert_true(suppressor ~= nil, "the suppressor chain re-arms itself")

-- The 14-tick pathological hit guard also remains functional while census
-- work is disabled.
montage_name =
    "AnimMontage /Game/Pal/Animation/Character/NPC/Female/"
        .. "AM_NPC_Female_Hit.AM_NPC_Female_Hit"
local ordinary_class_name =
    "BlueprintGeneratedClass /Game/Pal/Blueprint/Action/NPC/"
        .. "BP_Action_NPC_Wait.BP_Action_NPC_Wait_C"
mock:force_current_action(ordinary_class_name)
mock.playing_montages[census_montage] = true
for _ = 1, 14 do
    suppressor = root.actions.entries["zsf_zoe_melee_suppressor"]
    assert_true(suppressor ~= nil, "the hit guard chain stays armed")
    assert_true(mock:invoke(suppressor.handle).ok,
        "the hit guard tick runs")
end
assert_equal(mock.playing_montages[census_montage], nil,
    "log OFF still stops a 14-tick stuck hit montage")
assert_equal(root.combat.stuck_hit_stops, 1,
    "the stuck hit stop is counted")
assert_equal(native_target.action_class_counts, nil,
    "repeated log OFF ticks keep action census absent")
assert_equal(native_target.montage_class_counts, nil,
    "repeated log OFF ticks keep montage census absent")

-- INFO sessions keep the existing census for diagnosis.
native_target.logger.minimum_level = "INFO"
native_target.next_action_census_at = os.time() + 30
montage_name =
    "AnimMontage /Game/Pal/Animation/Character/NPC/Female/"
        .. "AM_NPC_Female_Standby.AM_NPC_Female_Standby"
mock:force_current_action(ordinary_class_name)
suppressor = root.actions.entries["zsf_zoe_melee_suppressor"]
assert_true(mock:invoke(suppressor.handle).ok, "a clear tick passes")
assert_equal(mock.owner_action_preempt_requests, preempts_before + 1,
    "non-melee actions are untouched")
assert_equal(native_target.action_class_counts[ordinary_class_name], 1,
    "INFO keeps the action census")
assert_equal(native_target.montage_class_counts[montage_name], 1,
    "INFO keeps the montage census")
local census_logs_before = 0
for _, line in ipairs(structured_logs) do
    if line:find("event=zoe_action_census", 1, true) ~= nil then
        census_logs_before = census_logs_before + 1
    end
end
native_target.next_action_census_at = 0
suppressor = root.actions.entries["zsf_zoe_melee_suppressor"]
assert_true(mock:invoke(suppressor.handle).ok,
    "an expired INFO census tick passes")
local census_logs_after = 0
for _, line in ipairs(structured_logs) do
    if line:find("event=zoe_action_census", 1, true) ~= nil then
        census_logs_after = census_logs_after + 1
    end
end
assert_equal(census_logs_after, census_logs_before + 1,
    "INFO emits the existing 30-second census event")
assert_equal(next(native_target.action_class_counts), nil,
    "INFO clears action census after emission")
assert_equal(next(native_target.montage_class_counts), nil,
    "INFO clears montage census after emission")

-- Recall is a destruction boundary. Poison every raw UObject-bearing cache,
-- advance only the scalar deployment serial, and prove cleanup plus late
-- callbacks never dispatch a method on those wrappers.
do
    local poison_calls = 0
    local poison = setmetatable({}, {
        __index = function(_, member)
            poison_calls = poison_calls + 1
            error("recalled UObject member accessed: " .. tostring(member))
        end,
    })
    local salvo = root.missile_salvo_service
    local salvo_record = {
        action_id = root:next_action_id(),
        deployment_serial = root.deployment_serial,
        generator = poison,
        launcher = poison,
        shooter = poison,
        token = root:make_actor_token(root.next_action_sequence),
        zoe_actor = poison,
    }
    salvo.record = salvo_record
    salvo.protection = {
        movement = poison,
        parameter = poison,
        shooter = poison,
        stillness = { actions_comp = poison },
    }
    root.missile_salvo.action_id = salvo_record.action_id
    root.missile_salvo.state = "ARMED"
    root.missile_salvo_actor = poison
    assert_true(salvo:schedule_equip_step(
        salvo_record,
        0,
        function()
            poison:late_salvo_callback()
        end
    ).ok, "poison salvo callback scheduled")
    local salvo_entry = root.actions.entries["missile_salvo:equip_step"]
    local late_salvo = mock.delayed[salvo_entry.handle].callback

    local dodge = root.dodge_counter_service
    local dodge_action_id = root:next_action_id()
    local dodge_record = {
        action = poison,
        action_component = poison,
        action_id = dodge_action_id,
        actor = poison,
        actor_address = "poison_zoe",
        actor_generation = root.actor_generation,
        attacker = poison,
        deployment_serial = root.deployment_serial,
        pending_grenade_keys = {},
        runtime_generation = root.runtime_generation,
        token = root:make_actor_token(dodge_action_id),
    }
    dodge.record = dodge_record
    dodge.bullet_collision_snapshot = {
        actor = poison,
        components = { { component = poison } },
    }
    root.dodge_counter.action_id = dodge_action_id
    root.dodge_counter.owner = "DODGE_COUNTER"
    root.dodge_counter.owner_count = 1
    root.dodge_counter.state = "ROLLING"
    assert_true(dodge:schedule_dodge_window(dodge_record).ok,
        "poison dodge callback scheduled")
    local dodge_entry = root.actions.entries["p2_dodge_counter_window"]
    local late_dodge = mock.delayed[dodge_entry.handle].callback
    assert_true(dodge:schedule_counter_grenade(
        dodge_record,
        1,
        0.1
    ).ok, "poison grenade callback scheduled")
    local grenade_key = "p2_dodge_counter_grenade:"
        .. tostring(dodge_action_id)
    local grenade_entry = root.actions.entries[grenade_key]
    local late_grenade = mock.delayed[grenade_entry.handle].callback
    local watchdog_entry = root.actions.entries[
        "zsf_zoe_melee_suppressor"
    ]
    local late_watchdog = mock.delayed[watchdog_entry.handle].callback

    native_target.context = { zoe_actor = poison, trainer = poison }
    root.combat_observer.last_context = native_target.context
    root.combat_observer.native_candidate = { target = poison }
    root.combat_observer.candidate_cache.poison = { target = poison }
    root.combat.selected_target_object = poison
    root.combat.selected_target_address = "poison_target"
    root.combat.target_deployment_serial = root.deployment_serial

    local recall_serial = root:advance_deployment_serial(
        false,
        "poison_recall_test"
    )
    root.observation_context = nil
    local recall_event = {
        active = false,
        deployment_serial = recall_serial,
        is_zoe = true,
        reason = "poison_recall_test",
    }
    native_target:on_zoe_lifecycle_changing(recall_event)
    assert_equal(poison_calls, 0,
        "recall pre-cleanup makes zero UObject calls")
    assert_equal(salvo.record, nil, "recall drops salvo record")
    assert_equal(salvo.protection, nil, "recall drops salvo leases")
    assert_equal(dodge.record, nil, "recall drops dodge record")
    assert_equal(dodge.bullet_collision_snapshot, nil,
        "recall drops collision component wrappers")
    assert_equal(native_target.context, nil,
        "recall drops native target context")
    assert_equal(root.combat_observer.last_context, nil,
        "recall drops combat observer context")
    assert_equal(root.combat_observer.native_candidate, nil,
        "recall drops native target candidate")
    assert_equal(root.combat.selected_target_object, nil,
        "recall drops selected target UObject")
    local retired_target_epoch = root.combat.target_epoch
    native_target:on_zoe_lifecycle_event(recall_event)
    root.actions:cancel_stale_lifetime_actions(
        "simulated_native_lifecycle_after"
    )
    assert_equal(root.combat.target_epoch, retired_target_epoch,
        "recall after-listener is an idempotent no-op")
    assert_equal(poison_calls, 0,
        "recall after-listener never revisits retired wrappers")
    assert_equal(late_salvo(), nil,
        "old salvo callback is a scalar-token no-op")
    assert_equal(late_dodge(), nil,
        "old dodge callback is a scalar-token no-op")
    assert_equal(late_grenade(), nil,
        "old grenade callback is a scalar-token no-op")
    assert_equal(late_watchdog(), nil,
        "old melee watchdog is a scalar-token no-op")
    local late_salvo_observation = salvo:observe({ zoe_actor = poison })
    assert_true(late_salvo_observation.ok
            and late_salvo_observation.value == false,
        "late salvo observation is rejected by the scalar deployment fence")
    assert_equal(root.missile_salvo_actor, nil,
        "late salvo observation cannot recache the recalled actor")
    assert_equal(poison_calls, 0,
        "late recalled callbacks make zero UObject calls")
end

assert_true(root:teardown("native_target_test").ok, "teardown")
assert_equal(mock:count(mock.hooks), 1,
    "only the process-lifetime shot bridge survives teardown")
assert_equal(mock:count(mock.delayed), 0, "all delayed actions removed")

local lazy_api, lazy_mock = Mock.new({
    native_target_boundary_loaded = false,
})
local lazy_started = Bootstrap.start({
    api = lazy_api,
    environment = {},
    sink = function() end,
})
assert_true(lazy_started.ok, "lazy boundary startup")
for _, boundary in ipairs(Mock.BOUNDARIES) do
    assert_equal(
        lazy_mock.hooks[boundary.path],
        nil,
        "boundary initially absent: " .. boundary.route
    )
end
lazy_mock.native_target_boundary_loaded = true
local lazy_handle = lazy_mock:current_action()
assert_true(lazy_handle ~= nil, "lazy observer action")
assert_true(lazy_mock:invoke(lazy_handle).ok, "lazy observer tick")
for _, boundary in ipairs(Mock.BOUNDARIES) do
    assert_true(
        lazy_mock.hooks[boundary.path] ~= nil,
        "boundary registered later: " .. boundary.route
    )
end
assert_true(lazy_started.value:teardown("lazy_boundary_test").ok,
    "lazy teardown")
assert_equal(lazy_mock:count(lazy_mock.hooks), 1,
    "only the process-lifetime shot bridge survives lazy teardown")
assert_equal(lazy_mock:count(lazy_mock.delayed), 0, "lazy timers removed")

local transient_api, transient_mock = Mock.new({
    native_target_hook_failures_remaining = 3,
})
local transient_started = Bootstrap.start({
    api = transient_api,
    environment = {},
    sink = function() end,
})
assert_true(
    transient_started.ok,
    "transient UFunction Func=0 does not abort startup"
)
for _, boundary in ipairs(Mock.BOUNDARIES) do
    assert_equal(
        transient_mock.hooks[boundary.path],
        nil,
        "transient boundary initially waits: " .. boundary.route
    )
end
local transient_handle = transient_mock:current_action()
assert_true(transient_handle ~= nil, "transient retry observer action")
assert_true(
    transient_mock:invoke(transient_handle).ok,
    "transient retry observer tick"
)
for _, boundary in ipairs(Mock.BOUNDARIES) do
    assert_true(
        transient_mock.hooks[boundary.path] ~= nil,
        "transient boundary registered later: " .. boundary.route
    )
end
assert_true(transient_started.value:teardown("transient_boundary_test").ok,
    "transient teardown")
assert_equal(transient_mock:count(transient_mock.hooks), 1,
    "only the process-lifetime shot bridge survives transient teardown")
assert_equal(transient_mock:count(transient_mock.delayed), 0,
    "transient timers removed")

-- 교전 게이트: 표적의 hate 최고 대상이 우리를 향하거나 조이의 hate 가
-- 그 표적을 향할 때만 수락한다. hate 를 읽을 수 없으면 정상 전투를 막지
-- 않도록 통과하고, 중립 거부는 AttackForEnemy pre 파라미터를 비운다.
do
    local observer = root.native_target_observer
    local function combat_actor(name, hate_target)
        local hate = {
            GetAddress = function() return name .. "_hate" end,
            IsValid = function() return true end,
            FindMostHateTarget = function() return hate_target end,
        }
        local controller = {
            GetAddress = function() return name .. "_controller" end,
            IsValid = function() return true end,
            GetHateSystem = function() return hate end,
        }
        return {
            GetAddress = function() return name end,
            IsValid = function() return true end,
            GetController = function() return controller end,
        }
    end
    local trainer = combat_actor("gate_trainer", nil)
    local zoe_idle = combat_actor("gate_zoe", nil)
    local ctx = { zoe_actor = zoe_idle, trainer = trainer }

    local aggro = combat_actor("gate_aggro_pal", trainer)
    local accepted, reason = observer:target_in_combat_with_us(aggro, ctx)
    assert_true(accepted, "a pal whose top hate is the trainer is in combat")
    assert_equal(reason, "target_hates_us",
        "the trainer-directed hate is the accepting reason")

    local zoe_directed = combat_actor("gate_zoe_hater", zoe_idle)
    accepted, reason = observer:target_in_combat_with_us(zoe_directed, ctx)
    assert_true(accepted, "a pal whose top hate is Zoe is in combat")

    local prey = combat_actor("gate_prey", nil)
    local zoe_fighting = combat_actor("gate_zoe_fighting", prey)
    accepted, reason = observer:target_in_combat_with_us(
        prey, { zoe_actor = zoe_fighting, trainer = trainer })
    assert_true(accepted, "a pal Zoe already hates stays engaged")
    assert_equal(reason, "zoe_hates_target",
        "Zoe-side hate is the accepting reason")

    local neutral = combat_actor("gate_neutral", nil)
    accepted, reason = observer:target_in_combat_with_us(neutral, ctx)
    assert_equal(accepted, false,
        "a readable pal with no hate anywhere is neutral")
    assert_equal(reason, "no_active_hate",
        "the neutral rejection names the empty hate")

    local bystander = combat_actor("gate_bystander",
        combat_actor("gate_other_pal", nil))
    accepted, reason = observer:target_in_combat_with_us(bystander, ctx)
    assert_equal(accepted, false,
        "a pal fighting someone else is not our combatant")
    assert_equal(reason, "hate_elsewhere",
        "the bystander rejection names the foreign hate")

    local opaque = {
        GetAddress = function() return "gate_opaque" end,
        IsValid = function() return true end,
    }
    accepted, reason = observer:target_in_combat_with_us(
        opaque, { zoe_actor = opaque, trainer = trainer })
    assert_true(accepted,
        "an unreadable hate system fails open and never blocks combat")
    assert_equal(reason, "hate_unreadable",
        "the fail-open path is named for diagnostics")

    local set_calls = 0
    local target_value = {
        GetAddress = function() return "gate_neutral_reject" end,
        IsValid = function() return true end,
        set = function()
            set_calls = set_calls + 1
        end,
    }
    local before = root.missile_salvo.neutral_target_rejections or 0
    observer:reject_neutral_target(
        target_value,
        "salvo_first_shot",
        "no_active_hate"
    )
    assert_equal(root.missile_salvo.neutral_target_rejections, before + 1,
        "a neutral rejection is counted")
    assert_equal(set_calls, 0,
        "a rejection is observe-only and never writes a hook parameter")
end

-- 살보 정지 lease: 첫 발사 직전(예약 경로)이 조이 controller 의
-- ActionsComp Tick 을 소유 규칙대로 멈추고(켜져 있던 것만), 해제가
-- 다른 복구보다 먼저 되돌린다. 잔여 속도는 StopMovementImmediately
-- 한 번으로 지운다. 획득이 acquire_protection(훅 스택 안에서 동기
-- 실행될 수 있음)에 있지 않은 것 자체가 크래시 대응 계약이다.
do
    local MissileSalvo = require("zsf.combat.missile_salvo")
    local SalvoStillness = require("zsf.combat.salvo_stillness")
    local ue = root.native_target_observer.ue
    local logger = { emit = function() end, result = function() end }
    local salvo = MissileSalvo.new(root, ue, logger, function() return now end)
    local calls = {}
    local tick_enabled = true
    local actions_comp = {
        GetAddress = function() return "salvo_actions_comp" end,
        IsValid = function() return true end,
        IsComponentTickEnabled = function() return tick_enabled end,
        SetComponentTickEnabled = function(_, enabled)
            tick_enabled = enabled
            calls[#calls + 1] = "actions_tick_" .. tostring(enabled)
        end,
    }
    local controller = {
        GetAddress = function() return "salvo_controller" end,
        IsValid = function() return true end,
        ActionsComp = actions_comp,
    }
    local movement = {
        GetAddress = function() return "salvo_movement" end,
        IsValid = function() return true end,
        SetBlowVelocityDisableFlag = function(_, _, enabled)
            calls[#calls + 1] = "blow_" .. tostring(enabled)
        end,
        SetLeanBackDisableFlag = function() end,
        StopMovementImmediately = function()
            calls[#calls + 1] = "stop_movement"
        end,
    }
    local zoe = {
        GetAddress = function() return "salvo_zoe" end,
        IsValid = function() return true end,
        GetCharacterMovement = function() return movement end,
        GetController = function() return controller end,
    }
    root.zoe.context_authorized = true
    root.zoe.context_quarantined = false

    -- acquire_protection 은 더 이상 정지 lease 를 만들지 않는다.
    salvo:acquire_protection(zoe)
    assert_equal(tick_enabled, true,
        "the protection acquire never touches the ActionsComp tick")
    assert_true(salvo.protection.stillness == nil,
        "the hook-reachable acquire path owns no stillness lease")

    -- 첫 발사 직전 경로가 소유한다.
    local lease = SalvoStillness.acquire(ue, zoe, movement)
    assert_true(lease ~= nil, "an enabled tick is owned by the lease")
    assert_equal(tick_enabled, false,
        "the lease suspends the enabled ActionsComp tick")
    local stopped = false
    for _, entry in ipairs(calls) do
        if entry == "stop_movement" then
            stopped = true
        end
    end
    assert_true(stopped, "residual velocity is cleared once at acquire")
    salvo.protection.stillness = lease

    calls = {}
    salvo:release_protection()
    assert_equal(tick_enabled, true,
        "the release returns the ActionsComp tick to the stock AI")
    assert_equal(calls[1], "actions_tick_true",
        "the stillness lease is restored before the other releases")

    -- 이미 꺼져 있던 Tick(예: 헬기 lease)은 소유하지 않는다.
    tick_enabled = false
    assert_true(SalvoStillness.acquire(ue, zoe, nil) == nil,
        "an already-disabled tick is never owned")
    assert_equal(SalvoStillness.release(ue, nil), false,
        "an unowned lease is never restored")
    assert_equal(tick_enabled, false,
        "an unowned tick is never re-enabled by the release")

    -- 해제 검증·수리: lease 대상이 무효화돼 복구가 현재 컴포넌트에 닿지
    -- 못하면(실게임: 해제 후에도 tick=false 로 떨며 정지) 소유했던 창에
    -- 한해 현재 컴포넌트를 직접 되살린다. 외부 소유(헬기)면 무접촉.
    tick_enabled = false
    local dead_comp = {
        GetAddress = function() return "dead_actions_comp" end,
        IsValid = function() return false end,
    }
    local restored, repaired = SalvoStillness.release_and_repair(
        ue, { actions_comp = dead_comp }, zoe, false)
    assert_equal(restored, false,
        "a dead lease target cannot be restored directly")
    assert_equal(repaired, true,
        "the repair revives the current component's disabled tick")
    assert_equal(tick_enabled, true,
        "the current ActionsComp tick is running again after repair")

    tick_enabled = false
    restored, repaired = SalvoStillness.release_and_repair(
        ue, { actions_comp = dead_comp }, zoe, true)
    assert_equal(repaired, false,
        "a helicopter-owned stillness is never repaired over")
    assert_equal(tick_enabled, false,
        "the external owner keeps the tick suspended")

    restored, repaired = SalvoStillness.release_and_repair(
        ue, nil, zoe, false)
    assert_equal(repaired, false,
        "an unowned window never repairs anything")
end

io.write(
    "P2_NATIVE_TARGET_OBSERVER_TEST PASS action_owner_filter=true ",
    "controller_owner_filter=true friendly_filter=true boundaries=3 ",
    "opening_target_reserved_without_weapon_mutation=true ",
    "equipped_salvo_shots=4 weapon_mutations=paired missile_cooldown=15 ",
    "quiet_gate_release_first=true first_shot_target_retained=true ",
    "lazy_registration=true transient_func_zero_retry=true ",
    "neutral_target_gate=true salvo_hold_still_lease=true ",
    "surviving_hooks=shot_bridge_only final_timers=0\n"
)
