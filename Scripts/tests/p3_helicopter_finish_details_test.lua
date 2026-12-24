package.path = "./?.lua;./?/init.lua;" .. package.path

local HelicopterService = require("zsf.helicopter.service")
local Result = require("zsf.result")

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

local function read(path)
    local handle = assert(io.open(path, "rb"))
    local content = handle:read("*a")
    handle:close()
    return content
end

local service_source = read("zsf/helicopter/service.lua")
local missile_source = read("zsf/combat/missile_salvo.lua")
local runtime_source = read("zsf/runtime.lua")
local hook_source = read("zsf/hook_registry.lua")

for _, required in ipairs({
    'DISMOUNTING = "DISMOUNTING"',
    "function HelicopterService:confirm_boarding(now)",
    "boarding_confirmation_attempt_limit = 6",
    "boarding_confirmation_timeout_seconds = 0.6",
    "mounted_combat_context_attempt_limit = 20",
    "mounted_combat_context_timeout_seconds = 2.0",
    "mounted_combat_context_refresh_seconds = 0.5",
    "function HelicopterService:try_prepare_mounted_combat_context(now, marker)",
    "function HelicopterService:refresh_mounted_player_shoot_blocks(reason)",
    "function HelicopterService:release_mounted_player_shoot_blocks(reason)",
    "mounted_player_shoot_leases = {}",
    "function HelicopterService:try_begin_mounted_sp_session(session, now)",
    "native_ride_preserved = true",
    "mounted_ride_loss_timeout_seconds = 0.3",
    "function HelicopterService:update_dismount(now)",
    "dismount_retry_timeout_seconds = 2.0",
    "function HelicopterService:rider_marker_state()",
    "function HelicopterService:dismount_rider_observation()",
    "function HelicopterService:dismount_rider_state()",
    "native_getoff_transaction = nil",
    "confirmation_eligible_tick = tick + 1",
    'transaction.stock_state == "UNAVAILABLE"',
    "map_session_retirement_epoch",
    "function HelicopterService:contain_unconfirmed_dismount(reason)",
    "visual_restore_retry_limit = 20",
    "function HelicopterService:character_visual_matches(snapshot)",
    "function HelicopterService:proxy_cleanup_identity(actor, session_token)",
    "proxy_cleanup_transaction = nil",
    "function HelicopterService:complete_proxy_cleanup(expected_id)",
    "function HelicopterService:update_proxy_cleanup(now, expected_id)",
    "DESTROY_DISPATCH_AMBIGUOUS",
    "function HelicopterService:retire_proxy_cleanup_for_clear(reason)",
    "self:quiesce_proxy_actor(actor)",
    "function HelicopterService:capture_view_snapshot()",
    "RIDE_MARKER_COMPONENT_CLASS",
    "/Script/Pal.PalRideMarkerComponent",
    '"AddComponentByClass"',
    "marker.RidePositionType = 2",
    "marker:K2_DestroyComponent(marker)",
    "self.ride_marker_created = true",
    "function HelicopterService:capture_native_ride_target_override()",
    "function HelicopterService:clear_native_ride_target_override()",
    "current ~= snapshot.disabled_written",
    "function HelicopterService:refresh_mounted_machinegun_text()",
    "entry:SetSkillText(text_value)",
    "function HelicopterService:begin_mounted_sp_session(session)",
    "parameter.bIsInfinitySP = true",
    "session.combat_context_exhausted = false",
    "retrying = true",
}) do
    assert_true(service_source:find(required, 1, true) ~= nil,
        "missing mounted-session contract: " .. required)
end

assert_equal(
    service_source:find("returned == true or riding_after == false", 1, true),
    nil,
    "a native return value or same-call observation cannot prove GetOff"
)

local probe_start = assert(service_source:find(
    "function HelicopterService:schedule_post_dismount_probe_chain(reason)",
    1,
    true
))
local probe_finish = assert(service_source:find(
    "function HelicopterService:force_teardown(reason)",
    probe_start,
    true
))
local probe_source = service_source:sub(probe_start, probe_finish - 1)
assert_equal(probe_source:find("K2_DestroyActor", 1, true), nil,
    "post-dismount diagnostics cannot destroy a movement-base actor")
assert_true(probe_source:find(
    "probe_superseded_identity",
    1,
    true
) ~= nil, "post-dismount probes are bound to exact Zoe identity")
assert_true(probe_source:find(
    "movement_base_actor_observed",
    1,
    true
) ~= nil, "movement base remains diagnostic-only telemetry")

local confirm_start = assert(service_source:find(
    "function HelicopterService:confirm_boarding(now)",
    1,
    true
))
local confirm_finish = assert(service_source:find(
    "function HelicopterService:restore_passengers(reason)",
    confirm_start,
    true
))
local confirm_source = service_source:sub(confirm_start, confirm_finish - 1)
assert_true(confirm_source:find(
    "if not exact_objects or not rider_ready then",
    1,
    true
) ~= nil, "native Ride identity is the only boarding authority")

local combat_start = assert(service_source:find(
    "function HelicopterService:try_prepare_mounted_combat_context(now, marker)",
    1,
    true
))
local combat_finish = assert(service_source:find(
    "function HelicopterService:read_hp_raw(parameter)",
    combat_start,
    true
))
local combat_source = service_source:sub(combat_start, combat_finish - 1)
for _, forbidden in ipairs({
    "restore_passengers",
    "native_get_off",
    "finish_session",
    "clear_mounted_combat_context",
    "combat_context_exhausted == true",
}) do
    assert_equal(combat_source:find(forbidden, 1, true), nil,
        "combat readiness cannot revoke Ride: " .. forbidden)
end

for _, retired in ipairs({
    "sync_mounted_view_heading",
    "maintain_passengers",
    "helicopter_machinegun_shot_queued",
    "helicopter_bonus_rocket_trials_processed",
    "BP_AssaultRifleBase_C:ShootBullet",
    "BP_AssaultRifleBase_C:GetTargetPosition",
    'equipped.value, "OnPullTrigger"',
    '"OnReleaseTrigger"',
    "MAP_ICON_PACKAGE",
    "try_install_map_icon_hook",
    "FrontDash",
    "function HelicopterService:update_non_aim_machinegun_input()",
    "function HelicopterService:release_non_aim_machinegun(",
    "self.non_aim_machinegun_",
    "function HelicopterService:on_active_skill_can_use(",
    "function HelicopterService:install_active_skill_boundary()",
    "PalActiveSkillSlot:CanUse",
    "WBP_PalSkillEntry_1",
    "WBP_PalSkillEntry_2",
    "WBP_PalSkillEntry_3",
    "terminate_native_weapon_use_child_before_ride",
    "TerminateCurrentActionByClass",
    "BP_NPCAction_WeaponUse",
    "UNIQUE_RIDE_WEAPON_CLASS",
    "BP_UniqueRideWeapon_Minigun",
    "UniqueRidePalWeaponClass",
    "configure_session_unique_ride_weapon",
    "prepare_session_unique_ride_weapon",
    '"SetupUniqueWeapon"',
    "is_session_unique_ride_weapon_detached",
    "OnCancellShooting",
    "SetHijackEnable",
    "ZOE_RIDE_MARKER_PACKAGE",
    "BP_ZSFZoeRideMarker_C",
    "ZOE_RIDE_SHOOTER_PACKAGE",
    "BP_ZSFZoeRideShooter_C",
    "BP_ZSFZoeRideShooterAnime_C",
    "BP_ZSFZoeUniqueRideWeapon_C",
    "create_session_ride_shooter",
    "find_session_ride_shooter",
    "normal_zoe_shooter",
    "helicopter_ride_weapon_owner_conflict",
    "marker.WeaponActor",
    'owner = "zoe_actor_lifetime"',
    -- 2026-08-19 지도 근본판이 퇴역시킨 위젯-쓰기 경로. 전부 고아
    -- 인스턴스나 쓰기 경합으로 실패했고, Is Local 플립이 대체했다.
    "maintain_map_icon_heading",
    "write_map_icon_heading",
    "reset_map_icon_heading",
    "map_icon_widgets",
    "zsf_helicopter_map_body_player_icon",
    "on_map_icon_updated",
}) do
    assert_equal(service_source:find(retired, 1, true), nil,
        "retired helicopter path returned: " .. retired)
end

-- 지도 방향 정렬은 원장이 허용한 유일한 형태여야 한다 (2026-08-19 근본판):
-- UpdateMapInfo pre 훅이 탑승 중 로컬 아이콘의 Is Local 만 잠깐 꺼서,
-- 스톡 본문이 native map_info 훅으로 교정된 MapInfo 회전을 스스로 Arrow
-- 에 그리게 한다. Lua 는 위젯 각도를 일절 쓰지 않는다 — 위젯 각도 쓰기
-- (직접·합성·프레임 덮어쓰기)는 전부 고아 인스턴스·쓰기 경합으로 실패한
-- 퇴역 경로다. 금지 형태(스톡 패키지 PAK 교체, 액터 회전 쓰기)로의
-- 회귀도 여기서 잡는다.
local map_icon_start = assert(service_source:find(
    "function HelicopterService:on_map_icon_update_begin(",
    1,
    true
), "map icon pre-hook is missing")
local map_icon_finish = assert(service_source:find(
    "function HelicopterService:ensure_map_icon_hook()",
    map_icon_start,
    true
))
local map_icon_source = service_source:sub(map_icon_start, map_icon_finish - 1)
assert_true(
    map_icon_source:find('widget["Is Local"] = false', 1, true) ~= nil,
    "the pre-hook must flip the icon to the remote rotation branch"
)
assert_true(
    map_icon_source:find('widget["Is Local"] = true', 1, true) ~= nil,
    "the flip must be restored by the scheduled follow-up"
)
-- 적용 소스는 체제 게이트다(0.7.4): 이동 중엔 속도 벡터 방향(실제
-- 비행 방향 - 이 기체는 정지 중 카메라로 기수를 돌리지 않아 카메라
-- 단독 소스는 궤도 회전 시 어긋난다), 정지 중엔 ControlRotation yaw
-- (바닐라 의미론). 폰 ActorRotation 은 소스가 아니다.
assert_true(
    map_icon_source:find("GetVelocity", 1, true) ~= nil,
    "map icon heading must read the travel direction while moving"
)
assert_true(
    map_icon_source:find("GetControlRotation", 1, true) ~= nil,
    "map icon heading must fall back to control rotation when stationary"
)
assert_true(
    map_icon_source:find("MAP_HEADING_VELOCITY_ENTER", 1, true) ~= nil,
    "the moving regime must be hysteresis-gated"
)
assert_true(
    map_icon_source:find("mounted_map_heading_regime", 1, true) ~= nil,
    "the applied heading source must be recorded as the regime gate"
)
-- 교리 전환(0.8.0, 2d5df8a 선례 절차): 과거의 "폰 회전 쓰기 금지"는
-- 두 겹이었다. 읽기 금지는 "폰 요가 틀린 값"이라는 측정이었고, 쓰기
-- 금지는 비지도 계보(0.4.1 100ms 덮어쓰기·P2 조준 스냅)의 상속
-- 예방이었다 - 지도 캠페인에서 폰 회전 쓰기가 실패한 적은 없다(git
-- 실증). 소스 수준 수리는 폰 요가 체제 게이트 방향을 실도록 써서
-- 금지의 전제 자체를 바꾼다. 범위 계약: 요만·MOUNTED 만·검증 재판독·
-- 자가비활성(네이티브 기록자와의 싸움 금지).
assert_true(
    map_icon_source:find(
        "function HelicopterService:sync_mounted_pawn_heading", 1, true
    ) ~= nil,
    "the source-level pawn heading sync must exist in the map section"
)
assert_true(
    map_icon_source:find("K2_SetActorRotation", 1, true) ~= nil,
    "the sync must write the pawn yaw through the actor rotation surface"
)
assert_true(
    map_icon_source:find("PAWN_HEADING_MAX_VERIFY_FAILURES", 1, true) ~= nil
        and map_icon_source:find("helicopter_pawn_heading_sync_disabled",
            1, true) ~= nil,
    "the sync must self-disable instead of fighting a live native writer"
)
assert_true(
    map_icon_source:find("Pitch = before_pitch", 1, true) ~= nil
        and map_icon_source:find("Roll = before_roll", 1, true) ~= nil,
    "the sync must preserve pitch and roll - yaw only"
)
-- SetControlRotation 은 영구 금지: 카메라·조준 입력이자 정지 체제의
-- 판독 소스라 쓰는 순간 둘 다 오염된다. 위젯 각도 직접 쓰기도 금지.
assert_equal(map_icon_source:find("SetControlRotation", 1, true), nil,
    "map icon alignment must never write the control rotation")
assert_equal(
    service_source:find("SetRenderTransformAngle", 1, true),
    nil,
    "lua must never write widget render angles - the stock pipeline draws"
)
assert_true(
    service_source:find(
        "WBP_Map_IconPlayer_C:UpdateMapInfo",
        1,
        true
    ) ~= nil,
    "map icon alignment must hook the stock widget update, not replace it"
)

local restore_start = assert(service_source:find(
    "function HelicopterService:restore_passengers(reason)",
    1,
    true
))
local restore_finish = assert(service_source:find(
    "function HelicopterService:start_return_motion(reason)",
    restore_start,
    true
))
local restore_source = service_source:sub(restore_start, restore_finish - 1)
local get_off = assert(restore_source:find("self:native_get_off", 1, true))
local quiesce_shooter = assert(restore_source:find(
    "self:quiesce_zoe_shooter()",
    1,
    true
))
local clear_context = assert(restore_source:find(
    "self:clear_mounted_combat_context()",
    1,
    true
))
local marker_released = assert(restore_source:find(
    "self:destroy_session_ride_marker()",
    1,
    true
))
assert_true(quiesce_shooter < get_off,
    "mounted fire is quiesced before GetOff changes native ownership")
assert_true(get_off < clear_context,
    "mounted UObject identities survive until GetOff is confirmed")
assert_true(clear_context < marker_released,
    "combat references clear before the cached marker wrapper is released")

local trigger_pair_start = assert(service_source:find(
    "function HelicopterService:quiesce_zoe_shooter_trigger(shooter, reason)",
    1,
    true
))
local trigger_pair_finish = assert(service_source:find(
    "function HelicopterService:quiesce_all_zoe_shooter_triggers(reason, zoe)",
    trigger_pair_start,
    true
))
local trigger_pair_source = service_source:sub(
    trigger_pair_start,
    trigger_pair_finish - 1
)
local trigger_release = assert(trigger_pair_source:find(
    "ReleaseTrigger",
    1,
    true
))
local trigger_state_reset = assert(trigger_pair_source:find(
    "ChangeIsShooting",
    1,
    true
))
assert_true(trigger_release < trigger_state_reset,
    "stock weapon release precedes the independent PalShooter state reset")
local trigger_failure_check = assert(trigger_pair_source:find(
    "if not released",
    trigger_state_reset,
    true
))
assert_true(trigger_state_reset < trigger_failure_check,
    "ChangeIsShooting runs before either trigger-reset result is evaluated")

local landing_start = assert(service_source:find(
    "function HelicopterService:begin_post_dismount_landing_assist(reason)",
    1,
    true
))
local landing_finish = assert(service_source:find(
    "function HelicopterService:restore_native_zoe_dismount_collision()",
    landing_start,
    true
))
local landing_source = service_source:sub(landing_start, landing_finish - 1)
local landing_restore_start = assert(landing_source:find(
    "local function restore_ai()",
    1,
    true
))
local landing_restore_finish = assert(landing_source:find(
    "assist.restore_ai = restore_ai",
    landing_restore_start,
    true
))
local landing_restore_source = landing_source:sub(
    landing_restore_start,
    landing_restore_finish - 1
)
local landing_trigger_reset = assert(landing_restore_source:find(
    "service:quiesce_all_zoe_shooter_triggers(",
    1,
    true
))
assert_true(landing_restore_source:find(
    '"landing_assist_ai_restore"',
    landing_trigger_reset,
    true
) ~= nil, "landing Shooter reset carries an exact diagnostic reason")
assert_true(landing_restore_source:find(
    "assist.zoe",
    landing_trigger_reset,
    true
) ~= nil, "landing cleanup targets its captured Zoe generation")
local landing_ai_enable = assert(landing_restore_source:find(
    "SetComponentTickEnabled(true)",
    1,
    true
))
assert_true(landing_trigger_reset < landing_ai_enable,
    "the stock Shooter latch is cleared immediately before landing AI resumes")

-- The direct mounted component and missile salvo do not borrow a PalShooter
-- weapon-state lease. The retired GrassBoss Gatling swap route stays absent.
assert_equal(service_source:find("ShooterStateLease", 1, true), nil,
    "the helicopter no longer carries the retired shooter-state lease")
assert_equal(missile_source:find("ShooterStateLease", 1, true), nil,
    "the missile salvo never borrows shooter state")
for _, retired in ipairs({
    "observe_assault_rifle_weapon",
    "ensure_mounted_machinegun_equipped",
    "recover_mounted_machinegun_weapon",
    "on_mounted_machinegun_shot",
}) do
    assert_equal(service_source:find(retired, 1, true), nil,
        "retired PalShooter machine-gun route remains absent: " .. retired)
end
for _, rotation_call in ipairs({
    "SetControlRotation",
    "K2_SetActorLocation",
    "K2_SetActorTransform",
    "SetWorldLocation",
    "SetWorldRotation",
    "SetWorldTransform",
}) do
    assert_equal(missile_source:find(rotation_call, 1, true), nil,
        "missile salvo cannot write controller/launcher world state: " .. rotation_call)
end

-- p2_salvo_pulse_facing_test covers moving targets, retry overwrites and
-- recall/heli races. Permit only that scheduled Zoe turn, with no physics teleport.
local facing_start = assert(missile_source:find(
    "function MissileSalvo:align_pulse_facing(record)", 1, true
))
local facing_finish = assert(missile_source:find(
    "function MissileSalvo:request_burst_pulse(record, reason)", facing_start, true
))
local facing_source = missile_source:sub(facing_start, facing_finish - 1)
local outside_facing = missile_source:sub(1, facing_start - 1)
    .. missile_source:sub(facing_finish)
assert_equal(outside_facing:find("K2_SetActorRotation", 1, true), nil,
    "actor rotation writes stay inside the reviewed pulse-facing helper")
local _, actor_rotation_calls = facing_source:gsub("K2_SetActorRotation", "")
assert_equal(actor_rotation_calls, 1,
    "the pulse-facing helper has exactly one actor rotation setter")
assert_true(facing_source:find(
    'self%.ue:method%(%s*zoe,%s*"K2_SetActorRotation",%s*nil,%s*rotation,%s*false%s*%)'
) ~= nil, "only the validated Zoe is rotated, preserving physics velocity")
local pulse_finish = assert(missile_source:find(
    "function MissileSalvo:on_burst_shot_timeout(record, expected_shots)",
    facing_finish, true
))
local pulse_source = missile_source:sub(facing_finish, pulse_finish - 1)
local _, facing_calls = missile_source:gsub("self:align_pulse_facing%(record%)", "")
assert_equal(facing_calls, 1, "only one scheduled pulse site calls the facing helper")
assert_true(pulse_source:find("self:align_pulse_facing(record)", 1, true) ~= nil,
    "facing is requested by the scheduled pulse rather than a native shot callback")

assert_true(runtime_source:find(
    "runtime_start_services_rollback",
    1,
    true
) ~= nil, "service startup has reverse-order rollback")
assert_true(runtime_source:find(
    "map_pre_cleanup_failed",
    1,
    true
) ~= nil, "map-post cannot resume after failed pre cleanup")
assert_true(runtime_source:find(
    "ZoeSupportFireMapLifecycleBridgeV1",
    1,
    true
) ~= nil, "map callbacks use one process-lifetime bridge")
assert_true(hook_source:find(
    "entry.uninstall_attempts",
    1,
    true
) ~= nil, "failed hook uninstall remains tracked")

local root = {
    active = true,
    actor_generation = 7,
    runtime_generation = 3,
}
local finish_actions = {
    cancel = function()
        return Result.ok(false, "action_not_registered", "test")
    end,
}
local service = HelicopterService.new(
    root,
    { is_valid = function() return { ok = true } end },
    { emit = function() end, result = function() end },
    {},
    finish_actions,
    { random = function() error("entropy unavailable") end }
)
service.state = HelicopterService.STATES.MOUNTED
service.mounted_machinegun_component = {}
service.mounted_machinegun_component_address = "rapid-component-1"
service.mounted_session = {
    phase = HelicopterService.STATES.MOUNTED,
    token = "session-1",
    combat_context_ready = true,
    machinegun_component_address = "unrelated-component",
}
assert_equal(service:random_sample(), nil,
    "entropy failure cannot become a guaranteed bonus rocket")
local rejected = service:queue_mounted_machinegun_shot()
assert_equal(rejected, false, "an unrelated component is rejected")
assert_equal(#service.pending_machinegun_shots, 0,
    "unrelated component cadence is rejected before queueing")
service.mounted_session.machinegun_component_address = "rapid-component-1"
local accepted_shot = service:queue_mounted_machinegun_shot()
assert_true(accepted_shot, "the exact mounted component cadence is queued")
assert_equal(#service.pending_machinegun_shots, 1,
    "one exact shot creates one queue record")
assert_equal(service.pending_machinegun_shots[1].component_address,
    "rapid-component-1",
    "the queue record carries the exact mounted component identity")

local getoff_attempts = 0
service.native_get_off = function()
    getoff_attempts = getoff_attempts + 1
    return false
end
service.clock_now = function() return 10.0 end
local contained_reason = nil
service.contain_unconfirmed_dismount = function(_, reason)
    contained_reason = reason
    service.dismount_contained = true
    return true
end
local retained_session = service.mounted_session
assert_equal(service:restore_passengers("injected_getoff_failure"), false,
    "unconfirmed GetOff fails closed")
assert_equal(service.state, HelicopterService.STATES.DISMOUNTING,
    "failed GetOff enters the retry state")
assert_equal(service.mounted_session, retained_session,
    "failed GetOff retains exact mounted UObject identities")
assert_equal(service:update_dismount(12.1), false,
    "the two-second retry deadline enters a terminal error state")
assert_equal(service.dismount_blocked, true,
    "the terminal dismount state blocks new boarding and mounted firing")
assert_equal(service.dismount_contained, true,
    "terminal GetOff failure releases mod-owned visible state")
assert_equal(contained_reason, "injected_getoff_failure",
    "terminal containment preserves the dismount failure reason")
assert_equal(getoff_attempts, 1,
    "no GetOff call is issued after the retry deadline")

local mandatory_hook_calls = 0
local startup_root = {
    active = true,
    actor_generation = 0,
    runtime_generation = 1,
}
local startup_ue = {
    is_valid = function(_, object)
        if object ~= nil then
            return Result.ok(true, "valid", "test")
        end
        return Result.err("invalid", "nil", "test")
    end,
}
local startup_hooks = {
    register_hook = function()
        mandatory_hook_calls = mandatory_hook_calls + 1
        return Result.ok(true, "hook_registered", "test")
    end,
}
local startup_service = HelicopterService.new(
    startup_root,
    startup_ue,
    { emit = function() end, result = function() end },
    startup_hooks,
    {},
    {}
)
local startup = startup_service:install_hooks()
assert_true(startup.ok,
    "summon UI service starts without touching a map widget package")
assert_equal(startup_service.hooks_installed, true,
    "all mandatory summon hooks remain installed")
assert_equal(mandatory_hook_calls, 9,
    "six always-on helicopter hooks including both formatted text routes"
        .. " plus the two map arrow-writer Is-Local pre-hooks"
        .. " (UpdateMapInfo and the ~2 Hz SetPlayerStateMapInfo discovered"
        .. " 2026-08-20) and the map-info source override were registered"
        .. " (the child-controller partner request hook is installed lazily"
        .. " after that Blueprint controller is discovered; the per-hit"
        .. " mounted reaction hook is session-scoped now -"
        .. " UE4SS-RE#1372 - and the dead map-body frame post-hook is"
        .. " retired)")

print("PASS p3_helicopter_finish_details_test")
