package.path = "./?.lua;./?/init.lua;" .. package.path

-- E1' 검증: 미사일 4발이 비장착 직접 생성(BULLET_CREATOR_SPAWN_UNEQUIPPED)
-- 으로 발사되고, 살보 전 구간에서 무기 시스템 변이가 정확히 0회임을
-- 전체 스택(부트스트랩 + 네이티브 표적 이벤트 + 비동기 콜백)으로 증명한다.
local Bootstrap = require("zsf.bootstrap")
local Mock = require("tests.mocks.native_target_runtime_mock")

local SHOT_KEY = "missile_salvo:next_shot"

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

local function invoke(key)
    local entry = root.actions.entries[key]
    assert_true(entry ~= nil, "missing action: " .. tostring(key))
    assert_true(mock:invoke(entry.handle).ok, "action failed: " .. tostring(key))
end

for _ = 1, 6 do
    invoke(root.observation_key)
    if root.zoe.state == "PARTY_ZOE_DEPLOYED" then
        break
    end
end
assert_equal(root.zoe.state, "PARTY_ZOE_DEPLOYED", "Zoe deployment")

-- 첫 적대 관측은 5초 정착만 시작한다(사용자 지정 0.6.16: 소환 직후엔
-- 소총 교전이 먼저, 첫 살보는 5초 뒤).
mock:set_target_present(true)
mock:invoke_native_target("otomo_controller.AttackForEnemy")
assert_equal(root.missile_salvo.state, "IDLE",
    "first hostile observation must only arm the settle delay")
assert_true(root.missile_salvo.missile_ready_at > now,
    "the settle delay was not started")
assert_true(root.missile_salvo.missile_ready_at - now <= 5,
    "the first-hostile settle must be at most five seconds")
assert_true(contains_log("FIRST_HOSTILE_SETTLE"),
    "the settle delay must be attributed as FIRST_HOSTILE_SETTLE")
assert_equal(root.actions.entries[SHOT_KEY], nil,
    "no shot may be scheduled during the settle delay")

-- 정착 경과 후의 관찰(쿨다운 wake -> observe 연쇄와 동일 경로)이
-- 살보를 예약한다.
now = now + 6
local reserved = root:observe_weapon_service(
    root.observation_context,
    "test_settle_elapsed"
)
assert_true(reserved.ok, "salvo reservation observation")
assert_true(root.missile_salvo.action_id ~= nil, "salvo reservation")
assert_true(contains_log("event=missile_salvo_start"),
    "salvo_start invariant log missing")
assert_equal(#mock.launcher_visual_components, 1,
    "the launcher visual is drawn at salvo start")
assert_equal(mock.launcher_visual_components[1].hidden, true,
    "the launcher stays holstered for the first beat")
assert_equal(mock.shooter_weapon.bHidden, true,
    "the rifle holsters as soon as the launcher is ready")
invoke("missile_salvo:launcher_reveal")
assert_equal(mock.launcher_visual_components[1].hidden, false,
    "the reveal beat shows the launcher")
assert_equal(mock.shoot_disable_flags["ZSFMissileSalvo"], true,
    "rifle fire must be serialized off while the launcher is held")
-- 게임 자체의 부착 무기 숨김 플래그도 함께 걸려야 한다(사격 중 소총
-- 재노출 방어 - 0.6.16 실게임 판정).
assert_equal(mock.attach_hide_flags["ZSFMissileSalvo"], true,
    "the stock attach-weapon hide flag must be set while the launcher is held")
-- 무기 타입 오버라이드(0.6.22 재개): 등장에서 정확히 1회, 미사일런처
-- 타입으로. 이것이 NPC 로켓병의 런처 조준·발사 기계장치를 켠다.
assert_equal(mock.override_weapon_type_sets, 1,
    "the weapon-type override must be written exactly once at reveal")
assert_equal(mock.last_override_weapon_type, 14,
    "the override must select the missile-launcher type")
assert_equal(mock.objects.shooter.OverrideWeaponType, 14,
    "the override must read back active")
-- 정착: 견착 조준 홀드가 항상 자세의 주인이다(네이티브 베이스의
-- 비조준 허리 운반 포즈를 덮는다 - 0.6.22 실게임 판정).
invoke("missile_salvo:aim_settle")
assert_equal(mock.montage_plays[2], mock.objects.hold_full_montage_asset,
    "the settle must force the approved shoulder-aim hold montage")

-- 살보 보호 창: 슈퍼아머(피격 반응 4종 잠금) + 피해 50% + 회피 양보.
assert_equal(mock.salvo_movement_flags["blow:ZSFMissileSalvo"], true,
    "blow velocity must be disabled during the salvo")
assert_equal(mock.salvo_movement_flags["lean:ZSFMissileSalvo"], true,
    "lean back must be disabled during the salvo")
assert_equal(mock.objects.zoe_damage_reaction.DisableLargeDown, true,
    "large down must be disabled during the salvo")
assert_equal(mock.objects.ai_damage_reaction.IsIgnoreDamageRolling, true,
    "damage rolling must be ignored during the salvo")
assert_equal(
    mock.objects.parameter_component.AdditionalEnemyReceiveDamageRate,
    0.5,
    "received damage must be halved during the salvo"
)
assert_equal(root.missile_salvo_service:is_protection_window(), true,
    "the protection window must be open while the launcher is held")
local dodge_yield = root.dodge_counter_service:handle_direct_hit(
    mock.objects.actor,
    "salvo-window-probe",
    { causer_address = "probe" },
    nil,
    {}
)
assert_equal(dodge_yield, false,
    "the dodge counter must yield to the salvo protection window")
assert_equal(root.dodge_counter.last_reason,
    "MISSILE_SALVO_PROTECTION_PASSTHROUGH",
    "the dodge yield must be attributed to the salvo window")

-- 4발이 전부 직접 생성으로 나가야 한다. 각 발사는 one-shot 콜백이다.
for shot = 1, 4 do
    invoke(SHOT_KEY)
    assert_equal(mock.spawn_bullet_requests, shot,
        "SpawnBullet was not called for shot " .. tostring(shot))
end
assert_equal(#mock.spawned_bullets, 4, "four missiles spawned")
assert_equal(root.missile_salvo.state, "IDLE", "salvo returned to IDLE")
assert_equal(root.missile_salvo.last_terminal, "COMPLETED",
    "salvo completion terminal")
assert_equal(root.missile_salvo.shots_fired_total, 4,
    "salvo shot counter")
assert_true(contains_log("event=missile_salvo_finish"),
    "salvo_finish invariant log missing")
assert_true(contains_log("rifle_stable=true"),
    "rifle stability invariant did not hold")

-- 피해 스칼라는 장착하던 런처 클래스의 CDO 에서 복사된다.
for index, bullet in ipairs(mock.spawned_bullets) do
    assert_equal(bullet.weapon_damage, 780,
        "missile damage defaults were not applied to bullet "
            .. tostring(index))
    assert_true(bullet.ignored_actors ~= nil
            and #bullet.ignored_actors >= 1,
        "missile did not register self-collision exclusions")
end

-- 연출 요구: 살보 동안 진짜 런처 BP 액터가 소총 손 소켓에 들려 있고,
-- 소총은 시각적으로만 숨는다. 미사일은 런처 발사구에서 표적 방향으로
-- 나가며, 초기 속도는 월드 공간에 직접 기록된다.
assert_equal(#mock.launcher_visual_components, 1,
    "exactly one launcher visual is drawn for the salvo")
local launcher = mock.launcher_visual_components[1]
assert_equal(launcher.attached_socket, "Socket_Weapon_R",
    "the launcher rides the approved shoulder-stance hand socket")
assert_equal(launcher.skeletal_mesh, mock.objects.launcher_mesh_asset,
    "the stock launcher body mesh is applied")
assert_equal(launcher.materials[1], mock.objects.custom_missile_material,
    "the pink launcher material fills slot zero")
assert_equal(launcher.collision_enabled, 0,
    "the launcher visual never collides")
-- 정상 완료의 수납은 0.6초 지연된다: 마지막 발 직후에는 아직 런처를
-- 들고 있고 소총은 숨김+잠금 상태다.
assert_equal(launcher.destroyed, false,
    "the launcher must still be held right after the last missile")
assert_equal(mock.shooter_weapon.bHidden, true,
    "the rifle must stay hidden until the delayed stow")
assert_equal(mock.shoot_disable_flags["ZSFMissileSalvo"], true,
    "rifle fire must stay locked until the delayed stow")
invoke("missile_salvo:stow")
assert_equal(launcher.destroyed, true,
    "the delayed stow destroys the launcher visual")
assert_equal(mock.montage_plays[#mock.montage_plays],
    mock.objects.stow_montage_asset,
    "the delayed stow plays the rifle re-draw montage")
local rifle = mock.shooter_weapon
assert_equal(rifle.bHidden, false,
    "the rifle is visible again after the delayed stow")
assert_equal(mock.attach_hide_flags["ZSFMissileSalvo"], false,
    "the stock attach-weapon hide flag must be released by the stow")
-- 사격 잠금·보호 해제는 수납 몽타주(0.667초) 뒤의 combat_release 가
-- 수행한다 - 수납 직후에는 아직 잠겨 있어야 한다.
assert_equal(mock.shoot_disable_flags["ZSFMissileSalvo"], true,
    "rifle fire stays locked until the stow montage finishes")
assert_true(root.actions.entries["missile_salvo:combat_release"] ~= nil,
    "the deferred combat release must be scheduled")
invoke("missile_salvo:combat_release")
assert_equal(mock.shoot_disable_flags["ZSFMissileSalvo"], false,
    "rifle fire must resume after the deferred combat release")
assert_equal(mock.override_weapon_type_resets, 1,
    "the weapon-type override must be reset exactly once at combat release")
assert_equal(mock.objects.shooter.OverrideWeaponType, 0,
    "the override must read back cleared after release")
-- 창이 닫히면 네이티브 사격 사슬을 재점화한다(검증된 2026-08-09 경로).
assert_true(mock.native_attack_requests >= 1,
    "the combat release must re-engage the native attack chain")
assert_true(contains_log("event=native_reengage_nudged"),
    "the re-engagement nudge must be logged")
assert_equal(mock.salvo_movement_flags["blow:ZSFMissileSalvo"], false,
    "blow velocity must be restored after the stow")
assert_equal(mock.salvo_movement_flags["lean:ZSFMissileSalvo"], false,
    "lean back must be restored after the stow")
assert_equal(mock.objects.zoe_damage_reaction.DisableLargeDown, false,
    "large down must be restored after the stow")
assert_equal(mock.objects.ai_damage_reaction.IsIgnoreDamageRolling, false,
    "damage rolling must be restored after the stow")
assert_equal(
    mock.objects.parameter_component.AdditionalEnemyReceiveDamageRate,
    1.0,
    "received damage rate must be restored after the stow"
)
assert_equal(root.missile_salvo_service:is_protection_window(), false,
    "the protection window must close with the stow")
for index, bullet in ipairs(mock.spawned_bullets) do
    local translation = bullet.spawn_transform.Translation
    assert_true(translation.X > 120.0,
        "missile " .. tostring(index) .. " does not launch toward the target")
    assert_equal(bullet.PalCharacter, nil,
        "missile " .. tostring(index) .. " must not receive unproven writes")
    assert_equal(bullet.ProjectileComp.bIsHomingProjectile, nil,
        "missile " .. tostring(index) .. " native homing must stay untouched")
    assert_equal(bullet.ProjectileComp.HomingTargetComponent, nil,
        "missile " .. tostring(index) .. " homing component must stay untouched")
    assert_equal(bullet.ProjectileComp.bInitialVelocityInLocalSpace, false,
        "missile " .. tostring(index) .. " velocity must be world-space")
    assert_true(bullet.ProjectileComp.Velocity.X > 0.0,
        "missile " .. tostring(index) .. " does not fly toward the target")
    -- 기폭 소유권 확정: 이 계열의 상속 프로퍼티 접근은 3연속 AV 로
    -- 금지됐다. 스톡 충돌·폭발 상태는 무접촉이어야 한다.
    assert_equal(bullet.IsExploded, true,
        "missile " .. tostring(index) .. " inherited state must be untouched")
    assert_equal(bullet.actor_collision, false,
        "missile " .. tostring(index) .. " native collision must stay off")
    assert_equal(bullet.bHidden, false,
        "missile " .. tostring(index) .. " must be visible in flight")
    local fuse_key = "missile_salvo:fuse:1:" .. tostring(index)
    local fuse_entry = root.actions.entries[fuse_key]
    assert_true(fuse_entry ~= nil,
        "missile " .. tostring(index) .. " proximity fuse is not armed")
    assert_equal(fuse_entry.delay_ms, 120,
        "missile " .. tostring(index) .. " fuse must run in proximity mode")
end

-- 조준 자세 계약 개정(2026-08-20): 정지 lease 가 살보 창 동안 AI 의
-- 회전 소유권을 비우므로, 첫 발 직전 몸이 표적을 보는 일회 yaw 스냅은
-- 허용된다 - 정확히 한 번, yaw 성분만. 상시 스냅·창 밖 쓰기는 여전히
-- 금지 계약이다(쓰기 횟수 1 단언이 이를 집행한다).
assert_equal(mock.actor_rotation_writes, 1,
    "the salvo faces the target exactly once, inside the stillness window")
assert_true(mock.last_actor_rotation ~= nil
        and mock.last_actor_rotation.Pitch == 0.0
        and mock.last_actor_rotation.Roll == 0.0,
    "the body snap writes only the yaw component")
-- 런처는 손 소켓 자식으로만 움직인다. 월드 공간 배치·회전 쓰기는 자세의
-- 주인(홀드 몽타주)과 싸우던 경로라 0회 계약이다. 소켓 공간 그립
-- 오프셋만 부착 시 1회 기록된다.
assert_equal(mock.launcher_visual_components[1].world_rotation, nil,
    "the launcher must never receive a world rotation write")
local launcher_locations =
    mock.launcher_visual_components[1].world_locations or {}
assert_equal(#launcher_locations, 0,
    "the launcher must never receive a world location write")
assert_equal(mock.launcher_visual_components[1].relative_transform_writes, 1,
    "the socket-space grip transform is written exactly once at attach")

-- 발사 연출: 꺼내기(stop-all) → 견착 조준 홀드(전신, 항상) → 발마다
-- 가산 반동(겹침) → 수납(stop-all).
assert_true(#mock.montage_plays >= 7,
    "Zoe must play draw, hold, four fires and the stow")
assert_equal(mock.montage_plays[1], mock.objects.draw_montage_asset,
    "the reveal beat must play the missile-launcher draw montage")
assert_equal(mock.montage_plays[3], mock.objects.fire_montage_asset,
    "every shot must layer the additive recoil montage over the hold")
assert_equal(mock.muzzle_smoke_spawns, 4,
    "every shot must spawn the launcher muzzle smoke")
for _, play in ipairs(mock.montage_play_records) do
    if play.montage == mock.objects.draw_montage_asset
        or play.montage == mock.objects.stow_montage_asset
    then
        assert_equal(play.stop_all, true,
            "draw/stow must start from a clean montage slate")
    else
        assert_equal(play.stop_all, false,
            "hold/fire must layer without stopping the hold pose")
    end
end
local launcher_offsets = mock.launcher_visual_components[1].world_offsets or {}
assert_equal(#launcher_offsets, 0,
    "the mechanical prop recoil is retired")

-- 신관 검증 1: 표적 근접 시 폭발 스폰(위력 = 런처 CDO 780) 후 미사일
-- 은퇴.
local first_bullet = mock.spawned_bullets[1]
first_bullet.simulated_location = { X = 2100.0, Y = 1150.0, Z = 500.0 }
invoke("missile_salvo:fuse:1:1")
assert_equal(#mock.spawned_explosions, 1,
    "proximity fuse did not spawn the explosion")
assert_equal(mock.spawned_explosions[1].power.damage, 780,
    "missile explosion power must come from the launcher CDO")
assert_equal(first_bullet.destroyed, true,
    "the detonated missile must be retired")
assert_equal(root.actions.entries["missile_salvo:fuse:1:1"], nil,
    "the spent fuse must be dropped")

-- 신관 검증 2: 표적 근처(600u 이내)까지 접근했다가 멀어지면 최근접
-- 통과 기폭 - 빗나간 발이 땅속까지 날아가 자폭하지 않는다.
local second_bullet = mock.spawned_bullets[2]
second_bullet.ProjectileMovement.activated = false
second_bullet.simulated_location = { X = 1800.0, Y = 1200.0, Z = 500.0 }
invoke("missile_salvo:fuse:1:2")
assert_equal(#mock.spawned_explosions, 1,
    "closest-approach must not fire while still closing in")
second_bullet.simulated_location = { X = 1400.0, Y = 1200.0, Z = 500.0 }
invoke("missile_salvo:fuse:1:2")
assert_equal(#mock.spawned_explosions, 2,
    "receding past closest approach must detonate the missile")
assert_equal(second_bullet.destroyed, true,
    "the closest-approach missile must be retired")

-- 신관 검증 3: 표적과 무관하게 날아간 발은 38틱 시한으로 자폭한다.
for shot = 3, 4 do
    local key = "missile_salvo:fuse:1:" .. tostring(shot)
    local bullet = mock.spawned_bullets[shot]
    bullet.ProjectileMovement.activated = false
    bullet.simulated_location = { X = 90000.0, Y = 90000.0, Z = 500.0 }
    for _ = 1, 38 do
        if root.actions.entries[key] == nil then
            break
        end
        invoke(key)
    end
end
assert_equal(#mock.spawned_explosions, 4,
    "all four missiles must detonate exactly once")

-- 핵심 불변조건: 무기 시스템 변이 0회. 소총은 단 한 프레임도 흔들리지
-- 않는다. 이 단언들이 무기 인계 세대의 결함군 전체를 재발 방지한다.
assert_equal(mock.weapon_generation_requests, 0,
    "weapon generation must never run")
assert_equal(mock.weapon_change_requests, 0,
    "ChangeWeapon must never run")
assert_equal(mock.weapon_equip_requests, 0,
    "EquipWeapon must never run")
assert_equal(mock.missile_pull_requests, 0,
    "the launcher OnPullTrigger path is retired")
assert_equal(mock.weapon_map_add_calls, 0,
    "WeaponIDMap must never be patched")
assert_equal(mock.weapon_reload_requests or 0, 0,
    "no reload request may originate from the salvo")

-- 완료 후 쿨다운이 다시 걸리고, 쿨다운 중의 관찰은 예약하지 않는다.
assert_true(root.missile_salvo.missile_ready_at > now,
    "post-salvo cooldown was not started")
root:observe_weapon_service(root.observation_context, "test_cooldown_active")
assert_equal(root.missile_salvo.action_id, nil,
    "cooldown must reject a new reservation")

-- 쿨다운 경과 후, 구르기 중이면 살보 예약 자체가 유예되고(맨손 발사
-- 방지 - 사용자 지정), 구르기가 끝난 재시도에서 무장된다.
now = now + 16
local dodge_service_for_reserve = root.dodge_counter_service
local original_reserve_rolling = dodge_service_for_reserve.is_rolling
dodge_service_for_reserve.is_rolling = function() return true end
root:observe_weapon_service(root.observation_context, "test_second_salvo")
assert_equal(root.missile_salvo.action_id, nil,
    "no salvo may arm while a dodge roll is active")
local roll_wait = root.actions.entries["missile_salvo:roll_wait"]
assert_true(roll_wait ~= nil, "the roll-wait retry must be scheduled")
assert_equal(roll_wait.delay_ms, 300,
    "the roll-wait retry runs on the 300ms cadence")
dodge_service_for_reserve.is_rolling = original_reserve_rolling
invoke("missile_salvo:roll_wait")
assert_true(root.missile_salvo.action_id ~= nil,
    "the salvo arms right after the roll ends")
assert_equal(root.missile_salvo.salvo_serial, 2, "salvo serial advanced")

-- 구르기(회피) 중에는 발사가 150ms 단위로 유예되고, 회피가 끝나면
-- 이어서 발사된다. 회피와 살보는 소유권을 다투지 않는다.
local dodge_service = root.dodge_counter_service
local original_is_rolling = dodge_service.is_rolling
dodge_service.is_rolling = function() return true end
invoke(SHOT_KEY)
assert_equal(mock.spawn_bullet_requests, 4,
    "no missile may spawn while the dodge roll is active")
local deferred_entry = root.actions.entries[SHOT_KEY]
assert_true(deferred_entry ~= nil and deferred_entry.delay_ms == 150,
    "the deferred shot is rescheduled on the 150ms dodge slice")
dodge_service.is_rolling = original_is_rolling
invoke(SHOT_KEY)
assert_equal(mock.spawn_bullet_requests, 5,
    "the deferred shot fires after the roll ends")

-- 헬기 세션 정리는 남은 발사를 폐기하지만 무기에는 손대지 않는다.
local quiesced = root.missile_salvo_service:quiesce_for_helicopter(
    "test_helicopter_session"
)
assert_true(quiesced.ok, "helicopter quiesce")
assert_equal(root.missile_salvo.action_id, nil, "salvo retired by quiesce")
assert_equal(root.missile_salvo.last_terminal, "CANCELLED",
    "quiesce cancellation terminal")
assert_equal(mock.weapon_generation_requests, 0,
    "quiesce must not generate weapons")
assert_equal(mock.weapon_change_requests, 0,
    "quiesce must not change weapons")
assert_equal(#mock.launcher_visual_components, 2,
    "the second salvo drew its own launcher visual")
assert_equal(mock.launcher_visual_components[2].destroyed, true,
    "quiesce destroys the drawn launcher visual")
assert_equal(mock.shooter_weapon.bHidden, false,
    "quiesce restores rifle visibility")
-- 두 번째 살보는 이 흐름에서 등장 콜백 전에 회수되므로 오버라이드를
-- 걸지 않았고, 리셋도 첫 살보의 1회만 남는다(짝 균형).
assert_equal(mock.override_weapon_type_sets, 1,
    "an unrevealed salvo must not write the override")
assert_equal(mock.override_weapon_type_resets, 1,
    "override set/reset stays balanced across the cancel path")
assert_equal(mock.objects.shooter.OverrideWeaponType, 0,
    "the override must remain cleared after quiesce")
assert_equal(mock.native_attack_requests, 1,
    "cancel paths must not fire the re-engagement nudge")

assert_true(root:teardown("actual_missile_salvo_test").ok,
    "salvo runtime teardown")

print(
    "P2_ACTUAL_MISSILE_SALVO_TEST PASS "
        .. "spawned_shots=4 weapon_mutations=0 firing_route=unequipped"
)
