package.path = "./?.lua;./?/init.lua;" .. package.path

-- E2 검증(0.7): 살보 창 동안 패키지 런처가 게임 장착 파이프라인으로
-- 실장착되고, 트리거 1회로 4연발이 관측되며, 복귀 꼬리(소총 재생성 ->
-- 재바인드 검증 -> 재점화)가 모든 종단에서 실행됨을 전체 스택으로
-- 증명한다. 무기 변이는 살보 창 안에서만, 짝을 맞춰 일어난다.
local Bootstrap = require("zsf.bootstrap")
local Mock = require("tests.mocks.native_target_runtime_mock")

local EQUIP_STEP_KEY = "missile_salvo:equip_step"
local RESTORE_STEP_KEY = "missile_salvo:restore_step"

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
local logs = {}
local api, mock = Mock.new({
    combat = {
        candidate_sources = { zoe_native_action = true },
        target_present = false,
    },
    distance_m = 250,
    weapon = {
        generate_immediately = true,
        generation_native_equips = true,
    },
})
local started = Bootstrap.start({
    api = api,
    clock = function() return now end,
    environment = {},
    sink = function(line) logs[#logs + 1] = line end,
})
assert_true(started.ok, "runtime starts")
local root = started.value

local function contains_log(needle)
    for _, line in ipairs(logs) do
        if line:find(needle, 1, true) then
            return true
        end
    end
    return false
end

local function count_log(needle)
    local count = 0
    for _, line in ipairs(logs) do
        if line:find(needle, 1, true) then
            count = count + 1
        end
    end
    return count
end

local function invoke(key)
    local entry = root.actions.entries[key]
    assert_true(entry ~= nil, "missing action: " .. tostring(key))
    assert_true(mock:invoke(entry.handle).ok, "action failed: " .. tostring(key))
end

local function weapon_class_of(weapon)
    local class = weapon:GetClass()
    return tostring(class:GetFullName())
end

for _ = 1, 6 do
    invoke(root.observation_key)
    if root.zoe.state == "PARTY_ZOE_DEPLOYED" then
        break
    end
end
assert_equal(root.zoe.state, "PARTY_ZOE_DEPLOYED", "Zoe deployment")

-- 첫 적대 관측은 5초 정착만 시작한다(사용자 지정: 소환 직후엔 소총
-- 교전이 먼저, 첫 살보는 5초 뒤).
mock:set_target_present(true)
mock:invoke_native_target("otomo_controller.AttackForEnemy")
-- 예약은 훅 밖 0ms 액션으로 이관되었다(훅 안 hate 판독 금지 교리).
-- 훅 자체는 예약 액션만 남긴다.
assert_true(root.missile_salvo.missile_ready_at == 0,
    "the hook itself must not run the reserve path")
invoke("zsf_native_target_reserve")
assert_equal(root.missile_salvo.state, "IDLE",
    "first hostile observation must only arm the settle delay")
assert_true(root.missile_salvo.missile_ready_at > now,
    "the settle delay was not started")
assert_true(root.missile_salvo.missile_ready_at - now <= 5,
    "the first-hostile settle must be at most five seconds")
assert_true(contains_log("FIRST_HOSTILE_SETTLE"),
    "the settle delay must be attributed as FIRST_HOSTILE_SETTLE")
assert_equal(mock.weapon_generation_requests, 0,
    "no weapon mutation may run before the salvo window")

-- 정착 경과 후의 관찰이 살보를 무장한다. 무기 변이는 아직 없다(예약
-- 콜백으로 미뤄진다 - 훅 안 변이 금지).
now = now + 6
local reserved = root:observe_weapon_service(
    root.observation_context,
    "test_settle_elapsed"
)
assert_true(reserved.ok, "salvo reservation observation")
assert_true(root.missile_salvo.action_id ~= nil, "salvo reservation")
assert_true(contains_log("event=missile_salvo_start"),
    "salvo_start invariant log missing")
assert_true(contains_log("firing_route=EQUIPPED_SALVO_WINDOW"),
    "the equipped-window route must be declared")
assert_equal(mock.weapon_generation_requests, 0,
    "arming must not mutate weapons synchronously")
local start_rifle_class = weapon_class_of(mock.shooter_weapon)

-- 장착 사슬 실행: 조용 게이트 -> 생성 -> 장착 -> 검증 -> 트리거.
-- 모의 무기 BP 는 트리거 1회에 4발을 즉시 발사한다(쿡드 BP 모사).
invoke(EQUIP_STEP_KEY)
assert_true(contains_log("event=missile_salvo_registration"),
    "the generator map registration must be logged")
assert_true(mock.weapon_map_add_calls >= 2,
    "both generator weapon maps must be patched")
local map_entry = mock.objects.generator.WeaponIDMap:Find(14)
assert_true(map_entry ~= nil
        and map_entry:ToString() == "ZoeMultiGuidedMissileLauncher_NPC",
    "the launcher item must be patched into the weapon map")
assert_true(contains_log("event=missile_salvo_equipped"),
    "equip verification must be logged")
assert_true(contains_log("event=missile_salvo_triggered"),
    "the single trigger must be logged")
assert_equal(mock.missile_pull_requests, 1,
    "exactly one trigger pull per salvo")
assert_equal(root.missile_salvo.shots_fired_total, 4,
    "the packaged burst must be observed as four shots")
assert_equal(count_log("event=missile_salvo_shot"), 4,
    "every observed shot must be logged")
assert_equal(root.missile_salvo.last_terminal, "COMPLETED",
    "salvo completion terminal")
assert_true(mock.missile_release_requests >= 1,
    "the trigger must be released at the terminal")
assert_equal(mock.weapon_generation_requests, 2,
    "mutations stay paired: one launcher generate + one rifle regeneration")
assert_equal(mock.weapon_change_requests, 1,
    "exactly one explicit weapon change into the launcher")
assert_equal(mock.weapon_equip_requests, 1,
    "exactly one explicit equip dispatch")

-- 복귀 검증: 재바인드 폴링이 소총 클래스를 확인하고 창을 닫는다.
-- 고아 틱 계약(0.8.32): 네이티브 리액션이 꺼둔 ActionsComp 틱 위에서
-- 복원 AllCancel 이 리액션을 죽이면, 죽인 쪽이 틱 복구 의무를 승계해야
-- 한다(2026-08-20 동결 정지 재발 방지).
local zoe_ai_component = mock.zoe_controller:GetAIActionComponent()
zoe_ai_component.tick_enabled = false
invoke(RESTORE_STEP_KEY)
assert_equal(zoe_ai_component.tick_enabled, true,
    "the restore's AllCancel must re-enable the orphaned ActionsComp tick")
assert_true(contains_log("zoe_ai_tick_reenabled"),
    "the tick succession duty must be logged")
assert_equal(weapon_class_of(mock.shooter_weapon), start_rifle_class,
    "the shooter must rebind to the rifle class after the salvo")
assert_true(mock.objects.generator.WeaponActorBP == mock.shooter_weapon,
    "the generator pointer returns to the reattached rifle - otherwise "
        .. "native default equip re-draws the launcher on re-engagement")
assert_true(contains_log("ai_actions_restarted=true"),
    "the restore tail rebuilds the AI action tree so the weapon handle "
        .. "rebinds to the regenerated rifle")
assert_true(contains_log("rifle_class_stable=true"),
    "the finish log must certify rifle class stability")
assert_true(contains_log("restore_mode=verified"),
    "the restore must complete through verification")
assert_true(contains_log("status=COMPLETED"),
    "the finish log must carry the completion status")
assert_true(mock.native_attack_requests >= 1,
    "the restore tail must re-engage the native attack chain")
assert_equal(root.missile_salvo.record, nil, "record retired")
assert_equal(root.missile_salvo_service:is_protection_window(), false,
    "the protection window must close with the restore")
assert_true(contains_log("pose_override_verified=true"),
    "acquire must verify the weapon-type override readback")
assert_true(contains_log("pose_override_reset=true"),
    "release must reset the weapon-type override")
assert_true(mock.override_weapon_type_sets >= 1,
    "the salvo must own the weapon-type override")
assert_equal(mock.override_weapon_type_sets, mock.override_weapon_type_resets,
    "override set/reset must pair")
assert_equal(mock.objects.shooter.OverrideWeaponType, 0,
    "the override must be cleared after restore")
assert_true(contains_log("missile_salvo_trigger_released"),
    "every terminal must run the pull/release pair")
assert_true(contains_log("shooter_released=true"),
    "the shooter-level trigger release must succeed, not just the weapon")
assert_equal(mock.objects.shooter.bIsShooting, false,
    "the shooter must not be left firing after the salvo retires")
assert_equal(mock.salvo_movement_flags["blow:ZSFMissileSalvo"], false,
    "blow velocity must be restored")
assert_equal(mock.objects.ai_damage_reaction.IsIgnoreDamageRolling, false,
    "damage rolling must be restored")
assert_equal(
    mock.objects.parameter_component.AdditionalEnemyReceiveDamageRate,
    1.0,
    "received damage rate must be restored"
)
assert_true(root.missile_salvo.missile_ready_at > now,
    "post-salvo cooldown was not started")
root:observe_weapon_service(root.observation_context, "test_cooldown_active")
assert_equal(root.missile_salvo.action_id, nil,
    "cooldown must reject a new reservation")

-- 두 번째 살보: 구르기 중 트리거 유예 -> 종료 후 완주.
now = now + 16
root:observe_weapon_service(root.observation_context, "test_second_salvo")
assert_true(root.missile_salvo.action_id ~= nil, "second salvo armed")
local dodge_service = root.dodge_counter_service
local original_is_rolling = dodge_service.is_rolling
dodge_service.is_rolling = function() return true end
invoke(EQUIP_STEP_KEY)
assert_equal(mock.missile_pull_requests, 1,
    "no trigger may fire while a dodge roll is active")
local deferred = root.actions.entries[EQUIP_STEP_KEY]
assert_true(deferred ~= nil and deferred.delay_ms == 150,
    "the trigger is deferred on the 150ms dodge slice")
dodge_service.is_rolling = original_is_rolling
invoke(EQUIP_STEP_KEY)
assert_equal(mock.missile_pull_requests, 2,
    "the deferred trigger fires after the roll ends")
assert_equal(root.missile_salvo.shots_fired_total, 8,
    "the second burst completes")
invoke(RESTORE_STEP_KEY)
assert_equal(weapon_class_of(mock.shooter_weapon), start_rifle_class,
    "the rifle returns after the second salvo")

-- 세 번째: 무장 직후(장착 전) 헬기 회수 - 동기 최선 복귀, 재점화 없음.
now = now + 16
root:observe_weapon_service(root.observation_context, "test_third_salvo")
assert_true(root.missile_salvo.action_id ~= nil, "third salvo armed")
local attacks_before_quiesce = mock.native_attack_requests
local quiesced = root.missile_salvo_service:quiesce_for_helicopter(
    "test_helicopter_session"
)
assert_true(quiesced.ok ~= nil, "helicopter quiesce returns")
assert_equal(root.missile_salvo.record, nil, "salvo retired by quiesce")
assert_equal(root.missile_salvo.last_terminal, "CANCELLED",
    "quiesce cancellation terminal")
assert_true(contains_log("restore_mode=quiesced"),
    "quiesce must run the synchronous restore tail")
assert_equal(mock.native_attack_requests, attacks_before_quiesce,
    "quiesce must not fire the re-engagement nudge")
assert_equal(weapon_class_of(mock.shooter_weapon), start_rifle_class,
    "quiesce restores the rifle synchronously")
assert_equal(mock.missile_pull_requests, 2,
    "an unequipped salvo must not pull the trigger")

assert_true(root:teardown("actual_missile_salvo_test").ok,
    "salvo runtime teardown")

print(
    "P2_ACTUAL_MISSILE_SALVO_TEST PASS "
        .. "bursts=2 shots=8 weapon_mutations=paired "
        .. "firing_route=equipped_salvo_window"
)
