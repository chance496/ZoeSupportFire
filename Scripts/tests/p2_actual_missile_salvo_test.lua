package.path = "./?.lua;./?/init.lua;" .. package.path

-- E2 검증(0.7): 살보 창 동안 패키지 런처가 게임 장착 파이프라인으로
-- 실장착되고, Lua가 확인된 실제 발사마다 다음 1발을 예약해 정확히
-- 4발을 완성하며, 복귀 꼬리(소총 재생성 ->
-- 재바인드 검증 -> 재점화)가 모든 종단에서 실행됨을 전체 스택으로
-- 증명한다. 무기 변이는 살보 창 안에서만, 짝을 맞춰 일어난다.
local Bootstrap = require("zsf.bootstrap")
local Mock = require("tests.mocks.native_target_runtime_mock")

local EQUIP_STEP_KEY = "missile_salvo:equip_step"
local RESTORE_STEP_KEY = "missile_salvo:restore_step"
local NEXT_PULSE_KEY = "missile_salvo:next_pulse"
local SHOT_TIMEOUT_KEY = "missile_salvo:shot_timeout"
local BURST_TERMINAL_KEY = "missile_salvo:burst_terminal"
local BURST_WATCHDOG_KEY = "missile_salvo:burst_watchdog"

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
    -- Shipping PalShooter can acknowledge ReleaseTrigger while leaving its
    -- independent bIsShooting latch set. ChangeIsShooting must clear it.
    release_trigger_leaves_shooting = true,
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

local function invoke_next_pulse()
    local entry = root.actions.entries[NEXT_PULSE_KEY]
    assert_true(entry ~= nil, "missing action: " .. NEXT_PULSE_KEY)
    assert_equal(entry.delay_ms, 500,
        "the next pulse waits 500ms after an actual confirmation")
    assert_true(mock:invoke(entry.handle).ok,
        "action failed: " .. NEXT_PULSE_KEY)
end

-- The launcher is held up for a moment first: the game would refuse a pull
-- during the weapon change, and a refused pull costs a retry.
local function invoke_first_pulse()
    local entry = root.actions.entries[NEXT_PULSE_KEY]
    assert_true(entry ~= nil, "the first pulse is scheduled")
    assert_equal(entry.delay_ms, 450, "the raised launcher is seen before it fires")
    assert_true(root.actions.entries[SHOT_TIMEOUT_KEY] == nil,
        "nothing waits for a shot that was not asked for yet")
    invoke(NEXT_PULSE_KEY)
end

local function complete_confirmed_salvo()
    for _ = 1, 3 do
        assert_equal(mock.zoe_controller:GetAIActionComponent().tick_enabled,
            false, "her AI stays paused: it would turn her away between the shots")
        assert_equal(mock.objects.zoe_movement:IsMoveDisabled(), true,
            "movement stays held between confirmed shots")
        assert_true(root.actions.entries[SHOT_TIMEOUT_KEY] == nil,
            "a synchronous confirmation cancels its 450ms timeout")
        invoke_next_pulse()
    end
    local terminal = root.actions.entries[BURST_TERMINAL_KEY]
    assert_true(terminal ~= nil,
        "the fourth actual shot defers terminal mutation out of the hook")
    assert_equal(terminal.delay_ms, 0,
        "the deferred terminal runs at the next game-thread boundary")
    assert_true(root.actions.entries[RESTORE_STEP_KEY] == nil,
        "rifle restoration is not dispatched inside OnShootBullet")
    invoke(BURST_TERMINAL_KEY)
end

local function weapons_on_zoe()
    local count = 0
    for _, weapon in ipairs(mock.weapons) do
        count = count + (weapon.destroyed and 0 or 1)
    end
    return count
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
local first_rifle = mock.shooter_weapon

-- 장착 사슬 실행: 조용 게이트 -> 생성 -> 장착 -> 검증 -> 첫 펄스.
-- 모의 쿡드 BP는 OnPullTrigger 1회에 부모 발사 1회만 수행하고, 이후
-- 펄스는 실제 OnShootBullet 확인 뒤 500ms 간격으로 Lua가 소유한다.
mock.objects.shooter.bIsShooting = true
mock.owner_action_busy = true
local quiet_change_before = mock.change_is_shooting_requests
invoke(EQUIP_STEP_KEY)
assert_equal(mock.owner_action_preempt_requests, 1,
    "her own shooting is ended first")
assert_equal(mock.weapon_generation_requests, 0,
    "while the rifle is still in her hand")
assert_equal(mock.objects.shooter.bIsShooting, false,
    "the quiet gate clears bIsShooting even when ReleaseTrigger succeeds")
assert_true(mock.change_is_shooting_requests > quiet_change_before,
    "the quiet gate pairs ReleaseTrigger with ChangeIsShooting")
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
    "the start of the firing window must be logged")
assert_equal(mock.missile_pull_requests, 0,
    "no trigger pull together with the weapon change")
invoke_first_pulse()
assert_equal(mock.missile_pull_requests, 1,
    "the cooked child performs one actual shot per trigger pulse")
assert_equal(root.missile_salvo.shots_fired_total, 1,
    "the first pulse confirms exactly one actual shot")
assert_equal(mock.salvo_movement_flags["move:ZSFMissileSalvo"], true,
    "the first actual shot owns a salvo-only movement hold")
local first_launcher = mock.shooter_weapon
local whole_deadline = root.actions.entries[BURST_WATCHDOG_KEY]
assert_true(whole_deadline ~= nil,
    "the whole-salvo deadline remains armed between shots")
assert_equal(whole_deadline.delay_ms, 5000,
    "the whole-salvo deadline is five seconds")
assert_equal(first_launcher.SalvoShotsFired_Zoe, 1,
    "launcher telemetry follows the first actual confirmation")
assert_equal(first_launcher.SalvoRemaining_Zoe, 3,
    "launcher telemetry reports three confirmed shots remaining")
complete_confirmed_salvo()
assert_equal(mock.missile_pull_requests, 4,
    "four independently scheduled trigger pulses complete the salvo")
assert_equal(root.missile_salvo.shots_fired_total, 4,
    "four actual confirmations are required for completion")
assert_equal(count_log("event=missile_salvo_shot"), 4,
    "every observed shot must be logged")
for index = 1, 4 do
    assert_equal(mock.missiles[index].WeaponDamage, 1600,
        "every missile gets the damage of the option, not the launcher's 500")
end
assert_equal(count_log("event=missile_salvo_motion"), 4,
    "motion diagnostics have exactly one sample per actual confirmation")
assert_equal(root.missile_salvo.last_terminal, "COMPLETED",
    "salvo completion terminal")
assert_equal(mock.missile_cooldown_reset_requests, 4,
    "every pulse resets the inherited launcher cooldown first")
assert_equal(first_launcher.SalvoShotsFired_Zoe, 4,
    "terminal telemetry records exactly four confirmed shots")
assert_equal(first_launcher.SalvoRemaining_Zoe, 0,
    "terminal telemetry has no unconfirmed shots remaining")
assert_equal(first_launcher.bSalvoFailed_Zoe, false,
    "a four-confirmation salvo is not marked failed")
assert_true(mock.missile_release_requests >= 1,
    "the trigger must be released at the terminal")
assert_equal(mock.weapon_generation_requests, 2,
    "mutations stay paired: one launcher generate + one rifle regeneration")
assert_equal(mock.weapon_change_requests, 1,
    "exactly one explicit weapon change into the launcher")
assert_equal(mock.weapon_equip_requests, 1,
    "exactly one explicit equip dispatch")

-- 복귀 검증: 재바인드 폴링이 소총 클래스를 확인하고 창을 닫는다.
local zoe_ai_component = mock.zoe_controller:GetAIActionComponent()
assert_equal(zoe_ai_component.tick_enabled, false,
    "her AI waits until the rifle is back in her hand")
assert_equal(mock.salvo_movement_flags["small_hit:ZSFMissileSalvo"], true,
    "small hits do not break her firing pose")
invoke(RESTORE_STEP_KEY)
assert_equal(mock.objects.zoe_movement:IsMoveDisabled(), false,
    "the completed four-shot salvo restores normal movement")
assert_equal(zoe_ai_component.tick_enabled, true, "then it runs again")
assert_equal(mock.ai_all_cancel_requests or 0, 0,
    "and goes on by itself: its fight was never ended")
assert_equal(mock.native_attack_requests, 0,
    "nor does anybody tell her to attack again")
assert_equal(weapon_class_of(mock.shooter_weapon), start_rifle_class,
    "the shooter must rebind to the rifle class after the salvo")
-- GenerateWeapn leaves the weapon before it on her. The missiles of this salvo belong to the
-- launcher and may still fly: both used weapons go at the next salvo, not now.
assert_true(first_launcher.destroyed ~= true and first_rifle.destroyed ~= true,
    "nothing is taken away while missiles may be on their way")
assert_equal(weapons_on_zoe(), 3, "the rifle in use, the used rifle and the launcher")
assert_true(mock.objects.generator.WeaponActorBP == mock.shooter_weapon,
    "the generator pointer returns to the reattached rifle - otherwise "
        .. "native default equip re-draws the launcher on re-engagement")
assert_true(contains_log("rifle_class_stable=true"),
    "the finish log must certify rifle class stability")
assert_true(contains_log("restore_mode=verified"),
    "the restore must complete through verification")
assert_true(contains_log("status=COMPLETED"),
    "the finish log must carry the completion status")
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
assert_true(contains_log("shooter_state_reset=true"),
    "the terminal must independently reset the PalShooter latch")
assert_equal(mock.objects.shooter.bIsShooting, false,
    "the shooter must not be left firing after the salvo retires")
assert_equal(mock.salvo_movement_flags["blow:ZSFMissileSalvo"], false,
    "blow velocity must be restored")
assert_equal(mock.salvo_movement_flags["small_hit:ZSFMissileSalvo"], false,
    "after the salvo small hits move her again")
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
local restored_rifle = mock.shooter_weapon
now = now + 16
root:observe_weapon_service(root.observation_context, "test_second_salvo")
assert_true(root.missile_salvo.action_id ~= nil, "second salvo armed")
local dodge_service = root.dodge_counter_service
local original_is_rolling = dodge_service.is_rolling
dodge_service.is_rolling = function() return true end
invoke(EQUIP_STEP_KEY)
assert_equal(mock.missile_pull_requests, 4,
    "no trigger may fire while a dodge roll is active")
local deferred = root.actions.entries[EQUIP_STEP_KEY]
assert_true(deferred ~= nil and deferred.delay_ms == 150,
    "the trigger is deferred on the 150ms dodge slice")
dodge_service.is_rolling = original_is_rolling
root.missile_salvo_service:set_missile_damage(3200)
invoke(EQUIP_STEP_KEY)
assert_true(first_launcher.destroyed and first_rifle.destroyed,
    "the next salvo takes the used weapons away")
assert_true(restored_rifle.destroyed ~= true, "but not the rifle that was just in use")
invoke_first_pulse()
assert_equal(mock.missile_pull_requests, 5,
    "the deferred first pulse fires after the roll ends")
complete_confirmed_salvo()
assert_equal(mock.missiles[5].WeaponDamage, 3200, "a changed option counts from the next missile on")
assert_equal(mock.missiles[8].WeaponDamage, 3200, "and for the whole salvo")
assert_equal(mock.missile_pull_requests, 8,
    "the second salvo also owns four independent pulses")
assert_equal(root.missile_salvo.shots_fired_total, 8,
    "the second salvo completes only after four more confirmations")
invoke(RESTORE_STEP_KEY)
assert_equal(weapon_class_of(mock.shooter_weapon), start_rifle_class,
    "the rifle returns after the second salvo")
assert_equal(weapons_on_zoe(), 3, "however many salvos: never more than three weapons")
assert_true(mock.shooter_weapon.destroyed ~= true, "the rifle in her hand stays")

-- 세 번째: 무장 직후(장착 전) 헬기 호출 - 소총이 그대로 손에 남고, 재점화 없음.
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
assert_true(contains_log("reason=test_helicopter_session"),
    "the end of the salvo tells its reason")
assert_equal(mock.native_attack_requests, attacks_before_quiesce,
    "quiesce must not fire the re-engagement nudge")
assert_equal(weapon_class_of(mock.shooter_weapon), start_rifle_class,
    "the rifle has never left her hand")
assert_equal(mock.missile_pull_requests, 8,
    "an unequipped salvo must not pull the trigger")

-- Knocked out, she lies where she fell for a few seconds. No salvo starts, and one that was about
-- to raise the launcher does not do so any more: it would stand her up.
do
    local health = mock.objects.parameter_component
    local alive = health.hp_value
    local function observe_after_the_cooldown(reason)
        now = now + 16
        return root:observe_weapon_service(root.observation_context, reason)
    end

    health.hp_value = 0
    observe_after_the_cooldown("test_knocked_out")
    assert_equal(root.missile_salvo.action_id, nil, "no salvo starts while she is knocked out")

    health.hp_value = alive
    observe_after_the_cooldown("test_recovered")
    assert_true(root.missile_salvo.action_id ~= nil, "she fires again once she is back")
    local weapons, pulls = #mock.weapons, mock.missile_pull_requests
    health.hp_value = 0
    invoke(EQUIP_STEP_KEY)
    assert_equal(root.missile_salvo.last_failure_reason, "zoe_knocked_out",
        "a salvo ends with her")
    assert_equal(#mock.weapons, weapons, "nothing is put into her hand")
    assert_equal(mock.missile_pull_requests, pulls, "nothing is fired")
    assert_equal(root.missile_salvo.record, nil, "and nothing is left over")
    health.hp_value = alive
end

-- 네 번째: 첫 발 직후 액터 세대가 교체되는 비정상 종단. 일반 복귀를
-- 실행할 수 없어도 늦은 펄스/확인 타이머/전체 제한/관측자와 Shooter의
-- 독립 bIsShooting 래치는 모두 즉시 반납해야 한다.
now = now + 16
root:observe_weapon_service(root.observation_context, "test_stale_generation")
assert_true(root.missile_salvo.action_id ~= nil,
    "stale-generation salvo armed")
invoke(EQUIP_STEP_KEY)
invoke_first_pulse()
assert_equal(mock.missile_pull_requests, 9,
    "stale-generation leg reaches one confirmed pulse")
assert_true(root.actions.entries[NEXT_PULSE_KEY] ~= nil,
    "stale-generation leg has a pending next pulse")
assert_true(root.actions.entries[BURST_WATCHDOG_KEY] ~= nil,
    "stale-generation leg has a whole-salvo deadline")
mock.objects.shooter.bIsShooting = true
local stale_change_before = mock.change_is_shooting_requests
local stale_attacks_before = mock.native_attack_requests
root:advance_actor_generation()
local stale = root.missile_salvo_service:observe(root.observation_context)
assert_true(stale.ok ~= nil, "stale-generation cleanup returns")
assert_equal(root.missile_salvo.record, nil,
    "stale-generation cleanup retires the record")
assert_equal(root.missile_salvo.last_terminal, "CANCELLED",
    "stale-generation cleanup is a cancellation")
assert_true(root.actions.entries[NEXT_PULSE_KEY] == nil,
    "stale-generation cleanup cancels the next pulse")
assert_true(root.actions.entries[SHOT_TIMEOUT_KEY] == nil,
    "stale-generation cleanup cancels shot confirmation")
assert_true(root.actions.entries[BURST_WATCHDOG_KEY] == nil,
    "stale-generation cleanup cancels the whole deadline")
assert_equal(mock.objects.shooter.bIsShooting, false,
    "stale-generation cleanup clears the independent shooter latch")
assert_true(mock.change_is_shooting_requests > stale_change_before,
    "stale-generation cleanup calls ChangeIsShooting")
assert_equal(mock.native_attack_requests, stale_attacks_before,
    "stale-generation cleanup never re-engages the retired actor")
assert_equal(mock.salvo_movement_flags["move:ZSFMissileSalvo"], false,
    "stale-generation cleanup releases its own movement hold")

-- A recall/UNKNOWN edge keeps no protection wrapper and performs no native
-- restore.  The next confirmed context resolves only exact identities whose
-- values still equal this service's owned overrides.
local service = root.missile_salvo_service
local poison_reads = 0
local poison = setmetatable({}, {
    __index = function(_, member)
        poison_reads = poison_reads + 1
        error("retired missile protection read: " .. tostring(member))
    end,
})
mock.salvo_movement_flags["blow:ZSFMissileSalvo"] = true
mock.salvo_movement_flags["lean:ZSFMissileSalvo"] = true
mock.salvo_movement_flags["move:ZSFMissileSalvo"] = true
mock.salvo_movement_flags["move:ExternalOwner"] = true
mock.salvo_movement_flags["small_hit:ZSFMissileSalvo"] = true
mock.objects.zoe_damage_reaction.DisableLargeDown = true
mock.objects.ai_damage_reaction.IsIgnoreDamageRolling = true
mock.objects.parameter_component.AdditionalEnemyReceiveDamageRate = 0.50
mock.objects.shooter.OverrideWeaponType = 14
service.protection = {
    actor_address = tostring(root.zoe.actor_address),
    flag = poison,
    movement = poison,
    movement_address = tostring(mock.objects.zoe_movement:GetAddress()),
    blow_owned = true,
    lean_owned = true,
    move_owned = true,
    reaction = poison,
    reaction_address = tostring(
        mock.objects.zoe_damage_reaction:GetAddress()
    ),
    large_down_owned = true,
    large_down_original = false,
    small_hit_owned = true,
    ai_reaction = poison,
    ai_reaction_address = tostring(
        mock.objects.ai_damage_reaction:GetAddress()
    ),
    ignore_rolling_owned = true,
    ignore_rolling_original = false,
    parameter = poison,
    parameter_address = tostring(
        mock.objects.parameter_component:GetAddress()
    ),
    damage_rate_owned = true,
    damage_rate_original = 1.0,
    shooter = poison,
    shooter_address = tostring(mock.objects.shooter:GetAddress()),
    pose_override_owned = true,
}
assert_true(service:on_context_quarantined({
    reason = "test_missile_unknown",
}).ok, "missile context quarantine")
assert_equal(poison_reads, 0,
    "missile protection quarantine is scalar-only")
assert_equal(service.protection_dirty_lease.movement, nil,
    "missile dirty lease retains no movement wrapper")
assert_true(service:authorize_context(root.observation_context).ok,
    "fresh missile context authorization")
assert_equal(mock.salvo_movement_flags["blow:ZSFMissileSalvo"], false,
    "same movement keyed blow override is released")
assert_equal(mock.salvo_movement_flags["lean:ZSFMissileSalvo"], false,
    "same movement keyed lean override is released")
assert_equal(mock.salvo_movement_flags["move:ZSFMissileSalvo"], false,
    "same movement keyed move override is released")
assert_equal(mock.objects.zoe_movement:IsMoveDisabled(), true,
    "dirty repair preserves another owner's independent movement hold")
assert_equal(mock.objects.zoe_damage_reaction.DisableLargeDown, false,
    "same reaction override is restored")
assert_equal(mock.salvo_movement_flags["small_hit:ZSFMissileSalvo"], false,
    "small hits move her again after a recall in mid-salvo")
assert_equal(mock.objects.ai_damage_reaction.IsIgnoreDamageRolling, false,
    "same AI reaction override is restored")
assert_equal(
    mock.objects.parameter_component.AdditionalEnemyReceiveDamageRate,
    1.0,
    "same parameter override is restored"
)
assert_equal(mock.objects.shooter.OverrideWeaponType, 0,
    "same shooter pose override is reset")
assert_equal(service.protection_dirty_lease, nil,
    "missile dirty lease is single-use")

service.protection_dirty_lease = {
    actor_address = tostring(root.zoe.actor_address),
    parameter_address = tostring(
        mock.objects.parameter_component:GetAddress()
    ),
    damage_rate_owned = true,
    damage_rate_original = 1.0,
}
mock.objects.parameter_component.AdditionalEnemyReceiveDamageRate = 0.75
service:authorize_context(root.observation_context)
assert_equal(
    mock.objects.parameter_component.AdditionalEnemyReceiveDamageRate,
    0.75,
    "reused parameter with an externally changed value is not overwritten"
)
assert_equal(poison_reads, 0,
    "dirty protection repair never touches retired wrappers")

assert_true(root:teardown("actual_missile_salvo_test").ok,
    "salvo runtime teardown")

print(
    "P2_ACTUAL_MISSILE_SALVO_TEST PASS "
        .. "salvos=2 completed_pulses=8 stale_cleanup_pulses=1 "
        .. "weapon_mutations=paired "
        .. "firing_route=equipped_salvo_window"
)
