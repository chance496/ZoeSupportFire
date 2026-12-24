-- Values shared by several parts of the helicopter.
local Constants = {}

Constants.STATES = {
    ABSENT = "ABSENT",
    APPROACHING = "APPROACHING",
    BOARDING = "BOARDING",
    MOUNTED = "MOUNTED",
    DISMOUNTING = "DISMOUNTING",
    DESTROYED = "DESTROYED",
}

Constants.DISMOUNT_RIDER_OBSERVATION = {
    ACTIVE = "ACTIVE",
    OFF = "OFF",
    OFF_COMPAT = "OFF_COMPAT",
    UNKNOWN = "UNKNOWN",
}
Constants.TICK_KEY = "zsf_helicopter_tick"
Constants.PARTNER_PREPARE_KEY = "zsf_helicopter_partner_prepare"
Constants.MACHINEGUN_FIRE_KEY = "zsf_helicopter_machinegun_fire"
Constants.PLAYER_VISUAL_RESTORE_KEY = "zsf_helicopter_player_visual_restore"
Constants.ZOE_VISUAL_RESTORE_KEY = "zsf_helicopter_zoe_visual_restore"
Constants.MOUNTED_CAMERA_FLAG = "ZSFHelicopter"
Constants.STATIC_PARAMETER_COMPONENT_CLASS =
    "/Script/Pal.PalStaticCharacterParameterComponent"
Constants.INTERACT_COMPONENT_CLASS =
    "/Script/Pal.PalInteractComponent"
Constants.CAPSULE_COMPONENT_CLASS =
    "/Script/Engine.CapsuleComponent"
Constants.SPHERE_COMPONENT_CLASS =
    "/Script/Engine.SphereComponent"
Constants.SHOOTER_COMPONENT_CLASS =
    "/Script/Pal.PalShooterComponent"
-- 0.9.18 실게임에서 Native Ride가 교체된 PalShooter 무기에 좌클릭을
-- 전달하지 않았고, type-11 -> type-3 generator 복구도 같은 Gatling actor를
-- 돌려줬다. 0.9.19부터 조이의 지상 Shooter/WeaponGenerator는 전혀 바꾸지
-- 않는다. 현재 게임의 적 무장헬기 기본 연사 컴포넌트를 조이 전용 경로로
-- 복제하고 PullTrigger/ReleaseTrigger의 NetMulticast 플래그만 제거한
-- 컴포넌트를 세션 한정으로 붙인다. PullTrigger는 내부 반복 타이머를 만들므로
-- 절대 호출하지 않고, ReleaseTrigger만 생성·종료 때 잔여 타이머를 지우는
-- 안전장치로 쓴다. 0.9.27 실게임에서 ShootBullet 디스패치 뒤
-- CurrentShootCount가 0인 상태에서도 사용자가 실제 탄환 발사를 확인했다.
-- 따라서 그 카운터를 발사 성공 조건으로 쓰지 않고, 보존된 ShootBullet 본문을
-- 단 하나의 전용 게임 스레드 루프가 호출한다. 적 헬기 클래스에는 영향을 주지
-- 않는다.
local HELICOPTER_RAPID_WEAPON_BASE_NAME =
    "BP_ZSFMountedMinigunComponent"
Constants.HELICOPTER_RAPID_WEAPON_PACKAGE =
    "/Game/Mods/ZoeSupportFire/Helicopter/Weapons/"
        .. HELICOPTER_RAPID_WEAPON_BASE_NAME
Constants.HELICOPTER_RAPID_WEAPON_CLASS_NAME =
    HELICOPTER_RAPID_WEAPON_BASE_NAME .. "_C"
Constants.HELICOPTER_RAPID_WEAPON_CLASS =
    Constants.HELICOPTER_RAPID_WEAPON_PACKAGE .. "."
        .. Constants.HELICOPTER_RAPID_WEAPON_CLASS_NAME
Constants.MACHINEGUN_FIXED_DAMAGE = 48
Constants.HELICOPTER_MACHINE_GUN_MESH_ASSET =
    "/Game/Pal/Blueprint/Character/Machine/CombatHeli/TestMesh/CombatHeli_HeliMG.CombatHeli_HeliMG"
Constants.HELICOPTER_MACHINE_GUN_MUZZLE_SOCKET = "Socket_Muzzle"
Constants.SHOOTER_SPRING_ARM_COMPONENT_CLASS =
    "/Script/Pal.PalShooterSpringArmComponent"
Constants.GAMEPLAY_STATICS_DEFAULT =
    "/Script/Engine.Default__GameplayStatics"
Constants.ROCKET_PROJECTILE_PACKAGE =
    "/Game/Pal/Blueprint/Weapon/Bullet/BP_RocketBullet_NPC"
Constants.ROCKET_PROJECTILE_CLASS_NAME = "BP_RocketBullet_NPC_C"
Constants.ROCKET_PROJECTILE_CLASS = Constants.ROCKET_PROJECTILE_PACKAGE
    .. "." .. Constants.ROCKET_PROJECTILE_CLASS_NAME
Constants.ROCKET_WEAPON_PACKAGE =
    "/Game/Pal/Blueprint/Weapon/NPCWeapon/BP_RocketLauncher_NPC"
Constants.ROCKET_WEAPON_CLASS_NAME = "BP_RocketLauncher_NPC_C"
Constants.ROCKET_WEAPON_CLASS = Constants.ROCKET_WEAPON_PACKAGE
    .. "." .. Constants.ROCKET_WEAPON_CLASS_NAME
-- The current-game BP_CombatHeli does not use Mzl_Bomb for its front gun.
-- CombatHeli_Gun's root is the aiming pivot below. The actual muzzle is the
-- Socket_Muzzle embedded 346.222 cm forward in the hidden CombatHeli_HeliMG
-- static mesh. Keep the pivot here and let the stock mesh apply its socket
-- offset exactly once. Mzl1_L/R remain the two bonus-rocket stations.
Constants.MACHINE_GUN_GUIDE_LOCAL_LOCATION = {
    X = 240.5333727394957,
    Y = 0.0,
    Z = 59.38558602521957,
}
Constants.ROCKET_MUZZLE_SOCKETS = { "Mzl1_L", "Mzl1_R" }
-- BP_RocketBullet_NPC's cooked ProjectileComp overrides the stock parent
-- values to 6000 cm/s and 0.1 gravity.  SpawnBullet may return a pooled
-- projectile whose movement, collision, visuals and exploded latch still
-- reflect its previous lifetime, so every successful spawn is restored to
-- these exact stock values before it is counted as fired.
Constants.ROCKET_INITIAL_SPEED = 6000.0
Constants.ROCKET_GRAVITY_SCALE = 0.1
Constants.ROCKET_MUZZLE_CLEARANCE = 120.0
Constants.ROCKET_MAX_MUZZLE_DISTANCE_FROM_CONTROLLER = 750.0
Constants.FLIGHT_MODE = {
    DORMANT = 0,
    APPROACH = 1,
    MOUNTED = 2,
    RETURN = 3,
}
Constants.CONFIG = {
    -- The 4 Hz diagnostic produced no perceived improvement. Restore the
    -- established input/liveness cadence so partner input and Ride-loss
    -- recovery retain their proven response time.
    tick_ms = 100,
    -- A human-partner ride does not forward the short primary-interaction
    -- cycle. Resolve the current Coop/ReloadAndCoop mappings and replay only a
    -- released short tap; a native interaction or long partner cycle wins.
    partner_hold_seconds = 0.65,
    context_check_seconds = 0.5,
    health_check_seconds = 0.2,
    entry_distance = 6500.0,
    entry_height = 2200.0,
    boarding_height = 900.0,
    entry_speed = 2600.0,
    -- 0.8.16 사용자 지정: 기본 2000, 가속(스프린트) 2500.
    flight_speed = 2000.0,
    flight_sprint_speed = 2500.0,
    condensation_speed_rate = 0.05,
    condensation_max_level = 4,
    -- 적 무장헬기 컴포넌트의 실제 ShootBullet 본문을 50 ms 게임 스레드
    -- 반복 액션에서 호출한다. 탄창이나 재장전 상태가 없는 발사 경로라서
    -- 누르고 있는 동안 목표 1200 RPM을 유지한다. 피해는 고정 48이며 사용자
    -- 설정이나 런타임 클래스 교체 경로를 두지 않는다. 카메라 중앙선 보정
    -- 위에 5도의 의도적인 Blueprint 탄퍼짐을 허용한다.
    machinegun_shoot_interval = 0.05,
    machinegun_bullet_speed = 30000.0,
    machinegun_bullet_angle = 5.0,
    -- 보너스 로켓은 기관총 RPM과 독립된 10 Hz 판정이다. 기존 사용자
    -- 확률 설정과 기대 발사 빈도를 그대로 유지한다.
    bonus_rocket_trial_interval = 0.1,
    bonus_rocket_chance = 0.10,
    -- 조이 살보 미사일의 아이템 기저 계수(AttackValue 1600)와 동일.
    bonus_rocket_damage = 1600,
    camera_aim_distance = 100000.0,
    boarding_confirmation_attempt_limit = 6,
    boarding_confirmation_timeout_seconds = 0.6,
    mounted_combat_context_attempt_limit = 20,
    mounted_combat_context_timeout_seconds = 2.0,
    mounted_combat_context_refresh_seconds = 0.5,
    -- 탑승 중 상호작용/수집 도달 반경(언리얼 단위, 2500=25m). 아이템
    -- 트리거가 이 구체와 겹치면 탈것 상호작용 컴포넌트에 후보로
    -- 등록된다(2026-08-22 사용자: 호버링 고도 정도 거리에서 상호작용
    -- 가능해야 - 스크린샷 기준 700 은 부족).
    -- 0.8.13: 사용자 판정 "2배는 더" - 25m -> 50m.
    -- 탑승 중 F 상호작용 범위 실험(0.8.12): 오브젝트 쪽 트리거
    -- (프로파일 InteractiveObject)는 Pawn/PlayerPawn/LiftedupPawn 만
    -- 감지한다(팩 DefaultEngine.ini 실증). 플레이어에 LiftedupPawn
    -- 타입 + SystemVolume 채널만 overlap 하는 구체를 달아 트리거가
    -- 원거리에서도 등록되게 한다. 네이티브가 캡슐만 인정하면 무효과로
    -- 끝나는 실험이며 위험 채널(온도·와자센서)은 구조적으로 차단된다.
    mounted_interact_sphere_radius = 800.0,
    mounted_ride_loss_timeout_seconds = 0.3,
    dismount_retry_limit = 20,
    dismount_retry_seconds = 0.1,
    -- These are acceleration/deceleration rates, not per-frame velocity
    -- writes. CharacterMovement's native CalcVelocity remains authoritative.
    flight_acceleration = 1100.0,
    flight_sprint_acceleration = 1400.0,
    flight_braking_deceleration = 900.0,
    flight_descent_multiplier = 1.35,
    arrival_distance = 180.0,
    boarding_search_offset = 1200.0,
    boarding_search_height_step = 650.0,
    approach_timeout = 10.0,
    -- After a ride the helicopter flies off and is gone a few seconds later. It climbs only as much
    -- as it has to: the player may be falling, and it would soon be above what they see.
    departure_speed = 3000,
    departure_seconds = 12.0,
    departure_climbs = { 0.0, 0.2, 0.5, 1.0, 3.0 },
    departure_lookahead = 12000.0,
    departure_clearance = 1500.0,
    departure_pitch = -12.0,
    clearance_radius = 420.0,
    clearance_half_height = 420.0,
    visual_offset_x = 0.0,
    visual_offset_y = 0.0,
    visual_offset_z = 0.0,
    -- Use Palworld's keyed spring-camera override instead of a custom camera.
    -- Preserve Palworld's ordinary/aim camera state change and add only a
    -- helicopter-sized frame. The higher target shows the fuselage top and
    -- travel direction instead of looking into the belly from below.
    mounted_camera_arm_length = 1450.0,
    mounted_camera_vertical_offset = 500.0,
    mounted_camera_priority = 100,
    mounted_camera_interp_seconds = 0.18,
    post_getoff_visual_restore_ms = 100,
    visual_restore_retry_limit = 20,
    proxy_cleanup_retry_limit = 20,
    -- A deliberate second F hold may arrive while the player and Zoe are not
    -- fully visible again. Retain that one intent long enough, then fail closed.
    resummon_request_timeout_seconds = 6.0,
    -- Native movement remains authoritative. Any horizontal input supplies a
    -- camera-forward heading; the pressed key still owns movement direction.
    -- Match the stock BiggerHorse seat used by flying Pals. The marker is a
    -- transient component on the live Zoe actor, so no version-sensitive
    -- BP_NPC_GrassBoss asset needs to be replaced in the game PAK.
    -- Decoded from the stock BiggerHorse marker template used by Suzaku:
    -- FVector(10, -10, 0) and yaw 270 degrees on the Pal spine socket.
    ride_marker_offset_x = 10.0,
    ride_marker_offset_y = -10.0,
    ride_marker_offset_z = 0.0,
    ride_marker_yaw = 270.0,
    destroyed_visual_ms = 750,
}

return Constants
