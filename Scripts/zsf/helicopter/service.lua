local Result = require("zsf.result")
local UnrealParam = require("zsf.unreal_param")

local HelicopterService = {}
HelicopterService.__index = HelicopterService

local function log_enabled(logger, level)
    return type(logger) == "table"
        and (type(logger.is_enabled) ~= "function"
            or logger:is_enabled(level))
end

HelicopterService.STATES = {
    ABSENT = "ABSENT",
    APPROACHING = "APPROACHING",
    BOARDING = "BOARDING",
    MOUNTED = "MOUNTED",
    DISMOUNTING = "DISMOUNTING",
    RETURNING = "RETURNING",
    DESTROYED = "DESTROYED",
}

local DISMOUNT_RIDER_OBSERVATION = {
    ACTIVE = "ACTIVE",
    OFF = "OFF",
    OFF_COMPAT = "OFF_COMPAT",
    UNKNOWN = "UNKNOWN",
}

local TICK_KEY = "zsf_helicopter_tick"
local PARTNER_PREPARE_KEY = "zsf_helicopter_partner_prepare"
local PARTNER_PREPARE_DELAY_MS = 100
local PARTNER_PREDEPLOY_ATTEMPT_LIMIT = 3
local MACHINEGUN_FIRE_KEY = "zsf_helicopter_machinegun_fire"
local MACHINEGUN_DISPATCH_FAILURE_LIMIT = 3
local DESTROY_FINISH_KEY = "zsf_helicopter_destroy_finish"
local RECALL_SURVIVOR_RECOVERY_KEY =
    "zsf_helicopter_recall_survivor_recovery"
-- The first deferred pass runs immediately after vanilla recall. Subsequent
-- passes span two seconds so a respawning local pawn and a just-destroyed
-- proxy can settle without ever retaining either UObject between callbacks.
local RECALL_SURVIVOR_RECOVERY_BACKOFF_MS = {
    100,
    200,
    300,
    400,
    500,
    500,
}
local RECALL_SURVIVOR_RECOVERY_ATTEMPT_LIMIT =
    #RECALL_SURVIVOR_RECOVERY_BACKOFF_MS + 1
local RECALL_WORLD_FAULTS_KEY = "__ZSFHelicopterRecallWorldFaults"
local PROXY_RECOVERY_TAG_PREFIX = "ZSFHelicopterProxy_"
local PLAYER_INTERACT_SPHERE_TAG_PREFIX = "ZSFHelicopterSphere_"
local PLAYER_VISUAL_RESTORE_KEY = "zsf_helicopter_player_visual_restore"
local ZOE_VISUAL_RESTORE_KEY = "zsf_helicopter_zoe_visual_restore"
local MOUNTED_CAMERA_FLAG = "ZSFHelicopter"
local PLAYER_SHOOT_DISABLE_FLAG = "ZSFHelicopterMounted"
local ZOE_BASE_SHOOT_DISABLE_FLAG = "ZSFHelicopterMountedBaseWeapon"
-- EPalInteractiveObjectActionType::Interact1. This is the reflected enum ABI,
-- not a keyboard key code.
local PRIMARY_INTERACT_ACTION_TYPE = 1
local PRIMARY_INTERACT_INPUT_ACTIONS = { "Coop", "ReloadAndCoop" }
local PRIMARY_INTERACT_MAPPING_REFRESH_SECONDS = 1.0
-- DefaultInput.ini maps both LeftMouseButton and Gamepad_RightTrigger to
-- WeaponUse.  WBP_Key_Settings also treats WeaponUse as the user-facing
-- remap owner (RidingSkill1 is only its hidden synchronized copy), so this
-- semantic action is the sole mounted machine-gun input boundary.
local MACHINEGUN_FIRE_INPUT_ACTIONS = { "WeaponUse" }
local MACHINEGUN_FIRE_MAPPING_REFRESH_SECONDS = 1.0
local MOUNTED_KEY_GUIDE_CLASS = "WBP_PalSkill_KeyGuide_C"

local function recall_world_faults()
    local faults = rawget(_G, RECALL_WORLD_FAULTS_KEY)
    if type(faults) ~= "table" then
        faults = {}
        rawset(_G, RECALL_WORLD_FAULTS_KEY, faults)
    end
    return faults
end
local TICK_COMPLETE_RESULT = Result.ok(
    true,
    "helicopter_tick_complete",
    "helicopter_tick"
)
local TICK_INACTIVE_RESULT = Result.ok(
    false,
    "service_inactive",
    "helicopter_tick"
)

local PLAYER_INTERACTION_HOOK = {
    key = "zsf_helicopter_player_interaction",
    path = "/Script/Pal.PalInteractComponent:StartTriggerInteract",
}
local AI_DAMAGE_REACTION_PACKAGE =
    "/Game/Pal/Blueprint/Component/DamageReaction/BP_AIADamageReaction"
local AI_DAMAGE_REACTION_HOOK = {
    key = "zsf_helicopter_ai_damage_reaction",
    path = AI_DAMAGE_REACTION_PACKAGE
        .. ".BP_AIADamageReaction_C:OnDamageReaction",
}
local PARTNER_RESTRICTION_HOOK = {
    key = "zsf_helicopter_partner_restriction",
    path = "/Script/Pal.PalPartnerSkillParameterComponent:IsRestrictedByItems",
}
local PLAYER_CONTROLLER_PACKAGE =
    "/Game/Pal/Blueprint/Controller/BP_PalPlayerController"
local PARTNER_COOP_REQUEST_HOOK = {
    key = "zsf_helicopter_partner_coop_request",
    path = PLAYER_CONTROLLER_PACKAGE
        .. ".BP_PalPlayerController_C:OnStartCoopRequest",
}
-- 스톡 지도 아이콘의 UpdateMapInfo 는 SelectRotator(폰 ActorRotation,
-- MapInfo 회전, Is Local)의 Yaw 를 자식 Arrow 각도에 쓴다 (2026-08-19
-- 바이트코드 전수 해독). 탑승 중 폰 회전은 기체의 시각적 방향과 갈라져
-- 지도 방향이 틀린다. 이 BP 스크립트 훅은 post 콜백이 이 UE4SS 빌드에서
-- 발화하지 않으므로(run11 계측: before_bridge N회·after 0회 — 과거의
-- "미발화 = 갱신 경로 아님" 판정은 그 오독) pre 훅으로 잡고, 탑승 중이면
-- 아이콘의 Is Local 을 잠깐 꺼서 본문이 원격 분기 — 즉 native map_info
-- 훅이 이미 기체 방향으로 교정한 MapInfo 회전 — 를 그리게 한다. 위젯
-- 각도를 Lua 가 직접 쓰지 않으므로 쓰기 경합·인스턴스 캐시·유지 루프가
-- 구조적으로 불필요하다 (아이콘은 지도를 열 때마다 파괴·재생성되어
-- 어떤 인스턴스 캐시도 고아를 향하게 된다 — Setup Player Icon 해독).
local MAP_ICON_PLAYER_PACKAGE =
    "/Game/Pal/Blueprint/UI/UserInterface/Map/WBP_Map_IconPlayer"
local MAP_ICON_PLAYER_HOOK = {
    key = "zsf_helicopter_map_icon_heading",
    path = MAP_ICON_PLAYER_PACKAGE
        .. ".WBP_Map_IconPlayer_C:UpdateMapInfo",
}
-- 2026-08-20 위젯 재해독: 화살표 각도 기록자는 UpdateMapInfo 하나가
-- 아니다. SetPlayerStateMapInfo 가 같은 SelectRotator(폰 ActorRotation,
-- MapInfo 회전, Is Local) 패턴으로 Arrow 각도를 약 2 Hz 로 다시 쓴다 —
-- GetPlayerInfoForMap 반환을 받는 실제 고빈도 소비자가 이 함수라서,
-- run13 의 "편집이 소비되는데 화살표 불변"은 이 미훅 기록자가 즉시
-- 폰 회전으로 덮어쓴 결과였다. 두 함수 본문이 동일 패턴이므로 같은
-- pre 훅(파라미터 회전 편집 + Is Local 플립)을 공유한다.
local MAP_ICON_STATE_HOOK = {
    key = "zsf_helicopter_map_icon_state_heading",
    path = MAP_ICON_PLAYER_PACKAGE
        .. ".WBP_Map_IconPlayer_C:SetPlayerStateMapInfo",
}
-- 지도 데이터 소스. 지도 화면의 Update Player Icon 이 매 갱신마다
-- PalPlayerState:GetPlayerInfoForMap 반환 Transform 을 아이콘 위치에,
-- 그 회전을 (Is Local 이 꺼진 아이콘의) Arrow 각도에 쓴다. 네이티브
-- 함수라 post 훅이 확실히 발화하며, 반환 구조체의 회전만 기체 방향으로
-- 바꾸면 스톡 파이프라인이 스스로 우리 값을 그린다.
local PLAYER_MAP_INFO_HOOK = {
    key = "zsf_helicopter_player_map_info",
    path = "/Script/Pal.PalPlayerState:GetPlayerInfoForMap",
}
local PARTNER_SKILL_NAME_HOOK = {
    key = "zsf_helicopter_partner_skill_name",
    path = "/Script/Pal.PalUIUtility:GetPartnerSkillName",
}
local PARTNER_SKILL_DESCRIPTION_HOOK = {
    key = "zsf_helicopter_partner_skill_description",
    path = "/Script/Pal.PalUIUtility:GetPalFirstActivatedInfo",
}
local PARTNER_FORMATTED_DESCRIPTION_HOOK = {
    key = "zsf_helicopter_partner_formatted_description",
    path = "/Script/Pal.PalUIUtility:GetFormatedFirstActivatedInfoText",
}
local PARTNER_FIXED_RANK_DESCRIPTION_HOOK = {
    key = "zsf_helicopter_partner_fixed_rank_description",
    path = "/Script/Pal.PalUIUtility:GetFormatedFirstActivatedInfoTextFixedRank",
}
local PARTNER_COMPONENT_CLASS =
    "/Script/Pal.PalPartnerSkillParameterComponent"
local ZOE_PARTNER_COMPONENT_PACKAGE =
    "/Game/Mods/ZoeSupportFire/Helicopter/"
        .. "BP_ZoePartnerSkillParameterComponent"
local ZOE_PARTNER_COMPONENT_CLASS =
    "BP_ZoePartnerSkillParameterComponent_C"
local ZOE_PARTNER_COMPONENT_PATH =
    ZOE_PARTNER_COMPONENT_PACKAGE .. "." .. ZOE_PARTNER_COMPONENT_CLASS
local function partner_predeployment_actor_key(root)
    local zoe = type(root) == "table" and root.zoe or nil
    if type(zoe) ~= "table"
        or root.runtime_generation == nil
        or root.actor_generation == nil
        or zoe.actor_address == nil
        or zoe.primary_handle == nil
    then
        return nil
    end
    return table.concat({
        tostring(root.runtime_generation),
        tostring(root.actor_generation),
        tostring(zoe.actor_address),
        tostring(zoe.primary_handle),
    }, ":")
end
local function partner_predeployment_mutation_key(root)
    local zoe = type(root) == "table" and root.zoe or nil
    if type(zoe) ~= "table"
        or root.runtime_generation == nil
        or zoe.actor_address == nil
    then
        return nil
    end
    -- UNKNOWN quarantine advances actor_generation even when the same live Zoe
    -- is later rediscovered, and a very early native deployment can arrive
    -- before the first party-handle scan. Use the conservative process+address
    -- identity for the one-way Add fence. Address reuse can only suppress a new
    -- mutation; it can never authorize a duplicate one.
    return table.concat({
        tostring(root.runtime_generation),
        tostring(zoe.actor_address),
    }, ":")
end
local PARAMETER_COMPONENT_CLASS =
    "/Script/Pal.PalCharacterParameterComponent"
local RIDER_COMPONENT_CLASS =
    "/Script/Pal.PalRiderComponent"
local HOMEWARD_ACTION_CLASS = "/Game/Pal/Blueprint/Action/Common/"
    .. "BP_ActionReturnToBaseCamp.BP_ActionReturnToBaseCamp_C"
local RIDE_MARKER_COMPONENT_CLASS =
    "/Script/Pal.PalRideMarkerComponent"
local STATIC_PARAMETER_COMPONENT_CLASS =
    "/Script/Pal.PalStaticCharacterParameterComponent"
local MOVEMENT_COMPONENT_CLASS =
    "/Script/Engine.CharacterMovementComponent"
local INTERACT_COMPONENT_CLASS =
    "/Script/Pal.PalInteractComponent"
local CAPSULE_COMPONENT_CLASS =
    "/Script/Engine.CapsuleComponent"
local SPHERE_COMPONENT_CLASS =
    "/Script/Engine.SphereComponent"
local SHOOTER_COMPONENT_CLASS =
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
local HELICOPTER_RAPID_WEAPON_PACKAGE =
    "/Game/Mods/ZoeSupportFire/Helicopter/Weapons/"
        .. HELICOPTER_RAPID_WEAPON_BASE_NAME
local HELICOPTER_RAPID_WEAPON_CLASS_NAME =
    HELICOPTER_RAPID_WEAPON_BASE_NAME .. "_C"
local HELICOPTER_RAPID_WEAPON_CLASS =
    HELICOPTER_RAPID_WEAPON_PACKAGE .. "."
        .. HELICOPTER_RAPID_WEAPON_CLASS_NAME
local MACHINEGUN_FIXED_DAMAGE = 48
local MACHINEGUN_FIRE_POLL_MS = 20
local MACHINEGUN_FIRE_CATCHUP_LIMIT = 2
local HELICOPTER_AIM_MESH_COMPONENT_CLASS =
    "/Script/Engine.StaticMeshComponent"
local HELICOPTER_MACHINE_GUN_MESH_ASSET =
    "/Game/Pal/Blueprint/Character/Machine/CombatHeli/TestMesh/CombatHeli_HeliMG.CombatHeli_HeliMG"
local HELICOPTER_MACHINE_GUN_MUZZLE_SOCKET = "Socket_Muzzle"
local HELICOPTER_MACHINE_GUN_MUZZLE_LOCAL_OFFSET = {
    X = 346.2220925094973,
    Y = 0.0,
    Z = 0.000002342849256819825,
}
local HELICOPTER_MACHINE_GUN_MUZZLE_OFFSET_TOLERANCE = 1.0
local ACTION_COMPONENT_CLASS =
    "/Script/Pal.PalActionComponent"
local AI_ACTION_COMPONENT_CLASS =
    "/Script/Pal.PalAIActionComponent"
local DAMAGE_REACTION_COMPONENT_CLASS =
    "/Script/Pal.PalDamageReactionComponent"
local AI_DAMAGE_REACTION_COMPONENT_CLASS =
    "/Script/Pal.PalAIDamageReactionComponent"
local MOUNTED_DAMAGE_REACTION_FLAG = "ZSFHelicopterMounted"
-- 네이티브 액션 게이트(DLL 브리지)가 조이 캐릭터 ActionComponent 로의
-- PlayAction 을 컨텍스트별로 거부하는 대상. 탑승 중에는 전투 AI 의 사이드
-- 스텝(피격 시 옆으로 미끄러지는 루트모션 = '지멋대로 이동'·경직)을,
-- 지상 런처 단계에는 총 든 채 근접(휘두르며 발사)을 원천 차단한다. 큐에
-- 막 들어간 그 액션만 제거하며 실행 중 액션은 건드리지 않는다.
local ACTION_GATE_MOUNTED_CLASS_PATHS = {
    "/Game/Pal/Blueprint/Action/NPC/BP_NPCActionStep_Left."
        .. "BP_NPCActionStep_Left_C",
    "/Game/Pal/Blueprint/Action/NPC/BP_NPCActionStep_Right."
        .. "BP_NPCActionStep_Right_C",
}
local ACTION_GATE_LAUNCHER_CLASS_PATHS = {
    "/Game/Pal/Blueprint/Action/NPC/BP_Action_NPC_MeleeAttackWithGun."
        .. "BP_Action_NPC_MeleeAttackWithGun_C",
    "/Game/Pal/Blueprint/Action/NPC/BP_Action_NPC_MeleeAttack."
        .. "BP_Action_NPC_MeleeAttack_C",
}
local SHOOTER_SPRING_ARM_COMPONENT_CLASS =
    "/Script/Pal.PalShooterSpringArmComponent"
local GAMEPLAY_STATICS_DEFAULT =
    "/Script/Engine.Default__GameplayStatics"
local KISMET_SYSTEM_DEFAULT =
    "/Script/Engine.Default__KismetSystemLibrary"
local PAL_UTILITY_DEFAULT =
    "/Script/Pal.Default__PalUtility"
local PAL_MASTER_DATA_TABLES_DEFAULT =
    "/Script/Pal.Default__PalMasterDataTablesUtility"
local PAL_GAME_SETTING_DEFAULT = "/Script/Pal.Default__PalGameSetting"
local AK_GAMEPLAY_STATICS_DEFAULT =
    "/Script/AkAudio.Default__AkGameplayStatics"

local PROXY_PACKAGE =
    "/Game/Mods/ZoeSupportFire/Helicopter/BP_ZSFHelicopterVisualProxy"
local PROXY_CLASS = "BP_ZSFHelicopterVisualProxy_C"
local HELICOPTER_SKELETAL_MESH_ASSET =
    "/Game/Pal/Model/Other/AttackHelicopter/"
        .. "SK_AttackHelicopter.SK_AttackHelicopter"
local HELICOPTER_ANIMATION_ASSET =
    "/Game/Pal/Model/Other/AttackHelicopter/"
        .. "AS_AttackHelicopter.AS_AttackHelicopter"
local ZOE_HELICOPTER_BODY_TEXTURE_ASSET =
    "/Game/Mods/ZoeSupportFire/Helicopter/Textures/"
        .. "T_ZoeAttackHelicopter_B_pink.T_ZoeAttackHelicopter_B_pink"
local ZOE_HELICOPTER_BODY_TEXTURE_PACKAGE =
    "/Game/Mods/ZoeSupportFire/Helicopter/Textures/"
        .. "T_ZoeAttackHelicopter_B_pink"
local ZOE_HELICOPTER_BODY_TEXTURE_NAME =
    "T_ZoeAttackHelicopter_B_pink"
local HELICOPTER_BODY_TEXTURE_PARAMETER = "Base Texture"
local PROPELLER_EVENT_PACKAGE =
    "/Game/Pal/Sound/Events/SE/MapObject/OilRig/Helicopter/"
        .. "AKE_Helicopter_Propeller_Loop"
local PROPELLER_EVENT_NAME = "AKE_Helicopter_Propeller_Loop"
local PROPELLER_EVENT_OBJECT = PROPELLER_EVENT_PACKAGE
    .. "." .. PROPELLER_EVENT_NAME
local MACHINE_GUN_EVENT_ROOT =
    "/Game/Pal/Sound/Events/SE/Weapon/Gun/GatlingGun_and_MiniGun/"
local MACHINE_GUN_SOUND_EVENTS = {
    start = {
        package = MACHINE_GUN_EVENT_ROOT
            .. "AKE_GatlingGun_MiniGun_Shot",
        name = "AKE_GatlingGun_MiniGun_Shot",
    },
    loop = {
        package = MACHINE_GUN_EVENT_ROOT
            .. "AKE_GatlingGun_MiniGun_ShotLoop",
        name = "AKE_GatlingGun_MiniGun_ShotLoop",
    },
    stop = {
        package = MACHINE_GUN_EVENT_ROOT
            .. "AKE_GatlingGun_MiniGun_ShotEnd",
        name = "AKE_GatlingGun_MiniGun_ShotEnd",
    },
}

local ROCKET_PROJECTILE_PACKAGE =
    "/Game/Pal/Blueprint/Weapon/Bullet/BP_RocketBullet_NPC"
local ROCKET_PROJECTILE_CLASS_NAME = "BP_RocketBullet_NPC_C"
local ROCKET_PROJECTILE_CLASS = ROCKET_PROJECTILE_PACKAGE
    .. "." .. ROCKET_PROJECTILE_CLASS_NAME
local ROCKET_WEAPON_PACKAGE =
    "/Game/Pal/Blueprint/Weapon/NPCWeapon/BP_RocketLauncher_NPC"
local ROCKET_WEAPON_CLASS_NAME = "BP_RocketLauncher_NPC_C"
local ROCKET_WEAPON_CLASS = ROCKET_WEAPON_PACKAGE
    .. "." .. ROCKET_WEAPON_CLASS_NAME
local BULLET_CREATOR_PACKAGE =
    "/Game/Pal/Blueprint/System/BP_PalBulletCreator"
local BULLET_CREATOR_CLASS_NAME = "BP_PalBulletCreator_C"
local BULLET_CREATOR_CLASS = BULLET_CREATOR_PACKAGE
    .. "." .. BULLET_CREATOR_CLASS_NAME
-- The current-game BP_CombatHeli does not use Mzl_Bomb for its front gun.
-- CombatHeli_Gun's root is the aiming pivot below. The actual muzzle is the
-- Socket_Muzzle embedded 346.222 cm forward in the hidden CombatHeli_HeliMG
-- static mesh. Keep the pivot here and let the stock mesh apply its socket
-- offset exactly once. Mzl1_L/R remain the two bonus-rocket stations.
local MACHINE_GUN_GUIDE_REFERENCE = "CombatHeli_Gun_GEN_VARIABLE"
local MACHINE_GUN_GUIDE_LOCAL_LOCATION = {
    X = 240.5333727394957,
    Y = 0.0,
    Z = 59.38558602521957,
}
local ROCKET_MUZZLE_SOCKETS = { "Mzl1_L", "Mzl1_R" }
-- BP_RocketBullet_NPC's cooked ProjectileComp overrides the stock parent
-- values to 6000 cm/s and 0.1 gravity.  SpawnBullet may return a pooled
-- projectile whose movement, collision, visuals and exploded latch still
-- reflect its previous lifetime, so every successful spawn is restored to
-- these exact stock values before it is counted as fired.
local ROCKET_INITIAL_SPEED = 6000.0
local ROCKET_GRAVITY_SCALE = 0.1
local ROCKET_MUZZLE_CLEARANCE = 120.0
local ROCKET_MAX_POSITION_ERROR = 25.0
local ROCKET_MAX_MUZZLE_DISTANCE_FROM_CONTROLLER = 750.0
-- UI getters and the mounted Aim guide use these strings directly. Keep
-- text out of startup DataTable registration and resolve the current game
-- language when the UI requests it; global/unsupported languages use English.
local PARTNER_SKILL_TEXTS = {
    ko = {
        name = "헬기 탑승",
        description = "발동하면 조이가 무장헬기를 불러 함께 탑승하며, "
            .. "무장헬기 무기를 사용 가능하다.\n전투 중 다연장 미사일 "
            .. "런처로 사격하며, 피격시에 가끔씩 구르기로 공격을 "
            .. "회피하며, 수류탄으로 반격한다.",
        machine_gun = "기관총 사격",
    },
    en = {
        name = "Helicopter Ride",
        description = "When activated, Zoe calls in an armed helicopter "
            .. "and boards it with you, letting you use its weapons.\n"
            .. "In combat she fires a multi-guided missile launcher, "
            .. "occasionally dodge-rolls when hit, and counterattacks "
            .. "with a grenade.",
        machine_gun = "Machine Gun Fire",
    },
    ja = {
        name = "ヘリ搭乗",
        description = "発動するとゾーイが武装ヘリを呼び、共に搭乗して"
            .. "武装ヘリの武器を使用できる。\n戦闘中は多連装ミサイル"
            .. "ランチャーで射撃し、被弾時にはまれにローリングで攻撃を"
            .. "回避し、手榴弾で反撃する。",
        machine_gun = "マシンガン射撃",
    },
    ["zh-Hans"] = {
        name = "直升机搭乘",
        description = "发动后，佐伊会呼叫武装直升机并与你一同搭乘，"
            .. "可使用武装直升机的武器。\n战斗中她会使用多联装导弹"
            .. "发射器射击，受击时偶尔翻滚回避攻击，并以手榴弹反击。",
        machine_gun = "机枪扫射",
    },
    ru = {
        name = "Полёт на вертолёте",
        description = "При активации Зои вызывает боевой вертолёт и "
            .. "садится в него вместе с вами, позволяя использовать его "
            .. "вооружение.\nВ бою она стреляет из многозарядной "
            .. "ракетной установки, иногда уклоняется перекатом при "
            .. "попадании и контратакует гранатой.",
        machine_gun = "Огонь из пулемёта",
    },
}
local KISMET_INTERNATIONALIZATION_DEFAULT =
    "/Script/Engine.Default__KismetInternationalizationLibrary"

local NATIVE_BRIDGE_READY_LATCH = "ZSF_NativeBridgeReadyLatched"
local CAMERA_COLLISION_CHANNEL = 4
local COLLISION_RESPONSE_IGNORE = 0
local FLIGHT_MODE = {
    DORMANT = 0,
    APPROACH = 1,
    MOUNTED = 2,
    RETURN = 3,
}

local CONFIG = {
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
    ride_target_observe_seconds = 0.5,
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
    bonus_rocket_queue_limit = 64,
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
    mounted_player_shoot_guard_seconds = 0.5,
    mounted_ai_action_context_check_seconds = 0.5,
    mounted_control_observe_seconds = 0.5,
    mounted_ride_loss_timeout_seconds = 0.3,
    dismount_retry_limit = 20,
    dismount_retry_seconds = 0.1,
    dismount_retry_timeout_seconds = 2.0,
    -- These are acceleration/deceleration rates, not per-frame velocity
    -- writes. CharacterMovement's native CalcVelocity remains authoritative.
    flight_acceleration = 1100.0,
    flight_sprint_acceleration = 1400.0,
    flight_braking_deceleration = 900.0,
    flight_descent_multiplier = 1.35,
    vertical_speed = 1200.0,
    arrival_distance = 180.0,
    clearance_tolerance = 180.0,
    boarding_search_offset = 1200.0,
    boarding_search_height_step = 650.0,
    approach_timeout = 10.0,
    blocked_timeout = 2.0,
    return_seconds = 2.5,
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
    proxy_cleanup_retry_seconds = 0.1,
    proxy_cleanup_timeout_seconds = 2.0,
    -- A deliberate second F hold may arrive while the detached proxy is still
    -- completing its return or while the bounded visibility lease is active.
    -- Retain that one intent long enough for both transitions, then fail closed.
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

local function non_nil(value)
    return value ~= nil, "expected a non-nil value"
end

local function copy_vector(value)
    if value == nil then
        return nil
    end
    return { X = value.X, Y = value.Y, Z = value.Z }
end

local function same_vector(left, right, tolerance)
    if type(left) ~= "table" or type(right) ~= "table" then
        return false
    end
    local limit = tonumber(tolerance) or 0.001
    local lx, ly, lz = tonumber(left.X), tonumber(left.Y), tonumber(left.Z)
    local rx, ry, rz = tonumber(right.X), tonumber(right.Y), tonumber(right.Z)
    if lx == nil or ly == nil or lz == nil
        or rx == nil or ry == nil or rz == nil
    then
        return false
    end
    return math.abs(lx - rx) <= limit
        and math.abs(ly - ry) <= limit
        and math.abs(lz - rz) <= limit
end

local function copy_fixed_point(value)
    if value == nil then
        return nil
    end
    local ok, raw = pcall(function()
        return value.Value
    end)
    raw = ok and tonumber(raw) or nil
    if raw == nil then
        return nil
    end
    return { Value = raw }
end

local function add(left, right)
    return {
        X = left.X + right.X,
        Y = left.Y + right.Y,
        Z = left.Z + right.Z,
    }
end

local function subtract(left, right)
    return {
        X = left.X - right.X,
        Y = left.Y - right.Y,
        Z = left.Z - right.Z,
    }
end

local function length(value)
    return math.sqrt(
        value.X * value.X
            + value.Y * value.Y
            + value.Z * value.Z
    )
end

local function distance(left, right)
    return length(subtract(left, right))
end

local function spawn_transform(location, rotation)
    -- Helicopter spawn rotation only uses yaw. Supplying the equivalent FQuat
    -- keeps the deferred spawn transform native and avoids a zero/default
    -- transform before Construction Script and BeginPlay run.
    local half_yaw = math.rad(((rotation or {}).Yaw or 0.0) * 0.5)
    return {
        Rotation = {
            X = 0.0,
            Y = 0.0,
            Z = math.sin(half_yaw),
            W = math.cos(half_yaw),
        },
        Translation = copy_vector(location),
        Scale3D = { X = 1.0, Y = 1.0, Z = 1.0 },
    }
end

local function direction_transform(location, direction)
    local horizontal = math.sqrt(
        direction.X * direction.X + direction.Y * direction.Y
    )
    local pitch = math.atan(direction.Z, horizontal)
    local yaw = math.atan(direction.Y, direction.X)
    local half_pitch = pitch * 0.5
    local half_yaw = yaw * 0.5
    local sp = math.sin(half_pitch)
    local cp = math.cos(half_pitch)
    local sy = math.sin(half_yaw)
    local cy = math.cos(half_yaw)
    return {
        Rotation = {
            X = sp * sy,
            Y = -sp * cy,
            Z = cp * sy,
            W = cp * cy,
        },
        Translation = copy_vector(location),
        Scale3D = { X = 1.0, Y = 1.0, Z = 1.0 },
    }
end

local function direction_rotation(direction)
    local horizontal = math.sqrt(
        direction.X * direction.X + direction.Y * direction.Y
    )
    return {
        Pitch = math.deg(math.atan(direction.Z, horizontal)),
        Roll = 0.0,
        Yaw = math.deg(math.atan(direction.Y, direction.X)),
    }
end

local function scaled(value, multiplier)
    return {
        X = value.X * multiplier,
        Y = value.Y * multiplier,
        Z = value.Z * multiplier,
    }
end

local function normalized_direction(value)
    if value == nil
        or type(value.X) ~= "number"
        or type(value.Y) ~= "number"
        or type(value.Z) ~= "number"
    then
        return nil
    end
    local magnitude = math.sqrt(
        value.X * value.X + value.Y * value.Y + value.Z * value.Z
    )
    if magnitude <= 0.001 then
        return nil
    end
    return {
        X = value.X / magnitude,
        Y = value.Y / magnitude,
        Z = value.Z / magnitude,
    }
end

local function rounded_integer(value)
    value = value or 0.0
    if value >= 0.0 then
        return math.floor(value + 0.5)
    end
    return math.ceil(value - 0.5)
end

local unwrap = UnrealParam.unwrap

local function exact_boolean(value)
    return type(value) == "boolean", "expected an exact boolean"
end

local function reflected_value_text(value)
    local current = unwrap(value)
    if current == nil then
        current = value
    end
    if current == nil then
        return "<nil>"
    end
    local converted, text = pcall(function()
        return current:ToString()
    end)
    if converted and text ~= nil then
        return tostring(text)
    end
    local stringified, fallback = pcall(tostring, current)
    return stringified and fallback or "<unprintable>"
end

-- 신원 비교용 평문 판독. 래퍼 문자열(RemoteUnrealParam·유저데이터
-- 주소·FString 래퍼)은 비교 불능이므로 nil 로 강등한다 - 0.7.4
-- 실게임에서 PlayerName 판독이 래퍼 문자열로 나와 로컬 지도 아이콘을
-- 원격으로 오판했다(outcome=remote_icon 실증, TMap Find 의 ToString
-- 결함과 동족).
local function comparable_text(value)
    local text = reflected_value_text(value)
    if type(text) ~= "string"
        or text == ""
        or text == "<nil>"
        or text == "<unprintable>"
        or text:find("RemoteUnrealParam", 1, true) ~= nil
        or text:find("userdata", 1, true) ~= nil
        or text:find("FString", 1, true) ~= nil
    then
        return nil
    end
    return text
end

local function read_reflected_validity(object)
    return object:IsValid()
end

local function invoke_reflected_method(object, method_name, ...)
    return object[method_name](object, ...)
end

local function reflected_call(object, method_name, ...)
    -- This compact route bypasses UE:method. Its callers use UObject game
    -- functions, not FName/RemoteUnrealParam operations; validate before the
    -- __index lookup, including diagnostic snapshots and delayed readbacks.
    if type(object) == "userdata"
        or (type(object) == "table" and rawget(object, "IsValid") ~= nil)
    then
        local checked, live = pcall(read_reflected_validity, object)
        if not checked or live ~= true then
            return false, nil, "reflection owner is not verified live"
        end
    end
    -- This helper exposes only the first return value. Forward varargs through
    -- pcall directly; do not allocate two packs and capture closures per read.
    local dispatched, value = pcall(invoke_reflected_method, object, method_name, ...)
    if dispatched ~= true then
        return false, nil, reflected_value_text(value)
    end
    return true, value, nil
end

local function reflected_result_value(ok, value)
    if ok then
        return value
    end
    return "<unavailable>"
end

local function object_full_name(object)
    object = unwrap(object)
    if object == nil then
        return "<nil>"
    end
    local ok, value = reflected_call(object, "GetFullName")
    return ok and reflected_value_text(value) or "<unavailable>"
end

function HelicopterService.new(root, ue, logger, hooks, actions, options)
    local settings = options or {}
    local service = setmetatable({
        root = root,
        ue = ue,
        logger = logger,
        hooks = hooks,
        actions = actions,
        active = false,
        user_enabled = true,
        user_transition_pending = false,
        component_class_cache = {},
        hooks_installed = false,
        partner_coop_request_hook_installed = false,
        partner_coop_request_hook_attempt_address = nil,
        partner_coop_request_hook_retry_at = 0.0,
        mounted_damage_reaction_hook_installed = false,
        proxy_class = nil,
        proxy_class_generation = nil,
        proxy_preload_attempt_generation = nil,
        controller_actor = nil,
        helicopter_actor = nil,
        proxy_recovery_tag = nil,
        proxy_world_address = nil,
        proxy_player_address = nil,
        proxy_runtime_generation = nil,
        proxy_actor_generation = nil,
        proxy_deployment_serial = nil,
        helicopter_visual = nil,
        helicopter_skeletal_mesh = nil,
        helicopter_animation = nil,
        helicopter_session_serial = 0,
        session_token = nil,
        clearance_repositioned = false,
        zoe_camera_collision_snapshot = nil,
        zoe_state_snapshot = nil,
        zoe_shooter_snapshot = nil,
        ride_target_override_lease = nil,
        mounted_camera_booms = {},
        mounted_camera_framing_active = false,
        player_visual_snapshot = nil,
        player_visual_restore_snapshot = nil,
        player_visual_owned = false,
        zoe_visual_snapshot = nil,
        zoe_visual_restore_snapshot = nil,
        zoe_visual_owned = false,
        character_visual_restore_contexts = {},
        character_visual_restore_serial = 0,
        mounted_zoe_mesh_tick_snapshot = nil,
        visual_restore_blocked = false,
        player = nil,
        player_controller = nil,
        player_interact_component = nil,
        player_interact_sphere = nil,
        player_interact_sphere_address = nil,
        player_interact_sphere_tag = nil,
        player_interact_sphere_owner_address = nil,
        zoe_interact_component = nil,
        zoe_interact_component_created = false,
        zoe = nil,
        player_parameter = nil,
        zoe_parameter = nil,
        partner_component = nil,
        partner_component_created = false,
        partner_component_class = nil,
        partner_component_class_generation = nil,
        partner_component_deployment_active = nil,
        partner_component_recovery_key = nil,
        partner_component_retry_after = 0.0,
        partner_component_retry_actor_generation = nil,
        partner_component_retry_deployment_serial = nil,
        partner_lifecycle_serial = 0,
        partner_prepare_deployment_serial = nil,
        partner_prepare_generation = nil,
        partner_prepare_pending = false,
        partner_prepare_scheduled_serial = nil,
        partner_predeploy_epoch_key = nil,
        partner_component_add_mutation_key = nil,
        partner_component_add_attempted_keys = {},
        partner_predeploy_success_key = nil,
        partner_predeploy_attempts = 0,
        partner_component_add_attempted = false,
        partner_predeploy_ready = false,
        partner_predeploy_component_address = nil,
        partner_predeploy_runtime_generation = nil,
        partner_predeploy_actor_generation = nil,
        partner_predeploy_actor_address = nil,
        partner_predeploy_primary_handle = nil,
        mounted_partner_component_tick_snapshot = nil,
        mounted_ai_action_component_tick_snapshot = nil,
        mounted_damage_reaction_lease = nil,
        boarding_weapon_wait_signature = nil,
        gameplay_statics = nil,
        kismet_system = nil,
        pal_utility = nil,
        pal_master_data_tables = nil,
        pal_game_setting = nil,
        ak_gameplay_statics = nil,
        propeller_event = nil,
        propeller_actor = nil,
        propeller_playing_id = nil,
        rider_component = nil,
        ride_marker = nil,
        ride_marker_created = false,
        mounted_active_skill_slot = nil,
        mounted_active_skill_slot_address = nil,
        mounted_player_shooter = nil,
        mounted_player_shooter_address = nil,
        mounted_player_shoot_blocked = false,
        mounted_player_shoot_leases = {},
        mounted_zoe_shooter = nil,
        mounted_zoe_shooter_address = nil,
        mounted_zoe_shoot_blocked = false,
        mounted_zoe_shoot_leases = {},
        mounted_machinegun_component = nil,
        mounted_machinegun_component_address = nil,
        mounted_machinegun_component_created = false,
        mounted_machinegun_fixed_damage = nil,
        mounted_machinegun_class = nil,
        machinegun_static_mesh = nil,
        mounted_machinegun_aim_mesh = nil,
        mounted_machinegun_aim_mesh_address = nil,
        mounted_machinegun_aim_mesh_created = false,
        mounted_machinegun_muzzle_socket_verified = false,
        mounted_machinegun_muzzle_local_offset = nil,
        mounted_machinegun_trigger_down = false,
        mounted_machinegun_fire_loop_active = false,
        mounted_machinegun_fire_loop_component_address = nil,
        mounted_machinegun_fire_loop_session_token = nil,
        mounted_machinegun_fire_loop_mount_serial = nil,
        mounted_machinegun_fire_next_shot_at = nil,
        mounted_machinegun_fire_callback_context = nil,
        mounted_machinegun_direct_shot_consecutive_failures = 0,
        mounted_machinegun_fire_fault_latched = false,
        mounted_machinegun_fire_key_names = {},
        mounted_machinegun_fire_mapping_player_input_address = nil,
        mounted_machinegun_fire_mapping_signature = nil,
        next_mounted_machinegun_fire_mapping_refresh_at = 0.0,
        mounted_machinegun_next_trial_at = 0.0,
        mounted_machinegun_cadence_last_at = nil,
        mounted_machinegun_cadence_last_count = nil,
        mounted_machinegun_cadence_next_at = 0.0,
        mounted_machinegun_sound_events = {},
        mounted_machinegun_sound_actor = nil,
        mounted_machinegun_sound_playing = false,
        mounted_machinegun_sound_playing_id = nil,
        rocket_projectile_class = nil,
        rocket_weapon = nil,
        bullet_creator = nil,
        next_rocket_muzzle_index = 1,
        pending_machinegun_shots = {},
        mounted_session = nil,
        pending_boarding = nil,
        native_ride_lost_since = nil,
        native_ride_lifecycle_transition_depth = 0,
        native_getoff_transaction = nil,
        dismount_reason = nil,
        dismount_next_state = nil,
        dismount_attempts = 0,
        dismount_blocked = false,
        dismount_contained = false,
        dismount_stale_retained = false,
        dismount_deadline = 0.0,
        next_dismount_retry_at = 0.0,
        proxy_cleanup_pending = false,
        proxy_cleanup_blocked = false,
        proxy_cleanup_actor = nil,
        proxy_cleanup_transaction = nil,
        proxy_cleanup_serial = 0,
        proxy_cleanup_attempts = 0,
        proxy_cleanup_deadline = 0.0,
        next_proxy_cleanup_at = 0.0,
        proxy_cleanup_release_tick = 0,
        proxy_spawn_in_progress_token = nil,
        resummon_request = nil,
        post_dismount_reboard_lease = nil,
        post_dismount_probe_serial = 0,
        landing_assist_active = nil,
        landing_assist_serial = 0,
        destroyed_visual_transaction = nil,
        destroyed_visual_serial = 0,
        map_icon_local_restore_context = nil,
        map_session_references_retired = false,
        map_session_retirement_epoch = nil,
        recall_retirement_serial = 0,
        recalled_deployment_retired = false,
        recall_action_retirement_pending = false,
        recall_survivor_cleanup = nil,
        recall_recovery_fault_latched = false,
        recall_recovery_fault_reason = nil,
        recall_recovery_fault_world_address = nil,
        tick_serial = 0,
        tick_driver = "unstarted",
        view_snapshot = nil,
        static_parameter = nil,
        zoe_movement_snapshot = nil,
        ride_aim_speed_rate_snapshot = nil,
        zoe_receive_damage_rate_snapshot = nil,
        mounted_damage_mode = nil,
        movement = nil,
        state = HelicopterService.STATES.ABSENT,
        partner_interaction_latched = false,
        partner_hold_armed = false,
        partner_hold_consumed = false,
        partner_hold_cycle_active = false,
        pending_native_partner_request = nil,
        mounted_interact_cycle = nil,
        mounted_interact_dispatch_active = false,
        mounted_native_interact_seen = false,
        mounted_interact_cleared_flags = nil,
        mounted_interact_key_names = {},
        mounted_interact_mapping_player_input_address = nil,
        mounted_interact_mapping_signature = nil,
        next_mounted_interact_mapping_refresh_at = 0.0,
        mounted_player_name = nil,
        next_mounted_interact_enable_check_at = 0.0,
        next_map_heading_probe_log_at = 0.0,
        map_icon_probe_counts = {},
        input_keys = {},
        last_tick_clock = nil,
        next_context_check_at = 0.0,
        next_health_check_at = 0.0,
        next_ride_target_observe_at = 0.0,
        next_mounted_combat_context_refresh_at = 0.0,
        next_mounted_player_shoot_guard_at = 0.0,
        next_mounted_ai_action_context_check_at = 0.0,
        next_mounted_control_observe_at = 0.0,
        mounted_control_signature = nil,
        context_actor_generation = nil,
        context_deployment_serial = nil,
        last_distance = nil,
        last_progress_at = nil,
        approach_started_at = nil,
        return_started_at = nil,
        boarding_destination = nil,
        passengers_hidden_at = nil,
        player_attached = false,
        zoe_attached = false,
        partner_component_verified = false,
        partner_toggle_ui_active = false,
        partner_restriction_override_logged = false,
        partner_restriction_override_failure_logged = false,
        partner_ui_name_override_logged = false,
        partner_ui_name_failure_logged = false,
        partner_ui_description_override_logged = false,
        partner_ui_description_failure_logged = false,
        random = settings.random or math.random,
    }, HelicopterService)
    root.helicopter = {
        active = false,
        user_enabled = true,
        user_transition_pending = false,
        state = HelicopterService.STATES.ABSENT,
        controller_address = nil,
        helicopter_address = nil,
        proxy_address = nil,
        proxy_recovery_tag = nil,
        proxy_world_address = nil,
        proxy_player_address = nil,
        proxy_runtime_generation = nil,
        proxy_actor_generation = nil,
        proxy_deployment_serial = nil,
        session_serial = 0,
        controller_mode = "unresolved",
        proxy_mode = "unresolved",
        partner_skill_ready = false,
        partner_component_prepared = false,
        partner_component_prepare_pending = false,
        partner_component_retry_after = 0.0,
        partner_component_retry_reason = nil,
        partner_component_predeploy_attempts = 0,
        partner_component_predeployed = false,
        partner_component_tick_isolated = false,
        ai_action_component_tick_isolated = false,
        partner_skill_name = "None",
        partner_skill_active = false,
        partner_skill_player_trigger = false,
        partner_skill_toggle = false,
        partner_skill_can_exec = false,
        partner_skill_can_exec_coop = false,
        summon_attempts = 0,
        summon_successes = 0,
        clearance_rejections = 0,
        blocked_rejections = 0,
        mount_count = 0,
        boarding_confirmation_retries = 0,
        boarding_confirmation_failures = 0,
        mounted_combat_context_ready = false,
        mounted_combat_context_retries = 0,
        mounted_combat_context_failures = 0,
        mounted_combat_context_successes = 0,
        dismount_count = 0,
        dismount_containments = 0,
        dismount_failures = 0,
        dismount_retries = 0,
        visual_restore_repairs = 0,
        visual_restore_failures = 0,
        proxy_cleanup_attempts = 0,
        proxy_cleanup_failures = 0,
        proxy_cleanup_successes = 0,
        resummon_requests = 0,
        resummon_dispatches = 0,
        resummon_expirations = 0,
        native_getoff_calls = 0,
        fallback_getoff_calls = 0,
        condensation_level = 0,
        mounted_flight_speed = CONFIG.flight_speed,
        mounted_sprint_speed = CONFIG.flight_sprint_speed,
        mounted_aim_speed_overrides = 0,
        mounted_aim_speed_restores = 0,
        mounted_aim_speed_failures = 0,
        active_skill_slot_address = nil,
        mounted_zoe_shooter_address = nil,
        mounted_player_shoot_blocks = 0,
        mounted_player_shoot_reapplications = 0,
        mounted_player_shoot_restores = 0,
        mounted_player_shoot_block_failures = 0,
        mounted_player_shooter_replacements = 0,
        mounted_zoe_shoot_blocks = 0,
        mounted_zoe_shoot_reapplications = 0,
        mounted_zoe_shoot_restores = 0,
        mounted_zoe_shoot_block_failures = 0,
        mounted_zoe_shooter_replacements = 0,
        mounted_combat_context_recoveries = 0,
        mounted_machinegun_component_creates = 0,
        mounted_machinegun_component_destroys = 0,
        mounted_machinegun_component_failures = 0,
        mounted_machinegun_trigger_pulls = 0,
        mounted_machinegun_trigger_releases = 0,
        mounted_machinegun_fire_loop_starts = 0,
        mounted_machinegun_fire_loop_stops = 0,
        mounted_machinegun_fire_loop_schedule_failures = 0,
        mounted_machinegun_direct_shots = 0,
        mounted_machinegun_direct_shot_failures = 0,
        mounted_machinegun_fire_fault_latches = 0,
        mounted_machinegun_fire_mapping_keys = "unresolved",
        mounted_machinegun_fire_mapping_failures = 0,
        mounted_machinegun_aim_updates = 0,
        mounted_machinegun_aim_failures = 0,
        mounted_machinegun_sound_starts = 0,
        mounted_machinegun_sound_stops = 0,
        mounted_machinegun_sound_failures = 0,
        mounted_machinegun_cadence_samples = 0,
        mounted_machinegun_cadence_observed_shots = 0,
        mounted_machinegun_cadence_last_rps = 0.0,
        mounted_machinegun_cadence_peak_rps = 0.0,
        mounted_machinegun_cadence_read_failures = 0,
        mounted_machinegun_shoot_interval_readback = nil,
        mounted_machinegun_damage_readback = nil,
        mounted_machinegun_stats_source = "blueprint_cdo_fixed",
        mounted_machinegun_class = HELICOPTER_RAPID_WEAPON_CLASS,
        mounted_machinegun_aim_rotation_source = "unavailable",
        mounted_machinegun_aim_point_source = "unavailable",
        mounted_machinegun_aim_trace_hits = 0,
        mounted_machinegun_aim_trace_fallbacks = 0,
        mounted_machinegun_ammo_model = "component_unlimited",
        mounted_machinegun_damage = MACHINEGUN_FIXED_DAMAGE,
        mounted_machinegun_shoot_interval =
            CONFIG.machinegun_shoot_interval,
        bonus_rocket_trial_interval = CONFIG.bonus_rocket_trial_interval,
        boarding_weapon_waits = 0,
        mounted_player_damage_observations = 0,
        mounted_zoe_damage_observations = 0,
        propeller_starts = 0,
        propeller_stops = 0,
        propeller_failures = 0,
        propeller_playing_id = nil,
        rocket_trials = 0,
        rocket_shots_queued = 0,
        rocket_pending_shots = 0,
        rocket_queue_drops = 0,
        rockets_fired = 0,
        rocket_failures = 0,
        rocket_projectiles_initialized = 0,
        rocket_initial_speed = ROCKET_INITIAL_SPEED,
        rocket_gravity_scale = ROCKET_GRAVITY_SCALE,
        rocket_muzzle_clearance = ROCKET_MUZZLE_CLEARANCE,
        rocket_max_muzzle_distance_from_controller =
            ROCKET_MAX_MUZZLE_DISTANCE_FROM_CONTROLLER,
        rocket_filtered_unmounted = 0,
        rocket_filtered_not_aiming = 0,
        rocket_filtered_wrong_shooter = 0,
        rocket_filtered_wrong_weapon = 0,
        rocket_projectile_class = ROCKET_PROJECTILE_CLASS,
        rocket_weapon_class = ROCKET_WEAPON_CLASS,
        machinegun_guide = MACHINE_GUN_GUIDE_REFERENCE,
        machinegun_guide_local_x = MACHINE_GUN_GUIDE_LOCAL_LOCATION.X,
        machinegun_guide_local_y = MACHINE_GUN_GUIDE_LOCAL_LOCATION.Y,
        machinegun_guide_local_z = MACHINE_GUN_GUIDE_LOCAL_LOCATION.Z,
        machinegun_mesh = HELICOPTER_MACHINE_GUN_MESH_ASSET,
        machinegun_muzzle_socket = HELICOPTER_MACHINE_GUN_MUZZLE_SOCKET,
        machinegun_muzzle_socket_verified = false,
        rocket_muzzle = table.concat(ROCKET_MUZZLE_SOCKETS, ","),
        rocket_muzzle_left = ROCKET_MUZZLE_SOCKETS[1],
        rocket_muzzle_right = ROCKET_MUZZLE_SOCKETS[2],
        rocket_muzzle_left_fires = 0,
        rocket_muzzle_right_fires = 0,
        rocket_owner = "Zoe",
        boarding_voice_requests = 0,
        boarding_voice_deferred_missing_asset = 0,
        mounted_machinegun_text_updates = 0,
        mounted_machinegun_text_failures = 0,
        partner_ui_name_overrides = 0,
        partner_ui_name_failures = 0,
        partner_ui_description_overrides = 0,
        partner_ui_description_failures = 0,
        mounted_heading_syncs = 0,
        mounted_heading_sync_failures = 0,
        mounted_zoe_mesh_tick_suspensions = 0,
        mounted_zoe_mesh_tick_restores = 0,
        mounted_zoe_mesh_tick_failures = 0,
        sp_sessions = 0,
        sp_restores = 0,
        sp_failures = 0,
        sp_retries = 0,
        shooter_disable_restores = 0,
        shooter_disable_restore_skips = 0,
        zoe_shooter_trigger_quiesces = 0,
        zoe_shooter_trigger_quiesce_failures = 0,
        post_dismount_idle_shooter_resets = 0,
        ride_target_override_clears = 0,
        ride_target_override_restores = 0,
        ride_target_override_skips = 0,
        ride_target_override_failures = 0,
        ride_target_override_retirements = 0,
        native_ride_loss_grace_samples = 0,
        reduced_damage_hits = 0,
        zoe_zero_events = 0,
        partner_toggle_dispatches = 0,
        partner_hold_fallback_dispatches = 0,
        partner_hold_interaction_blocks = 0,
        partner_hold_glider_blocks = 0,
        partner_hold_native_coalesces = 0,
        mounted_interact_mapping_keys = "unresolved",
        mounted_interact_mapping_failures = 0,
        native_partner_requests = 0,
        native_partner_request_coalesces = 0,
        native_partner_request_dispatches = 0,
        native_partner_request_rejections = 0,
        native_partner_request_pending = false,
        partner_coop_request_hook_installs = 0,
        partner_coop_request_hook_failures = 0,
        mounted_interact_dispatches = 0,
        mounted_interact_native_cycles = 0,
        mounted_interact_dispatch_failures = 0,
        mounted_interact_flag_clears = 0,
        partner_component_tick_suspensions = 0,
        partner_component_tick_restores = 0,
        partner_component_tick_failures = 0,
        partner_component_tick_already_disabled = 0,
        ai_action_component_tick_suspensions = 0,
        ai_action_component_tick_reapplications = 0,
        ai_action_component_replacements = 0,
        ai_action_component_tick_restores = 0,
        ai_action_component_tick_failures = 0,
        ai_action_component_tick_already_disabled = 0,
        mounted_character_action_preemptions = 0,
        mounted_character_action_preempt_failures = 0,
        mounted_damage_reaction_acquisitions = 0,
        mounted_damage_reaction_restores = 0,
        mounted_damage_reaction_failures = 0,
        mounted_damage_reaction_hook_events = 0,
        mounted_damage_reaction_hook_suppressions = 0,
        mounted_damage_reaction_hook_failures = 0,
        mounted_control_observations = 0,
        mounted_control_changes = 0,
        component_class_cache_hits = 0,
        component_class_cache_misses = 0,
        tick_driver = "unstarted",
        tick_driver_fallbacks = 0,
        tick_count = 0,
        tick_halt_count = 0,
        tick_loop_registrations = 0,
        tick_wake_count = 0,
        partner_restriction_overrides = 0,
        partner_restriction_override_failures = 0,
        teardown_count = 0,
        recall_survivor_recovery_attempts = 0,
        recall_survivor_recovery_successes = 0,
        recall_survivor_recovery_failures = 0,
        recall_proxy_recovery_successes = 0,
        recall_proxy_destroy_dispatches = 0,
        recall_proxy_absence_verifications = 0,
        recall_player_sphere_recovery_successes = 0,
        recall_player_sphere_orphans = 0,
        recall_player_identity_mismatches = 0,
        recall_recovery_fault_latched = false,
        recall_recovery_fault_reason = nil,
        recall_recovery_fault_world_address = nil,
        recall_recovery_fault_latches = 0,
        last_reason = "runtime_created",
    }
    return service
end

function HelicopterService:is_valid(object)
    return self.ue:is_valid(object).ok
end

function HelicopterService:address(object)
    local result = self.ue:address(object)
    if not result.ok then
        return nil
    end
    return tostring(result.value)
end

function HelicopterService:is_same(left, right)
    if not self:is_valid(left) or not self:is_valid(right) then
        return false
    end
    return self:address(left) == self:address(right)
end

-- Only the synchronous LoadMapPre cleanup transaction may discard a lease
-- without dereferencing its UObject wrappers. map_loading alone is not enough:
-- a failed map-post resume deliberately leaves that flag set while the new
-- world is still alive. Actor/deployment generations are intentionally not
-- compared here because an older failed recall lease still belongs to the
-- retiring service/world and must not block map cleanup.
function HelicopterService:is_map_loading_retirement(record)
    return type(record) == "table"
        and self.root.map_loading == true
        and self.root.map_cleanup_complete ~= true
        and self.root.map_retirement_active == true
        and self.root.map_retirement_epoch == self.root.map_transition_serial
        and record.runtime_generation == self.root.runtime_generation
end

-- LoadMapPre is the one lifecycle boundary where the old UWorld owns final
-- UObject destruction. A next-tick GetOff confirmation can never arrive after
-- that world stops ticking, so retire every old-world wrapper without reading
-- or restoring it. This authority exists only inside the exact synchronous map
-- retirement transaction checked above; ordinary clear/hot reload stays
-- fail-closed.
function HelicopterService:retire_map_loading_session_references(reason)
    local retirement = {
        runtime_generation = self.root.runtime_generation,
    }
    if not self:is_map_loading_retirement(retirement) then
        return false
    end
    self:release_mounted_sp_lease(self.mounted_session)
    local retirement_epoch = self.root.map_retirement_epoch
    if self.map_session_references_retired == true
        and self.map_session_retirement_epoch == retirement_epoch
    then
        return true
    end

    -- An exact LoadMapPre supersedes deferred same-world recall recovery: the
    -- retiring UWorld now owns destruction of every survivor.  Invalidate the
    -- copied callback by serial before clear() cancels the registry entry, and
    -- discard only scalar intent so no old wrapper is inspected and no false
    -- UNKNOWN fault is persisted for a world that is already being destroyed.
    self.recall_retirement_serial =
        (self.recall_retirement_serial or 0) + 1
    self.recall_survivor_cleanup = nil
    self.recall_action_retirement_pending = false
    self.root.helicopter.recall_retirement_serial =
        self.recall_retirement_serial

    if type(self.ride_target_override_lease) == "table" then
        self.root.helicopter.ride_target_override_retirements =
            self.root.helicopter.ride_target_override_retirements + 1
    end
    for _, context in ipairs({
        self.mounted_machinegun_fire_callback_context,
        self.map_icon_local_restore_context,
        self.landing_assist_active,
        self.destroyed_visual_transaction,
    }) do
        if type(context) == "table" then
            rawset(context, "finished", true)
            rawset(context, "retired", true)
            rawset(context, "component", nil)
            rawset(context, "widget", nil)
            rawset(context, "zoe", nil)
            rawset(context, "ai_component", nil)
            rawset(context, "restore_ai", nil)
        end
    end
    for _, context in pairs(self.character_visual_restore_contexts or {}) do
        if type(context) == "table" then
            rawset(context, "retired", true)
            rawset(context, "snapshot", nil)
        end
    end
    self.character_visual_restore_contexts = {}

    local reference_fields = {
        "controller_actor",
        "helicopter_actor",
        "helicopter_visual",
        "helicopter_body_material",
        "player",
        "player_controller",
        "zoe",
        "rider_component",
        "ride_marker",
        "player_interact_component",
        "player_interact_sphere",
        "zoe_interact_component",
        "partner_component",
        "player_parameter",
        "zoe_parameter",
        "static_parameter",
        "movement",
        "zoe_movement_snapshot",
        "zoe_state_snapshot",
        "zoe_camera_collision_snapshot",
        "zoe_shooter_snapshot",
        "player_visual_snapshot",
        "player_visual_restore_snapshot",
        "zoe_visual_snapshot",
        "zoe_visual_restore_snapshot",
        "mounted_zoe_mesh_tick_snapshot",
        "mounted_partner_component_tick_snapshot",
        "mounted_ai_action_component_tick_snapshot",
        "mounted_damage_reaction_lease",
        "ride_target_override_lease",
        "mounted_session",
        "pending_boarding",
        "native_getoff_transaction",
        "mounted_active_skill_slot",
        "mounted_player_shooter",
        "mounted_zoe_shooter",
        "mounted_machinegun_component",
        "mounted_machinegun_aim_mesh",
        "mounted_machinegun_fire_callback_context",
        "mounted_machinegun_sound_actor",
        "propeller_event",
        "propeller_actor",
        "landing_assist_active",
        "landing_ai_restore_pending",
        "destroyed_visual_transaction",
        "map_icon_local_restore_context",
        "proxy_cleanup_actor",
        "proxy_cleanup_transaction",
    }
    for _, field in ipairs(reference_fields) do
        rawset(self, field, nil)
    end

    self.session_token = nil
    self.ride_marker_created = false
    -- These flags own the same old-world passenger as the discarded
    -- snapshots. Leaving player_attached set makes the first post-reentry
    -- recall invent detach/visibility work with no mounted_session identity,
    -- then latch player_identity_unknown against the NEW world. Only this
    -- exact synchronous map-retirement boundary may forget that ownership;
    -- ordinary GetOff/recall still require verified cleanup.
    self.player_attached = false
    self.zoe_attached = false
    self.player_visual_owned = false
    self.zoe_visual_owned = false
    self.passengers_hidden_at = nil
    self.player_interact_sphere_address = nil
    self.player_interact_sphere_tag = nil
    self.player_interact_sphere_owner_address = nil
    self.mounted_camera_booms = {}
    self.mounted_camera_framing_active = false
    self.mounted_player_shoot_leases = {}
    self.mounted_zoe_shoot_leases = {}
    self.mounted_machinegun_sound_events = {}
    self.mounted_machinegun_sound_playing = false
    self.mounted_machinegun_sound_playing_id = nil
    self.propeller_playing_id = nil
    self.proxy_cleanup_pending = false
    self.proxy_cleanup_blocked = false
    self.proxy_cleanup_attempts = 0
    self.proxy_cleanup_deadline = 0.0
    self.next_proxy_cleanup_at = 0.0
    self.proxy_cleanup_release_tick = 0
    self.dismount_reason = nil
    self.dismount_next_state = nil
    self.dismount_attempts = 0
    self.dismount_blocked = false
    self.dismount_contained = false
    self.dismount_stale_retained = false
    self.dismount_deadline = 0.0
    self.next_dismount_retry_at = 0.0
    self.native_ride_lost_since = nil
    self.pending_boarding = nil
    self.mounted_session = nil
    self.state = HelicopterService.STATES.ABSENT
    self:release_mounted_damage_reaction_hook(
        reason or "load_map_pre_retirement"
    )

    local helicopter = self.root.helicopter
    helicopter.active = false
    helicopter.state = HelicopterService.STATES.ABSENT
    helicopter.controller_address = nil
    helicopter.helicopter_address = nil
    helicopter.proxy_address = nil
    helicopter.proxy_recovery_tag = nil
    helicopter.proxy_world_address = nil
    helicopter.proxy_player_address = nil
    helicopter.proxy_runtime_generation = nil
    helicopter.proxy_actor_generation = nil
    helicopter.proxy_deployment_serial = nil
    helicopter.mounted_combat_context_ready = false
    helicopter.partner_skill_ready = false
    helicopter.last_reason = reason or "load_map_pre_retirement"
    self.map_session_references_retired = true
    self.map_session_retirement_epoch = retirement_epoch
    self.logger:emit("INFO", "helicopter_map_session_references_retired", {
        reason = reason or "load_map_pre_retirement",
    })
    return true
end

function HelicopterService:is_grassboss_actor(actor)
    actor = unwrap(actor)
    return self:is_valid(actor)
        and object_full_name(actor):find("BP_NPC_GrassBoss_C", 1, true) ~= nil
end

-- mode: nil(전체) | "name_only"(이름 1회) | "verify"(검증 4필드).
-- 소환 pre 훅 안의 before/after 이중 배터리(각 6~7 리플렉션)가 훅 체류
-- 시간의 큰 몫이라 필요한 필드만 읽는다. post 검증(verified 판정)이
-- 쓰는 skill_name·player_trigger·toggle 은 verify 모드가 반드시 포함한다.
function HelicopterService:partner_component_snapshot(component, trainer, mode)
    local snapshot = {}
    local function read(field, method_name, ...)
        local ok, value, error_message = reflected_call(
            component,
            method_name,
            ...
        )
        snapshot[field] = reflected_result_value(ok, value)
        if not ok then
            snapshot[field .. "_error"] = error_message
        end
    end
    read("skill_name", "GetSkillName")
    if mode ~= "name_only" then
        read("has_active_skill", "IsExistActiveSkill")
        read("player_trigger", "IsPlayerTrigger")
        read("toggle", "IsToggleKey")
        if mode ~= "verify" then
            read("can_exec", "CanExec")
            read("can_exec_coop", "CanExecCoopSkill")
            if self:is_valid(trainer) then
                read("restricted", "IsRestrictedByItems", trainer)
            end
        end
    end
    snapshot.skill_name = reflected_value_text(snapshot.skill_name)
    return snapshot
end

function HelicopterService:get_location(actor)
    if not self:is_valid(actor) then
        return nil
    end
    local ok, value = pcall(function()
        return actor:K2_GetActorLocation()
    end)
    return ok and copy_vector(value) or nil
end

function HelicopterService:get_rotation(actor)
    if not self:is_valid(actor) then
        return nil
    end
    local ok, value = pcall(function()
        return actor:K2_GetActorRotation()
    end)
    if not ok or value == nil then
        return nil
    end
    return {
        Pitch = value.Pitch,
        Yaw = value.Yaw,
        Roll = value.Roll,
    }
end

function HelicopterService:teleport(actor, location, rotation)
    if not self:is_valid(actor) or location == nil or rotation == nil then
        return false
    end
    local teleported_ok, teleported = pcall(function()
        return actor:K2_TeleportTo(location, rotation)
    end)
    if teleported_ok and teleported == true then
        return true
    end

    -- Pal's Character-derived actors can reject K2_TeleportTo even with actor
    -- collision disabled. The ordinary Actor transform node is the proven
    -- fallback on this build. No sweep is intentional during the collisionless
    -- summon approach; bTeleport preserves velocity/state cleanly.
    local hit_result = {}
    local moved_ok, moved = pcall(function()
        return actor:K2_SetActorLocationAndRotation(
            location,
            rotation,
            false,
            hit_result,
            true
        )
    end)
    if moved_ok and moved == true then
        return true
    end

    -- Some UE4SS bindings expose an out-only wrapper and return nil even when
    -- the transform was applied. Verify the authoritative actor location rather
    -- than treating the wrapper's missing Boolean as a failure.
    local actual = self:get_location(actor)
    return actual ~= nil and distance(actual, location) <= 5.0
end

function HelicopterService:get_component(actor, class_path)
    if not self:is_valid(actor) then
        return nil
    end
    local class = self:get_component_class(class_path)
    if class == nil then
        return nil
    end
    local component = self.ue:method_object(
        actor,
        "GetComponentByClass",
        class
    )
    return component.ok and component.value or nil
end

-- UClass lookup is process-stable for stock/component Blueprint classes.  The
-- component object itself is deliberately not cached here because Shooter,
-- Controller and action components can be replaced during a mounted session.
function HelicopterService:get_component_class(class_path)
    if type(class_path) ~= "string" or class_path == "" then
        return nil
    end
    local cached = self.component_class_cache[class_path]
    if cached ~= nil and self:is_valid(cached) then
        if self.root.performance_metrics_enabled == true then
            self.root.helicopter.component_class_cache_hits =
                self.root.helicopter.component_class_cache_hits + 1
        end
        return cached
    end
    self.component_class_cache[class_path] = nil
    local found = self.ue:static_find(class_path)
    if not found.ok or not self:is_valid(found.value) then
        return nil
    end
    self.component_class_cache[class_path] = found.value
    if self.root.performance_metrics_enabled == true then
        self.root.helicopter.component_class_cache_misses =
            self.root.helicopter.component_class_cache_misses + 1
    end
    return found.value
end

function HelicopterService:get_components(actor, class_path)
    if not self:is_valid(actor) then
        return {}
    end
    local class = self:get_component_class(class_path)
    if class == nil then
        return {}
    end
    local queried = self.ue:method(actor, "K2_GetComponentsByClass", nil, class)
    if not queried.ok or queried.value == nil then
        local first = self:get_component(actor, class_path)
        return self:is_valid(first) and { first } or {}
    end
    local components = {}
    local seen = {}
    local function add(component)
        component = unwrap(component)
        if not self:is_valid(component) then
            return
        end
        local key = self:address(component) or tostring(component)
        if seen[key] == nil then
            seen[key] = true
            components[#components + 1] = component
        end
    end
    local iterated = pcall(function()
        if type(queried.value) == "table"
            and type(queried.value.ForEach) ~= "function"
        then
            for _, component in ipairs(queried.value) do
                add(component)
            end
        else
            queried.value:ForEach(function(_, element)
                add(element)
            end)
        end
    end)
    if not iterated then
        local first = self:get_component(actor, class_path)
        add(first)
    end
    if #components == 0 then
        add(self:get_component(actor, class_path))
    end
    return components
end

function HelicopterService:get_zoe_partner_component(actor)
    local component = self:get_component(
        actor,
        ZOE_PARTNER_COMPONENT_PACKAGE .. "." .. ZOE_PARTNER_COMPONENT_CLASS
    )
    return self:is_valid(component) and component or nil
end

function HelicopterService:get_zoe_partner_components(actor)
    return self:get_components(
        actor,
        ZOE_PARTNER_COMPONENT_PACKAGE .. "." .. ZOE_PARTNER_COMPONENT_CLASS
    )
end

function HelicopterService:can_mutate_partner_component(actor, context)
    if self.root.party_transition_pending == true then
        return false, "party_preset_settling"
    end
    if not self.active or self.user_enabled ~= true
        or self.root.map_loading == true
    then
        return false, "service_not_mutable"
    end
    context = type(context) == "table" and context
        or self.root.observation_context
    if type(context) ~= "table"
        or not self:is_local_authority(context.trainer, context.controller)
    then
        return false, "local_authority_required"
    end
    actor = unwrap(actor)
    if not self:is_valid(actor) then
        return false, "actor_invalid"
    end
    local authority_ok, authority = pcall(function()
        return actor:HasAuthority()
    end)
    if not authority_ok or unwrap(authority) ~= true then
        return false, "actor_authority_required"
    end
    return true, "local_authority_confirmed"
end

function HelicopterService:ensure_single_zoe_partner_component(actor, context)
    actor = unwrap(actor)
    local mutable, mutation_reason =
        self:can_mutate_partner_component(actor, context)
    if not mutable then
        return nil, mutation_reason
    end
    -- Only this mod's exact Blueprint subclass is reusable. GrassBoss may have
    -- a generic PalPartnerSkillParameterComponent supplied by another mod;
    -- renaming or counting that foreign component would hijack its skill.
    local components = self:get_zoe_partner_components(actor)
    if #components > 1 then
        self.logger:emit("ERROR", "helicopter_partner_component_duplicate", {
            count = #components,
            owner = self:address(actor),
        })
        return nil, "duplicate_detected"
    end
    if #components == 1 then
        local created_by_service = self.partner_component_created == true
            and self:is_same(components[1], self.partner_component)
        self.partner_component = components[1]
        self.partner_component_created = created_by_service
        return components[1], "component_reused"
    end
    local created = self:create_session_partner_component(actor, context)
    if not self:is_valid(created) then
        return nil, "component_create_failed"
    end
    components = self:get_zoe_partner_components(actor)
    if #components ~= 1 then
        self.logger:emit("ERROR", "helicopter_partner_component_duplicate", {
            count = #components,
            owner = self:address(actor),
        })
        return nil, "duplicate_detected"
    end
    return components[1], "component_created"
end

function HelicopterService:resolve_partner_component_class(force_reload)
    local generation = self.root.actor_generation or 0
    if not force_reload
        and self.partner_component_class_generation == generation
        and self:is_valid(self.partner_component_class)
    then
        return self.partner_component_class
    end
    self.partner_component_class = nil
    self.partner_component_class_generation = nil
    local class = self:load_class(
        ZOE_PARTNER_COMPONENT_PACKAGE,
        ZOE_PARTNER_COMPONENT_CLASS
    )
    if self:is_valid(class) then
        self.partner_component_class = class
        self.partner_component_class_generation = generation
        return class
    end
    return nil
end

function HelicopterService:release_partner_component_references(reason)
    local released = self.partner_component ~= nil
        or self.mounted_partner_component_tick_snapshot ~= nil
    self.pending_native_partner_request = nil
    self.root.helicopter.native_partner_request_pending = false
    self.partner_hold_armed = false
    self.partner_hold_consumed = false
    self.partner_hold_cycle_active = false
    self.partner_interaction_latched = false
    self.partner_component = nil
    self.partner_component_created = false
    self.partner_component_verified = false
    self.partner_component_deployment_active = nil
    self.partner_component_recovery_key = nil
    self.partner_component_retry_after = 0.0
    self.partner_component_retry_actor_generation = nil
    self.partner_component_retry_deployment_serial = nil
    self.mounted_partner_component_tick_snapshot = nil
    self.partner_toggle_ui_active = false
    self.root.helicopter.partner_skill_ready = false
    self.root.helicopter.partner_component_prepared = false
    self.root.helicopter.partner_component_tick_isolated = false
    self.root.helicopter.last_partner_component_release_reason =
        reason or "partner_component_released"
    return released
end

function HelicopterService:clear_partner_component_retry()
    self.partner_component_retry_after = 0.0
    self.partner_component_retry_actor_generation = nil
    self.partner_component_retry_deployment_serial = nil
    self.root.helicopter.partner_component_retry_after = 0.0
    self.root.helicopter.partner_component_retry_reason = nil
end

function HelicopterService:defer_partner_component_retry(reason)
    local retry_after = self:clock_now() + CONFIG.context_check_seconds
    self.partner_component_retry_after = retry_after
    self.partner_component_retry_actor_generation =
        self.root.actor_generation or 0
    self.partner_component_retry_deployment_serial =
        self.root.deployment_serial or 0
    self.root.helicopter.partner_component_retry_after = retry_after
    self.root.helicopter.partner_component_retry_reason =
        reason or "partner_component_retry_deferred"
    return retry_after
end

function HelicopterService:is_partner_component_retry_deferred()
    local actor_generation = self.root.actor_generation or 0
    local deployment_serial = self.root.deployment_serial or 0
    if self.partner_component_retry_actor_generation ~= actor_generation
        or self.partner_component_retry_deployment_serial ~= deployment_serial
    then
        self:clear_partner_component_retry()
        return false
    end
    local retry_after = tonumber(self.partner_component_retry_after) or 0.0
    if self:clock_now() >= retry_after then
        self:clear_partner_component_retry()
        return false
    end
    return true
end

function HelicopterService:destroy_session_partner_component(reason)
    -- The component is owned by Zoe and dies with that actor. Explicitly
    -- destroying it creates a pending-kill wrapper that Lua can accidentally
    -- probe during recall/resummon. Drop every Lua reference without invoking
    -- IsValid/GetAddress/K2_DestroyComponent; a surviving actor keeps exactly
    -- one component for the rest of its lifetime and a new actor is reacquired.
    return self:release_partner_component_references(
        reason or "partner_component_session_released"
    )
end

function HelicopterService:create_session_partner_component(actor, context)
    actor = unwrap(actor) or self.zoe
    local mutable, mutation_reason =
        self:can_mutate_partner_component(actor, context)
    if not mutable then
        self.logger:emit("WARN", "helicopter_partner_component_mutation_rejected", {
            reason = mutation_reason,
        })
        return nil
    end
    if self:is_valid(self.partner_component) then
        local owner = nil
        pcall(function() owner = self.partner_component:GetOwner() end)
        if self:is_same(actor, owner) then
            return self.partner_component
        end
    end

    local existing = self:get_zoe_partner_component(actor)
    if self:is_valid(existing) then
        local created_by_service = self.partner_component_created == true
            and self:is_same(existing, self.partner_component)
        self.partner_component = existing
        self.partner_component_created = created_by_service
        return existing
    end

    local component_class = self:resolve_partner_component_class(false)
        or self:resolve_partner_component_class(true)
    if not self:is_valid(component_class) then
        self.logger:emit(
            "ERROR",
            "helicopter_partner_component_class_unavailable",
            { class = ZOE_PARTNER_COMPONENT_CLASS }
        )
        return nil
    end
    local mutation_key = partner_predeployment_mutation_key(self.root)
    local actor_address = self:address(actor)
    local committed_address = type(self.root.zoe) == "table"
        and self.root.zoe.actor_address or nil
    if mutation_key == nil or actor_address == nil
        or committed_address == nil
        or tostring(actor_address) ~= tostring(committed_address)
    then
        self.logger:emit("WARN", "helicopter_partner_component_add_rejected", {
            actor_address = actor_address,
            committed_address = committed_address,
            reason = "actor_identity_unavailable",
        })
        return nil
    end
    local attempted_keys = self.partner_component_add_attempted_keys
    if type(attempted_keys) ~= "table" then
        attempted_keys = {}
        self.partner_component_add_attempted_keys = attempted_keys
    end
    self.partner_component_add_mutation_key = mutation_key
    self.partner_component_add_attempted =
        attempted_keys[mutation_key] == true
    if self.partner_component_add_attempted then
        self.logger:emit("WARN", "helicopter_partner_component_add_rejected", {
            actor_address = actor_address,
            reason = "actor_lifetime_add_already_attempted",
        })
        return nil
    end
    -- Shared one-way mutation boundary for both recalled predeployment and the
    -- active 100 ms fallback. Once native dispatch begins, a missing return or
    -- delayed enumeration can never authorize another Add on the same actor.
    attempted_keys[mutation_key] = true
    self.partner_component_add_attempted = true
    local created = self.ue:method_object(
        actor,
        "AddComponentByClass",
        component_class,
        false,
        spawn_transform(
            { X = 0.0, Y = 0.0, Z = 0.0 },
            { Pitch = 0.0, Yaw = 0.0, Roll = 0.0 }
        ),
        false
    )
    if not created.ok or not self:is_valid(created.value) then
        self.logger:result(
            "ERROR",
            "helicopter_partner_component_create_failed",
            created
        )
        return nil
    end

    self.partner_component = created.value
    self.partner_component_created = true
    self.logger:emit("INFO", "helicopter_zoe_partner_component_ready", {
        component_class = ZOE_PARTNER_COMPONENT_CLASS,
        owner = "zoe_instance",
        skill_name = "ZoeSupportFire",
    })
    return created.value
end

function HelicopterService:create_session_ride_marker()
    if not self:is_valid(self.zoe) then
        return nil
    end
    if self:is_valid(self.ride_marker) then
        return self.ride_marker
    end

    -- Reuse a marker supplied by the current game build or another compatible
    -- mod. Only create a transient marker when GrassBoss has none of its own.
    local existing = self:get_component(self.zoe, RIDE_MARKER_COMPONENT_CLASS)
    if self:is_valid(existing) then
        self.ride_marker = existing
        self.ride_marker_created = false
        return existing
    end

    local marker_class = self:get_component_class(RIDE_MARKER_COMPONENT_CLASS)
    if marker_class == nil then
        self.logger:emit("ERROR", "helicopter_ride_marker_class_unavailable", {})
        return nil
    end
    local transform = spawn_transform(
        {
            X = CONFIG.ride_marker_offset_x,
            Y = CONFIG.ride_marker_offset_y,
            Z = CONFIG.ride_marker_offset_z,
        },
        { Pitch = 0.0, Yaw = CONFIG.ride_marker_yaw, Roll = 0.0 }
    )
    local created = self.ue:method_object(
        self.zoe,
        "AddComponentByClass",
        marker_class,
        false,
        transform,
        false
    )
    if not created.ok or not self:is_valid(created.value) then
        self.logger:result("ERROR", "helicopter_ride_marker_create_failed", created)
        return nil
    end

    local marker = created.value
    local attached_to_main_mesh = false
    local configured = pcall(function()
        -- EPalRidePositionType::BiggerHorseRide selects the stock large-mount
        -- rider pose. The actor remains Zoe, so native movement, controller,
        -- rider state and camera all keep the normal Pal ownership chain.
        marker.RidePositionType = 2
        marker.bIsAdjustRotation = false
        marker.bIsFixScale = true
        marker.bDisableRide = false
        marker.bDisableLookAtByRide = false
        marker.bDisableFullBodyIK_UniqueRide = false
        marker:SetCollisionEnabled(0)
        marker:SetGenerateOverlapEvents(false)
    end)
    if not configured or not self:is_valid(marker) then
        pcall(function() marker:K2_DestroyComponent(marker) end)
        self.logger:emit("ERROR", "helicopter_ride_marker_configure_failed", {})
        return nil
    end
    local main_mesh = nil
    pcall(function() main_mesh = self.zoe:GetMainMesh() end)
    if self:is_valid(main_mesh) then
        local spine_socket = self.ue:fname("spine_03")
        if spine_socket.ok then
            pcall(function()
                attached_to_main_mesh = marker:K2_AttachToComponent(
                    main_mesh,
                    spine_socket.value,
                    2,
                    2,
                    2,
                    false
                ) ~= false
            end)
        end
    end
    local transform_set = pcall(function()
        marker:K2_SetRelativeTransform(transform, false, {}, true)
    end)
    if not transform_set then
        pcall(function() marker:K2_DestroyComponent(marker) end)
        self.logger:emit("ERROR", "helicopter_ride_marker_transform_failed", {})
        return nil
    end
    self.ride_marker = marker
    self.ride_marker_created = true
    self.logger:emit("INFO", "helicopter_transient_ride_marker_ready", {
        owner = "zoe_instance",
        ride_position_type = "BiggerHorseRide",
        socket = "spine_03",
        socket_attached = attached_to_main_mesh,
    })
    return marker
end

function HelicopterService:destroy_session_ride_marker()
    self:destroy_session_player_interact_sphere()
    local marker = self.ride_marker
    local created = self.ride_marker_created == true
    self.ride_marker = nil
    self.ride_marker_created = false
    if created and self:is_valid(marker) then
        -- Native GetOff owns the riding transition. Cleanup must not emit
        -- another SetRidingFlag event after the marker has lost its rider.
        -- Detach before destruction to avoid a remnant on recall/redeploy.
        pcall(function() marker:SetVisibility(false, false) end)
        pcall(function() marker:SetHiddenInGame(true, false) end)
        pcall(function()
            marker:K2_DetachFromComponent(1, 1, 1, false)
        end)
        local destroy_dispatched = pcall(function()
            marker:K2_DestroyComponent(marker)
        end)
        self.logger:emit("INFO", "helicopter_transient_ride_marker_destroyed", {
            destroy_dispatched = destroy_dispatched,
        })
    end
end

function HelicopterService:capsule_component(actor)
    if not self:is_valid(actor) then
        return nil
    end
    local ok, component = pcall(function()
        return actor:GetCapsuleComponent()
    end)
    if ok and self:is_valid(component) then
        return component
    end
    return self:get_component(actor, CAPSULE_COMPONENT_CLASS)
end

function HelicopterService:get_property(object, name)
    if not self:is_valid(object) then
        return nil
    end
    local ok, value = pcall(function()
        return object[name]
    end)
    if ok and self:is_valid(value) then
        return value
    end
    return nil
end

function HelicopterService:set_bp_state(state, reason)
    local previous = self.state
    if previous == HelicopterService.STATES.MOUNTED
        and state ~= HelicopterService.STATES.MOUNTED
    then
        self:release_mounted_sp_lease(self.mounted_session)
    end
    self.state = state
    local root_state = self.root.helicopter
    root_state.state = state
    root_state.active = state ~= HelicopterService.STATES.ABSENT
    root_state.last_reason = reason or "unspecified"
    self.logger:emit("INFO", "helicopter_state_changed", {
        state = state,
        reason = reason or "unspecified",
    })
    -- 피격마다 발화하는 탑승 전용 훅은 세션 동안에만 산다(#1372 회피).
    if state == HelicopterService.STATES.ABSENT then
        self:release_mounted_damage_reaction_hook(reason)
    elseif previous == HelicopterService.STATES.ABSENT then
        self:ensure_mounted_damage_reaction_hook()
    end
end

function HelicopterService:gameplay_statics_default()
    if self:is_valid(self.gameplay_statics) then
        return self.gameplay_statics
    end
    local found = self.ue:static_find(GAMEPLAY_STATICS_DEFAULT)
    if not found.ok or not self:is_valid(found.value) then
        self.gameplay_statics = nil
        return nil
    end
    self.gameplay_statics = found.value
    return self.gameplay_statics
end

function HelicopterService:kismet_system_default()
    if self:is_valid(self.kismet_system) then
        return self.kismet_system
    end
    local found = self.ue:static_find(KISMET_SYSTEM_DEFAULT)
    if not found.ok or not self:is_valid(found.value) then
        self.kismet_system = nil
        return nil
    end
    self.kismet_system = found.value
    return self.kismet_system
end

function HelicopterService:pal_utility_default()
    if self:is_valid(self.pal_utility) then
        return self.pal_utility
    end
    local found = self.ue:static_find(PAL_UTILITY_DEFAULT)
    if not found.ok or not self:is_valid(found.value) then
        self.pal_utility = nil
        return nil
    end
    self.pal_utility = found.value
    return self.pal_utility
end

function HelicopterService:pal_master_data_tables_default()
    if self:is_valid(self.pal_master_data_tables) then
        return self.pal_master_data_tables
    end
    local found = self.ue:static_find(PAL_MASTER_DATA_TABLES_DEFAULT)
    if not found.ok or not self:is_valid(found.value) then
        self.pal_master_data_tables = nil
        return nil
    end
    self.pal_master_data_tables = found.value
    return self.pal_master_data_tables
end

function HelicopterService:pal_game_setting_default()
    if self:is_valid(self.pal_game_setting) then
        return self.pal_game_setting
    end
    local found = self.ue:static_find(PAL_GAME_SETTING_DEFAULT)
    if not found.ok or not self:is_valid(found.value) then
        self.pal_game_setting = nil
        return nil
    end
    self.pal_game_setting = found.value
    return self.pal_game_setting
end

function HelicopterService:apply_mounted_aim_speed_override()
    if type(self.ride_aim_speed_rate_snapshot) == "table" then
        return true
    end
    local setting = self:pal_game_setting_default()
    if not self:is_valid(setting) then
        self.root.helicopter.mounted_aim_speed_failures =
            self.root.helicopter.mounted_aim_speed_failures + 1
        return false
    end
    local original = nil
    local read_ok = pcall(function()
        original = tonumber(unwrap(setting.AimingSpeedRateInRide))
    end)
    if not read_ok or original == nil then
        self.root.helicopter.mounted_aim_speed_failures =
            self.root.helicopter.mounted_aim_speed_failures + 1
        return false
    end
    local changed = pcall(function()
        setting.AimingSpeedRateInRide = 1.0
    end)
    if not changed then
        self.root.helicopter.mounted_aim_speed_failures =
            self.root.helicopter.mounted_aim_speed_failures + 1
        return false
    end
    self.ride_aim_speed_rate_snapshot = {
        object = setting,
        value = original,
    }
    self.root.helicopter.mounted_aim_speed_overrides =
        self.root.helicopter.mounted_aim_speed_overrides + 1
    self.logger:emit("INFO", "helicopter_mounted_aim_speed_unrestricted", {
        original_rate = original,
        mounted_rate = 1.0,
    })
    return true
end

function HelicopterService:restore_mounted_aim_speed_override(reason)
    local snapshot = self.ride_aim_speed_rate_snapshot
    self.ride_aim_speed_rate_snapshot = nil
    if type(snapshot) ~= "table" or snapshot.value == nil then
        return false
    end
    -- This setting belongs to the shared game CDO. A different riding mod can
    -- take it over during our session; only undo the value we still own.
    local readable, current = pcall(function()
        if not self:is_valid(snapshot.object) then return nil end
        return tonumber(unwrap(snapshot.object.AimingSpeedRateInRide))
    end)
    if not readable or current ~= 1.0 then
        self.logger:emit("INFO", "helicopter_mounted_aim_speed_restore_skipped", {
            reason = reason or "unspecified",
            ownership = readable and current ~= nil
                and "external_value" or "unreadable",
        })
        return false
    end
    local restored = self:is_valid(snapshot.object) and pcall(function()
        snapshot.object.AimingSpeedRateInRide = snapshot.value
    end)
    if restored then
        self.root.helicopter.mounted_aim_speed_restores =
            self.root.helicopter.mounted_aim_speed_restores + 1
    else
        self.root.helicopter.mounted_aim_speed_failures =
            self.root.helicopter.mounted_aim_speed_failures + 1
    end
    self.logger:emit(
        restored and "INFO" or "WARN",
        restored and "helicopter_mounted_aim_speed_restored"
            or "helicopter_mounted_aim_speed_restore_failed",
        {
            rate = snapshot.value,
            reason = reason or "unspecified",
        }
    )
    return restored
end

function HelicopterService:partner_skill_texts()
    local language = nil
    pcall(function()
        local library = self.ue:static_find(
            KISMET_INTERNATIONALIZATION_DEFAULT
        )
        if not library.ok then
            return
        end
        local read = self.ue:method(
            library.value,
            "GetCurrentLanguage",
            nil
        )
        if read.ok then
            -- 반환은 FString 래퍼다. 원시 tostring 은 "FString: <주소>"
            -- 를 돌려줘 언어 판별을 전멸시킨다(0.8.13 실게임 실증 -
            -- 훅이 한국어 DT 를 영어로 덮은 원인). 관용 판독 사다리
            -- (comparable_text: unwrap -> ToString -> tostring + 래퍼
            -- 문자열 강등)만 신뢰한다.
            language = comparable_text(read.value)
        end
    end)
    local texts = nil
    if type(language) == "string" and #language >= 2 then
        texts = PARTNER_SKILL_TEXTS[language]
        if texts == nil then
            local prefix = language:sub(1, 2)
            for code, entry in pairs(PARTNER_SKILL_TEXTS) do
                if code:sub(1, 2) == prefix then
                    texts = entry
                    break
                end
            end
        end
    end
    local selected = texts or PARTNER_SKILL_TEXTS.en
    local should_log = false
    if type(language) == "string" then
        if self.partner_text_language_logged ~= language then
            self.partner_text_language_logged = language
            should_log = true
        end
    elseif self.partner_text_language_logged == nil then
        self.partner_text_language_logged = "unreadable"
        should_log = true
    end
    if should_log then
        self.logger:emit("INFO", "helicopter_partner_text_language", {
            language = language == nil and "unreadable" or language,
            matched = texts ~= nil,
        })
    end
    return selected
end

function HelicopterService:mounted_machine_gun_text(_world_context)
    local ftext = rawget(_G, "FText")
    if ftext ~= nil then
        local created, value = pcall(function()
            return ftext(self:partner_skill_texts().machine_gun)
        end)
        if created and value ~= nil then
            return value, "localized_literal"
        end
    end
    return nil, "text_unavailable"
end

-- Only relabel the already-created RMB/Aim guide. Weapon Use, E and C stay
-- visible and usable, and no input or CanUse hook is involved.
function HelicopterService:refresh_mounted_machinegun_text()
    if self.state ~= HelicopterService.STATES.MOUNTED then
        return Result.ok(
            0,
            "mounted_machinegun_text_not_active",
            "helicopter_machinegun_text"
        )
    end
    local find_all = self.ue.api and self.ue.api.FindAllOf
    if type(find_all) ~= "function" then
        self.root.helicopter.mounted_machinegun_text_failures =
            self.root.helicopter.mounted_machinegun_text_failures + 1
        return Result.err(
            "find_all_unavailable",
            MOUNTED_KEY_GUIDE_CLASS,
            "helicopter_machinegun_text"
        )
    end
    local found, widgets = pcall(find_all, MOUNTED_KEY_GUIDE_CLASS)
    if not found or type(widgets) ~= "table" then
        self.root.helicopter.mounted_machinegun_text_failures =
            self.root.helicopter.mounted_machinegun_text_failures + 1
        return Result.err(
            "mounted_key_guide_unavailable",
            reflected_value_text(widgets),
            "helicopter_machinegun_text"
        )
    end

    local updated = 0
    local text_source = "unresolved"
    for _, widget in ipairs(widgets) do
        if self:is_valid(widget) then
            local entry = nil
            pcall(function()
                entry = unwrap(widget.WBP_PalSkillEntry_Aim)
            end)
            if self:is_valid(entry) then
                local text_value, source =
                    self:mounted_machine_gun_text(widget)
                text_source = source
                if text_value ~= nil and pcall(function()
                    entry:SetSkillText(text_value)
                end) then
                    updated = updated + 1
                end
            end
        end
    end
    self.root.helicopter.mounted_machinegun_text_updates =
        self.root.helicopter.mounted_machinegun_text_updates + updated
    if updated == 0 then
        self.root.helicopter.mounted_machinegun_text_failures =
            self.root.helicopter.mounted_machinegun_text_failures + 1
        return Result.err(
            "mounted_machinegun_text_not_updated",
            text_source,
            "helicopter_machinegun_text"
        )
    end
    return Result.ok(
        updated,
        "mounted_machinegun_text_updated",
        "helicopter_machinegun_text"
    )
end

function HelicopterService:ak_gameplay_statics_default()
    if self:is_valid(self.ak_gameplay_statics) then
        return self.ak_gameplay_statics
    end
    local found = self.ue:static_find(AK_GAMEPLAY_STATICS_DEFAULT)
    if not found.ok or not self:is_valid(found.value) then
        self.ak_gameplay_statics = nil
        return nil
    end
    self.ak_gameplay_statics = found.value
    return self.ak_gameplay_statics
end

function HelicopterService:load_propeller_event()
    if self:is_valid(self.propeller_event) then
        return self.propeller_event
    end
    self.propeller_event = nil
    local found = self.ue:static_find(PROPELLER_EVENT_OBJECT)
    if found.ok and self:is_valid(found.value) then
        self.propeller_event = found.value
        return self.propeller_event
    end
    local loaded = self.ue:load_packaged_object(
        PROPELLER_EVENT_PACKAGE,
        PROPELLER_EVENT_NAME
    )
    if loaded.ok and self:is_valid(loaded.value) then
        self.propeller_event = loaded.value
        return self.propeller_event
    end
    local object = self:load_object(PROPELLER_EVENT_OBJECT)
    if self:is_valid(object) then
        self.propeller_event = object
        return self.propeller_event
    end
    return nil
end

function HelicopterService:start_propeller_sound(actor)
    if self:is_valid(self.propeller_actor)
        and self.propeller_playing_id ~= nil
        and self.propeller_playing_id ~= 0
    then
        return Result.ok(
            false,
            "propeller_already_playing",
            "helicopter_propeller_start"
        )
    end
    if not self:is_valid(actor) then
        self.root.helicopter.propeller_failures =
            self.root.helicopter.propeller_failures + 1
        return Result.err(
            "propeller_actor_unavailable",
            "the helicopter proxy is unavailable",
            "helicopter_propeller_start"
        )
    end
    local statics = self:ak_gameplay_statics_default()
    local event = self:load_propeller_event()
    if not self:is_valid(statics) or not self:is_valid(event) then
        self.root.helicopter.propeller_failures =
            self.root.helicopter.propeller_failures + 1
        return Result.err(
            "propeller_dependency_unavailable",
            PROPELLER_EVENT_OBJECT,
            "helicopter_propeller_start"
        )
    end
    local posted = self.ue:method(
        statics,
        "PostEvent",
        function(value)
            return tonumber(unwrap(value)) ~= nil
                    and tonumber(unwrap(value)) ~= 0,
                "Ak PostEvent returned an invalid playing id"
        end,
        event,
        actor,
        0,
        nil,
        true
    )
    if not posted.ok then
        self.root.helicopter.propeller_failures =
            self.root.helicopter.propeller_failures + 1
        return posted
    end
    self.propeller_actor = actor
    self.propeller_playing_id = tonumber(unwrap(posted.value))
    self.root.helicopter.propeller_playing_id = self.propeller_playing_id
    self.root.helicopter.propeller_starts =
        self.root.helicopter.propeller_starts + 1
    self.logger:emit("INFO", "helicopter_propeller_started", {
        event = PROPELLER_EVENT_OBJECT,
        playing_id = self.propeller_playing_id,
    })
    return Result.ok(
        self.propeller_playing_id,
        "propeller_started",
        "helicopter_propeller_start"
    )
end

function HelicopterService:stop_propeller_sound(reason)
    local actor = self.propeller_actor
    local was_playing = self.propeller_playing_id ~= nil
        and self.propeller_playing_id ~= 0
    local stopped = Result.ok(
        false,
        "propeller_not_playing",
        "helicopter_propeller_stop"
    )
    if was_playing and self:is_valid(actor) then
        local statics = self:ak_gameplay_statics_default()
        if self:is_valid(statics) then
            stopped = self.ue:method(statics, "StopActor", nil, actor)
        else
            stopped = Result.err(
                "propeller_stop_dependency_unavailable",
                AK_GAMEPLAY_STATICS_DEFAULT,
                "helicopter_propeller_stop"
            )
        end
        if stopped.ok then
            self.root.helicopter.propeller_stops =
                self.root.helicopter.propeller_stops + 1
        else
            self.root.helicopter.propeller_failures =
                self.root.helicopter.propeller_failures + 1
            self.logger:result("WARN", "helicopter_propeller_stop_failed", stopped, {
                reason = reason or "unspecified",
            })
        end
    end
    self.propeller_actor = nil
    self.propeller_playing_id = nil
    self.root.helicopter.propeller_playing_id = nil
    if was_playing then
        self.logger:emit("INFO", "helicopter_propeller_stopped", {
            reason = reason or "unspecified",
            stop_dispatched = stopped.ok == true,
        })
    end
    return stopped
end

function HelicopterService:load_machinegun_sound_event(kind)
    local spec = MACHINE_GUN_SOUND_EVENTS[kind]
    if type(spec) ~= "table" then
        return nil
    end
    local cached = self.mounted_machinegun_sound_events[kind]
    if self:is_valid(cached) then
        return cached
    end
    self.mounted_machinegun_sound_events[kind] = nil
    local object_path = spec.package .. "." .. spec.name
    local found = self.ue:static_find(object_path)
    if found.ok and self:is_valid(found.value) then
        self.mounted_machinegun_sound_events[kind] = found.value
        return found.value
    end
    local loaded = self.ue:load_packaged_object(spec.package, spec.name)
    if loaded.ok and self:is_valid(loaded.value) then
        self.mounted_machinegun_sound_events[kind] = loaded.value
        return loaded.value
    end
    local object = self:load_object(object_path)
    if self:is_valid(object) then
        self.mounted_machinegun_sound_events[kind] = object
        return object
    end
    return nil
end

function HelicopterService:post_machinegun_sound_event(kind, actor)
    local statics = self:ak_gameplay_statics_default()
    local event = self:load_machinegun_sound_event(kind)
    if not self:is_valid(statics)
        or not self:is_valid(event)
        or not self:is_valid(actor)
    then
        return Result.err(
            "machinegun_sound_dependency_unavailable",
            tostring(kind),
            "helicopter_machinegun_sound"
        )
    end
    return self.ue:method(
        statics,
        "PostEvent",
        function(value)
            return tonumber(unwrap(value)) ~= nil
                    and tonumber(unwrap(value)) ~= 0,
                "Ak PostEvent returned an invalid playing id"
        end,
        event,
        actor,
        0,
        nil,
        true
    )
end

function HelicopterService:start_machinegun_sound()
    if self.mounted_machinegun_sound_playing == true then
        return Result.ok(
            false,
            "machinegun_sound_already_playing",
            "helicopter_machinegun_sound"
        )
    end
    local actor = self.controller_actor
    if not self:is_valid(actor) then
        return Result.err(
            "machinegun_sound_actor_unavailable",
            "helicopter proxy is unavailable",
            "helicopter_machinegun_sound"
        )
    end
    -- The stock Minigun sound slot starts with Shot and sustains ShotLoop.
    -- ShotEnd is posted on release; never call StopActor here because the same
    -- proxy also owns the independent helicopter propeller loop.
    local onset = self:post_machinegun_sound_event("start", actor)
    local loop = self:post_machinegun_sound_event("loop", actor)
    if not loop.ok then
        self.root.helicopter.mounted_machinegun_sound_failures =
            self.root.helicopter.mounted_machinegun_sound_failures + 1
        self.logger:result(
            "WARN",
            "helicopter_machinegun_sound_start_failed",
            loop,
            { onset_ok = onset.ok }
        )
        return loop
    end
    self.mounted_machinegun_sound_actor = actor
    self.mounted_machinegun_sound_playing = true
    self.mounted_machinegun_sound_playing_id =
        tonumber(unwrap(loop.value))
    self.root.helicopter.mounted_machinegun_sound_starts =
        self.root.helicopter.mounted_machinegun_sound_starts + 1
    self.logger:emit("INFO", "helicopter_machinegun_sound_started", {
        loop_event = MACHINE_GUN_SOUND_EVENTS.loop.name,
        onset_event = MACHINE_GUN_SOUND_EVENTS.start.name,
        onset_ok = onset.ok,
        playing_id = self.mounted_machinegun_sound_playing_id,
    })
    return loop
end

function HelicopterService:stop_machinegun_sound(reason)
    local was_playing = self.mounted_machinegun_sound_playing == true
    local actor = self.mounted_machinegun_sound_actor
    local stopped = Result.ok(
        false,
        "machinegun_sound_not_playing",
        "helicopter_machinegun_sound"
    )
    if was_playing and self:is_valid(actor) then
        stopped = self:post_machinegun_sound_event("stop", actor)
        if stopped.ok then
            self.root.helicopter.mounted_machinegun_sound_stops =
                self.root.helicopter.mounted_machinegun_sound_stops + 1
        else
            self.root.helicopter.mounted_machinegun_sound_failures =
                self.root.helicopter.mounted_machinegun_sound_failures + 1
            self.logger:result(
                "WARN",
                "helicopter_machinegun_sound_stop_failed",
                stopped,
                { reason = reason or "unspecified" }
            )
        end
    end
    self.mounted_machinegun_sound_actor = nil
    self.mounted_machinegun_sound_playing = false
    self.mounted_machinegun_sound_playing_id = nil
    if was_playing then
        self.logger:emit("INFO", "helicopter_machinegun_sound_stopped", {
            event = MACHINE_GUN_SOUND_EVENTS.stop.name,
            reason = reason or "unspecified",
            stop_dispatched = stopped.ok == true,
        })
    end
    return stopped
end

function HelicopterService:clock_now()
    if self:is_valid(self.player) then
        local statics = self:gameplay_statics_default()
        if self:is_valid(statics) then
            local ok, seconds = pcall(function()
                return statics:GetTimeSeconds(self.player)
            end)
            if ok and type(seconds) == "number" then
                return seconds
            end
        end
    end
    return os.clock()
end

function HelicopterService:load_class(package_name, class_name)
    local class_path = package_name .. "." .. class_name
    local found = self.ue:static_find(class_path)
    if found.ok and self:is_valid(found.value) then
        return found.value
    end

    -- The custom proxy is not present in the base game's global registry.
    -- Resolve it with the exact read-only UE5.1 FAssetData path used by the
    -- active BPModLoaderMod, which has already loaded this PAK's ModActor.
    local loaded = self.ue:load_blueprint_class(package_name, class_name)
    if loaded.ok and self:is_valid(loaded.value) then
        return loaded.value
    end
    return nil
end

function HelicopterService:load_object(object_path)
    local present = self.ue:static_find(object_path)
    if present.ok and self:is_valid(present.value) then
        return present.value
    end
    self.ue:load_asset(object_path)
    local found = self.ue:static_find(object_path)
    return found.ok and self:is_valid(found.value) and found.value or nil
end

function HelicopterService:resolve_proxy_class(force_reload)
    local generation = self.root.actor_generation or 0
    if not force_reload
        and self.proxy_class_generation == generation
        and self:is_valid(self.proxy_class)
    then
        return self.proxy_class
    end

    -- UObject wrappers can remain truthy after their underlying object has
    -- been invalidated by a world transition. Never reuse a cache entry on
    -- Lua truthiness alone.
    self.proxy_class = nil
    self.proxy_class_generation = nil
    self.logger:emit("WARN", "helicopter_proxy_class_load_begin", {
        requested_class = PROXY_CLASS,
        requested_package = PROXY_PACKAGE,
        world_generation = generation,
    })
    local proxy = self:load_class(PROXY_PACKAGE, PROXY_CLASS)
    if self:is_valid(proxy) then
        self.proxy_class = proxy
        self.proxy_class_generation = generation
        self.root.helicopter.controller_mode = "visual_proxy"
        self.root.helicopter.proxy_mode = "blueprint"
        self.logger:emit("WARN", "helicopter_proxy_class_loaded", {
            requested_class = PROXY_CLASS,
            requested_package = PROXY_PACKAGE,
            world_generation = generation,
        })
        return proxy
    end
    self.root.helicopter.controller_mode = "unavailable"
    self.root.helicopter.proxy_mode = "unavailable"
    return nil
end

function HelicopterService:ensure_proxy_class()
    local proxy = self:resolve_proxy_class(false)
    if self:is_valid(proxy) then
        return proxy
    end
    -- One forced re-resolution is permitted. A second failed lookup is a
    -- stable class-load failure for this summon attempt.
    proxy = self:resolve_proxy_class(true)
    if self:is_valid(proxy) then
        return proxy
    end
    self.logger:emit("ERROR", "class_load_failed", {
        requested_class = PROXY_CLASS,
        requested_package = PROXY_PACKAGE,
        world_generation = self.root.actor_generation or 0,
    })
    return nil
end

function HelicopterService:preload_proxy_class()
    local proxy = self:resolve_proxy_class(false)
    if self:is_valid(proxy) then
        return true
    end
    self.logger:emit("WARN", "helicopter_proxy_preload_deferred", {
        requested_class = PROXY_CLASS,
        world_generation = self.root.actor_generation or 0,
    })
    return false
end

function HelicopterService:load_stock_visuals()
    if not self:is_valid(self.helicopter_skeletal_mesh) then
        self.helicopter_skeletal_mesh = nil
        self.helicopter_skeletal_mesh =
            self:load_object(HELICOPTER_SKELETAL_MESH_ASSET)
    end
    if not self:is_valid(self.helicopter_animation) then
        self.helicopter_animation = nil
        self.helicopter_animation =
            self:load_object(HELICOPTER_ANIMATION_ASSET)
    end
    if not self:is_valid(self.zoe_helicopter_body_texture) then
        self.zoe_helicopter_body_texture = nil
        local loaded_texture = self.ue:load_packaged_object(
            ZOE_HELICOPTER_BODY_TEXTURE_PACKAGE,
            ZOE_HELICOPTER_BODY_TEXTURE_NAME
        )
        if loaded_texture.ok and self:is_valid(loaded_texture.value) then
            self.zoe_helicopter_body_texture = loaded_texture.value
        else
            -- Retain LoadAsset as a compatibility fallback, but pink livery is
            -- never a prerequisite for the flight proxy itself.
            self.zoe_helicopter_body_texture =
                self:load_object(ZOE_HELICOPTER_BODY_TEXTURE_ASSET)
        end
    end
    return self:is_valid(self.helicopter_skeletal_mesh)
        and self:is_valid(self.helicopter_animation)
end

function HelicopterService:apply_zoe_helicopter_texture(visual)
    if not self:is_valid(visual)
        or not self:is_valid(self.zoe_helicopter_body_texture)
    then
        return false
    end
    local parameter_name = self.ue:fname(HELICOPTER_BODY_TEXTURE_PARAMETER)
    if not parameter_name.ok then
        return false
    end

    -- The stock skeletal mesh contains a glass material and a body material.
    -- Locate the body by the parameter it actually exposes instead of relying
    -- on a cooked material-slot order that can change between game builds.
    local material_count = 0
    pcall(function()
        material_count = tonumber(unwrap(visual:GetNumMaterials())) or 0
    end)
    local body_slot = nil
    for slot = 0, material_count - 1 do
        local material = nil
        pcall(function()
            material = unwrap(visual:GetMaterial(slot))
        end)
        if self:is_valid(material) then
            local base_texture = nil
            pcall(function()
                base_texture = unwrap(material:K2_GetTextureParameterValue(
                    parameter_name.value
                ))
            end)
            if self:is_valid(base_texture) then
                body_slot = slot
                break
            end
        end
    end
    if body_slot == nil then
        return false
    end

    local dynamic_material = nil
    local dynamic_ok = pcall(function()
        dynamic_material = unwrap(
            visual:CreateAndSetMaterialInstanceDynamic(body_slot)
        )
    end)
    if not dynamic_ok or not self:is_valid(dynamic_material) then
        return false
    end
    local set_ok = pcall(function()
        dynamic_material:SetTextureParameterValue(
            parameter_name.value,
            self.zoe_helicopter_body_texture
        )
    end)
    if not set_ok then
        return false
    end

    local applied_texture = nil
    pcall(function()
        applied_texture = unwrap(dynamic_material:K2_GetTextureParameterValue(
            parameter_name.value
        ))
    end)
    if not self:is_same(applied_texture, self.zoe_helicopter_body_texture) then
        return false
    end
    self.helicopter_body_material = dynamic_material
    self.logger:emit("INFO", "helicopter_zoe_texture_applied", {
        body_slot = body_slot,
        parameter = HELICOPTER_BODY_TEXTURE_PARAMETER,
        texture = ZOE_HELICOPTER_BODY_TEXTURE_ASSET,
    })
    return true
end

function HelicopterService:make_session_token()
    local action_id = self.root:next_action_id()
    return table.concat({
        "zsf-heli",
        tostring(self.root.runtime_generation or 0),
        tostring(self.root.actor_generation or 0),
        tostring(action_id),
    }, ":")
end

local function session_owned_tag(prefix, session_token)
    if type(prefix) ~= "string"
        or type(session_token) ~= "string"
        or session_token == ""
    then
        return nil
    end
    -- FName identity is process-local, but its text is the scalar hand-off
    -- that survives recall. Keep only a conservative portable alphabet so the
    -- same value can be reconstructed after every UObject reference is gone.
    return prefix .. session_token:gsub("[^%w_%-]", "_")
end

local function proxy_recovery_identity_key(record)
    if type(record) ~= "table"
        or type(record.address) ~= "string"
        or type(record.recovery_tag) ~= "string"
        or type(record.session_token) ~= "string"
        or type(record.world_address) ~= "string"
        or type(record.player_address) ~= "string"
        or type(record.runtime_generation) ~= "number"
        or type(record.actor_generation) ~= "number"
        or type(record.deployment_serial) ~= "number"
    then
        return nil
    end
    return table.concat({
        record.address,
        record.recovery_tag,
        record.session_token,
        record.world_address,
        record.player_address,
        tostring(record.runtime_generation),
        tostring(record.actor_generation),
        tostring(record.deployment_serial),
    }, "|")
end

function HelicopterService:add_verified_owned_tag(
    object,
    property_name,
    verifier_name,
    tag_text
)
    if not self:is_valid(object)
        or type(property_name) ~= "string"
        or type(verifier_name) ~= "string"
        or type(tag_text) ~= "string"
    then
        return false
    end
    local tag = self.ue:fname(tag_text)
    if not tag.ok then
        return false
    end
    local function has_tag()
        local checked, present = pcall(function()
            return object[verifier_name](object, tag.value)
        end)
        return checked and unwrap(present) == true
    end
    if has_tag() then
        return true
    end
    local appended = pcall(function()
        local tags = object[property_name]
        tags[#tags + 1] = tag.value
    end)
    return appended and has_tag()
end

function HelicopterService:world()
    if not self:is_valid(self.player) then
        return nil
    end
    local ok, world = pcall(function()
        return self.player:GetWorld()
    end)
    world = ok and unwrap(world) or nil
    return ok and self:is_valid(world) and world or nil
end

function HelicopterService:spawn_actor_once(
    class,
    location,
    rotation,
    session_token
)
    if not self:is_valid(self.player)
        or not self:is_valid(class)
        or location == nil
        or rotation == nil
        or session_token == nil
    then
        return Result.err(
            "begin_spawn_failed",
            "invalid deferred-spawn input",
            "helicopter_spawn"
        )
    end
    local statics = self:gameplay_statics_default()
    if not self:is_valid(statics) then
        return Result.err(
            "begin_spawn_failed",
            "GameplayStatics is unavailable",
            "helicopter_spawn"
        )
    end
    local transform = spawn_transform(location, rotation)
    local owner = self:is_valid(self.player_controller)
        and self.player_controller or self.player
    local begun = self.ue:method_object(
        statics,
        "BeginDeferredActorSpawnFromClass",
        self.player,
        class,
        transform,
        1,
        owner
    )
    if not begun.ok then
        return Result.err(
            "begin_spawn_failed",
            begun.message or begun.code or "BeginDeferredActorSpawnFromClass failed",
            "helicopter_spawn"
        )
    end
    if not self:is_valid(begun.value) then
        return Result.err(
            "begin_spawn_failed",
            "BeginDeferredActorSpawnFromClass returned an invalid proxy",
            "helicopter_spawn"
        )
    end
    local initialized = pcall(function()
        begun.value.SessionToken = tostring(session_token)
        begun.value.TargetActor = self.player
        begun.value.MotionSourceActor = nil
        begun.value.FlightMode = FLIGHT_MODE.APPROACH
        begun.value.TargetHeight = CONFIG.boarding_height
        begun.value.MoveSpeed = CONFIG.entry_speed
        begun.value.ArrivalRadius = CONFIG.arrival_distance
        begun.value.bArrived = false
        begun.value.bFailed = false
        begun.value.ApproachOffset = { X = 0.0, Y = 0.0, Z = 0.0 }
    end)
    if not initialized then
        self:begin_proxy_cleanup(
            begun.value,
            "deferred_spawn_initialization_failed",
            session_token
        )
        return Result.err(
            "post_spawn_invalid",
            "deferred proxy initialization failed",
            "helicopter_spawn"
        )
    end
    local finished = self.ue:method_object(
        statics,
        "FinishSpawningActor",
        begun.value,
        transform
    )
    if not finished.ok then
        self:begin_proxy_cleanup(
            begun.value,
            "finish_spawning_actor_failed",
            session_token
        )
        return Result.err(
            "finish_spawn_failed",
            finished.message or finished.code or "FinishSpawningActor failed",
            "helicopter_spawn"
        )
    end
    local actor = finished.value
    if not self:is_valid(actor) then
        self:begin_proxy_cleanup(
            begun.value,
            "finished_proxy_invalid",
            session_token
        )
        return Result.err(
            "post_spawn_invalid",
            "FinishSpawningActor returned an invalid proxy",
            "helicopter_spawn"
        )
    end
    local actual = self:get_location(actor)
    if actual == nil or distance(actual, location) > 5.0 then
        -- Fail closed: never leave a controller at the world origin. This
        -- fallback is only for bindings that finish at a default transform.
        if not self:teleport(actor, location, rotation) then
            self:begin_proxy_cleanup(
                actor,
                "spawn_transform_initialization_failed",
                session_token
            )
            return Result.err(
                "post_spawn_invalid",
                "proxy transform could not be initialized",
                "helicopter_spawn"
            )
        end
        actual = self:get_location(actor)
    end
    if actual == nil or distance(actual, location) > 5.0 then
        self:begin_proxy_cleanup(
            actor,
            "spawn_transform_verification_failed",
            session_token
        )
        return Result.err(
            "post_spawn_invalid",
            "proxy spawned outside the requested transform",
            "helicopter_spawn"
        )
    end
    local retained_token = nil
    pcall(function() retained_token = actor.SessionToken end)
    if reflected_value_text(retained_token) ~= tostring(session_token) then
        self:begin_proxy_cleanup(
            actor,
            "spawn_session_token_verification_failed",
            session_token
        )
        return Result.err(
            "post_spawn_invalid",
            "spawned proxy did not retain its SessionToken",
            "helicopter_spawn"
        )
    end
    local recovery_tag = session_owned_tag(
        PROXY_RECOVERY_TAG_PREFIX,
        tostring(session_token)
    )
    if recovery_tag == nil or not self:add_verified_owned_tag(
        actor,
        "Tags",
        "ActorHasTag",
        recovery_tag
    ) then
        self:begin_proxy_cleanup(
            actor,
            "spawn_recovery_tag_verification_failed",
            session_token
        )
        return Result.err(
            "post_spawn_invalid",
            "spawned proxy did not retain its recovery tag",
            "helicopter_spawn"
        )
    end
    self.proxy_recovery_tag = recovery_tag
    return Result.ok(actor, "proxy_spawned", "helicopter_spawn")
end

function HelicopterService:spawn_actor(class, location, rotation, session_token)
    if self.proxy_spawn_in_progress_token ~= nil then
        return Result.err(
            "duplicate_detected",
            "a helicopter proxy spawn is already in progress",
            "helicopter_spawn",
            {
                active_token = self.proxy_spawn_in_progress_token,
                requested_token = tostring(session_token),
            }
        )
    end
    self.proxy_spawn_in_progress_token = tostring(session_token)
    local ok, result = pcall(
        self.spawn_actor_once,
        self,
        class,
        location,
        rotation,
        session_token
    )
    self.proxy_spawn_in_progress_token = nil
    if not ok then
        return Result.err(
            "begin_spawn_failed",
            tostring(result),
            "helicopter_spawn"
        )
    end
    return result
end

function HelicopterService:quiesce_proxy_actor(actor)
    actor = unwrap(actor)
    if not self:is_valid(actor) then
        return true
    end
    local quiesced = true
    local function apply(callback)
        if not pcall(callback) then
            quiesced = false
        end
    end
    apply(function() actor.TargetActor = nil end)
    apply(function() actor.MotionSourceActor = nil end)
    apply(function() actor:SetActorHiddenInGame(true) end)
    apply(function() actor:SetActorEnableCollision(false) end)
    apply(function() actor:SetActorTickEnabled(false) end)
    if not self:detach(actor) then
        quiesced = false
    end
    return quiesced
end

function HelicopterService:proxy_cleanup_identity(actor, session_token)
    local helicopter = self.root.helicopter
    local requested_token = session_token ~= nil
        and tostring(session_token) or nil
    local active_token = self.session_token
        or self.proxy_spawn_in_progress_token
    active_token = active_token ~= nil and tostring(active_token) or nil
    local ownership_present = requested_token ~= nil
        or active_token ~= nil
        or self.controller_actor ~= nil
        or self.helicopter_actor ~= nil
        or helicopter.proxy_address ~= nil
        or self.proxy_world_address ~= nil

    if actor == nil then
        if ownership_present then
            return nil, "owned_proxy_wrapper_missing"
        end
        return { empty = true }, "empty"
    end
    -- Reject stale callers using scalars before validating or addressing their
    -- wrapper. A wrong token must not be able to quiesce any live actor.
    if requested_token == nil or active_token == nil
        or requested_token ~= active_token
    then
        return nil, "session_token_mismatch"
    end

    local runtime_generation = self.proxy_runtime_generation
        or helicopter.proxy_runtime_generation
        or self.root.runtime_generation
    local actor_generation = self.proxy_actor_generation
        or helicopter.proxy_actor_generation
        or self.root.actor_generation
    local deployment_serial = self.proxy_deployment_serial
        or helicopter.proxy_deployment_serial
        or self.root.deployment_serial
    if runtime_generation ~= self.root.runtime_generation
        or actor_generation ~= self.root.actor_generation
        or deployment_serial ~= self.root.deployment_serial
    then
        return nil, "proxy_generation_mismatch"
    end

    -- Only now may the caller-provided wrapper be unwrapped. Session and
    -- generation mismatches above are deliberately scalar-only so stale
    -- callbacks cannot dereference an object from an older lifetime.
    actor = unwrap(actor)
    if actor == nil then
        return nil, "owned_proxy_wrapper_missing"
    end

    local published_address = helicopter.proxy_address
    local expected_address = published_address
    if expected_address == nil and self.controller_actor ~= nil then
        expected_address = self:address(self.controller_actor)
    end
    local spawn_owned = self.proxy_spawn_in_progress_token ~= nil
        and tostring(self.proxy_spawn_in_progress_token) == requested_token
    if expected_address == nil and not spawn_owned then
        return nil, "proxy_address_missing"
    end
    if not self:is_valid(actor) then
        return nil, "proxy_wrapper_invalid"
    end
    local actual_address = self:address(actor)
    if type(actual_address) ~= "string"
        or (expected_address ~= nil
            and tostring(expected_address) ~= actual_address)
    then
        return nil, "proxy_address_mismatch"
    end

    local world_address = self.proxy_world_address
        or helicopter.proxy_world_address
    local player_address = self.proxy_player_address
        or helicopter.proxy_player_address
    if world_address == nil and self:is_valid(self.player) then
        local world = self:world()
        world_address = self:address(world)
        player_address = player_address or self:address(self.player)
    end
    if type(world_address) ~= "string"
        or type(player_address) ~= "string"
    then
        return nil, "proxy_world_identity_missing"
    end
    -- A synchronously returned deferred-spawn wrapper is locally owned by the
    -- active spawn token before publication. Once a proxy has been published,
    -- however, revalidate its reflected world, SessionToken and recovery tag
    -- before the first mutation. Address equality alone is insufficient after
    -- an Unreal world transition or address reuse.
    local published_identity = type(published_address) == "string"
        or not spawn_owned
    if published_identity then
        if self:is_valid(self.player) then
            local current_player_address = self:address(self.player)
            local current_world = self:world()
            local current_world_address = self:address(current_world)
            if current_player_address ~= tostring(player_address)
                or current_world_address ~= tostring(world_address)
            then
                return nil, "proxy_player_world_mismatch"
            end
        end
        local actor_world_ok, actor_world = pcall(function()
            return unwrap(actor:GetWorld())
        end)
        local actor_world_address = actor_world_ok
            and self:is_valid(actor_world) and self:address(actor_world) or nil
        if actor_world_address ~= tostring(world_address) then
            return nil, "proxy_actor_world_mismatch"
        end
        local token_ok, reflected_token = pcall(function()
            return actor.SessionToken
        end)
        if not token_ok
            or reflected_value_text(reflected_token) ~= requested_token
        then
            return nil, "proxy_reflected_session_mismatch"
        end
        local recovery_tag = self.proxy_recovery_tag
            or helicopter.proxy_recovery_tag
        if type(recovery_tag) ~= "string" then
            return nil, "proxy_recovery_tag_missing"
        end
        local tag = self.ue:fname(recovery_tag)
        local tag_ok, owns_tag = false, false
        if tag.ok then
            tag_ok, owns_tag = pcall(function()
                return actor:ActorHasTag(tag.value)
            end)
        end
        if not tag_ok or unwrap(owns_tag) ~= true then
            return nil, "proxy_recovery_tag_mismatch"
        end
    end
    return {
        actor = actor,
        actor_generation = actor_generation,
        deployment_serial = deployment_serial,
        reflected_identity_verified = published_identity,
        player_address = tostring(player_address),
        proxy_address = actual_address,
        recovery_tag = self.proxy_recovery_tag
            or helicopter.proxy_recovery_tag,
        runtime_generation = runtime_generation,
        session_token = requested_token,
        world_address = tostring(world_address),
    }, "exact"
end

function HelicopterService:destroy_actor(actor)
    if not self:is_valid(actor) then
        return "ALREADY_GONE", 0
    end
    -- K2_DestroyActor is the final operation on this wrapper. Never validate,
    -- read or destroy it again after the dispatch. Unreal may retain the
    -- pending-kill UObject in its global array until a later GC, so that array
    -- is not a destruction-completion signal.
    local dispatched = pcall(function()
        actor:K2_DestroyActor()
    end)
    if dispatched then
        return "DISPATCHED", 1
    end
    -- Once invocation begins, a Lua/binding exception cannot prove that native
    -- destruction did not start. Treat the wrapper as one-way consumed and
    -- block replacement rather than retrying a possibly pending-kill object.
    return "AMBIGUOUS", 1
end

function HelicopterService:retire_proxy_actors(primary, _session_token)
    local actor = unwrap(primary)
    if not self:is_valid(actor) then
        return 0, 0, nil, true, "ALREADY_GONE"
    end
    local quiesced = self:quiesce_proxy_actor(actor)
    local destroy_state, attempted = self:destroy_actor(actor)
    if destroy_state == "DISPATCHED" then
        -- Do not access actor below this point. The caller receives no wrapper
        -- after the one-way destruction boundary.
        return 1, attempted, nil, quiesced, destroy_state
    end
    -- ALREADY_GONE and AMBIGUOUS both consume the wrapper. The latter is a hard
    -- fail-closed state; neither can ever be retried through this Lua alias.
    return 0, attempted, nil, quiesced, destroy_state
end

function HelicopterService:complete_proxy_cleanup(expected_id)
    local transaction = self.proxy_cleanup_transaction
    if type(transaction) ~= "table"
        or (expected_id ~= nil and transaction.id ~= expected_id)
        or self.proxy_cleanup_pending ~= true
        or self.proxy_cleanup_blocked == true
    then
        return false
    end
    local phase = transaction.phase
    if phase == "FENCE" then
        if (self.tick_serial or 0)
            < (self.proxy_cleanup_release_tick or 0)
        then
            return false
        end
    elseif phase ~= "EMPTY" then
        -- IDENTITY_UNKNOWN, DESTROY_DISPATCH_AMBIGUOUS and invariant-fault
        -- phases are terminal fail-closed ownership. An exact id is not
        -- authority to turn them into a false cleanup success.
        return false
    end
    self.proxy_cleanup_pending = false
    self.proxy_cleanup_blocked = false
    self.proxy_cleanup_actor = nil
    self.proxy_cleanup_attempts = 0
    self.proxy_cleanup_deadline = 0.0
    self.next_proxy_cleanup_at = 0.0
    self.proxy_cleanup_release_tick = 0
    self.proxy_cleanup_transaction = nil
    self.root.helicopter.proxy_cleanup_successes =
        self.root.helicopter.proxy_cleanup_successes + 1
    return true
end

-- Service clear is a terminal owner-retirement boundary, not evidence that a
-- same-tick destroy fence elapsed. It may discard only a wrapper-free FENCE
-- after teardown, and must not publish a normal cleanup success.
function HelicopterService:retire_proxy_cleanup_for_clear(reason)
    local transaction = self.proxy_cleanup_transaction
    if type(transaction) ~= "table"
        or transaction.phase ~= "FENCE"
        or transaction.actor ~= nil
        or self.proxy_cleanup_actor ~= nil
        or self.proxy_cleanup_pending ~= true
        or self.proxy_cleanup_blocked == true
    then
        return false
    end
    self.proxy_cleanup_pending = false
    self.proxy_cleanup_blocked = false
    self.proxy_cleanup_actor = nil
    self.proxy_cleanup_attempts = 0
    self.proxy_cleanup_deadline = 0.0
    self.next_proxy_cleanup_at = 0.0
    self.proxy_cleanup_release_tick = 0
    self.proxy_cleanup_transaction = nil
    self.logger:emit("DEBUG", "helicopter_proxy_cleanup_owner_retired", {
        reason = reason or "service_clear",
        transaction_id = transaction.id,
    })
    return true
end

function HelicopterService:update_proxy_cleanup(now, expected_id)
    local transaction = self.proxy_cleanup_transaction
    if expected_id ~= nil and (type(transaction) ~= "table"
        or transaction.id ~= expected_id)
    then
        return false
    end
    if self.proxy_cleanup_pending ~= true then
        return self.proxy_cleanup_blocked ~= true
    end
    now = tonumber(now) or self:clock_now()
    if now < (self.next_proxy_cleanup_at or 0.0) then
        return false
    end
    -- No UObject wrapper is retained after any DestroyActor invocation. The
    -- only pending state is a pure one-tick scalar fence.
    if self.proxy_cleanup_actor ~= nil
        or (type(transaction) == "table" and transaction.actor ~= nil)
    then
        self.proxy_cleanup_pending = false
        self.proxy_cleanup_blocked = true
        self.proxy_cleanup_actor = nil
        if type(transaction) == "table" then
            transaction.actor = nil
            transaction.phase = "WRAPPER_RETENTION_FAULT"
        end
        self.root.helicopter.proxy_cleanup_failures =
            self.root.helicopter.proxy_cleanup_failures + 1
        return false
    end
    if (self.tick_serial or 0) >= (self.proxy_cleanup_release_tick or 0) then
        return self:complete_proxy_cleanup(
            type(transaction) == "table" and transaction.id or nil
        )
    end
    return false
end

function HelicopterService:begin_proxy_cleanup(actor, reason, session_token)
    local existing = self.proxy_cleanup_transaction
    if type(existing) == "table" then
        -- Never inspect a new wrapper while any prior cleanup owns the one-way
        -- boundary. Same-session repeats are idempotent; conflicts fail closed
        -- without replacing the current transaction.
        return false
    end
    local now = self:clock_now()
    local identity, identity_state =
        self:proxy_cleanup_identity(actor, session_token)
    self.proxy_cleanup_serial = (self.proxy_cleanup_serial or 0) + 1
    local transaction = {
        actor = type(identity) == "table" and identity.actor or nil,
        actor_generation = type(identity) == "table"
            and identity.actor_generation or self.root.actor_generation,
        deployment_serial = type(identity) == "table"
            and identity.deployment_serial or self.root.deployment_serial,
        id = self.proxy_cleanup_serial,
        identity_verified = type(identity) == "table"
            and identity.reflected_identity_verified == true,
        phase = identity_state,
        player_address = type(identity) == "table"
            and identity.player_address or nil,
        proxy_address = type(identity) == "table"
            and identity.proxy_address or nil,
        reason = reason or "session_finish",
        recovery_tag = type(identity) == "table"
            and identity.recovery_tag or nil,
        runtime_generation = type(identity) == "table"
            and identity.runtime_generation or self.root.runtime_generation,
        session_token = type(identity) == "table"
            and identity.session_token
            or (session_token ~= nil and tostring(session_token) or nil),
        world_address = type(identity) == "table"
            and identity.world_address or nil,
    }
    self.proxy_cleanup_transaction = transaction
    self.proxy_cleanup_pending = true
    self.proxy_cleanup_blocked = false
    self.proxy_cleanup_actor = nil
    self.proxy_cleanup_attempts = 0
    self.proxy_cleanup_deadline = 0.0
    self.next_proxy_cleanup_at = 0.0
    self.proxy_cleanup_release_tick = 0
    if identity == nil then
        self.proxy_cleanup_pending = false
        self.proxy_cleanup_blocked = true
        transaction.phase = "IDENTITY_UNKNOWN"
        self.root.helicopter.proxy_cleanup_failures =
            self.root.helicopter.proxy_cleanup_failures + 1
        self.logger:emit("ERROR", "helicopter_proxy_cleanup_identity_unknown", {
            reason = reason or "session_finish",
            state = identity_state,
        })
        return false
    end
    if identity.empty == true then
        transaction.phase = "EMPTY"
        return self:complete_proxy_cleanup(transaction.id)
    end

    -- Audio/material/component aliases are severed while the exact proxy is
    -- still live. No later path may rediscover them after DestroyActor.
    self.helicopter_body_material = nil
    self:stop_propeller_sound(reason or "session_finish")
    if self.controller_actor ~= nil
        and self:address(self.controller_actor) == identity.proxy_address
    then
        self.controller_actor = nil
        self.helicopter_actor = nil
        self.helicopter_visual = nil
        self.movement = nil
    end
    local retired, attempted, _, quiesced, destroy_state =
        self:retire_proxy_actors(identity.actor, session_token)
    -- One-way boundary: drop every Lua alias before interpreting the return.
    -- Even an exception can be post-dispatch and must never retain the wrapper.
    identity.actor = nil
    transaction.actor = nil
    self.proxy_cleanup_actor = nil
    transaction.destroy_state = destroy_state
    transaction.destroy_dispatches = attempted
    transaction.quiesced = quiesced
    self.proxy_cleanup_attempts = attempted
    self.root.helicopter.proxy_cleanup_attempts =
        self.root.helicopter.proxy_cleanup_attempts + attempted
    local completed = false
    if destroy_state == "DISPATCHED" or destroy_state == "ALREADY_GONE" then
        transaction.phase = "FENCE"
        self.proxy_cleanup_release_tick = (self.tick_serial or 0) + 1
        self.next_proxy_cleanup_at = now + CONFIG.proxy_cleanup_retry_seconds
    else
        transaction.phase = "DESTROY_DISPATCH_AMBIGUOUS"
        self.proxy_cleanup_pending = false
        self.proxy_cleanup_blocked = true
        self.root.helicopter.proxy_cleanup_failures =
            self.root.helicopter.proxy_cleanup_failures + 1
        self.logger:emit("ERROR", "helicopter_proxy_cleanup_blocked", {
            attempts = attempted,
            reason = "destroy_dispatch_ambiguous",
            session_token = transaction.session_token,
        })
    end
    self.logger:emit(self.proxy_cleanup_blocked and "ERROR" or "DEBUG",
        "helicopter_proxy_cleanup_started", {
            reason = reason or "session_finish",
            completed = completed,
            destroy_dispatches = retired,
            destroy_state = destroy_state,
            quiesced = quiesced,
            retry_retained = false,
        })
    return completed
end

function HelicopterService:read_view_rotation()
    if self:is_valid(self.player_controller) then
        local ok, rotation = pcall(function()
            return self.player_controller:GetControlRotation()
        end)
        if ok and rotation ~= nil
            and type(rotation.Pitch) == "number"
            and type(rotation.Yaw) == "number"
        then
            return {
                Pitch = rotation.Pitch,
                Yaw = rotation.Yaw,
                Roll = type(rotation.Roll) == "number" and rotation.Roll or 0.0,
            }
        end
    end
    local rotation = self:get_rotation(self.player)
        or self:get_rotation(self.zoe)
    if rotation == nil then
        return { Pitch = 0.0, Yaw = 0.0, Roll = 0.0 }
    end
    return {
        Pitch = type(rotation.Pitch) == "number" and rotation.Pitch or 0.0,
        Yaw = type(rotation.Yaw) == "number" and rotation.Yaw or 0.0,
        Roll = type(rotation.Roll) == "number" and rotation.Roll or 0.0,
    }
end

function HelicopterService:view_rotation()
    local snapshot = self.view_snapshot
    if type(snapshot) == "table" and type(snapshot.rotation) == "table" then
        return {
            Pitch = snapshot.rotation.Pitch,
            Yaw = snapshot.rotation.Yaw,
            Roll = snapshot.rotation.Roll,
        }
    end
    return self:read_view_rotation()
end

function HelicopterService:view_yaw()
    return self:view_rotation().Yaw
end

function HelicopterService:view_direction()
    local snapshot = self.view_snapshot
    if type(snapshot) == "table" and type(snapshot.direction) == "table" then
        return copy_vector(snapshot.direction)
    end
    local rotation = self:view_rotation()
    local pitch = math.rad(rotation.Pitch)
    local yaw = math.rad(rotation.Yaw)
    return normalized_direction({
        X = math.cos(pitch) * math.cos(yaw),
        Y = math.cos(pitch) * math.sin(yaw),
        Z = math.sin(pitch),
    })
end

function HelicopterService:camera_location()
    if self:is_valid(self.player_controller) then
        local manager = nil
        pcall(function()
            manager = unwrap(self.player_controller.PlayerCameraManager)
        end)
        if self:is_valid(manager) then
            local ok, location = pcall(function()
                return manager:GetCameraLocation()
            end)
            if ok then
                return copy_vector(location)
            end
        end
    end
    return self:get_location(self.player)
end

function HelicopterService:camera_rotation()
    if self:is_valid(self.player_controller) then
        local manager = nil
        pcall(function()
            manager = unwrap(self.player_controller.PlayerCameraManager)
        end)
        if self:is_valid(manager) then
            local ok, rotation = pcall(function()
                return manager:GetCameraRotation()
            end)
            if ok and rotation ~= nil
                and type(rotation.Pitch) == "number"
                and type(rotation.Yaw) == "number"
            then
                return {
                    Pitch = rotation.Pitch,
                    Yaw = rotation.Yaw,
                    Roll = type(rotation.Roll) == "number"
                        and rotation.Roll or 0.0,
                }, "player_camera_manager"
            end
        end
    end
    return self:read_view_rotation(), "controller_rotation_fallback"
end

function HelicopterService:trace_machinegun_aim_point(snapshot)
    if type(snapshot) ~= "table"
        or type(snapshot.camera_location) ~= "table"
        or type(snapshot.direction) ~= "table"
    then
        return nil, "camera_ray_unavailable"
    end
    local fallback = add(
        snapshot.camera_location,
        scaled(snapshot.direction, CONFIG.camera_aim_distance)
    )
    local system = self:kismet_system_default()
    if not self:is_valid(system) then
        self.root.helicopter.mounted_machinegun_aim_trace_fallbacks =
            self.root.helicopter.mounted_machinegun_aim_trace_fallbacks + 1
        return fallback, "camera_ray_no_trace_api"
    end

    local ignored = {}
    for _, actor in ipairs({ self.player, self.zoe, self.controller_actor }) do
        if self:is_valid(actor) then
            ignored[#ignored + 1] = actor
        end
    end
    local out_hit = {}
    local queried, blocked = pcall(function()
        return system:LineTraceSingle(
            self.player,
            snapshot.camera_location,
            fallback,
            0,
            true,
            ignored,
            0,
            out_hit,
            true,
            { R = 0, G = 255, B = 0, A = 255 },
            { R = 255, G = 0, B = 0, A = 255 },
            0.0
        )
    end)
    local impact = nil
    if queried and blocked == true then
        pcall(function()
            impact = copy_vector(
                unwrap(out_hit.ImpactPoint) or unwrap(out_hit.Location)
            )
        end)
    end
    if impact ~= nil
        and tonumber(impact.X) ~= nil
        and tonumber(impact.Y) ~= nil
        and tonumber(impact.Z) ~= nil
        and distance(impact, snapshot.camera_location) >= 100.0
    then
        self.root.helicopter.mounted_machinegun_aim_trace_hits =
            self.root.helicopter.mounted_machinegun_aim_trace_hits + 1
        return impact, "camera_visibility_trace_hit"
    end
    self.root.helicopter.mounted_machinegun_aim_trace_fallbacks =
        self.root.helicopter.mounted_machinegun_aim_trace_fallbacks + 1
    return fallback, queried and "camera_ray_no_hit"
        or "camera_ray_trace_failed"
end

function HelicopterService:capture_view_snapshot()
    local rotation, rotation_source = self:camera_rotation()
    local pitch = math.rad(rotation.Pitch)
    local yaw = math.rad(rotation.Yaw)
    local direction = normalized_direction({
        X = math.cos(pitch) * math.cos(yaw),
        Y = math.cos(pitch) * math.sin(yaw),
        Z = math.sin(pitch),
    })
    local camera_location = self:camera_location()
    if direction == nil or camera_location == nil then
        self.view_snapshot = nil
        return nil
    end
    local snapshot = {
        camera_location = camera_location,
        rotation = rotation,
        rotation_source = rotation_source,
        direction = direction,
        aim_point = add(
            camera_location,
            scaled(direction, CONFIG.camera_aim_distance)
        ),
        yaw = rotation.Yaw,
    }
    self.view_snapshot = snapshot
    self.root.helicopter.mounted_machinegun_aim_rotation_source =
        rotation_source
    return snapshot
end

function HelicopterService:entry_location()
    local location = self:get_location(self.player)
    if location == nil then
        return nil
    end
    local yaw = math.rad(self:view_yaw())
    return {
        X = location.X - math.cos(yaw) * CONFIG.entry_distance,
        Y = location.Y - math.sin(yaw) * CONFIG.entry_distance,
        Z = location.Z + CONFIG.entry_height,
    }
end

function HelicopterService:boarding_location()
    local location = self:get_location(self.player)
    if location == nil then
        return nil
    end
    location.Z = location.Z + CONFIG.boarding_height
    return location
end

function HelicopterService:proxy_rotation()
    return { Pitch = 0.0, Yaw = self:view_yaw(), Roll = 0.0 }
end

function HelicopterService:movement_component(actor)
    if self:is_valid(actor) then
        local ok, component = pcall(function()
            return actor:GetCharacterMovement()
        end)
        if ok and self:is_valid(component) then
            return component
        end
        -- Cooked BlueprintGeneratedClass instances do not always publish the
        -- native accessor through UE4SS, but Character exposes the inherited
        -- component as a reflected property. The authored SCS/native name is
        -- kept as a second alias for this exact dedicated Blueprint.
        component = self:get_property(actor, "CharacterMovement")
            or self:get_property(actor, "CharMoveComp")
        if self:is_valid(component) then
            return component
        end
    end
    return self:get_component(actor, MOVEMENT_COMPONENT_CLASS)
end

function HelicopterService:root_component(actor)
    local root = self:get_property(actor, "RootComponent")
    if self:is_valid(root) then
        return root
    end
    return self:capsule_component(actor)
end

function HelicopterService:configure_proxy_actor(actor)
    if not self:is_valid(actor) then
        return false
    end
    if not self:load_stock_visuals() then
        self.logger:emit("ERROR", "helicopter_visual_dependencies_missing", {
            animation_asset = self:is_valid(self.helicopter_animation),
            mesh_asset = self:is_valid(self.helicopter_skeletal_mesh),
            zoe_body_texture =
                self:is_valid(self.zoe_helicopter_body_texture),
        })
        return false
    end
    local visual = self:get_property(actor, "HelicopterVisual")
    if not self:is_valid(visual) then
        self.logger:emit("ERROR", "helicopter_visual_configuration_failed", {
            blueprint_error = "skeletal_mesh_component_missing",
        })
        return false
    end
    local function configure_step(name, operation)
        local ok, failure = pcall(operation)
        if not ok then
            self.logger:emit("ERROR", "helicopter_visual_configuration_failed", {
                blueprint_error = name,
                failure = tostring(failure),
            })
            return false
        end
        return true
    end

    -- The modding kit cannot deserialize Palworld's unversioned cooked stock
    -- mesh. Bind the already-shipped game assets only to this spawned instance;
    -- never mutate the Blueprint CDO or AssetRegistry at runtime. Palworld's
    -- shipping reflection data exposes SetSkeletalMeshAsset (one argument),
    -- not the editor-facing SetSkeletalMesh overload.
    if not configure_step("set_skeletal_mesh_failed", function()
        visual:SetSkeletalMeshAsset(self.helicopter_skeletal_mesh)
    end) then return false end
    local zoe_texture_applied = false
    if self:is_valid(self.zoe_helicopter_body_texture) then
        zoe_texture_applied = self:apply_zoe_helicopter_texture(visual)
    end
    if not zoe_texture_applied then
        self.logger:emit("WARN", "helicopter_zoe_texture_deferred", {
            summon_continues = true,
            texture_asset =
                self:is_valid(self.zoe_helicopter_body_texture),
        })
    end
    if not configure_step("play_animation_failed", function()
        visual:SetAnimationMode(1)
        visual:PlayAnimation(self.helicopter_animation, true)
    end) then return false end
    if not configure_step("disable_visual_collision_failed", function()
        visual:SetCollisionEnabled(0)
        visual:SetGenerateOverlapEvents(false)
    end) then return false end
    if not configure_step("set_visual_offset_failed", function()
        visual:K2_SetRelativeLocation(
            {
                X = CONFIG.visual_offset_x,
                Y = CONFIG.visual_offset_y,
                Z = CONFIG.visual_offset_z,
            },
            false,
            {},
            true
        )
    end) then return false end
    if not configure_step("initialize_proxy_properties_failed", function()
        actor.TargetActor = self.player
        actor.MotionSourceActor = nil
        actor.FlightMode = FLIGHT_MODE.APPROACH
        actor.TargetHeight = CONFIG.boarding_height
        actor.MoveSpeed = CONFIG.entry_speed
        actor.ArrivalRadius = CONFIG.arrival_distance
        actor.bArrived = false
        actor.bFailed = false
        actor.ApproachOffset = { X = 0.0, Y = 0.0, Z = 0.0 }
    end) then return false end
    pcall(function()
        actor:SetActorHiddenInGame(false)
        actor:SetActorEnableCollision(false)
        actor:SetActorTickEnabled(true)
        actor:SetReplicateMovement(false)
        actor:SetLifeSpan(0.0)
        if self:is_valid(self.player_controller) then
            actor:SetOwner(self.player_controller)
        end
        actor.bCanBeDamaged = false
    end)
    self.helicopter_visual = visual
    self.logger:emit("INFO", "helicopter_original_visual_configured", {
        animation = HELICOPTER_ANIMATION_ASSET,
        mesh = HELICOPTER_SKELETAL_MESH_ASSET,
        owner = "visual_proxy_component",
        texture = ZOE_HELICOPTER_BODY_TEXTURE_ASSET,
        texture_applied = zoe_texture_applied,
    })
    self.logger:emit("INFO", "helicopter_approach_collision_disabled", {
        target = "player_overhead",
    })
    return true
end

function HelicopterService:key(name)
    if self.input_keys[name] ~= nil then
        return self.input_keys[name]
    end
    local fname = self.ue:fname(name)
    if not fname.ok then
        return nil
    end
    local key = { KeyName = fname.value }
    self.input_keys[name] = key
    return key
end

function HelicopterService:key_down(name)
    if not self:is_valid(self.player_controller) then
        return false
    end
    local key = self:key(name)
    if key == nil then
        return false
    end
    local ok, value = pcall(function()
        return self.player_controller:IsInputKeyDown(key)
    end)
    return ok and value == true
end

function HelicopterService:key_held_seconds(name)
    if not self:is_valid(self.player_controller) then
        return 0.0
    end
    local key = self:key(name)
    if key == nil then
        return 0.0
    end
    local ok, value = pcall(function()
        return self.player_controller:GetInputKeyTimeDown(key)
    end)
    if not ok or type(value) ~= "number" then
        return 0.0
    end
    return math.max(0.0, value)
end

function HelicopterService:local_player_input()
    local player_input = self:get_property(self.player_controller, "PlayerInput")
    if self:is_valid(player_input) then
        return player_input
    end
    local utility = self:pal_utility_default()
    if not self:is_valid(utility) then
        return nil
    end
    local called, value = reflected_call(
        utility,
        "GetLocalPalPlayerInput",
        self.player_controller
    )
    value = called and unwrap(value) or nil
    return self:is_valid(value) and value or nil
end

function HelicopterService:publish_mounted_machinegun_fire_mapping(
    key_names,
    reason
)
    local signature = table.concat(key_names or {}, ",")
    self.root.helicopter.mounted_machinegun_fire_mapping_keys =
        signature ~= "" and signature or "unavailable"
    if signature == self.mounted_machinegun_fire_mapping_signature then
        return
    end
    self.mounted_machinegun_fire_mapping_signature = signature
    if signature == "" then
        self.root.helicopter.mounted_machinegun_fire_mapping_failures =
            self.root.helicopter.mounted_machinegun_fire_mapping_failures + 1
        self.logger:emit("WARN", "helicopter_machinegun_mapping_unavailable", {
            actions = table.concat(MACHINEGUN_FIRE_INPUT_ACTIONS, ","),
            reason = reason or "mapping_empty",
        })
    else
        self.logger:emit("INFO", "helicopter_machinegun_mapping_resolved", {
            actions = table.concat(MACHINEGUN_FIRE_INPUT_ACTIONS, ","),
            keys = signature,
        })
    end
end

function HelicopterService:refresh_mounted_machinegun_fire_mapping(now, force)
    now = tonumber(now) or self:clock_now()
    if force ~= true
        and now < self.next_mounted_machinegun_fire_mapping_refresh_at
    then
        return #self.mounted_machinegun_fire_key_names > 0
    end
    self.next_mounted_machinegun_fire_mapping_refresh_at = now
        + MACHINEGUN_FIRE_MAPPING_REFRESH_SECONDS

    local player_input = self:local_player_input()
    local player_input_address = self:is_valid(player_input)
        and self:address(player_input) or nil
    if player_input_address == nil then
        self.mounted_machinegun_fire_key_names = {}
        self.mounted_machinegun_fire_mapping_player_input_address = nil
        self:publish_mounted_machinegun_fire_mapping(
            self.mounted_machinegun_fire_key_names,
            "player_input_unavailable"
        )
        return false
    end

    if self.mounted_machinegun_fire_mapping_player_input_address
            ~= player_input_address
    then
        self.mounted_machinegun_fire_key_names = {}
        self.mounted_machinegun_fire_mapping_signature = nil
        self.mounted_machinegun_fire_mapping_player_input_address =
            player_input_address
    end

    local key_names = {}
    local seen = {}
    local query_succeeded = false
    for _, action_name_text in ipairs(MACHINEGUN_FIRE_INPUT_ACTIONS) do
        local action_name = self.ue:fname(action_name_text)
        local mappings = {}
        local queried = action_name.ok and self.ue:method(
            player_input,
            "GetActionMappingByName",
            nil,
            action_name.value,
            mappings
        ) or action_name
        if queried.ok then
            query_succeeded = true
            for _, wrapped_mapping in ipairs(mappings) do
                local read_ok, key_name = pcall(function()
                    local mapping = unwrap(wrapped_mapping)
                    local mapped_key = unwrap(mapping.Key)
                    return reflected_value_text(unwrap(mapped_key.KeyName))
                end)
                if read_ok and type(key_name) == "string"
                    and key_name ~= "" and key_name ~= "<nil>"
                    and seen[key_name] ~= true
                then
                    seen[key_name] = true
                    key_names[#key_names + 1] = key_name
                end
            end
        end
    end

    if not query_succeeded then
        -- A transient reflected-call failure must not swap a live hold to an
        -- unrelated physical fallback.  Keep a previously verified mapping,
        -- or fail closed until the next one-second refresh.
        if #self.mounted_machinegun_fire_key_names == 0 then
            self:publish_mounted_machinegun_fire_mapping(
                self.mounted_machinegun_fire_key_names,
                "mapping_query_failed"
            )
        end
        return #self.mounted_machinegun_fire_key_names > 0
    end

    self.mounted_machinegun_fire_key_names = key_names
    self:publish_mounted_machinegun_fire_mapping(
        key_names,
        #key_names > 0 and "mapping_resolved" or "mapping_empty"
    )
    return #key_names > 0
end

function HelicopterService:mounted_machinegun_fire_input_down()
    local controller = self.player_controller
    if not self:is_valid(controller) then
        return false
    end
    for _, key_name in ipairs(self.mounted_machinegun_fire_key_names) do
        local key = self:key(key_name)
        if key ~= nil then
            local ok, value = pcall(function()
                return controller:IsInputKeyDown(key)
            end)
            if ok and unwrap(value) == true then
                return true
            end
        end
    end
    return false
end

function HelicopterService:publish_mounted_interact_mapping(key_names, reason)
    local signature = table.concat(key_names or {}, ",")
    self.root.helicopter.mounted_interact_mapping_keys =
        signature ~= "" and signature or "unavailable"
    if signature == self.mounted_interact_mapping_signature then
        return
    end
    self.mounted_interact_mapping_signature = signature
    if signature == "" then
        self.root.helicopter.mounted_interact_mapping_failures =
            self.root.helicopter.mounted_interact_mapping_failures + 1
        self.logger:emit("WARN", "helicopter_interact_mapping_unavailable", {
            actions = table.concat(PRIMARY_INTERACT_INPUT_ACTIONS, ","),
            reason = reason or "mapping_empty",
        })
    else
        self.logger:emit("INFO", "helicopter_interact_mapping_resolved", {
            actions = table.concat(PRIMARY_INTERACT_INPUT_ACTIONS, ","),
            keys = signature,
        })
    end
end

function HelicopterService:refresh_mounted_interact_mapping(now, force)
    now = tonumber(now) or self:clock_now()
    if force ~= true
        and now < self.next_mounted_interact_mapping_refresh_at
    then
        return #self.mounted_interact_key_names > 0
    end
    self.next_mounted_interact_mapping_refresh_at = now
        + PRIMARY_INTERACT_MAPPING_REFRESH_SECONDS

    local player_input = self:local_player_input()
    local player_input_address = self:is_valid(player_input)
        and self:address(player_input) or nil
    if player_input_address == nil then
        self.mounted_interact_key_names = {}
        self.mounted_interact_mapping_player_input_address = nil
        self.mounted_interact_cycle = nil
        self.mounted_native_interact_seen = false
        self:publish_mounted_interact_mapping(
            self.mounted_interact_key_names,
            "player_input_unavailable"
        )
        return false
    end

    if self.mounted_interact_mapping_player_input_address
            ~= player_input_address
    then
        self.mounted_interact_key_names = {}
        self.mounted_interact_mapping_signature = nil
        self.mounted_interact_mapping_player_input_address =
            player_input_address
        self.mounted_interact_cycle = nil
        self.mounted_native_interact_seen = false
    end

    local key_names = {}
    local seen = {}
    local query_failed = false
    for _, action_name_text in ipairs(PRIMARY_INTERACT_INPUT_ACTIONS) do
        local action_name = self.ue:fname(action_name_text)
        local mappings = {}
        local queried = action_name.ok and self.ue:method(
            player_input,
            "GetActionMappingByName",
            nil,
            action_name.value,
            mappings
        ) or action_name
        if queried.ok then
            for _, wrapped_mapping in ipairs(mappings) do
                local read_ok, key_name = pcall(function()
                    local mapping = unwrap(wrapped_mapping)
                    local mapped_key = unwrap(mapping.Key)
                    return reflected_value_text(
                        unwrap(mapped_key.KeyName)
                    )
                end)
                if read_ok and type(key_name) == "string"
                    and key_name ~= "" and key_name ~= "<nil>"
                    and seen[key_name] ~= true
                then
                    seen[key_name] = true
                    key_names[#key_names + 1] = key_name
                end
            end
        else
            query_failed = true
        end
    end

    if query_failed then
        -- A transient reflection failure must not discard a mapping that was
        -- already verified for the same PlayerInput object. Both semantic
        -- actions own one physical hold cycle, so even a partial result must
        -- wait for the next one-second refresh instead of faking a release.
        if #self.mounted_interact_key_names == 0 then
            self:publish_mounted_interact_mapping(
                self.mounted_interact_key_names,
                "mapping_query_failed"
            )
        end
        return #self.mounted_interact_key_names > 0
    end

    self.mounted_interact_key_names = key_names
    self:publish_mounted_interact_mapping(
        key_names,
        #key_names > 0 and "mapping_resolved" or "mapping_empty"
    )
    return #key_names > 0
end

function HelicopterService:primary_interact_keys(now, force)
    self:refresh_mounted_interact_mapping(now, force)
    local keys = {}
    for _, key_name in ipairs(self.mounted_interact_key_names) do
        local key = self:key(key_name)
        if key ~= nil then
            keys[#keys + 1] = key
        end
    end
    return keys
end

function HelicopterService:primary_interact_input_state(now)
    if not self:is_valid(self.player_controller) then
        return false, 0.0
    end
    now = tonumber(now) or self:clock_now()
    if now >= self.next_mounted_interact_mapping_refresh_at then
        self:refresh_mounted_interact_mapping(now, false)
    end
    local down = false
    local held_seconds = 0.0
    for _, key_name in ipairs(self.mounted_interact_key_names) do
        local key = self:key(key_name)
        if key ~= nil then
            local down_ok, pressed = pcall(function()
                return self.player_controller:IsInputKeyDown(key)
            end)
            local is_pressed = down_ok and unwrap(pressed) == true
            down = down or is_pressed
            -- GetInputKeyTimeDown crosses the UObject boundary and is only
            -- needed while the key is held. Preserve the old fallback when
            -- the cheaper down-state query itself fails.
            if is_pressed or not down_ok then
                local held_ok, held = pcall(function()
                    return self.player_controller:GetInputKeyTimeDown(key)
                end)
                held = held_ok and tonumber(unwrap(held)) or nil
                if held ~= nil and held > held_seconds then
                    held_seconds = held
                end
            end
        end
    end
    return down, math.max(0.0, held_seconds)
end

function HelicopterService:character_hidden(actor, hidden, hide_actor)
    if not self:is_valid(actor) then
        return
    end
    if hide_actor ~= false then
        pcall(function()
            actor:SetActorHiddenInGame(hidden)
        end)
    end
    pcall(function()
        actor:SetVisibleCharacterMesh(not hidden)
    end)
    pcall(function()
        actor:SetVisibleHandAttachMesh(not hidden)
    end)
end

function HelicopterService:zoe_character_mesh()
    if not self:is_valid(self.zoe) then
        return nil
    end
    -- Character.Mesh is a reflected property in the game object dump.
    -- GetMesh is a native C++ accessor and need not be exposed as a UFunction.
    -- Resolve only Zoe's primary mesh, never an arbitrary attached weapon or
    -- the helicopter visual. Do not retain a lookup across deployments.
    local mesh = unwrap(self:get_property(self.zoe, "Mesh"))
    if self:is_valid(mesh) then
        return mesh
    end
    pcall(function()
        mesh = unwrap(self.zoe:GetMesh())
    end)
    return self:is_valid(mesh) and mesh or nil
end

-- Native Ride hides Zoe but does not stop her character mesh from evaluating
-- animation, pose, look-at and full-body IK. The helicopter has its own visible
-- skeletal mesh, so this A/B suspends only the invisible passenger component.
function HelicopterService:suspend_mounted_zoe_mesh_tick()
    if type(self.mounted_zoe_mesh_tick_snapshot) == "table" then
        return true
    end
    local mesh = self:zoe_character_mesh()
    if not self:is_valid(mesh) then
        self.root.helicopter.mounted_zoe_mesh_tick_failures =
            (self.root.helicopter.mounted_zoe_mesh_tick_failures or 0) + 1
        self.logger:emit("WARN", "helicopter_mounted_zoe_mesh_unavailable", {
            gameplay_continues = true,
        })
        return false
    end

    local was_enabled = true
    local enabled_observed = false
    local read_ok, read_value = reflected_call(
        mesh,
        "IsComponentTickEnabled"
    )
    read_value = unwrap(read_value)
    if read_ok and type(read_value) == "boolean" then
        was_enabled = read_value
        enabled_observed = true
    end
    if not enabled_observed then
        self.logger:emit("WARN", "helicopter_mounted_zoe_mesh_tick_unknown", {
            gameplay_continues = true,
        })
        return false
    end
    if not was_enabled then
        -- The live 2026-09-05 ride already exposes Tick=false here. That is
        -- not our lease: GetOff or another engine owner may enable it later.
        -- Do not write it or restore a captured false over that owner's work.
        self.logger:emit("INFO", "helicopter_mounted_zoe_mesh_tick_already_disabled", {
            changed = false,
        })
        return true
    end

    local snapshot = {
        component = mesh,
        component_address = self:address(mesh),
        zoe_address = self:address(self.zoe),
        actor_generation = self.root.actor_generation,
        deployment_serial = self.root.deployment_serial,
        runtime_generation = self.root.runtime_generation,
        enabled = was_enabled,
        enabled_observed = enabled_observed,
    }
    -- Publish the restore lease first: a native setter can mutate its target
    -- before throwing. Never guess the original Tick state on this path.
    self.mounted_zoe_mesh_tick_snapshot = snapshot
    local disabled = pcall(function()
        mesh:SetComponentTickEnabled(false)
    end)
    local verified, tick_enabled = reflected_call(mesh, "IsComponentTickEnabled")
    disabled = disabled and verified and unwrap(tick_enabled) == false
    if not disabled then
        self.root.helicopter.mounted_zoe_mesh_tick_failures =
            (self.root.helicopter.mounted_zoe_mesh_tick_failures or 0) + 1
        self.logger:emit("WARN", "helicopter_mounted_zoe_mesh_tick_suspend_failed", {
            component_address = snapshot.component_address,
            gameplay_continues = true,
        })
        self:restore_mounted_zoe_mesh_tick("suspend_failed")
        return false
    end

    self.root.helicopter.mounted_zoe_mesh_tick_suspensions =
        (self.root.helicopter.mounted_zoe_mesh_tick_suspensions or 0) + 1
    self.logger:emit("INFO", "helicopter_mounted_zoe_mesh_tick_suspended", {
        component_address = snapshot.component_address,
        previous_tick_enabled = was_enabled,
    })
    return true
end

function HelicopterService:restore_mounted_zoe_mesh_tick(reason)
    local snapshot = self.mounted_zoe_mesh_tick_snapshot
    if type(snapshot) ~= "table" then
        return true
    end
    -- Release the lease before dispatch. A failed UObject call must never make
    -- teardown recurse through a retained stale component wrapper.
    self.mounted_zoe_mesh_tick_snapshot = nil

    if self:is_map_loading_retirement(snapshot) then
        self.logger:emit("INFO", "helicopter_mounted_zoe_mesh_tick_retired", {
            component_address = snapshot.component_address,
            reason = reason or "map_loading",
        })
        return true
    end

    local same_context =
        snapshot.runtime_generation == self.root.runtime_generation
        and snapshot.actor_generation == self.root.actor_generation
        and snapshot.deployment_serial == self.root.deployment_serial
        and snapshot.zoe_address == self:address(self.zoe)
    local component = snapshot.component
    local same_component = same_context
        and self:is_valid(component)
        and snapshot.component_address == self:address(component)
    local restored = same_component and pcall(function()
        component:SetComponentTickEnabled(snapshot.enabled ~= false)
    end)
    if restored then
        self.root.helicopter.mounted_zoe_mesh_tick_restores =
            (self.root.helicopter.mounted_zoe_mesh_tick_restores or 0) + 1
        self.logger:emit("INFO", "helicopter_mounted_zoe_mesh_tick_restored", {
            component_address = snapshot.component_address,
            reason = reason or "unspecified",
            tick_enabled = snapshot.enabled ~= false,
        })
        return true
    end

    self.root.helicopter.mounted_zoe_mesh_tick_failures =
        (self.root.helicopter.mounted_zoe_mesh_tick_failures or 0) + 1
    self.logger:emit("ERROR", "helicopter_mounted_zoe_mesh_tick_restore_failed", {
        component_address = snapshot.component_address,
        reason = reason or "unspecified",
        same_component = same_component,
        same_context = same_context,
    })
    return false
end

function HelicopterService:force_character_visible(actor)
    actor = unwrap(actor)
    if not self:is_valid(actor) then
        return false
    end
    local restored = true
    local function apply(callback)
        if not pcall(callback) then
            restored = false
        end
    end
    apply(function() actor:SetActorHiddenInGame(false) end)
    apply(function() actor:SetVisibleCharacterMesh(true) end)
    apply(function() actor:SetVisibleHandAttachMesh(true) end)
    local mesh = nil
    pcall(function() mesh = actor:GetMesh() end)
    if self:is_valid(mesh) then
        -- Never propagate a visibility override through the mesh attachment
        -- tree. Pal actors contain hidden helper/collision components which
        -- become visible debug geometry when recursively unhidden.
        apply(function() mesh:SetHiddenInGame(false, false) end)
        apply(function() mesh:SetVisibility(true, false) end)
    end
    return restored
end

function HelicopterService:mounted_camera_candidates()
    local actors = { self.player, self.zoe }
    if self:is_valid(self.player_controller) then
        local ok, view_target = pcall(function()
            return unwrap(self.player_controller:GetViewTarget())
        end)
        if ok and self:is_valid(view_target) then
            actors[#actors + 1] = view_target
        end
    end
    local booms = {}
    local addresses = {}
    for _, actor in ipairs(actors) do
        local boom = self:get_component(
            actor,
            SHOOTER_SPRING_ARM_COMPONENT_CLASS
        )
        local address = self:is_valid(boom) and self:address(boom) or nil
        if address ~= nil and not addresses[address] then
            addresses[address] = true
            booms[#booms + 1] = boom
        end
    end
    return booms
end

function HelicopterService:apply_mounted_camera_framing()
    self:restore_mounted_camera_framing()
    local booms = self:mounted_camera_candidates()
    if #booms == 0 then
        self.logger:emit("WARN", "helicopter_mounted_camera_boom_unavailable", {})
        return false
    end
    local flag = self.ue:fname(MOUNTED_CAMERA_FLAG)
    if not flag.ok then
        return false
    end
    local offset = {
        flagName = flag.value,
        Priority = CONFIG.mounted_camera_priority,
        CameraOffset = {
            ArmLength = CONFIG.mounted_camera_arm_length,
            CameraOffset = {
                X = 0.0,
                Y = 0.0,
                Z = CONFIG.mounted_camera_vertical_offset,
            },
            CameraInterpTime = CONFIG.mounted_camera_interp_seconds,
            EndCameraInterpTime = CONFIG.mounted_camera_interp_seconds,
        },
    }
    local applied_booms = {}
    for _, boom in ipairs(booms) do
        local applied = pcall(function()
            boom:RegisterAdditionalOffset(offset)
            boom:ResetCameraInterp()
        end)
        if applied then
            applied_booms[#applied_booms + 1] = boom
        end
    end
    if #applied_booms == 0 then
        return false
    end
    self.mounted_camera_booms = applied_booms
    self.mounted_camera_framing_active = true
    self.logger:emit("INFO", "helicopter_mounted_camera_framing_applied", {
        arm_length = CONFIG.mounted_camera_arm_length,
        boom_count = #applied_booms,
        vertical_offset = CONFIG.mounted_camera_vertical_offset,
    })
    return true
end

function HelicopterService:restore_mounted_camera_framing()
    local booms = self.mounted_camera_booms or {}
    local active = self.mounted_camera_framing_active == true
    self.mounted_camera_booms = {}
    self.mounted_camera_framing_active = false
    if not active or #booms == 0 then
        return false
    end
    local flag = self.ue:fname(MOUNTED_CAMERA_FLAG)
    if not flag.ok then
        return false
    end
    local restored_count = 0
    for _, boom in ipairs(booms) do
        if self:is_valid(boom) then
            local restored = pcall(function()
                boom:UnregisterAdditionalOffset(flag.value)
                boom:ResetCameraInterp()
            end)
            if restored then
                restored_count = restored_count + 1
            end
        end
    end
    if restored_count > 0 then
        self.logger:emit("INFO", "helicopter_mounted_camera_framing_restored", {
            boom_count = restored_count,
        })
    end
    return restored_count > 0
end

function HelicopterService:snapshot_character_visual(actor)
    if not self:is_valid(actor) then
        return nil
    end
    local snapshot = { actor = actor }
    local function read(name, callback)
        local ok, value = pcall(callback)
        if ok then
            snapshot[name] = unwrap(value)
        end
    end
    read("actor_hidden", function()
        local value = actor.bHidden
        if value == nil then return nil end
        return unwrap(value) == true
    end)
    local mesh = nil
    pcall(function() mesh = actor:GetMesh() end)
    if self:is_valid(mesh) then
        snapshot.mesh = mesh
        read("mesh_visible", function() return mesh:IsVisible() == true end)
        read("mesh_hidden", function()
            local value = mesh.bHiddenInGame
            if value == nil then return nil end
            return unwrap(value) == true
        end)
    end
    return snapshot
end

function HelicopterService:restore_character_visual(snapshot)
    if type(snapshot) ~= "table" or not self:is_valid(snapshot.actor) then
        return false
    end
    local restored = true
    local function apply(callback)
        if not pcall(callback) then
            restored = false
        end
    end
    if snapshot.mesh_visible ~= nil then
        apply(function()
            snapshot.actor:SetVisibleCharacterMesh(snapshot.mesh_visible)
            snapshot.actor:SetVisibleHandAttachMesh(snapshot.mesh_visible)
        end)
    end
    if self:is_valid(snapshot.mesh) and snapshot.mesh_hidden ~= nil then
        apply(function()
            snapshot.mesh:SetHiddenInGame(snapshot.mesh_hidden, false)
        end)
    end
    if snapshot.actor_hidden ~= nil then
        apply(function()
            snapshot.actor:SetActorHiddenInGame(snapshot.actor_hidden)
        end)
    end
    return restored
end

function HelicopterService:restore_expected_character_visual(snapshot)
    local restored = self:restore_character_visual(snapshot)
    if type(snapshot) == "table"
        and snapshot.actor_hidden ~= true
        and snapshot.mesh_visible ~= false
    then
        restored = self:force_character_visible(snapshot.actor) and restored
    end
    return restored
end

function HelicopterService:visible_character_snapshot(actor)
    actor = unwrap(actor)
    if not self:is_valid(actor) then
        return nil
    end
    local snapshot = {
        actor = actor,
        actor_hidden = false,
        mesh_visible = true,
        mesh_hidden = false,
    }
    pcall(function() snapshot.mesh = unwrap(actor:GetMesh()) end)
    return snapshot
end

function HelicopterService:retire_character_visual_restore_context(key)
    local contexts = self.character_visual_restore_contexts
    local context = type(contexts) == "table" and contexts[key] or nil
    if type(context) ~= "table" then
        return false
    end
    rawset(context, "retired", true)
    rawset(context, "snapshot", nil)
    contexts[key] = nil
    return true
end

function HelicopterService:character_visual_matches(snapshot)
    if type(snapshot) ~= "table" or not self:is_valid(snapshot.actor) then
        return false
    end
    local expects_visible = snapshot.actor_hidden ~= true
        and snapshot.mesh_visible ~= false
    local actor_hidden = nil
    pcall(function()
        local value = snapshot.actor.bHidden
        if value ~= nil then
            actor_hidden = unwrap(value) == true
        end
    end)
    if actor_hidden == nil then
        local called, value = reflected_call(snapshot.actor, "IsHidden")
        value = unwrap(value)
        if called and type(value) == "boolean" then
            actor_hidden = value
        end
    end
    if expects_visible then
        if actor_hidden ~= false then
            return false
        end
    elseif snapshot.actor_hidden ~= nil
        and actor_hidden ~= snapshot.actor_hidden
    then
        return false
    end

    if self:is_valid(snapshot.mesh) then
        local visible = nil
        local visible_ok, visible_value = pcall(function()
            return snapshot.mesh:IsVisible()
        end)
        if visible_ok then
            visible_value = unwrap(visible_value)
            if type(visible_value) == "boolean" then
                visible = visible_value
            end
        end
        local hidden = nil
        pcall(function()
            local value = snapshot.mesh.bHiddenInGame
            if value ~= nil then
                hidden = unwrap(value) == true
            end
        end)
        if expects_visible then
            if visible ~= true or hidden == true then
                return false
            end
        else
            if snapshot.mesh_visible ~= nil
                and visible ~= snapshot.mesh_visible
            then
                return false
            end
            if snapshot.mesh_hidden ~= nil
                and hidden ~= snapshot.mesh_hidden
            then
                return false
            end
        end
    end
    return true
end

function HelicopterService:schedule_character_visual_restore_attempt(
    key,
    snapshot_field,
    role
)
    if self.recalled_deployment_retired == true then
        return Result.ok(
            false,
            role .. "_visual_restore_deployment_retired",
            "helicopter_visual"
        )
    end
    local pending = self[snapshot_field]
    if type(pending) ~= "table" then
        self:retire_character_visual_restore_context(key)
        return Result.ok(
            false,
            role .. "_visual_restore_not_pending",
            "helicopter_visual"
        )
    end
    if type(self.character_visual_restore_contexts) ~= "table" then
        self.character_visual_restore_contexts = {}
    end
    local context = self.character_visual_restore_contexts[key]
    local context_current = type(context) == "table"
        and context.retired ~= true
        and context.snapshot == pending
        and context.snapshot_field == snapshot_field
        and context.runtime_generation == self.root.runtime_generation
        and context.actor_generation == self.root.actor_generation
        and context.deployment_serial == self.root.deployment_serial
        and context.map_transition_serial
            == (tonumber(self.root.map_transition_serial) or 0)
        and context.session_serial == self.helicopter_session_serial
        and context.recall_retirement_serial
            == (self.recall_retirement_serial or 0)
    if not context_current then
        self:retire_character_visual_restore_context(key)
        self.character_visual_restore_serial =
            (self.character_visual_restore_serial or 0) + 1
        context = {
            actor_generation = self.root.actor_generation,
            deployment_serial = self.root.deployment_serial,
            id = self.character_visual_restore_serial,
            map_transition_serial =
                tonumber(self.root.map_transition_serial) or 0,
            recall_retirement_serial = self.recall_retirement_serial or 0,
            retired = false,
            runtime_generation = self.root.runtime_generation,
            session_serial = self.helicopter_session_serial,
            snapshot = pending,
            snapshot_field = snapshot_field,
        }
        self.character_visual_restore_contexts[key] = context
    end
    local expected_id = context.id
    local token = self.root:make_runtime_token(self.root:next_action_id())
    local scheduled = self.actions:schedule(
        key,
        CONFIG.post_getoff_visual_restore_ms,
        token,
        function()
            local current_context = type(
                self.character_visual_restore_contexts
            ) == "table" and self.character_visual_restore_contexts[key] or nil
            local lifetime_current = current_context == context
                and context.id == expected_id
                and context.retired ~= true
                and context.snapshot == self[snapshot_field]
                and self.root.active == true
                and self.root.map_loading ~= true
                and self.recalled_deployment_retired ~= true
                and self.recall_retirement_serial
                    == context.recall_retirement_serial
                and self.root.runtime_generation
                    == context.runtime_generation
                and self.root.actor_generation == context.actor_generation
                and self.root.deployment_serial
                    == context.deployment_serial
                and (tonumber(self.root.map_transition_serial) or 0)
                    == context.map_transition_serial
                and self.helicopter_session_serial
                    == context.session_serial
            if not lifetime_current then
                if current_context == context then
                    self:retire_character_visual_restore_context(key)
                else
                    rawset(context, "retired", true)
                    rawset(context, "snapshot", nil)
                end
                return Result.ok(
                    false,
                    role .. "_visual_restore_lifetime_retired",
                    "helicopter_visual"
                )
            end
            if self.recall_retirement_serial
                    ~= context.recall_retirement_serial
                or self.recalled_deployment_retired == true
            then
                return Result.ok(
                    false,
                    role .. "_visual_restore_deployment_retired",
                    "helicopter_visual"
                )
            end
            local pending = context.snapshot
            pending.restore_attempts =
                (pending.restore_attempts or 0) + 1
            local matched_before = self:character_visual_matches(pending)
            local restored = true
            if not matched_before then
                restored = self:restore_expected_character_visual(pending)
                if restored then
                    self.root.helicopter.visual_restore_repairs =
                        self.root.helicopter.visual_restore_repairs + 1
                end
            end
            local matched_after = self:character_visual_matches(pending)
            if pending.restore_attempts
                < CONFIG.visual_restore_retry_limit
            then
                return self:schedule_character_visual_restore_attempt(
                    key,
                    snapshot_field,
                    role
                )
            end
            if restored and matched_after then
                self[snapshot_field] = nil
                self:retire_character_visual_restore_context(key)
                if self.player_visual_restore_snapshot == nil
                    and self.zoe_visual_restore_snapshot == nil
                then
                    self.visual_restore_blocked = false
                end
                return Result.ok(
                    true,
                    role .. "_visual_restore_verified",
                    "helicopter_visual"
                )
            end
            self.visual_restore_blocked = true
            self:retire_character_visual_restore_context(key)
            self.root.helicopter.visual_restore_failures =
                self.root.helicopter.visual_restore_failures + 1
            return Result.err(
                role .. "_visual_restore_unverified",
                "visibility did not stabilize inside the bounded retry window",
                "helicopter_visual",
                { attempts = pending.restore_attempts }
            )
        end
    )
    if not scheduled.ok then
        self:retire_character_visual_restore_context(key)
    end
    return scheduled
end

function HelicopterService:schedule_character_visual_restore(
    key,
    snapshot_field,
    snapshot,
    role
)
    if type(snapshot) ~= "table" then
        if type(self[snapshot_field]) == "table" then
            return Result.ok(
                false,
                role .. "_visual_restore_pending_preserved",
                "helicopter_visual"
            )
        end
        return Result.ok(false, "visual_snapshot_unavailable", "helicopter_visual")
    end
    self:retire_character_visual_restore_context(key)
    self.actions:cancel(key, "visual_restore_replaced")
    snapshot.restore_attempts = 0
    self[snapshot_field] = snapshot
    if not self.active or self.root.map_loading == true then
        local restored = self:restore_expected_character_visual(snapshot)
        local verified = restored and self:character_visual_matches(snapshot)
        if verified then
            self[snapshot_field] = nil
        else
            self.visual_restore_blocked = true
        end
        return Result.ok(
            verified,
            verified and role .. "_visual_restored_immediately"
                or role .. "_visual_restore_skipped",
            "helicopter_visual"
        )
    end
    return self:schedule_character_visual_restore_attempt(
        key,
        snapshot_field,
        role
    )
end

function HelicopterService:schedule_player_visual_restore(snapshot)
    return self:schedule_character_visual_restore(
        PLAYER_VISUAL_RESTORE_KEY,
        "player_visual_restore_snapshot",
        snapshot,
        "player"
    )
end

function HelicopterService:schedule_zoe_visual_restore(snapshot)
    return self:schedule_character_visual_restore(
        ZOE_VISUAL_RESTORE_KEY,
        "zoe_visual_restore_snapshot",
        snapshot,
        "zoe"
    )
end

function HelicopterService:component_location(component)
    if not self:is_valid(component) then
        return nil
    end
    local ok, location = pcall(function()
        return component:K2_GetComponentLocation()
    end)
    return ok and copy_vector(location) or nil
end

function HelicopterService:component_local_location(component, local_location)
    if not self:is_valid(component) or type(local_location) ~= "table" then
        return nil
    end
    local origin = self:component_location(component)
    local ok, forward, right, up = pcall(function()
        return copy_vector(component:GetForwardVector()),
            copy_vector(component:GetRightVector()),
            copy_vector(component:GetUpVector())
    end)
    if not ok or origin == nil or forward == nil or right == nil or up == nil then
        return nil
    end
    local x = tonumber(local_location.X)
    local y = tonumber(local_location.Y)
    local z = tonumber(local_location.Z)
    if x == nil or y == nil or z == nil then
        return nil
    end
    return add(
        origin,
        add(
            scaled(forward, x),
            add(scaled(right, y), scaled(up, z))
        )
    )
end

function HelicopterService:attach_to_component(actor, component)
    if not self:is_valid(actor) or not self:is_valid(component) then
        return false
    end
    local none = self.ue:fname("None")
    if not none.ok then
        return false
    end
    local ok, attached = pcall(function()
        return actor:K2_AttachToComponent(
            component,
            none.value,
            2,
            2,
            2,
            false
        )
    end)
    return ok and attached ~= false
end

function HelicopterService:detach(actor)
    if not self:is_valid(actor) then
        return true
    end
    local actor_detached = pcall(function()
        actor:K2_DetachFromActor(1, 1, 1)
    end)
    local component_detached = false
    local root = self:root_component(actor)
    if self:is_valid(root) then
        component_detached = pcall(function()
            root:K2_DetachFromComponent(1, 1, 1, false)
        end)
    end
    local observed, parent = reflected_call(actor, "GetAttachParentActor")
    parent = unwrap(parent)
    if observed then
        return not self:is_valid(parent)
    end
    return actor_detached or component_detached
end

function HelicopterService:ignore_zoe_camera_collision()
    self:restore_zoe_camera_collision()
    local capsule = self:capsule_component(self.zoe)
    if not self:is_valid(capsule) then
        return false
    end
    local previous = nil
    local read_ok = pcall(function()
        previous = capsule:GetCollisionResponseToChannel(
            CAMERA_COLLISION_CHANNEL
        )
    end)
    if not read_ok or type(previous) ~= "number" then
        return false
    end
    if previous == COLLISION_RESPONSE_IGNORE then
        return true
    end
    local changed = pcall(function()
        capsule:SetCollisionResponseToChannel(
            CAMERA_COLLISION_CHANNEL,
            COLLISION_RESPONSE_IGNORE
        )
    end)
    if not changed then
        return false
    end
    self.zoe_camera_collision_snapshot = {
        component = capsule,
        response = previous,
    }
    return true
end

function HelicopterService:restore_zoe_camera_collision()
    local snapshot = self.zoe_camera_collision_snapshot
    self.zoe_camera_collision_snapshot = nil
    if type(snapshot) ~= "table"
        or not self:is_valid(snapshot.component)
        or type(snapshot.response) ~= "number"
    then
        return false
    end
    return pcall(function()
        snapshot.component:SetCollisionResponseToChannel(
            CAMERA_COLLISION_CHANNEL,
            snapshot.response
        )
    end)
end

function HelicopterService:read_zoe_shooter_disabled(shooter)
    if shooter == nil or not self:is_valid(shooter) then
        return nil
    end
    local ok, disabled = pcall(function()
        return unwrap(shooter.bIsDisableShootingTemporarily)
    end)
    if not ok or type(disabled) ~= "boolean" then
        return nil
    end
    return disabled
end

function HelicopterService:capture_shooter_operation_context()
    return {
        root = self.root,
        runtime_generation = self.root.runtime_generation,
        actor_generation = self.root.actor_generation,
        deployment_serial = self.root.deployment_serial,
        retirement_serial = self.recall_retirement_serial,
        map_transition_serial = self.root.map_transition_serial,
        map_loading = self.root.map_loading,
        active = self.root.active,
        zoe = self.zoe,
        state = self.state,
        session_token = self.session_token,
    }
end

function HelicopterService:is_shooter_operation_context_current(context)
    return self.root == context.root
        and self.root.runtime_generation == context.runtime_generation
        and self.root.actor_generation == context.actor_generation
        and self.root.deployment_serial == context.deployment_serial
        and self.recall_retirement_serial == context.retirement_serial
        and self.root.map_transition_serial == context.map_transition_serial
        and self.root.map_loading == context.map_loading
        and self.root.active == context.active
        and self.zoe == context.zoe
        and self.state == context.state
        and self.session_token == context.session_token
end

function HelicopterService:is_shooter_restore_snapshot_current(snapshot)
    -- Ride/GetOff legitimately change deployment bookkeeping and service state.
    -- A restoration lease instead follows the exact actor/session lifetime.
    return snapshot.owner_root == self.root
        and snapshot.runtime_generation == self.root.runtime_generation
        and snapshot.actor_generation == self.root.actor_generation
        and snapshot.retirement_serial == self.recall_retirement_serial
        and snapshot.map_transition_serial == self.root.map_transition_serial
        and snapshot.owner_zoe == self.zoe
        and snapshot.session_token == self.session_token
end

function HelicopterService:write_zoe_shooter_disabled(
    shooter,
    disabled,
    preserve_session_baseline
)
    local snapshot = self.zoe_shooter_snapshot
    if type(snapshot) == "table"
        and not self:is_shooter_restore_snapshot_current(snapshot)
    then
        self.zoe_shooter_snapshot = nil
        return false
    end
    if not self:is_valid(shooter) or type(disabled) ~= "boolean" then
        return false
    end
    if type(snapshot) == "table"
        and not self:is_same(snapshot.component, shooter)
    then
        -- Never discard an unrestored lease merely because actor discovery now
        -- points at a different component generation.
        return false
    end

    local current = self:read_zoe_shooter_disabled(shooter)
    if current == nil then
        return false
    end
    if type(snapshot) ~= "table" then
        snapshot = {
            component = shooter,
            owner_root = self.root,
            runtime_generation = self.root.runtime_generation,
            actor_generation = self.root.actor_generation,
            retirement_serial = self.recall_retirement_serial,
            map_transition_serial = self.root.map_transition_serial,
            owner_zoe = self.zoe,
            session_token = self.session_token,
            disabled_original = current,
            disabled_written = nil,
            disabled_owned = false,
        }
        self.zoe_shooter_snapshot = snapshot
    elseif snapshot.disabled_owned == true
        and current ~= snapshot.disabled_written
    then
        if preserve_session_baseline ~= true then
            -- Outside the mounted fire guard, a newer native owner wins and
            -- becomes the conditional restoration baseline.
            snapshot.disabled_original = current
            snapshot.disabled_owned = false
            snapshot.disabled_written = nil
        end
    end

    if current == disabled then
        return true
    end
    if snapshot.disabled_owned ~= true then
        snapshot.disabled_original = current
    end
    local changed = pcall(function()
        shooter.bIsDisableShootingTemporarily = disabled
    end)
    if not changed then
        return false
    end
    snapshot.disabled_written = disabled
    snapshot.disabled_owned = true
    return true
end

-- PalShooter owns two distinct pieces of fire state. ReleaseTrigger stops the
-- weapon-level request, while ChangeIsShooting clears PalShooter's own latch.
-- A successful call to the former does not imply the latter was cleared; both
-- must run at every Ride ownership boundary (2026-08-26 Follow/Standby air-fire
-- capture after dismount).
function HelicopterService:quiesce_zoe_shooter_trigger(shooter, reason)
    -- ReleaseTrigger/ChangeIsShooting can synchronously invoke native or mod
    -- callbacks. A nested teardown must not release this Shooter recursively.
    if self.zoe_shooter_quiesce_active == true then
        return false
    end
    if not self:is_valid(shooter) then
        return false
    end
    local context = self:capture_shooter_operation_context()
    local function context_current()
        -- Scalar retirement is checked before even IsValid: an old-world
        -- wrapper is not authority to inspect the object after a callback.
        return self:is_shooter_operation_context_current(context)
    end
    self.zoe_shooter_quiesce_active = true
    local released = pcall(function()
        shooter:ReleaseTrigger()
    end)
    local boundary_live = context_current() and self:is_valid(shooter)
    local state_reset = false
    if boundary_live then
        -- These are independent latches. A failed ReleaseTrigger still permits
        -- the second reset when the exact context and object remain live.
        state_reset = pcall(function()
            shooter:ChangeIsShooting(false, false)
        end)
        boundary_live = context_current() and self:is_valid(shooter)
    end
    local observed, is_shooting = false, nil
    if boundary_live then
        observed, is_shooting = pcall(function()
            return unwrap(shooter:IsShooting())
        end)
        boundary_live = context_current() and self:is_valid(shooter)
    end
    self.zoe_shooter_quiesce_active = false
    local still_shooting = observed and is_shooting == true
    self.root.helicopter.zoe_shooter_trigger_quiesces =
        self.root.helicopter.zoe_shooter_trigger_quiesces + 1
    if not released or not state_reset or not observed or still_shooting
        or type(is_shooting) ~= "boolean" or not boundary_live
    then
        self.root.helicopter.zoe_shooter_trigger_quiesce_failures =
            self.root.helicopter.zoe_shooter_trigger_quiesce_failures + 1
        self.logger:emit(
            "WARN",
            "helicopter_zoe_shooter_trigger_quiesce_failed",
            {
                change_is_shooting_ok = state_reset == true,
                is_shooting_after = observed
                    and tostring(is_shooting) or "unavailable",
                reason = reason or "unspecified",
                release_trigger_ok = released == true,
                shooter_address = boundary_live
                    and self:address(shooter) or "unavailable",
            }
        )
        return false
    end
    return true
end

function HelicopterService:quiesce_all_zoe_shooter_triggers(reason, zoe)
    local context = self:capture_shooter_operation_context()
    zoe = zoe or self.zoe
    if not self:is_valid(zoe) then
        return false, 0
    end
    local shooters = {}
    local seen = {}
    local function add(shooter)
        if not self:is_shooter_operation_context_current(context) then return end
        local address = self:is_valid(shooter) and self:address(shooter) or nil
        if address ~= nil and seen[address] == nil then
            seen[address] = true
            shooters[#shooters + 1] = shooter
        end
    end
    add(self:get_component(zoe, SHOOTER_COMPONENT_CLASS))
    if not self:is_shooter_operation_context_current(context) then return false, 0 end
    for _, shooter in ipairs(
        self:get_components(zoe, SHOOTER_COMPONENT_CLASS)
    ) do
        add(shooter)
    end
    local quiesced = 0
    for _, shooter in ipairs(shooters) do
        if not self:is_shooter_operation_context_current(context) then
            return false, #shooters
        end
        if self:quiesce_zoe_shooter_trigger(shooter, reason) then
            quiesced = quiesced + 1
        end
    end
    return self:is_shooter_operation_context_current(context)
        and #shooters > 0 and quiesced == #shooters, #shooters
end

function HelicopterService:quiesce_zoe_shooter()
    local context = self:capture_shooter_operation_context()
    if not self:is_valid(self.zoe) then
        return false
    end
    local resolved, shooter = pcall(function()
        return self:get_component(self.zoe, SHOOTER_COMPONENT_CLASS)
    end)
    if not self:is_shooter_operation_context_current(context)
        or not resolved or not self:is_valid(shooter)
    then
        return false
    end
    self:quiesce_all_zoe_shooter_triggers("raw_shooter_disabled")
    -- A live release error still permits the independent disable gate. A
    -- retired operation never reuses the Shooter captured before the callback.
    if not self:is_shooter_operation_context_current(context) then return false end
    return self:write_zoe_shooter_disabled(shooter, true)
end

function HelicopterService:restore_zoe_shooter()
    local snapshot = self.zoe_shooter_snapshot
    if type(snapshot) ~= "table" then
        return false
    end
    if not self:is_shooter_restore_snapshot_current(snapshot) then
        self.zoe_shooter_snapshot = nil
        return true
    end
    if snapshot.disabled_owned ~= true then
        self.zoe_shooter_snapshot = nil
        return true
    end
    local tick = self.tick_serial or 0
    if tick < (snapshot.restore_eligible_tick or 0)
        or (snapshot.restore_attempts or 0) >= CONFIG.dismount_retry_limit
    then
        return false
    end
    if not self:is_valid(snapshot.component) then
        self.zoe_shooter_snapshot = nil
        return true
    end
    snapshot.restore_attempts = (snapshot.restore_attempts or 0) + 1
    snapshot.restore_eligible_tick = tick + 1
    local current = self:read_zoe_shooter_disabled(snapshot.component)
    if current == nil then
        return false
    end
    if current ~= snapshot.disabled_written then
        self.zoe_shooter_snapshot = nil
        self.root.helicopter.shooter_disable_restore_skips =
            self.root.helicopter.shooter_disable_restore_skips + 1
        return true
    end
    local restored = pcall(function()
        snapshot.component.bIsDisableShootingTemporarily =
            snapshot.disabled_original
    end)
    if not self:is_shooter_restore_snapshot_current(snapshot) then
        if self.zoe_shooter_snapshot == snapshot then self.zoe_shooter_snapshot = nil end
        return true
    end
    local observed = nil
    if restored then observed = self:read_zoe_shooter_disabled(snapshot.component) end
    if restored and observed == snapshot.disabled_original then
        self.zoe_shooter_snapshot = nil
        self.root.helicopter.shooter_disable_restores =
            self.root.helicopter.shooter_disable_restores + 1
        return true
    end
    -- Preserve the exact owned write on read/write failure. The next service
    -- tick retries it within the existing bounded dismount transaction; no
    -- unconditional false write is allowed on an arbitrary replacement.
    return false
end

function HelicopterService:read_native_ride_target_override(parameter)
    if not self:is_valid(parameter) then
        return nil
    end
    local observed, is_override, target_location = pcall(function()
        return unwrap(parameter.IsOverrideTarget),
            copy_vector(parameter.OverrideTargetLocation)
    end)
    if not observed or type(is_override) ~= "boolean"
        or target_location == nil
    then
        return nil
    end

    -- BP_AssaultRifleBase consumes this native getter directly. Keep it in the
    -- lease alongside the reflected fields so ownership is based on the point
    -- that actually steers projectiles, not on Shooter.TargetDirection.
    local considered_location = nil
    local considered = self.ue:method(
        parameter,
        "GetOverrideTargetLocation_ConsiderRide",
        nil
    )
    if considered.ok then
        considered_location = copy_vector(unwrap(considered.value))
    end
    return {
        is_override = is_override,
        target_location = target_location,
        considered_location = considered_location or copy_vector(target_location),
    }
end

function HelicopterService:capture_native_ride_target_override()
    if type(self.ride_target_override_lease) == "table" then
        return true
    end
    local parameter = self:cached_parameter(self.zoe, "zoe_parameter")
    local snapshot = self:read_native_ride_target_override(parameter)
    if snapshot == nil then
        self.root.helicopter.ride_target_override_failures =
            self.root.helicopter.ride_target_override_failures + 1
        return false
    end
    local lease = {
        parameter = parameter,
        parameter_address = self:address(parameter),
        original_is_override = snapshot.is_override,
        original_target_location = snapshot.target_location,
        original_considered_location = snapshot.considered_location,
        session_token = self.session_token,
        runtime_generation = self.root.runtime_generation,
        actor_generation = self.root.actor_generation,
        deployment_serial = self.root.deployment_serial,
        zoe_address = self:address(self.zoe),
        rider_address = self:address(self.rider_component),
        marker_address = self:address(self.ride_marker),
        ride_dispatched = false,
        ride_confirmed = false,
        ride_owned = false,
    }
    self.ride_target_override_lease = lease
    if type(self.mounted_session) == "table" then
        self.mounted_session.ride_target_override_lease = lease
        lease.mount_token = self.mounted_session.token
    end
    return true
end

function HelicopterService:observe_native_ride_target_override(
    ride_dispatched,
    ride_confirmed
)
    local lease = self.ride_target_override_lease
    if type(lease) ~= "table" then
        return false
    end
    if self:is_map_loading_retirement(lease) then
        return true
    end
    if lease.deployment_serial ~= self.root.deployment_serial then
        return false
    end
    if ride_dispatched == true then
        lease.ride_dispatched = true
    end
    if ride_confirmed == true then
        lease.ride_confirmed = true
    end
    local snapshot = self:read_native_ride_target_override(lease.parameter)
    if snapshot == nil then
        self.root.helicopter.ride_target_override_failures =
            self.root.helicopter.ride_target_override_failures + 1
        return false
    end
    local changed_from_original =
        snapshot.is_override ~= lease.original_is_override
        or not same_vector(
            snapshot.target_location,
            lease.original_target_location,
            0.001
        )
        or not same_vector(
            snapshot.considered_location,
            lease.original_considered_location,
            0.001
        )
    if lease.ride_dispatched == true and changed_from_original then
        lease.ride_owned = true
    end
    if lease.ride_owned == true then
        lease.last_owned_is_override = snapshot.is_override
        lease.last_owned_target_location = snapshot.target_location
        lease.last_owned_considered_location = snapshot.considered_location
    end
    return true
end

function HelicopterService:clear_native_ride_target_override()
    local lease = self.ride_target_override_lease
    if type(lease) ~= "table" then
        return true
    end
    local function release_lease()
        self.ride_target_override_lease = nil
        if type(self.mounted_session) == "table"
            and self.mounted_session.ride_target_override_lease == lease
        then
            self.mounted_session.ride_target_override_lease = nil
        end
    end
    if self:is_map_loading_retirement(lease) then
        release_lease()
        self.root.helicopter.ride_target_override_retirements =
            (self.root.helicopter.ride_target_override_retirements or 0) + 1
        self.logger:emit("INFO", "helicopter_ride_target_override_retired", {
            actor_generation = lease.actor_generation,
            deployment_serial = lease.deployment_serial,
            reason = "map_loading",
        })
        return true
    end
    if tostring(lease.session_token) ~= tostring(self.session_token)
        or lease.runtime_generation ~= self.root.runtime_generation
        or lease.actor_generation ~= self.root.actor_generation
        or lease.deployment_serial ~= self.root.deployment_serial
        or lease.zoe_address ~= self:address(self.zoe)
    then
        self.root.helicopter.ride_target_override_failures =
            self.root.helicopter.ride_target_override_failures + 1
        return false
    end
    if lease.mount_token ~= nil then
        local session = self.mounted_session
        if type(session) ~= "table"
            or session.ride_target_override_lease ~= lease
            or tostring(session.token) ~= tostring(lease.mount_token)
        then
            self.root.helicopter.ride_target_override_failures =
                self.root.helicopter.ride_target_override_failures + 1
            return false
        end
    end
    local parameter = lease.parameter
    if not self:is_valid(parameter)
        or lease.parameter_address == nil
        or lease.parameter_address ~= self:address(parameter)
    then
        self.root.helicopter.ride_target_override_failures =
            self.root.helicopter.ride_target_override_failures + 1
        return false
    end
    local snapshot = self:read_native_ride_target_override(parameter)
    if snapshot == nil then
        self.root.helicopter.ride_target_override_failures =
            self.root.helicopter.ride_target_override_failures + 1
        return false
    end
    if lease.ride_owned ~= true then
        -- Ride never changed the ballistic target observed before boarding, so
        -- this session has no target state to unwind.
        self.root.helicopter.ride_target_override_skips =
            self.root.helicopter.ride_target_override_skips + 1
        release_lease()
        return true
    end

    if lease.original_is_override == true then
        local still_owned =
            snapshot.is_override == lease.last_owned_is_override
            and same_vector(
                snapshot.target_location,
                lease.last_owned_target_location,
                0.001
            )
            and same_vector(
                snapshot.considered_location,
                lease.last_owned_considered_location,
                0.001
            )
        if not still_owned then
            -- A newer combat owner replaced the mounted value after GetOff.
            -- Preserve it instead of blindly restoring the pre-Ride snapshot.
            self.root.helicopter.ride_target_override_skips =
                self.root.helicopter.ride_target_override_skips + 1
            release_lease()
            return true
        end
        local restored_location = self.ue:method(
            parameter,
            "SetOverrideTargetLocation",
            nil,
            lease.original_target_location
        )
        local restored_flag = self.ue:method(
            parameter,
            "SetIsOverrideTarget",
            nil,
            true
        )
        local restored = self:read_native_ride_target_override(parameter)
        if not restored_location.ok or not restored_flag.ok
            or restored == nil or restored.is_override ~= true
            or not same_vector(
                restored.target_location,
                lease.original_target_location,
                0.001
            )
        then
            self.root.helicopter.ride_target_override_failures =
                self.root.helicopter.ride_target_override_failures + 1
            return false
        end
        self.root.helicopter.ride_target_override_restores =
            self.root.helicopter.ride_target_override_restores + 1
        release_lease()
        return true
    end

    if snapshot.is_override ~= true then
        release_lease()
        return true
    end

    -- The exact Ride session began with no override and synchronously owns the
    -- transition through confirmed GetOff. Native GetOff may alter the ride
    -- coordinate without clearing the flag, so coordinate equality here would
    -- misclassify the stale value as a new AI owner. Ordinary combat cannot run
    -- a new game-thread tick until this cleanup returns.
    if lease.ride_confirmed ~= true and lease.ride_dispatched ~= true then
        self.root.helicopter.ride_target_override_skips =
            self.root.helicopter.ride_target_override_skips + 1
        release_lease()
        return true
    end

    local cleared = self.ue:method(
        parameter,
        "SetIsOverrideTarget",
        nil,
        false
    )
    if not cleared.ok then
        self.root.helicopter.ride_target_override_failures =
            self.root.helicopter.ride_target_override_failures + 1
        return false
    end
    local verified = self:read_native_ride_target_override(parameter)
    if verified == nil or verified.is_override ~= false then
        self.root.helicopter.ride_target_override_failures =
            self.root.helicopter.ride_target_override_failures + 1
        return false
    end
    self.root.helicopter.ride_target_override_clears =
        self.root.helicopter.ride_target_override_clears + 1
    release_lease()
    self.logger:emit("INFO", "helicopter_ride_target_override_cleared", {
        session_token = lease.session_token or "unavailable",
    })
    return true
end

function HelicopterService:snapshot_zoe_state()
    if not self:is_valid(self.zoe) then
        self.zoe_state_snapshot = nil
        return false
    end
    local snapshot = {}
    local function read(name, callback)
        local ok, value = pcall(callback)
        if ok then
            snapshot[name] = unwrap(value)
        end
    end
    read("actor_collision", function()
        return self.zoe:GetActorEnableCollision() == true
    end)
    read("can_be_damaged", function()
        local value = self.zoe.bCanBeDamaged
        if value == nil then return nil end
        return unwrap(value) == true
    end)
    read("active_collision_movement", function()
        local value = self.zoe.bActiveCollisionMovement
        if value == nil then return nil end
        return unwrap(value) == true
    end)
    read("otomo_collision_profile", function()
        local value = self.zoe.bOtomoCollisionProfile
        if value == nil then return nil end
        return unwrap(value) == true
    end)

    local capsule = self:capsule_component(self.zoe)
    if self:is_valid(capsule) then
        snapshot.capsule = capsule
        read("capsule_collision", function()
            return capsule:GetCollisionEnabled()
        end)
        read("capsule_profile", function()
            return capsule:GetCollisionProfileName()
        end)
    end

    self.zoe_state_snapshot = snapshot
    return true
end

function HelicopterService:restore_zoe_state(preserve_native_collision)
    local snapshot = self.zoe_state_snapshot
    self.zoe_state_snapshot = nil
    if type(snapshot) ~= "table" or not self:is_valid(self.zoe) then
        return false
    end
    local restored = true
    local function apply(callback)
        if not pcall(callback) then
            restored = false
        end
    end
    if snapshot.can_be_damaged ~= nil then
        apply(function()
            self.zoe.bCanBeDamaged = snapshot.can_be_damaged
        end)
    end
    if preserve_native_collision ~= true then
        if snapshot.actor_collision ~= nil then
            apply(function()
                self.zoe:SetActorEnableCollision(snapshot.actor_collision)
            end)
        end
        if snapshot.active_collision_movement ~= nil then
            apply(function()
                self.zoe:SetActiveCollisionMovement(
                    snapshot.active_collision_movement
                )
            end)
        end
        if snapshot.otomo_collision_profile ~= nil then
            apply(function()
                self.zoe:SetOtomoCollisionProfile(
                    snapshot.otomo_collision_profile
                )
            end)
        end
        if self:is_valid(snapshot.capsule) then
            if snapshot.capsule_profile ~= nil then
                apply(function()
                    snapshot.capsule:SetCollisionProfileName(
                        snapshot.capsule_profile,
                        true
                    )
                end)
            end
            if snapshot.capsule_collision ~= nil then
                apply(function()
                    snapshot.capsule:SetCollisionEnabled(
                        snapshot.capsule_collision
                    )
                end)
            end
        end
    end
    return restored
end

-- 하차 완료 직후 조이의 물리 소유권을 되찾는다. 스톡 입력으로 하차하면
-- 네이티브 Ride 종료와 모드의 복원 사이(라이드 소실 감시 0.3초 + 서비스
-- 틱)에 조이 쪽 '탑승당함' 캐릭터 액션과 라이드가 만진 물리 값이 살아남을
-- 수 있고, 그러면 조이가 낙하 모드인 채 공중에 박혀 마지막 조준 방향으로만
-- 사격한다 (2026-08-17 매 하차 재현 보고). 하차마다 값을 기록하고 즉시
-- 정상화한다. 위치·회전은 쓰지 않는다.
function HelicopterService:normalize_zoe_dismount_physics(reason)
    local context = self:capture_shooter_operation_context()
    if not self:is_valid(self.zoe) then
        return false
    end
    local report = { reason = reason or "dismount" }
    local movement = nil
    pcall(function()
        movement = self:movement_component(self.zoe)
    end)
    -- 하차 직후 캐릭터 액션. 라이드 잔존 액션이면 아래 선점이 끊는다.
    pcall(function()
        local component = self:zoe_action_component()
        local current = self.ue:method_object(component, "GetCurrentAction")
        if current.ok then
            local description = self.ue:describe_object(current.value)
            report.character_action = description.class or "unavailable"
        else
            report.character_action = "none"
        end
    end)
    report.character_action_preempted = self:preempt_zoe_character_action(
        reason or "post_dismount_normalize"
    ) == true
    if not self:is_shooter_operation_context_current(context) then return false end
    if self:is_valid(movement) then
        pcall(function()
            local gravity = tonumber(unwrap(movement.GravityScale))
            report.gravity_scale = tostring(gravity)
            if gravity ~= nil and gravity < 0.5 then
                movement.GravityScale = 1.0
                report.gravity_restored = true
            end
        end)
        pcall(function()
            if movement:IsComponentTickEnabled() ~= true then
                movement:SetComponentTickEnabled(true)
                report.movement_tick_restored = true
            end
        end)
    end
    pcall(function()
        local dilation = tonumber(unwrap(self.zoe.CustomTimeDilation))
        report.time_dilation = tostring(dilation)
        if dilation ~= nil and dilation < 0.5 then
            self.zoe.CustomTimeDilation = 1.0
            report.time_dilation_restored = true
        end
    end)
    pcall(function()
        if self.zoe:IsActorTickEnabled() ~= true then
            self.zoe:SetActorTickEnabled(true)
            report.actor_tick_restored = true
        end
    end)
    -- 조준 잔존 계측. 하차 뒤 첫 전투에서 헬기 최종 조준점으로 사격하고
    -- 조준 자세와 투사체 방향이 갈라지는 보고(2026-08-17 21:00)의 저장소를
    -- 특정한다. IsOverrideTarget 이 남았으면 강제로 끈다. 위치 중화(조이
    -- 자신 위치 쓰기)는 하지 않는다 — 플래그를 무시하는 조준 소비자가
    -- 있다면 '자기 자신 조준'이라는 퇴화 해가 되어 몸 떨림을 만들 수 있고
    -- (2026-08-17 21:11 보고 직후 철회), 실측(21:07 빌드)에서 중화가
    -- 증상을 없애지도 못했다. 값은 판정용으로 기록만 한다.
    pcall(function()
        local parameter = self:cached_parameter(self.zoe, "zoe_parameter")
        if not self:is_valid(parameter) then
            return
        end
        local is_override = unwrap(parameter.IsOverrideTarget)
        report.is_override_target = tostring(is_override)
        local stale = copy_vector(parameter.OverrideTargetLocation)
        if stale ~= nil then
            report.override_target_x =
                math.floor((tonumber(stale.X) or 0) + 0.5)
            report.override_target_y =
                math.floor((tonumber(stale.Y) or 0) + 0.5)
            report.override_target_z =
                math.floor((tonumber(stale.Z) or 0) + 0.5)
        end
        if is_override == true then
            local forced = pcall(function()
                parameter:SetIsOverrideTarget(false)
            end)
            report.override_flag_forced_off = forced == true
        end
    end)
    pcall(function()
        local shooter = self:get_component(self.zoe, SHOOTER_COMPONENT_CLASS)
        if self:is_valid(shooter) then
            local rotation = shooter.RideCameraRotation
            report.ride_camera_pitch =
                math.floor((tonumber(rotation.Pitch) or 0) + 0.5)
            report.ride_camera_yaw =
                math.floor((tonumber(rotation.Yaw) or 0) + 0.5)
        end
    end)
    -- 원거리 어그로 절단 (근본판 ②). 라이드 사격이 어그로시킨 원거리
    -- 표적이 하차 뒤에도 교전을 붙들지 않도록, 현재 표적이 교전 반경
    -- 밖이면 배틀 매니저·hate 에서 즉시 끊는다. 나머지 원거리 표적은
    -- 디렉터의 거리 게이트 경로가 재표적 시마다 이어서 끊는다.
    pcall(function()
        local salvo = self.root.missile_salvo_service
        if type(salvo) == "table"
            and type(salvo.cut_far_target_aggro_after_dismount)
                == "function"
        then
            report.ranged_aggro_cut =
                salvo:cut_far_target_aggro_after_dismount(
                    "helicopter_dismount"
                ) == true
        end
    end)
    self.logger:emit("INFO", "helicopter_zoe_dismount_normalized", report)
    self:begin_post_dismount_landing_assist(reason)
    return true
end

-- 공중 하차 상태 요약. 낙하/비행 모드이면서 발밑에 액터가 없으면 공중이다.
function HelicopterService:zoe_airborne_snapshot()
    local zoe = self.zoe
    if not self:is_valid(zoe) then
        return nil
    end
    local state = { airborne_mode = false, base_present = false }
    pcall(function()
        local movement = self:movement_component(zoe)
        if self:is_valid(movement) then
            local mode = tostring(unwrap(movement.MovementMode))
            state.mode = mode
            state.airborne_mode = mode == "3" or mode == "5"
                or mode:find("Falling") ~= nil
                or mode:find("Flying") ~= nil
        end
    end)
    pcall(function()
        local base = unwrap(zoe:GetMovementBaseActor(zoe))
        state.base_present = self:is_valid(base) == true
    end)
    pcall(function()
        state.z = math.floor(
            (tonumber(zoe:K2_GetActorLocation().Z) or 0) + 0.5
        )
    end)
    return state
end

-- 공중 하차 착지 보조 v4: 같이 낙하 (2026-08-18 사용자 결정).
-- 전투 중 하차에서만 낙하가 막힌다는 사용자 관찰이 열쇠였다: AI 틱을
-- 동결하면(21:35 빌드) 전투 액션이 마지막으로 등록한 이동 요청이 지워지지
-- 않은 채 얼어붙어 낙하를 계속 깎는다. 동결이 아니라 취소가 답이다.
-- 하차 순간 전투 AI 액션을 취소해 이동 요청 잔재를 청소하고, AI 틱을
-- 잠시 멈춰 낙하 중 재교전을 막는다. 조이는 보이는 채로 플레이어와 함께
-- 자유낙하하고(같이 떨어지는 그림), 착지하면 AI 를 되살린다. 헬기는
-- 세션의 정상 복귀(RETURN)로 하늘로 떠난다. 그래도 낙하가 정체되면
-- 플레이어 착지 시 옆으로 워프하는 예비 경로가 남는다.
-- A new approach can supersede a landing assist before it ever owns a Ride
-- snapshot. Carry only scalar restore intent across that handoff, never old
-- UObject aliases. The new mounted owner or a cancelled approach consumes it.
function HelicopterService:landing_ai_restore_is_current(pending)
    return type(pending) == "table" and self.root.active == true
        and self.root.map_loading ~= true
        and self.recalled_deployment_retired ~= true
        and pending.runtime_generation == self.root.runtime_generation
        and pending.actor_generation == self.root.actor_generation
        and pending.deployment_serial == self.root.deployment_serial
        and type(self.root.zoe) == "table"
        and pending.zoe_address == self.root.zoe.actor_address
end

function HelicopterService:handoff_landing_ai_restore()
    local assist = self.landing_assist_active
    if self:landing_ai_restore_is_current(assist)
        and assist.finished ~= true and assist.retired ~= true
        and assist.ai_suppressed == true
    then
        self.landing_ai_restore_pending = {
            runtime_generation = assist.runtime_generation,
            actor_generation = assist.actor_generation,
            deployment_serial = assist.deployment_serial,
            zoe_address = assist.zoe_address,
            component_address = assist.ai_component_address,
        }
    end
end

function HelicopterService:restore_pending_landing_ai(reason)
    local pending = self.landing_ai_restore_pending
    if not self:landing_ai_restore_is_current(pending) then
        self.landing_ai_restore_pending = nil
        return true
    end
    if self.state ~= HelicopterService.STATES.ABSENT then return false end
    local assist = self.landing_assist_active
    if self:landing_ai_restore_is_current(assist)
        and assist.finished ~= true and assist.retired ~= true
    then
        -- A fresh landing assist now owns the eventual restore.
        self.landing_ai_restore_pending = nil
        return true
    end
    local restored = false
    pcall(function()
        local zoe = self.zoe
        if not self:is_valid(zoe) or self:address(zoe) ~= pending.zoe_address then return end
        local controller = unwrap(zoe:GetController())
        local component = self:zoe_ai_action_component(controller)
        if not self:is_valid(component) then return end
        if pending.component_address ~= self:address(component) then
            -- A replacement component is not our disabled lease.
            restored = true
            return
        end
        local context = self:capture_shooter_operation_context()
        self:quiesce_all_zoe_shooter_triggers("landing_handoff_restore", zoe)
        if not self:is_shooter_operation_context_current(context) then return end
        component:SetComponentTickEnabled(true)
        restored = unwrap(component:IsComponentTickEnabled()) == true
    end)
    if restored then
        self.landing_ai_restore_pending = nil
    elseif pending.warned ~= true then
        pending.warned = true
        self.logger:emit("WARN", "helicopter_landing_handoff_restore_pending", {
            reason = reason or "session_finish",
        })
    end
    return restored
end

function HelicopterService:begin_post_dismount_landing_assist(reason)
    if self.root.active ~= true or type(self.root.actions) ~= "table"
        or type(self.root.actions.schedule) ~= "function"
        or type(self.root.make_actor_token) ~= "function"
    then
        return false
    end
    -- normalize_zoe_dismount_physics starts this assist immediately after
    -- GetOff. finish_session can observe the same airborne Zoe a few
    -- milliseconds later and used to start a second assist. The first
    -- scheduled callback then treated itself as superseded and re-enabled the
    -- exact AI component owned by the newer assist. Combat step/root-motion
    -- actions resumed in mid-air, repeatedly reset falling velocity, and left
    -- Zoe unable to turn or refresh aim until the late warp fallback. Coalesce
    -- the same actor's still-live lease instead of creating two owners.
    local zoe_address = self:address(self.zoe)
    local observer_zoe_address = type(self.root.zoe) == "table"
        and self.root.zoe.actor_address or nil
    if zoe_address == nil or type(observer_zoe_address) ~= "string"
        or tostring(zoe_address) ~= observer_zoe_address
    then
        return false
    end
    local active_assist = self.landing_assist_active
    if type(active_assist) == "table"
        and active_assist.finished ~= true
        and active_assist.retired ~= true
        and zoe_address ~= nil
        and active_assist.zoe_address == zoe_address
        and active_assist.session_serial
            == self.helicopter_session_serial
        and active_assist.runtime_generation
            == self.root.runtime_generation
        and active_assist.actor_generation == self.root.actor_generation
        and active_assist.deployment_serial
            == self.root.deployment_serial
    then
        active_assist.coalesced = (active_assist.coalesced or 0) + 1
        self.logger:emit(
            "INFO",
            "helicopter_post_dismount_landing_assist_coalesced",
            {
                active_reason = active_assist.reason or "dismount",
                requested_reason = reason or "dismount",
                serial = active_assist.serial or "unavailable",
            }
        )
        return true
    end
    if type(active_assist) == "table" then
        -- A non-matching assist belongs to an older lifetime. The new assist
        -- takes over any still-disabled AI lease; the old owner may only drop
        -- aliases and must never restore a possibly replacement component.
        active_assist.finished = true
        active_assist.retired = true
        active_assist.ai_component = nil
        active_assist.zoe = nil
        active_assist.restore_ai = nil
        self.landing_assist_active = nil
    end
    self.landing_assist_serial = (self.landing_assist_serial or 0) + 1
    local my_serial = self.landing_assist_serial
    local service = self
    local assist = {
        actor_generation = self.root.actor_generation,
        ai_component = nil,
        ai_suppressed = false,
        combat_cancelled = false,
        combat_cancel_route = "not_attempted",
        coalesced = 0,
        deployment_serial = self.root.deployment_serial,
        freefall_started = false,
        grounded_streak = 0,
        iterations = 0,
        last_z = nil,
        preemptions = 0,
        reason = reason or "dismount",
        retired = false,
        runtime_generation = self.root.runtime_generation,
        serial = my_serial,
        session_serial = self.helicopter_session_serial,
        stuck_samples = 0,
        warped = false,
        zoe = self.zoe,
        zoe_address = zoe_address,
        ai_reassertions = 0,
    }
    self.landing_assist_active = assist
    local function assist_is_current()
        -- Cancellation can retire the deployment before this Lua stack
        -- unwinds. Check scalar ownership even inside one callback.
        return assist.finished ~= true and assist.retired ~= true
            and service:landing_ai_restore_is_current(assist)
            and service.landing_assist_active == assist
            and service.landing_assist_serial == my_serial
            and service.helicopter_session_serial == assist.session_serial
    end
    local function suppress_ai()
        if not assist_is_current() then return end
        if not service:is_valid(assist.ai_component) then
            assist.ai_component = nil
            pcall(function()
                local controller = unwrap(service.zoe:GetController())
                local component =
                    service:zoe_ai_action_component(controller)
                if service:is_valid(component) then
                    assist.ai_component = component
                    assist.ai_component_address = service:address(component)
                end
            end)
        end
        if assist.ai_component ~= nil then
            local read_ok, enabled = pcall(function()
                return assist.ai_component:IsComponentTickEnabled()
            end)
            if read_ok and enabled == false then
                assist.ai_suppressed = true
                return
            end
            local was_suppressed = assist.ai_suppressed == true
            local wrote = pcall(function()
                assist.ai_component:SetComponentTickEnabled(false)
            end) == true
            if not assist_is_current() then return end
            local verify_ok, enabled_after = pcall(function()
                return assist.ai_component:IsComponentTickEnabled()
            end)
            assist.ai_suppressed = wrote
                and (not verify_ok or enabled_after == false)
            if assist.ai_suppressed and was_suppressed then
                assist.ai_reassertions = assist.ai_reassertions + 1
            end
        end
    end
    local function restore_ai()
        if not assist.ai_suppressed then
            return
        end
        assist.ai_suppressed = false
        local context = service:capture_shooter_operation_context()
        -- AllCancel can leave PalShooter's own bIsShooting latch armed even
        -- though the weapon trigger was released. Clear both halves before
        -- the first restored AI tick can consume the last Ride aim direction.
        if service:is_valid(assist.zoe)
            and service:address(assist.zoe) == assist.zoe_address
        then
            service:quiesce_all_zoe_shooter_triggers(
                "landing_assist_ai_restore",
                assist.zoe
            )
        end
        if not service:is_shooter_operation_context_current(context) then return end
        -- 보조는 하차 뒤 최대 60초를 살 수 있어, 그 사이 조이 소환 플랩이
        -- 컨트롤러·컴포넌트를 갈아치울 수 있다. 죽은 컴포넌트에 네이티브
        -- 호출을 보내지 않는다 (pcall 은 네이티브 접근 위반을 못 잡는다).
        if not service:is_valid(assist.ai_component) then
            assist.ai_component = nil
            return
        end
        pcall(function()
            assist.ai_component:SetComponentTickEnabled(true)
        end)
    end
    assist.restore_ai = restore_ai
    local function retire_active_assist()
        if service.landing_assist_active == assist then
            restore_ai()
            service.landing_assist_active = nil
        end
        assist.finished = true
        assist.retired = true
        assist.ai_component = nil
        assist.zoe = nil
        assist.restore_ai = nil
    end
    local function retire_active_assist_without_restore()
        assist.lifetime_retired = true
        -- A newer session or lifetime owns every current component lease.
        -- Retire only Lua aliases; restoring the old ActionsComp here could
        -- re-enable AI while the new mounted session deliberately suppresses it.
        if service.landing_assist_active == assist then
            service.landing_assist_active = nil
        end
        assist.finished = true
        assist.retired = true
        assist.ai_component = nil
        assist.zoe = nil
        assist.restore_ai = nil
    end
    -- 하차 순간의 전투 청산. 캐릭터 액션(루트모션 스텝)을 선점하고, AI
    -- 액션을 취소해 이동 요청 잔재까지 지운다. 취소 뒤 곧바로 AI 틱을
    -- 멈춰 낙하 중 재교전을 막는다.
    local function clear_combat_for_freefall()
        if not assist_is_current() then return false end
        if service:preempt_zoe_character_action("landing_assist") then
            assist.preemptions = assist.preemptions + 1
        end
        if not assist_is_current() then return false end
        pcall(function()
            local controller = unwrap(service.zoe:GetController())
            local component = service:zoe_ai_action_component(controller)
            if not service:is_valid(component) then
                assist.combat_cancel_route = "ai_component_unavailable"
                return
            end
            assist.ai_component = component
            assist.ai_component_address = service:address(component)
            local cancelled, route =
                service:dispatch_zoe_ai_all_cancel(component)
            if not assist_is_current() then return end
            assist.combat_cancelled = cancelled == true
            assist.combat_cancel_route = route
        end)
        if not assist_is_current() then return false end
        suppress_ai()
        return assist_is_current()
    end
    local run_assist
    local function schedule_next()
        if not assist_is_current() then
            retire_active_assist_without_restore()
            return false
        end
        local token = service.root:make_actor_token(service.root:next_action_id())
        local scheduled, result = pcall(service.root.actions.schedule,
            service.root.actions,
            "zsf_landing_assist:" .. tostring(token.action_id),
            300,
            token,
            run_assist
        )
        if not scheduled or type(result) ~= "table" or result.ok ~= true then
            -- No callback means even the iteration timeout cannot run. This
            -- synchronous invocation still owns the current lease; undo its
            -- AI suppression now rather than leaving an unserviceable owner.
            assist.schedule_failed = true
            if service:landing_ai_restore_is_current(assist)
                and service.helicopter_session_serial == assist.session_serial
                and service.landing_assist_active == assist
            then
                retire_active_assist()
            else
                retire_active_assist_without_restore()
            end
            service.logger:emit("WARN", "helicopter_landing_assist_schedule_failed", {
                code = scheduled and type(result) == "table" and result.code
                    or "schedule_exception",
            })
            return false
        end
        return true
    end
    local function finish(outcome, state)
        if service.landing_assist_active ~= assist then
            assist.finished = true
            return
        end
        retire_active_assist()
        service.logger:emit("INFO",
            "helicopter_post_dismount_landing_assist", {
                ai_reassertions = assist.ai_reassertions,
                combat_cancelled = assist.combat_cancelled,
                combat_cancel_route = assist.combat_cancel_route,
                coalesced = assist.coalesced,
                final_mode = state and state.mode or "unavailable",
                final_z = state and state.z or "unavailable",
                iterations = assist.iterations,
                outcome = outcome,
                preemptions = assist.preemptions,
                reason = assist.reason,
                stuck_samples = assist.stuck_samples,
                warped = assist.warped,
            })
    end
    local function worked()
        return assist.freefall_started
    end
    local function player_is_grounded()
        local grounded = false
        pcall(function()
            local player_movement =
                service:movement_component(service.player)
            if service:is_valid(player_movement) then
                local mode = tostring(unwrap(player_movement.MovementMode))
                grounded = mode == "1" or mode:find("Walking") ~= nil
            end
        end)
        return grounded
    end
    local function warp_zoe_to_player()
        local player_location = service:get_location(service.player)
        local zoe_rotation = service:get_rotation(service.zoe)
        if player_location == nil or zoe_rotation == nil then
            return false
        end
        return service:teleport(
            service.zoe,
            {
                X = (tonumber(player_location.X) or 0) + 200.0,
                Y = player_location.Y,
                Z = player_location.Z,
            },
            zoe_rotation
        ) == true
    end
    run_assist = function()
        if assist.finished == true or assist.retired == true then
            return Result.ok(false, "assist_retired", "landing_assist")
        end
        local newer_session_active =
            service.state == HelicopterService.STATES.APPROACHING
            or service.state == HelicopterService.STATES.BOARDING
            or service.state == HelicopterService.STATES.MOUNTED
        local root_zoe_address = type(service.root.zoe) == "table"
            and service.root.zoe.actor_address or nil
        local lifetime_retired = service.root.active ~= true
            or service.root.map_loading == true
            or service.recalled_deployment_retired == true
            or service.landing_assist_active ~= assist
            or service.root.runtime_generation ~= assist.runtime_generation
            or service.root.actor_generation ~= assist.actor_generation
            or service.root.deployment_serial ~= assist.deployment_serial
            or service.helicopter_session_serial ~= assist.session_serial
            or root_zoe_address ~= assist.zoe_address
        if service.landing_assist_serial ~= my_serial
            or newer_session_active
            or lifetime_retired
        then
            -- A newer assist owns the same AI Tick lease. Restoring from this
            -- retired callback would punch a hole through the newer guard.
            -- This scalar gate intentionally precedes every UObject read.
            retire_active_assist_without_restore()
            return Result.ok(false, "assist_superseded", "landing_assist")
        end
        assist.iterations = assist.iterations + 1
        local state = service:zoe_airborne_snapshot()
        if state == nil then
            retire_active_assist()
            return Result.ok(false, "assist_zoe_absent", "landing_assist")
        end
        if service.state == HelicopterService.STATES.APPROACHING
            or service.state == HelicopterService.STATES.BOARDING
            or service.state == HelicopterService.STATES.MOUNTED
        then
            -- 새 세션이 시작됐다. 그 세션의 하차가 새 보조를 연다.
            retire_active_assist_without_restore()
            return Result.ok(false, "assist_superseded", "landing_assist")
        end
        local airborne = state.airborne_mode and not state.base_present
        if not airborne then
            assist.grounded_streak = assist.grounded_streak + 1
            restore_ai()
            if assist.grounded_streak >= 2 or not worked() then
                -- 지상 하차(정상)면 조용히, 일을 했으면 요약을 남긴다.
                if worked() then
                    finish("grounded", state)
                else
                    retire_active_assist()
                end
                return Result.ok(true, "assist_grounded", "landing_assist")
            end
            schedule_next()
            return Result.ok(true, "assist_confirming_ground", "landing_assist")
        end
        assist.grounded_streak = 0
        -- 활공을 따라가는 낙하는 수십 초일 수 있다 (200 회 x 0.3 초 = 60 초).
        if assist.iterations > 200 then
            finish("iteration_limit", state)
            return Result.ok(false, "assist_iteration_limit", "landing_assist")
        end
        -- 구르기(회피 반격) 중에는 그 액션을 존중한다. 다음 회차가 잡는다.
        local rolling = type(service.root.dodge_counter_service) == "table"
            and type(service.root.dodge_counter_service.is_rolling)
                == "function"
            and service.root.dodge_counter_service:is_rolling()
        if rolling then
            schedule_next()
            return Result.ok(true, "assist_waiting_for_roll", "landing_assist")
        end
        -- Native combat code can re-enable ActionsComp after the initial
        -- write. Verify and renew the suppression on every airborne sample so
        -- root motion cannot take ownership of vertical velocity again.
        suppress_ai()
        if not assist_is_current() then
            retire_active_assist_without_restore()
            return Result.ok(false, "assist_retired", "landing_assist")
        end
        -- 첫 공중 확인: 전투를 청산하고 자유낙하를 시작한다.
        if not assist.freefall_started then
            assist.freefall_started = true
            clear_combat_for_freefall()
            if not assist_is_current() then
                retire_active_assist_without_restore()
                return Result.ok(false, "assist_retired", "landing_assist")
            end
            service.logger:emit("INFO", "helicopter_freefall_started", {
                combat_cancelled = assist.combat_cancelled,
                combat_cancel_route = assist.combat_cancel_route,
                reason = assist.reason,
                z = state.z or "unavailable",
            })
            schedule_next()
            return Result.ok(true, "assist_freefall_started", "landing_assist")
        end
        -- 낙하 감시. 0.3 초에 30cm 미만 하강이 이어지면 정체로 본다.
        if assist.last_z ~= nil and state.z ~= nil then
            if (assist.last_z - state.z) < 30 then
                assist.stuck_samples = assist.stuck_samples + 1
                -- 정체가 확인되면 전투 청산을 한 번 더 시도한다. 낙하 중
                -- 피격 반응 등이 새 액션을 밀어 넣었을 수 있다.
                if assist.stuck_samples == 2 then
                    clear_combat_for_freefall()
                    if not assist_is_current() then
                        retire_active_assist_without_restore()
                        return Result.ok(false, "assist_retired", "landing_assist")
                    end
                end
            else
                assist.stuck_samples = 0
            end
        end
        assist.last_z = state.z
        -- 예비 경로: 정체가 지속되고 플레이어가 착지했으면 옆으로 워프한다.
        if assist.stuck_samples >= 4 and not assist.warped
            and player_is_grounded()
        then
            assist.warped = warp_zoe_to_player()
        end
        schedule_next()
        return Result.ok(true, "assist_freefalling", "landing_assist")
    end
    -- 하차 순간 즉시 첫 회를 실행한다. 전투 청산이 늦으면 낙하가 막힌
    -- 채 몇 초를 흘려보낸다 (21:35 실측).
    run_assist()
    return assist.schedule_failed ~= true and assist.lifetime_retired ~= true
end

function HelicopterService:restore_native_zoe_dismount_collision()
    if not self:is_valid(self.zoe) then
        return false
    end
    -- GetOffFromPal decides Zoe's position and movement mode. Only reapply the
    -- stock deployed-Pal collision profile; never teleport her or force a Lua
    -- falling mode, both of which can place the capsule below the floor.
    local utility = self:pal_utility_default()
    local profile_applied = false
    if self:is_valid(utility) then
        profile_applied = select(1, reflected_call(
            utility,
            "SetOtomoCollisionProfile",
            self.zoe
        ))
    end
    local collision_active = pcall(function()
        self.zoe:SetActorEnableCollision(true)
        self.zoe:SetActiveCollisionMovement(true)
    end)
    self.logger:emit(
        profile_applied and collision_active and "INFO" or "WARN",
        "helicopter_native_zoe_dismount_collision_restored",
        {
            active_collision = collision_active,
            stock_profile = profile_applied,
        }
    )
    return profile_applied and collision_active
end

function HelicopterService:is_local_authority(player, controller)
    player = unwrap(player) or self.player
    controller = unwrap(controller) or self.player_controller
    if not self:is_valid(player) or not self:is_valid(controller) then
        return false
    end
    local authority_ok, authority = pcall(function()
        return player:HasAuthority()
    end)
    if not authority_ok or unwrap(authority) ~= true then
        return false
    end

    -- Listen-server/standalone controllers are both authoritative and local.
    -- A dedicated server also has authority over remote players, so authority
    -- alone is not permission to mutate a remote companion instance.
    local local_ok, local_controller = pcall(function()
        return controller:IsLocalController()
    end)
    if local_ok then
        return unwrap(local_controller) == true
    end

    -- Some UE4SS builds do not expose IsLocalController. Only the local
    -- controller owns PlayerInput, which is a safe fail-closed fallback on the
    -- settled game-thread preparation path.
    local input_ok, player_input = pcall(function()
        return unwrap(controller.PlayerInput)
    end)
    return input_ok and self:is_valid(player_input)
end

function HelicopterService:clearance_available(location)
    if location == nil then
        return false
    end
    local system = self:kismet_system_default()
    if not self:is_valid(system) then
        self.logger:emit("WARN", "helicopter_clearance_query_unavailable", {
            reason = "kismet_system_unavailable",
            fallback = "fail_open",
        })
        return true
    end

    local radius = CONFIG.clearance_radius
    local half_height = CONFIG.clearance_half_height
    local capsule = self:capsule_component(self.zoe)
    if self:is_valid(capsule) then
        pcall(function()
            radius = math.max(radius, capsule:GetScaledCapsuleRadius())
            half_height = math.max(
                half_height,
                capsule:GetScaledCapsuleHalfHeight()
            )
        end)
    end

    local ignored = {}
    for _, actor in ipairs({ self.player, self.zoe, self.controller_actor }) do
        if self:is_valid(actor) then
            table.insert(ignored, actor)
        end
    end
    local out_hit = {}
    local queried, blocked = pcall(function()
        return system:CapsuleTraceSingle(
            self.player,
            location,
            add(location, { X = 0.0, Y = 0.0, Z = 1.0 }),
            radius,
            half_height,
            0,
            false,
            ignored,
            0,
            out_hit,
            true,
            { R = 0, G = 255, B = 0, A = 255 },
            { R = 255, G = 0, B = 0, A = 255 },
            0.0
        )
    end)
    if not queried or type(blocked) ~= "boolean" then
        self.logger:emit("WARN", "helicopter_clearance_query_unavailable", {
            reason = "capsule_trace_dispatch_failed",
            fallback = "fail_open",
        })
        return true
    end
    return blocked ~= true
end

function HelicopterService:boarding_candidates(base)
    if base == nil then
        return {}
    end
    local yaw = math.rad(self:view_yaw())
    local forward = { X = math.cos(yaw), Y = math.sin(yaw), Z = 0.0 }
    local right = { X = -math.sin(yaw), Y = math.cos(yaw), Z = 0.0 }
    local offset = CONFIG.boarding_search_offset
    local height = CONFIG.boarding_search_height_step
    local function at(forward_scale, right_scale, height_scale)
        return {
            X = base.X + forward.X * offset * forward_scale
                + right.X * offset * right_scale,
            Y = base.Y + forward.Y * offset * forward_scale
                + right.Y * offset * right_scale,
            Z = base.Z + height * height_scale,
        }
    end
    -- Prefer a vertical correction so the helicopter still boards over the
    -- player. If a cliff or overhang blocks that volume, try nearby airspace
    -- in view-relative directions instead of rejecting the skill outright.
    return {
        at(0.0, 0.0, 0.0),
        at(0.0, 0.0, 1.0),
        at(-1.0, 0.0, 0.5),
        at(0.0, 1.0, 0.5),
        at(0.0, -1.0, 0.5),
        at(1.0, 0.0, 0.5),
        at(-1.0, 1.0, 1.0),
        at(-1.0, -1.0, 1.0),
        at(1.0, 1.0, 1.0),
        at(1.0, -1.0, 1.0),
        at(0.0, 0.0, 2.0),
    }
end

function HelicopterService:resolve_boarding_location(base)
    for index, candidate in ipairs(self:boarding_candidates(base)) do
        if self:clearance_available(candidate) then
            self.logger:emit("INFO", "helicopter_boarding_clearance_selected", {
                candidate_index = index,
                offset_distance = math.floor(distance(base, candidate) + 0.5),
            })
            return candidate
        end
    end
    return nil
end

function HelicopterService:spawn_session()
    local root_state = self.root.helicopter
    root_state.summon_attempts = root_state.summon_attempts + 1
    -- A service can be recreated while an unresolved proxy still belongs to
    -- this UWorld. Reacquire local-player-zero evidence before consulting the
    -- process-local scalar world latch; cached actor wrappers are not proof of
    -- either the current world or a world transition.
    local world_fault = self:sync_recall_recovery_world_fault()
    if world_fault == true
        or self.recall_recovery_fault_latched == true
    then
        return Result.err(
            "helicopter_recall_recovery_fault_latched",
            "a recalled helicopter proxy could not be verified as removed",
            "helicopter_summon"
        )
    end
    if self.proxy_cleanup_pending == true
        or self.proxy_cleanup_blocked == true
        or type(self.proxy_cleanup_transaction) == "table"
        or self.dismount_blocked == true
        or self.dismount_contained == true
        or self.ride_target_override_lease ~= nil
        or self.visual_restore_blocked == true
        or self.player_visual_restore_snapshot ~= nil
        or self.zoe_visual_restore_snapshot ~= nil
        or self.mounted_machinegun_component ~= nil
        or self.mounted_machinegun_aim_mesh ~= nil
    then
        return Result.err(
            "previous_dismount_cleanup_pending",
            "a prior helicopter session has not completed visual cleanup",
            "helicopter_summon"
        )
    end
    if not self:is_local_authority() then
        return Result.err(
            "remote_client_unsupported",
            "helicopter mounting is local-host only",
            "helicopter_summon"
        )
    end
    self.proxy_class = self:ensure_proxy_class()
    if not self:is_valid(self.proxy_class) then
        return Result.err(
            "class_load_failed",
            "visual proxy Blueprint class is unavailable",
            "helicopter_summon"
        )
    end
    local entry = self:entry_location()
    local requested_boarding = self:boarding_location()
    if entry == nil or requested_boarding == nil then
        return Result.err(
            "helicopter_location_unavailable",
            "entry=" .. tostring(entry ~= nil)
                .. ", boarding=" .. tostring(requested_boarding ~= nil),
            "helicopter_summon"
        )
    end
    -- The approach actor is intentionally collisionless, so an overlap probe
    -- must not veto the summon before it can reach the player. Keep the exact
    -- player-overhead point as the destination and perform the real clearance
    -- check only when collision is about to be restored.
    local boarding = requested_boarding
    self.boarding_destination = boarding
    self.boarding_weapon_wait_signature = nil

    self.session_token = self:make_session_token()
    self.proxy_world_address = nil
    self.proxy_player_address = nil
    self.proxy_runtime_generation = nil
    self.proxy_actor_generation = nil
    self.proxy_deployment_serial = nil
    self.clearance_repositioned = false
    local spawned = self:spawn_actor(
        self.proxy_class,
        entry,
        self:proxy_rotation(),
        self.session_token
    )
    if not spawned.ok then
        self.logger:result("ERROR", "helicopter_proxy_spawn_failed", spawned)
        self.session_token = nil
        return spawned
    end
    self.controller_actor = spawned.value
    self.helicopter_actor = self.controller_actor
    if not self:configure_proxy_actor(self.controller_actor) then
        self:finish_session("proxy_visual_setup_failed")
        return Result.err(
            "post_spawn_invalid",
            "visual proxy stock mesh or animation setup failed",
            "helicopter_summon"
        )
    end
    local propeller = self:start_propeller_sound(self.controller_actor)
    if not propeller.ok then
        -- Audio is presentation-only. Keep the summon usable while retaining
        -- an explicit diagnostic for a missing Wwise object or binding.
        self.logger:result(
            "WARN",
            "helicopter_propeller_start_failed",
            propeller,
            { gameplay_continues = true }
        )
    end
    local bound = pcall(function()
        self.controller_actor.SessionToken = self.session_token
        self.controller_actor.TargetActor = self.player
        self.controller_actor.MotionSourceActor = nil
        self.controller_actor.FlightMode = FLIGHT_MODE.APPROACH
        self.controller_actor.TargetHeight = CONFIG.boarding_height
        self.controller_actor.MoveSpeed = CONFIG.entry_speed
        self.controller_actor.ArrivalRadius = CONFIG.arrival_distance
        self.controller_actor.bArrived = false
        self.controller_actor.bFailed = false
        self.controller_actor.ApproachOffset = {
            X = 0.0,
            Y = 0.0,
            Z = 0.0,
        }
    end)
    if not bound then
        self:finish_session("proxy_session_bind_failed")
        return Result.err(
            "post_spawn_invalid",
            "visual proxy session binding failed",
            "helicopter_summon"
        )
    end
    local proxy_address = self:address(self.controller_actor)
    local player_address = self:address(self.player)
    local player_world = self:world()
    local player_world_address = self:address(player_world)
    local proxy_world_ok, proxy_world = pcall(function()
        return unwrap(self.controller_actor:GetWorld())
    end)
    local proxy_world_address = proxy_world_ok
        and self:is_valid(proxy_world) and self:address(proxy_world) or nil
    if type(proxy_address) ~= "string"
        or type(player_address) ~= "string"
        or type(player_world_address) ~= "string"
        or proxy_world_address ~= player_world_address
    then
        self:finish_session("proxy_recovery_identity_unavailable")
        return Result.err(
            "post_spawn_invalid",
            "proxy world/player recovery identity could not be verified",
            "helicopter_summon"
        )
    end
    self.proxy_world_address = player_world_address
    self.proxy_player_address = player_address
    self.proxy_runtime_generation = self.root.runtime_generation
    self.proxy_actor_generation = self.root.actor_generation
    self.proxy_deployment_serial = self.root.deployment_serial
    -- Advance only after visual binding and exact proxy/player UWorld identity
    -- are fully verified, immediately before the session is published. Failed
    -- post-spawn setup must not retire callbacks from the still-current owner.
    self:handoff_landing_ai_restore()
    self.helicopter_session_serial =
        (self.helicopter_session_serial or 0) + 1
    root_state.session_serial = self.helicopter_session_serial
    root_state.controller_address = proxy_address
    root_state.helicopter_address = proxy_address
    root_state.proxy_address = proxy_address
    root_state.proxy_recovery_tag = self.proxy_recovery_tag
    root_state.proxy_world_address = self.proxy_world_address
    root_state.proxy_player_address = self.proxy_player_address
    root_state.proxy_runtime_generation = self.proxy_runtime_generation
    root_state.proxy_actor_generation = self.proxy_actor_generation
    root_state.proxy_deployment_serial = self.proxy_deployment_serial
    root_state.summon_successes = root_state.summon_successes + 1
    local now = self:clock_now()
    self.approach_started_at = now
    self.last_tick_clock = now
    self.last_progress_at = now
    self.last_distance = nil
    self:set_bp_state(
        HelicopterService.STATES.APPROACHING,
        "partner_skill_start"
    )
    self:bind_post_dismount_reboard_lease(self.session_token)
    return Result.ok(true, "helicopter_summoned", "helicopter_summon")
end

function HelicopterService:partner_ready()
    return self.user_enabled == true
        and self.recall_recovery_fault_latched ~= true
        and self.recall_survivor_cleanup == nil
        and self:is_valid(self.partner_component)
        and self.partner_component_verified == true
        and self.visual_restore_blocked ~= true
        and self.player_visual_restore_snapshot == nil
        and self.zoe_visual_restore_snapshot == nil
        and self.proxy_cleanup_pending ~= true
        and self.proxy_cleanup_blocked ~= true
        and self.proxy_cleanup_transaction == nil
        and self.dismount_blocked ~= true
        and self.dismount_contained ~= true
        and self:is_zoe_available_for_session()
end

function HelicopterService:is_native_ride_active()
    if (self.state ~= HelicopterService.STATES.BOARDING
            and self.state ~= HelicopterService.STATES.MOUNTED)
        or not self:is_valid(self.controller_actor)
        or not self:is_valid(self.rider_component)
    then
        return false
    end
    local marker_state = self:rider_marker_state()
    if marker_state ~= nil then
        return marker_state
    end
    local rider_ok, rider_riding = reflected_call(
        self.rider_component,
        "IsRiding"
    )
    rider_riding = unwrap(rider_riding)
    if rider_ok and type(rider_riding) == "boolean" then
        return rider_riding
    end
    if self:is_valid(self.player_controller) then
        local controller_ok, controller_riding = reflected_call(
            self.player_controller,
            "IsRiding"
        )
        controller_riding = unwrap(controller_riding)
        if controller_ok and type(controller_riding) == "boolean" then
            return controller_riding
        end
    end
    return false
end

function HelicopterService:native_ride_loss_confirmed(now, sampled_ride_active)
    if self.state ~= HelicopterService.STATES.MOUNTED then
        self.native_ride_lost_since = nil
        return false
    end
    local ride_active = sampled_ride_active
    if type(ride_active) ~= "boolean" then
        ride_active = self:is_native_ride_active()
    end
    if ride_active then
        self.native_ride_lost_since = nil
        return false
    end
    now = tonumber(now) or self:clock_now()
    if self.native_ride_lost_since == nil then
        self.native_ride_lost_since = now
        self.root.helicopter.native_ride_loss_grace_samples =
            self.root.helicopter.native_ride_loss_grace_samples + 1
        return false
    end
    return now - self.native_ride_lost_since
        >= CONFIG.mounted_ride_loss_timeout_seconds
end

function HelicopterService:clear_post_dismount_reboard_lease(_reason)
    local cleared = type(self.post_dismount_reboard_lease) == "table"
    self.post_dismount_reboard_lease = nil
    return cleared
end

function HelicopterService:grant_post_dismount_reboard_lease(session)
    if type(session) ~= "table"
        or session.phase ~= HelicopterService.STATES.MOUNTED
        or session.runtime_generation ~= self.root.runtime_generation
        or session.actor_generation ~= self.root.actor_generation
        or session.deployment_serial ~= self.root.deployment_serial
        or session.zoe_address == nil
    then
        self:clear_post_dismount_reboard_lease("invalid_dismount_session")
        return false
    end
    self.post_dismount_reboard_lease = {
        runtime_generation = session.runtime_generation,
        actor_generation = session.actor_generation,
        deployment_serial = session.deployment_serial,
        zoe_address = tostring(session.zoe_address),
        source_session_token = self.session_token ~= nil
            and tostring(self.session_token) or nil,
        -- The first successful spawn binds this one-use lease to that exact
        -- proxy session. It remains valid during approach, then native Ride
        -- consumes it before boarding confirmation begins.
        session_token = nil,
    }
    return true
end

function HelicopterService:validated_post_dismount_reboard_lease()
    local lease = self.post_dismount_reboard_lease
    local actor_address = type(self.root.zoe) == "table"
        and self.root.zoe.actor_address or nil
    if type(lease) ~= "table"
        or lease.runtime_generation ~= self.root.runtime_generation
        or lease.actor_generation ~= self.root.actor_generation
        or lease.deployment_serial ~= self.root.deployment_serial
        or actor_address == nil
        or tostring(actor_address) ~= tostring(lease.zoe_address)
    then
        self:clear_post_dismount_reboard_lease("identity_changed")
        return nil
    end
    return lease
end

function HelicopterService:bind_post_dismount_reboard_lease(session_token)
    local lease = self:validated_post_dismount_reboard_lease()
    if type(lease) ~= "table"
        or lease.session_token ~= nil
        or session_token == nil
    then
        return false
    end
    lease.session_token = tostring(session_token)
    return true
end

function HelicopterService:has_post_dismount_reboard_lease(session_token)
    local lease = self:validated_post_dismount_reboard_lease()
    if type(lease) ~= "table" then
        return false
    end
    if session_token == nil then
        return lease.session_token == nil
    end
    return lease.session_token == tostring(session_token)
end

function HelicopterService:is_zoe_available_for_session(sampled_ride_active)
    -- Native Ride temporarily removes Zoe from the holder's deployed slot.
    -- During that interval the holder flag is not a recall signal: both ends
    -- of the stock riding relationship are the authoritative session state.
    -- GetOff can leave the observer's lifecycle cache false even though the
    -- same actor remains deployed. Never call a cached UObject here to repair
    -- that cache: the post-dismount lease contains only immutable generation
    -- and address strings captured while the mounted session was confirmed.
    if self.root.zoe.deployment_active == true then
        return true
    end
    if self.state == HelicopterService.STATES.BOARDING
        or self.state == HelicopterService.STATES.MOUNTED
    then
        if type(sampled_ride_active) == "boolean" then
            return sampled_ride_active
        end
        return self:is_native_ride_active()
    end
    if self.state == HelicopterService.STATES.APPROACHING then
        return self:has_post_dismount_reboard_lease(self.session_token)
    end
    return self:has_post_dismount_reboard_lease(nil)
end

-- 네이티브 액션 게이트 정책. DLL 브리지가 250ms 마다 context 를, 조이
-- 컴포넌트의 PlayAction 마다 blocks 를 묻는다. 정책(어느 클래스를 언제
-- 막을지)은 Lua 가 소유하고 브리지는 집행만 한다. 콜백이 없으면(구
-- 브리지) 게이트는 무동작이라 하위 호환이다.
function HelicopterService:resolve_action_gate_class_address(path)
    if type(self.ue.load_asset) == "function" then
        self.ue:load_asset(path)
    end
    local found = self.ue:static_find(path)
    if not found.ok or not self:is_valid(found.value) then
        return nil
    end
    local address = self.ue:address(found.value)
    if not address.ok then
        return nil
    end
    return address.value
end

function HelicopterService:ensure_action_gate_classes()
    if type(self.action_gate_classes) == "table" then
        return self.action_gate_classes
    end
    local mounted = {}
    local launcher = {}
    local ready = false
    local ordered = {}
    for index, path in ipairs(ACTION_GATE_MOUNTED_CLASS_PATHS) do
        local address = self:resolve_action_gate_class_address(path)
        ordered[index] = tonumber(address) or 0
        if address ~= nil then
            mounted[address] = true
            ready = true
        end
    end
    for index, path in ipairs(ACTION_GATE_LAUNCHER_CLASS_PATHS) do
        local address = self:resolve_action_gate_class_address(path)
        ordered[#ACTION_GATE_MOUNTED_CLASS_PATHS + index] =
            tonumber(address) or 0
        if address ~= nil then
            launcher[address] = true
            ready = true
        end
    end
    self.action_gate_classes = {
        mounted = mounted,
        launcher = launcher,
        ready = ready,
        -- 브리지 pull 이 쓰는 고정 슬롯: [1]=스텝L, [2]=스텝R,
        -- [3]=총든근접, [4]=맨손근접 (경로 배열 순서 그대로).
        ordered = ordered,
    }
    if ready and self.action_gate_classes_logged ~= true then
        self.action_gate_classes_logged = true
        self.logger:emit("INFO", "helicopter_action_gate_classes_resolved", {
            launcher_count = self:count_keys(launcher),
            mounted_count = self:count_keys(mounted),
        })
    end
    return self.action_gate_classes
end

function HelicopterService:count_keys(map)
    local count = 0
    for _ in pairs(map) do
        count = count + 1
    end
    return count
end

-- 게이트가 관장하는 컨텍스트는 탑승(MOUNTED) 하나다. E1' 이후 런처
-- 장착 단계가 존재하지 않으므로 지상 살보 중 게이트를 켤 이유도 없다.
-- 브리지 ABI 의 launcher 슬롯은 유지하되 항상 false 를 보낸다.
function HelicopterService:action_gate_state()
    local mounted = self.active == true
        and self.state == HelicopterService.STATES.MOUNTED
    local actor = nil
    if mounted and self:is_valid(self.zoe) then
        actor = self.zoe
    end
    return mounted, false, actor
end

-- 브리지가 pull 마다 전달하는 누적 게이트 텔레메트리. 제거·퍼지·클래스
-- 일치가 오르거나 게이트 컴포넌트 목격이 처음 생길 때만 한 줄 남긴다 —
-- 게이트가 실제로 일하는지, 그리고 근접 액션이 어느 경로(PlayAction 훅
-- vs 승격 퍼지)로 들어오는지를 수치로 증명한다 (run12: 게이트 활성인데
-- 제거 0 = PlayAction 훅이 전투 push 를 못 보는 문제의 판별 장치).
function HelicopterService:note_action_gate_stats(
    removals,
    purges,
    hits,
    matches
)
    local last = self.action_gate_stats_reported
    if type(last) ~= "table" then
        last = { removals = 0, purges = 0, hits = 0, matches = 0 }
        self.action_gate_stats_reported = last
    end
    local next_values = {
        removals = tonumber(removals) or 0,
        purges = tonumber(purges) or 0,
        hits = tonumber(hits) or 0,
        matches = tonumber(matches) or 0,
    }
    local report = next_values.removals > last.removals
        or next_values.purges > last.purges
        or next_values.matches > last.matches
        or (next_values.hits > 0 and last.hits == 0)
    if not report then
        return
    end
    self.logger:emit("INFO", "helicopter_action_gate_stats", {
        blocked_class_matches = next_values.matches,
        gated_play_actions = next_values.hits,
        play_action_removals = next_values.removals,
        promotion_purges = next_values.purges,
    })
    last.removals = math.max(last.removals, next_values.removals)
    last.purges = math.max(last.purges, next_values.purges)
    last.hits = math.max(last.hits, next_values.hits)
    last.matches = math.max(last.matches, next_values.matches)
end

-- 브리지 pull (ABI v2). 8값을 돌려준다: active, 조이 캐릭터 액션 컴포넌트
-- 주소, mounted, launcher, 차단 클래스 주소 4개(스텝L·스텝R·근접 2종,
-- 미해결 슬롯은 0). 훅은 이 캐시된 정수만 비교하고 Lua 를 재진입하지
-- 않는다 — 재진입이 크래시의 원인이었다 (2026-08-18).
function HelicopterService:action_gate_context(removals, purges, hits, matches)
    self:note_action_gate_stats(removals, purges, hits, matches)
    local mounted, launcher, actor = self:action_gate_state()
    if (not mounted and not launcher) or not self:is_valid(actor) then
        return false, 0, false, false, 0, 0, 0, 0
    end
    local component = self.ue:method_object(actor, "GetActionComponent")
    if not component.ok or not self:is_valid(component.value) then
        return false, 0, false, false, 0, 0, 0, 0
    end
    local address = tonumber(self.ue:address(component.value).value)
    if address == nil then
        return false, 0, false, false, 0, 0, 0, 0
    end
    local classes = self:ensure_action_gate_classes()
    local ordered = classes.ordered or {}
    return true,
        address,
        mounted == true,
        launcher == true,
        ordered[1] or 0,
        ordered[2] or 0,
        ordered[3] or 0,
        ordered[4] or 0
end

function HelicopterService:zoe_action_component()
    if not self:is_valid(self.zoe) then
        return nil
    end
    local component = self.ue:method_object(
        self.zoe,
        "GetActionComponent"
    )
    if component.ok and self:is_valid(component.value) then
        return component.value
    end
    component = self:get_property(self.zoe, "ActionComponent")
    if self:is_valid(component) then
        return component
    end
    return self:get_component(self.zoe, ACTION_COMPONENT_CLASS)
end

-- A side-step or weapon-use action started during the helicopter approach can
-- outlive native Ride and keep the character movement owner locked until that
-- action's own timeout. End the exact character action immediately before
-- boarding; this is separate from the controller ActionsComp Tick lease.
function HelicopterService:preempt_zoe_character_action(reason)
    local context = self:capture_shooter_operation_context()
    local component = self:zoe_action_component()
    if not self:is_valid(component) then
        self.root.helicopter.mounted_character_action_preempt_failures =
            self.root.helicopter.mounted_character_action_preempt_failures + 1
        self.logger:emit("WARN", "helicopter_zoe_action_component_unavailable", {
            phase = reason or "unspecified",
        })
        return false
    end

    local empty = self.ue:method(
        component,
        "ActionIsEmpty",
        exact_boolean
    )
    if empty.ok and empty.value == true then
        return true
    end
    local previous = self.ue:method_object(component, "GetCurrentAction")
    -- CancelAllAction may destroy the action and synchronously retire its
    -- character. Keep diagnostic strings, never the cancelled UObject.
    local description = log_enabled(self.logger, "INFO") and previous.ok
        and self.ue:describe_object(previous.value) or {}
    previous = nil
    local cancelled = self.ue:method(component, "CancelAllAction", nil)
    if not self:is_shooter_operation_context_current(context) then return false end
    local verified = self.ue:method(
        component,
        "ActionIsEmpty",
        exact_boolean
    )
    local preempted = cancelled.ok
        and verified.ok and verified.value == true
    if not self:is_shooter_operation_context_current(context) then return false end
    if preempted then
        self.root.helicopter.mounted_character_action_preemptions =
            self.root.helicopter.mounted_character_action_preemptions + 1
        if log_enabled(self.logger, "INFO") then
            self.logger:emit(
                "INFO",
                "helicopter_zoe_character_action_preempted",
                {
                    phase = reason or "unspecified",
                    previous_action_address =
                        description.address or "unavailable",
                    previous_action_class =
                        description.class or "unavailable",
                    previous_action_full_name =
                        description.full_name or "unavailable",
                    verification = "ACTION_COMPONENT_EMPTY",
                }
            )
        end
        return true
    end

    self.root.helicopter.mounted_character_action_preempt_failures =
        self.root.helicopter.mounted_character_action_preempt_failures + 1
    self.logger:emit("ERROR", "helicopter_zoe_character_action_preempt_failed", {
        cancel_code = cancelled.code,
        empty_code = empty.code,
        phase = reason or "unspecified",
        verification_code = verified.code,
        verification_value = reflected_value_text(verified.value),
    })
    return false
end

-- DamageInfo reaction bytes are already filtered by the native bridge. These
-- component-level flags close the remaining character-movement/down reaction
-- routes that can revoke or stall Ride after the stock damage handler begins.
function HelicopterService:acquire_mounted_damage_reaction_lease(movement)
    if type(self.mounted_damage_reaction_lease) == "table" then
        return true
    end
    movement = self:is_valid(movement) and movement
        or self:movement_component(self.zoe)
    if not self:is_valid(movement) then
        self.root.helicopter.mounted_damage_reaction_failures =
            self.root.helicopter.mounted_damage_reaction_failures + 1
        return false
    end

    local flag = self.ue:fname(MOUNTED_DAMAGE_REACTION_FLAG)
    local blow = flag.ok and self.ue:method(
        movement,
        "SetBlowVelocityDisableFlag",
        nil,
        flag.value,
        true
    ) or flag
    local lean = flag.ok and self.ue:method(
        movement,
        "SetLeanBackDisableFlag",
        nil,
        flag.value,
        true
    ) or flag
    local reaction = self:get_component(
        self.zoe,
        DAMAGE_REACTION_COMPONENT_CLASS
    )
    local large_down_original = nil
    local large_down_owned = false
    if self:is_valid(reaction) then
        local read_ok, current = pcall(function()
            return unwrap(reaction.DisableLargeDown)
        end)
        if read_ok and type(current) == "boolean" then
            large_down_original = current
            if current ~= true then
                local written = pcall(function()
                    reaction.DisableLargeDown = true
                end)
                local verified_ok, verified = pcall(function()
                    return unwrap(reaction.DisableLargeDown)
                end)
                large_down_owned = written and verified_ok
                    and verified == true
            end
        end
    end

    -- 컨트롤러 쪽 AI 피격 반응 컴포넌트의 IsIgnoreDamageRolling. 스톡
    -- OnEachDamage 의 확률 플린치("damage rolling" 주사위)를 데이터
    -- 수준에서 잠그는 스위치 후보다. 탑승 확정 동안만 true 로 빌리고,
    -- 원래 true 였다면 소유하지 않는다. 효과는 다음 실게임의
    -- mounted_hit_reaction_observed 발화 여부가 판정한다.
    local ai_reaction = nil
    local ignore_rolling_original = nil
    local ignore_rolling_owned = false
    pcall(function()
        local controller = unwrap(self.zoe:GetController())
        if not self:is_valid(controller) then
            return
        end
        ai_reaction = self:get_component(
            controller,
            AI_DAMAGE_REACTION_COMPONENT_CLASS
        )
        if not self:is_valid(ai_reaction) then
            ai_reaction = nil
            return
        end
        local read_ok, current = pcall(function()
            return unwrap(ai_reaction.IsIgnoreDamageRolling)
        end)
        if not read_ok or type(current) ~= "boolean" then
            return
        end
        ignore_rolling_original = current
        if current ~= true then
            local written = pcall(function()
                ai_reaction.IsIgnoreDamageRolling = true
            end)
            local verified_ok, verified = pcall(function()
                return unwrap(ai_reaction.IsIgnoreDamageRolling)
            end)
            ignore_rolling_owned = written and verified_ok
                and verified == true
        else
            -- 이미 true 인데 살보 보호 창도 잡고 있지 않다면 과거에 샌
            -- 고아 값이다(2026-08-20: 고아 true 가 "외부 소유"로 오인돼
            -- 영영 복원되지 않아 회피가 전멸했다). 소유권을 회수해 이번
            -- 하차 복원이 false 로 되돌리게 한다.
            local salvo = self.root.missile_salvo_service
            if salvo == nil or salvo.protection == nil then
                ignore_rolling_original = false
                ignore_rolling_owned = true
            end
        end
    end)

    -- 탑승 피격 반응 상세 로그 예산 (탑승당 처음 몇 회만 상세 기록).
    self.mounted_hit_log_budget = 6
    -- 지도 아이콘 훅이 초기 설치에 실패했다면 탑승 확정 시 재시도한다.
    if self.map_icon_hook_installed ~= true then
        self:ensure_map_icon_hook()
    end

    local lease = {
        runtime_generation = self.root.runtime_generation,
        actor_generation = self.root.actor_generation,
        deployment_serial = self.root.deployment_serial,
        zoe_address = self:address(self.zoe),
        movement = movement,
        movement_address = self:address(movement),
        flag = flag.ok and flag.value or nil,
        blow_owned = blow.ok == true,
        lean_owned = lean.ok == true,
        reaction = reaction,
        reaction_address = self:address(reaction),
        large_down_original = large_down_original,
        large_down_owned = large_down_owned,
        ai_reaction = ai_reaction,
        ai_reaction_address = self:address(ai_reaction),
        ignore_rolling_original = ignore_rolling_original,
        ignore_rolling_owned = ignore_rolling_owned,
    }
    self.mounted_damage_reaction_lease = lease
    local acquired = lease.blow_owned and lease.lean_owned
        and (large_down_original == true or large_down_owned)
    if acquired then
        self.root.helicopter.mounted_damage_reaction_acquisitions =
            self.root.helicopter.mounted_damage_reaction_acquisitions + 1
    else
        self.root.helicopter.mounted_damage_reaction_failures =
            self.root.helicopter.mounted_damage_reaction_failures + 1
    end
    self.logger:emit(acquired and "INFO" or "WARN",
        "helicopter_mounted_damage_reaction_lease_acquired", {
            blow_velocity_disabled = lease.blow_owned,
            damage_reaction_address = lease.reaction_address
                or "unavailable",
            ignore_damage_rolling = ignore_rolling_original == true
                or ignore_rolling_owned,
            large_down_disabled = large_down_original == true
                or large_down_owned,
            lean_back_disabled = lease.lean_owned,
            movement_address = lease.movement_address or "unavailable",
        })
    return acquired
end

function HelicopterService:restore_mounted_damage_reaction_lease(reason)
    local lease = self.mounted_damage_reaction_lease
    if type(lease) ~= "table" then
        return true
    end
    local same_context = lease.runtime_generation
            == self.root.runtime_generation
        and lease.actor_generation == self.root.actor_generation
        and lease.deployment_serial == self.root.deployment_serial
        and lease.zoe_address == self:address(self.zoe)
    local movement = lease.movement
    local movement_current = same_context
        and self:is_valid(movement)
        and lease.movement_address == self:address(movement)
    local restored = true
    if movement_current and lease.flag ~= nil then
        if lease.blow_owned then
            local result = self.ue:method(
                movement,
                "SetBlowVelocityDisableFlag",
                nil,
                lease.flag,
                false
            )
            restored = result.ok and restored
        end
        if lease.lean_owned then
            local result = self.ue:method(
                movement,
                "SetLeanBackDisableFlag",
                nil,
                lease.flag,
                false
            )
            restored = result.ok and restored
        end
    elseif same_context and (lease.blow_owned or lease.lean_owned) then
        restored = false
    end

    local reaction = lease.reaction
    local reaction_current = same_context
        and self:is_valid(reaction)
        and lease.reaction_address == self:address(reaction)
    if lease.large_down_owned and reaction_current then
        local read_ok, current = pcall(function()
            return unwrap(reaction.DisableLargeDown)
        end)
        if read_ok and current == true then
            local written = pcall(function()
                reaction.DisableLargeDown = lease.large_down_original
            end)
            local verified_ok, verified = pcall(function()
                return unwrap(reaction.DisableLargeDown)
            end)
            restored = written and verified_ok
                and verified == lease.large_down_original and restored
        elseif not read_ok then
            restored = false
        end
    elseif lease.large_down_owned and same_context then
        restored = false
    end

    local ai_reaction = lease.ai_reaction
    local ai_reaction_current = same_context
        and self:is_valid(ai_reaction)
        and lease.ai_reaction_address == self:address(ai_reaction)
    if lease.ignore_rolling_owned and ai_reaction_current then
        local read_ok, current = pcall(function()
            return unwrap(ai_reaction.IsIgnoreDamageRolling)
        end)
        if read_ok and current == true then
            local written = pcall(function()
                ai_reaction.IsIgnoreDamageRolling =
                    lease.ignore_rolling_original
            end)
            local verified_ok, verified = pcall(function()
                return unwrap(ai_reaction.IsIgnoreDamageRolling)
            end)
            restored = written and verified_ok
                and verified == lease.ignore_rolling_original and restored
        elseif not read_ok then
            restored = false
        end
    elseif lease.ignore_rolling_owned and same_context then
        restored = false
    end

    if restored or not same_context then
        self.mounted_damage_reaction_lease = nil
        self.root.helicopter.mounted_damage_reaction_restores =
            self.root.helicopter.mounted_damage_reaction_restores + 1
        self.logger:emit("INFO", "helicopter_mounted_damage_reaction_restored", {
            reason = reason or "unspecified",
            same_context = same_context,
        })
        return true
    end

    self.root.helicopter.mounted_damage_reaction_failures =
        self.root.helicopter.mounted_damage_reaction_failures + 1
    self.logger:emit("ERROR", "helicopter_mounted_damage_reaction_restore_failed", {
        reason = reason or "unspecified",
        same_context = same_context,
    })
    return false
end

-- The custom component has no Blueprint Tick graph and the helicopter does
-- not use Pal's timed-effect/cooldown lifecycle while mounted. Native Ride,
-- camera, movement and F input are owned elsewhere, so the inherited native
-- component Tick can be leased off only for the confirmed MOUNTED interval.
function HelicopterService:suppress_mounted_partner_component_tick()
    if type(self.mounted_partner_component_tick_snapshot) == "table" then
        return true
    end
    local component = self.partner_component
    if not self:is_valid(component) then
        self.root.helicopter.partner_component_tick_failures =
            (self.root.helicopter.partner_component_tick_failures or 0) + 1
        return false
    end

    local observed, was_enabled = reflected_call(
        component,
        "IsComponentTickEnabled"
    )
    was_enabled = unwrap(was_enabled)
    if not observed or type(was_enabled) ~= "boolean" then
        self.root.helicopter.partner_component_tick_failures =
            (self.root.helicopter.partner_component_tick_failures or 0) + 1
        self.logger:emit("WARN", "helicopter_partner_component_tick_unreadable", {
            gameplay_continues = true,
        })
        return false
    end
    if not was_enabled then
        self.root.helicopter.partner_component_tick_already_disabled =
            (self.root.helicopter.partner_component_tick_already_disabled or 0)
                + 1
        self.root.helicopter.partner_component_tick_isolated = false
        return true
    end

    local snapshot = {
        component = component,
        component_address = self:address(component),
        zoe_address = self:address(self.zoe),
        actor_generation = self.root.actor_generation,
        deployment_serial = self.root.deployment_serial,
        runtime_generation = self.root.runtime_generation,
        enabled = true,
    }
    local disabled = pcall(function()
        component:SetComponentTickEnabled(false)
    end)
    if not disabled then
        self.root.helicopter.partner_component_tick_failures =
            (self.root.helicopter.partner_component_tick_failures or 0) + 1
        self.logger:emit("WARN", "helicopter_partner_component_tick_suspend_failed", {
            component_address = snapshot.component_address,
            gameplay_continues = true,
        })
        return false
    end

    self.mounted_partner_component_tick_snapshot = snapshot
    self.root.helicopter.partner_component_tick_isolated = true
    self.root.helicopter.partner_component_tick_suspensions =
        (self.root.helicopter.partner_component_tick_suspensions or 0) + 1
    self.logger:emit("INFO", "helicopter_partner_component_tick_suspended", {
        component_address = snapshot.component_address,
        phase = HelicopterService.STATES.MOUNTED,
    })
    return true
end

function HelicopterService:restore_mounted_partner_component_tick(reason)
    local snapshot = self.mounted_partner_component_tick_snapshot
    self.mounted_partner_component_tick_snapshot = nil
    self.root.helicopter.partner_component_tick_isolated = false
    if type(snapshot) ~= "table" then
        return true
    end

    if self:is_map_loading_retirement(snapshot) then
        self.logger:emit("INFO", "helicopter_partner_component_tick_retired", {
            component_address = snapshot.component_address,
            reason = reason or "map_loading",
        })
        return true
    end

    local same_context =
        snapshot.runtime_generation == self.root.runtime_generation
        and snapshot.actor_generation == self.root.actor_generation
        and snapshot.deployment_serial == self.root.deployment_serial
        and snapshot.zoe_address == self:address(self.zoe)
    local component = snapshot.component
    local same_component = same_context
        and self:is_valid(component)
        and snapshot.component_address == self:address(component)
    local restored = same_component and pcall(function()
        component:SetComponentTickEnabled(snapshot.enabled == true)
    end)
    if restored then
        self.root.helicopter.partner_component_tick_restores =
            (self.root.helicopter.partner_component_tick_restores or 0) + 1
        self.logger:emit("INFO", "helicopter_partner_component_tick_restored", {
            component_address = snapshot.component_address,
            reason = reason or "unspecified",
        })
        return true
    end

    self.root.helicopter.partner_component_tick_failures =
        (self.root.helicopter.partner_component_tick_failures or 0) + 1
    self.logger:emit("ERROR", "helicopter_partner_component_tick_restore_failed", {
        component_address = snapshot.component_address,
        reason = reason or "unspecified",
        same_component = same_component,
        same_context = same_context,
    })
    return false
end

-- Native Ride owns player input, movement and mounted shooting. Zoe's normal
-- PalAIActionComponent still retains its follow/combat/path-action tree unless
-- it is explicitly paused, even though that tree has no authority while the
-- player is riding. Lease only the component Tick after Ride accepts the
-- player; do not deactivate or replace the controller itself.
function HelicopterService:zoe_ai_action_component(controller)
    if not self:is_valid(controller) then
        return nil, "controller_invalid"
    end

    -- Some controller builds expose a reflected accessor, but the current
    -- BP_MonsterAIController_Otomo instance exposes only its inherited
    -- ActionsComp property. Prefer the accessor when present and then fall
    -- back to the actual cooked property before doing a class lookup.
    local called, component = reflected_call(
        controller,
        "GetAIActionComponent"
    )
    component = unwrap(component)
    if called and self:is_valid(component) then
        return component, "GetAIActionComponent"
    end

    local property_ok, property_component = pcall(function()
        return unwrap(controller.ActionsComp)
    end)
    if property_ok and self:is_valid(property_component) then
        return property_component, "ActionsComp"
    end

    local class_component = self:get_component(
        controller,
        AI_ACTION_COMPONENT_CLASS
    )
    if self:is_valid(class_component) then
        return class_component, "GetComponentByClass"
    end
    return nil, "unavailable"
end

-- 조이 AI 액션(피격 반응·전투)을 스톡 취소 API 로 끊는다. 두 AllCancel
-- 함수 모두 Instigator(ObjectProperty) 인자를 요구한다 — 인자 없이 부르면
-- 매 호출이 예외로 끝나 2026-08-18 세 하차 전부 combat_cancelled=false 로
-- 남았고, 전투 중 공중 하차의 낙하 정체와 워프 폴백(사용자 관찰 "그냥
-- 워프 된 것 같다")의 직접 원인이었다. 조이 자신을 instigator 로 넘긴다.
-- 반환: ok(boolean), route(성공 함수명 또는 실패 지점).
function HelicopterService:dispatch_zoe_ai_all_cancel(component)
    local context = self:capture_shooter_operation_context()
    if not self:is_valid(component) then
        local controller_ok, controller = pcall(function()
            return unwrap(self.zoe:GetController())
        end)
        if not controller_ok then
            return false, "controller_unavailable"
        end
        component = self:zoe_ai_action_component(controller)
        if not self:is_valid(component) then
            return false, "ai_component_unavailable"
        end
    end
    local zoe = self.zoe
    if not self:is_valid(zoe) then
        return false, "zoe_unavailable"
    end
    -- 고아 틱 방지(0.8.32): 경성 리액션이 꺼둔 ActionsComp 틱은 리액션
    -- 종료가 다시 켠다 - AllCancel 이 그 리액션을 죽이면 복구 주인이
    -- 사라져 조준·회전이 동결된다. 소유자를 죽인 쪽이 복구 의무를
    -- 승계한다(missile_salvo restart_zoe_ai_actions 와 동일 계약).
    local function reenable_orphaned_tick()
        if not self:is_shooter_operation_context_current(context) then return end
        -- 탑승 격리 리스가 틱을 소유 중이면 존중한다. 낙하 보조의 정지는
        -- 취소 직후 자기 순서로 다시 끄므로 이 복구와 공존한다.
        if self.root.helicopter.ai_action_component_tick_isolated == true then
            return
        end
        pcall(function()
            if unwrap(component:IsComponentTickEnabled()) == false then
                component:SetComponentTickEnabled(true)
                if not self:is_shooter_operation_context_current(context) then return end
                self.logger:emit("INFO", "zoe_ai_tick_reenabled", {
                    reenabled =
                        unwrap(component:IsComponentTickEnabled()) == true,
                    route = "helicopter_all_cancel_successor_duty",
                })
            end
        end)
    end
    local cancelled = pcall(function()
        component:AllCancelAction_Logic_HardScript_Reaction(zoe)
    end)
    if not self:is_shooter_operation_context_current(context) then
        return false, "lifetime_retired"
    end
    if cancelled then
        reenable_orphaned_tick()
        if not self:is_shooter_operation_context_current(context) then
            return false, "lifetime_retired"
        end
        return true, "AllCancelAction_Logic_HardScript_Reaction"
    end
    cancelled = pcall(function()
        component:AllCancelActionPriorThanSoftScript(zoe)
    end)
    if not self:is_shooter_operation_context_current(context) then
        return false, "lifetime_retired"
    end
    if cancelled then
        reenable_orphaned_tick()
        if not self:is_shooter_operation_context_current(context) then
            return false, "lifetime_retired"
        end
        return true, "AllCancelActionPriorThanSoftScript"
    end
    return false, "dispatch_failed"
end

-- 스톡 피격 반응이 밀어 넣는 AI 반응 액션들. 탑승 중 이 클래스가 현재
-- 액션으로 관찰되면 침입자다(정상 탑승은 얼어붙은 Combat_Standard 또는
-- 없음). 이 집합 밖의 액션은 취소하지 않는다.
local MOUNTED_REACTION_AI_ACTION_CLASSES = {
    BP_AIAction_Damage_C = true,
    BP_AIAction_BlowAway_C = true,
    BP_AIAction_DodgeStep_C = true,
    BP_AIAction_Stun_C = true,
    BP_AIAction_HumanStun_C = true,
    BP_AIAction_LargeDown_C = true,
}

-- 탑승 피격 반응 청소. 스톡 BP_AIADamageReaction 의 OnEachDamage 는 blow
-- 플래그와 무관하게 확률 플린치(BP_AIAction_Damage)·사이드 스텝을 밀어
-- 넣는다 (2026-08-18 스톡 그래프 해석: RandomFloatInRange + HasSideStep,
-- 기존 플래그 억제·브리지 zero 는 이 경로를 막지 못함). 탑승 중에는
-- ActionsComp 틱이 정지돼 들어온 반응 액션이 스스로 끝나지 못하고 이동
-- 요청을 쥔 채 남는다 — 피격 시 조작 불능의 유력 메커니즘. 피격 직후
-- 0ms 예약으로 현재 액션을 읽고, 반응 클래스일 때만 스톡 취소 API 로
-- 끊는다. 관찰된 클래스는 탑승당 처음 몇 회만 상세 로그로 남겨 다음
-- 실게임 로그가 메커니즘을 확정하게 한다.
function HelicopterService:cancel_mounted_hit_reaction_actions()
    if not self.active
        or self.state ~= HelicopterService.STATES.MOUNTED
    then
        return Result.ok(false, "mounted_hit_cancel_not_mounted",
            "mounted_hit_cancel")
    end
    local helicopter = self.root.helicopter
    local ai_component = nil
    local ai_action_class = nil
    pcall(function()
        local snapshot = self.mounted_ai_action_component_tick_snapshot
        if type(snapshot) == "table"
            and self:is_valid(snapshot.component)
        then
            ai_component = snapshot.component
        else
            local controller = unwrap(self.zoe:GetController())
            ai_component = self:zoe_ai_action_component(controller)
        end
        if not self:is_valid(ai_component) then
            return
        end
        local called, current = reflected_call(
            ai_component,
            "GetCurrentAction_BP"
        )
        current = unwrap(current)
        if called and self:is_valid(current) then
            ai_action_class = self.ue:describe_object(current).class
        end
    end)
    local character_action_class = nil
    pcall(function()
        local component = self:zoe_action_component()
        local current = self.ue:method_object(component, "GetCurrentAction")
        if current.ok and self:is_valid(current.value) then
            character_action_class =
                self.ue:describe_object(current.value).class
        end
    end)
    -- describe_object().class 는 "BlueprintGeneratedClass /Game/...().._C"
    -- 풀네임이다. 집합 매칭은 꼬리 식별자로 한다.
    local ai_action_short = ai_action_class ~= nil
        and tostring(ai_action_class):match("([%w_]+)%s*$") or nil
    local ai_intruder = ai_action_short ~= nil
        and MOUNTED_REACTION_AI_ACTION_CLASSES[ai_action_short] == true
    local cancelled_ai = false
    local cancel_route = "not_needed"
    if ai_intruder then
        cancelled_ai, cancel_route =
            self:dispatch_zoe_ai_all_cancel(ai_component)
    end
    local preempted = false
    if character_action_class ~= nil then
        preempted = self:preempt_zoe_character_action(
            "mounted_hit_reaction"
        ) == true
    end
    if ai_intruder or character_action_class ~= nil then
        helicopter.mounted_hit_reaction_cancels =
            (helicopter.mounted_hit_reaction_cancels or 0) + 1
    end
    -- 탑승 계약 재확립. 피격 처리 도중 조이의 이동 모드가 낙하(3)로
    -- 떨어진 표본이 실측됐다 (2026-08-18: 탑승 중 mode=3 두 건, 그 탑승은
    -- native_ride_lost 로 끝남). 탑승 중 조이의 이동 모드는 정의상
    -- 비행(5)이다. 낙하로 떨어져 있으면 즉시 비행으로 되돌려, 피격당
    -- 조작 공백(경직 체감)과 라이드 소실로의 진행을 막는다. 위치·회전·
    -- 속도는 건드리지 않는다.
    local mode_reasserted = false
    local movement_mode = "unavailable"
    local speed = "unavailable"
    pcall(function()
        local movement = self:movement_component(self.zoe)
        if not self:is_valid(movement) then
            return
        end
        movement_mode = tostring(unwrap(movement.MovementMode))
        local velocity = unwrap(self.zoe:GetVelocity())
        if velocity ~= nil then
            local x = tonumber(velocity.X) or 0
            local y = tonumber(velocity.Y) or 0
            local z = tonumber(velocity.Z) or 0
            speed = math.floor(math.sqrt(x * x + y * y + z * z) + 0.5)
        end
        if movement_mode == "3" then
            movement:SetMovementMode(5, 0)
            local verified = tostring(unwrap(movement.MovementMode))
            mode_reasserted = verified == "5"
            helicopter.mounted_mode_reasserts =
                (helicopter.mounted_mode_reasserts or 0) + 1
        end
    end)
    local budget = self.mounted_hit_log_budget or 0
    if budget > 0 then
        -- 액션 침입이 없는 피격도 기록한다. 2026-08-18 실게임에서 피격
        -- 대부분이 양쪽 슬롯 빈 상태였는데도 경직이 체감됐다 — 액션이
        -- 아닌 층(이동 모드·속도·시간 배율)을 같은 순간에 찍어 다음
        -- 로그가 경직의 실체를 판정하게 한다.
        self.mounted_hit_log_budget = budget - 1
        local dilation = "unavailable"
        pcall(function()
            dilation = tostring(unwrap(self.zoe.CustomTimeDilation))
        end)
        self.logger:emit("INFO",
            "helicopter_mounted_hit_reaction_observed", {
                ai_action = ai_action_class or "none",
                ai_cancel_route = cancel_route,
                ai_cancelled = cancelled_ai,
                ai_intruder = ai_intruder,
                character_action = character_action_class or "none",
                character_preempted = preempted,
                mode_reasserted = mode_reasserted,
                movement_mode = movement_mode,
                speed = speed,
                time_dilation = dilation,
            })
    end
    return Result.ok(true, "mounted_hit_cancel_complete",
        "mounted_hit_cancel")
end

-- 훅 안에서는 게임플레이 호출을 하지 않는다. 피격 훅이 이 0ms 예약만
-- 남기고, 실제 청소·계측은 다음 틱 경계에서 돈다. schedule_unique 라
-- 같은 틱의 연속 피격은 한 번의 청소로 합쳐진다.
function HelicopterService:schedule_mounted_hit_reaction_cancel()
    if self.root.actions == nil
        or type(self.root.actions.schedule_unique) ~= "function"
        or type(self.root.make_actor_token) ~= "function"
    then
        return
    end
    local service = self
    self.root.actions:schedule_unique(
        "zsf_mounted_hit_reaction_cancel",
        0,
        self.root:make_actor_token(self.root:next_action_id()),
        function()
            return service:cancel_mounted_hit_reaction_actions()
        end
    )
    -- 2차 실행(0.8.19): 래그돌(Bp_Action_AliveRagdollTimer)은 피격
    -- 직후가 아니라 물리 임계 뒤 늦게 시작해 0ms 청소를 비껴갔고,
    -- 그대로 native_ride_lost(강제 하차)로 이어졌다(2026-08-22 23:38
    -- 실측: 0ms 시점 액션 none → 인구조사에 래그돌 → 하차). 300ms
    -- 재실행이 늦은 침입자를 절단한다.
    self.root.actions:schedule_unique(
        "zsf_mounted_hit_reaction_cancel_late",
        300,
        self.root:make_actor_token(self.root:next_action_id()),
        function()
            return service:cancel_mounted_hit_reaction_actions()
        end
    )
end

function HelicopterService:enforce_mounted_ai_action_component_tick(reason)
    local snapshot = self.mounted_ai_action_component_tick_snapshot
    if type(snapshot) ~= "table" then
        return false
    end
    local same_context =
        snapshot.runtime_generation == self.root.runtime_generation
        and snapshot.actor_generation == self.root.actor_generation
        and snapshot.deployment_serial == self.root.deployment_serial
        and snapshot.zoe_address == self:address(self.zoe)
    local component = snapshot.component
    local same_component = same_context
        and self:is_valid(component)
        and snapshot.component_address == self:address(component)
    if not same_component then
        return false
    end

    local observed, enabled = reflected_call(
        component,
        "IsComponentTickEnabled"
    )
    enabled = unwrap(enabled)
    if not observed or type(enabled) ~= "boolean" then
        self.root.helicopter.ai_action_component_tick_failures =
            (self.root.helicopter.ai_action_component_tick_failures or 0) + 1
        self.logger:emit("WARN", "helicopter_zoe_ai_action_tick_unreadable", {
            component_address = snapshot.component_address,
            gameplay_continues = true,
            reason = reason or "mounted_guard",
        })
        return false
    end
    if enabled == false then
        self.root.helicopter.ai_action_component_tick_isolated = true
        return true
    end

    local disabled = pcall(function()
        component:SetComponentTickEnabled(false)
    end)
    local verified, current = reflected_call(
        component,
        "IsComponentTickEnabled"
    )
    current = unwrap(current)
    if not disabled or not verified or current ~= false then
        self.root.helicopter.ai_action_component_tick_failures =
            (self.root.helicopter.ai_action_component_tick_failures or 0) + 1
        self.root.helicopter.ai_action_component_tick_isolated = false
        self.logger:emit("ERROR", "helicopter_zoe_ai_action_tick_guard_failed", {
            component_address = snapshot.component_address,
            gameplay_continues = true,
            reason = reason or "mounted_guard",
        })
        return false
    end

    snapshot.reapplications = (snapshot.reapplications or 0) + 1
    self.root.helicopter.ai_action_component_tick_reapplications =
        (self.root.helicopter.ai_action_component_tick_reapplications or 0)
            + 1
    self.root.helicopter.ai_action_component_tick_isolated = true
    self.logger:emit("WARN", "helicopter_zoe_ai_action_tick_reapplied", {
        component_address = snapshot.component_address,
        controller_address = snapshot.controller_address,
        reapplications = snapshot.reapplications,
        reason = reason or "mounted_guard",
    })
    return true
end

function HelicopterService:suppress_mounted_ai_action_component_tick(reason)
    local existing = self.mounted_ai_action_component_tick_snapshot
    local existing_guarded = type(existing) == "table"
        and self:enforce_mounted_ai_action_component_tick(
            reason or "mounted_guard"
        ) or false
    if not self:is_valid(self.zoe) then
        self.root.helicopter.ai_action_component_tick_failures =
            (self.root.helicopter.ai_action_component_tick_failures or 0) + 1
        return existing_guarded
    end

    local controller_called, controller = reflected_call(
        self.zoe,
        "GetController"
    )
    controller = unwrap(controller)
    if not controller_called or not self:is_valid(controller) then
        if not existing_guarded then
            self.root.helicopter.ai_action_component_tick_failures =
                (self.root.helicopter.ai_action_component_tick_failures or 0)
                    + 1
            self.logger:emit("WARN", "helicopter_zoe_ai_controller_unavailable", {
                gameplay_continues = true,
                reason = reason or "mounted_guard",
            })
        end
        return existing_guarded
    end

    local component, component_route =
        self:zoe_ai_action_component(controller)
    if not self:is_valid(component) then
        if not existing_guarded then
            self.root.helicopter.ai_action_component_tick_failures =
                (self.root.helicopter.ai_action_component_tick_failures or 0)
                    + 1
            self.logger:emit("WARN", "helicopter_zoe_ai_action_unavailable", {
                controller_address = self:address(controller),
                discovery_route = component_route,
                gameplay_continues = true,
                reason = reason or "mounted_guard",
            })
        end
        return existing_guarded
    end

    local controller_address = self:address(controller)
    local component_address = self:address(component)
    local exact_existing = type(existing) == "table"
        and existing.runtime_generation == self.root.runtime_generation
        and existing.actor_generation == self.root.actor_generation
        and existing.deployment_serial == self.root.deployment_serial
        and existing.zoe_address == self:address(self.zoe)
        and existing.controller_address == controller_address
        and existing.component_address == component_address
        and self:is_same(existing.controller, controller)
        and self:is_same(existing.component, component)
    if exact_existing then
        return existing_guarded
    end

    if type(existing) == "table" then
        self:restore_mounted_ai_action_component_tick(
            "mounted_ai_action_component_replaced"
        )
        self.root.helicopter.ai_action_component_replacements =
            (self.root.helicopter.ai_action_component_replacements or 0) + 1
        self.logger:emit("WARN", "helicopter_zoe_ai_action_component_replaced", {
            from_component = existing.component_address,
            from_controller = existing.controller_address,
            to_component = component_address,
            to_controller = controller_address,
        })
    end

    local observed, was_enabled = reflected_call(
        component,
        "IsComponentTickEnabled"
    )
    was_enabled = unwrap(was_enabled)
    if not observed or type(was_enabled) ~= "boolean" then
        self.root.helicopter.ai_action_component_tick_failures =
            (self.root.helicopter.ai_action_component_tick_failures or 0) + 1
        self.logger:emit("WARN", "helicopter_zoe_ai_action_tick_unreadable", {
            component_address = component_address,
            gameplay_continues = true,
            reason = reason or "mounted_guard",
        })
        return false
    end

    local snapshot = {
        actor_generation = self.root.actor_generation,
        deployment_serial = self.root.deployment_serial,
        component = component,
        component_address = component_address,
        controller = controller,
        controller_address = controller_address,
        discovery_route = component_route,
        enabled = was_enabled,
        reapplications = 0,
        runtime_generation = self.root.runtime_generation,
        zoe_address = self:address(self.zoe),
    }
    self.mounted_ai_action_component_tick_snapshot = snapshot
    local landing_pending = self.landing_ai_restore_pending
    if self:landing_ai_restore_is_current(landing_pending)
        and landing_pending.component_address == component_address
    then
        snapshot.enabled = true
        self.landing_ai_restore_pending = nil
    end
    if was_enabled == false then
        self.root.helicopter.ai_action_component_tick_already_disabled =
            (self.root.helicopter.ai_action_component_tick_already_disabled
                or 0) + 1
        self.root.helicopter.ai_action_component_tick_isolated = true
        return true
    end

    local disabled = pcall(function()
        component:SetComponentTickEnabled(false)
    end)
    local verified, current = reflected_call(
        component,
        "IsComponentTickEnabled"
    )
    current = unwrap(current)
    if not disabled or not verified or current ~= false then
        self.root.helicopter.ai_action_component_tick_failures =
            (self.root.helicopter.ai_action_component_tick_failures or 0) + 1
        self.root.helicopter.ai_action_component_tick_isolated = false
        self.logger:emit("WARN", "helicopter_zoe_ai_action_tick_suspend_failed", {
            component_address = snapshot.component_address,
            gameplay_continues = true,
            reason = reason or "mounted_guard",
        })
        return false
    end

    self.root.helicopter.ai_action_component_tick_isolated = true
    self.root.helicopter.ai_action_component_tick_suspensions =
        (self.root.helicopter.ai_action_component_tick_suspensions or 0) + 1
    self.logger:emit("INFO", "helicopter_zoe_ai_action_tick_suspended", {
        component_address = snapshot.component_address,
        controller_address = snapshot.controller_address,
        discovery_route = snapshot.discovery_route,
        phase = self.state,
        reason = reason or "mounted_guard",
    })
    return true
end

function HelicopterService:restore_mounted_ai_action_component_tick(reason)
    local snapshot = self.mounted_ai_action_component_tick_snapshot
    self.mounted_ai_action_component_tick_snapshot = nil
    self.root.helicopter.ai_action_component_tick_isolated = false
    if type(snapshot) ~= "table" then
        return true
    end

    if self:is_map_loading_retirement(snapshot) then
        self.logger:emit("INFO", "helicopter_zoe_ai_action_tick_retired", {
            component_address = snapshot.component_address,
            controller_address = snapshot.controller_address,
            reason = reason or "map_loading",
        })
        return true
    end

    local same_context =
        snapshot.runtime_generation == self.root.runtime_generation
        and snapshot.actor_generation == self.root.actor_generation
        and snapshot.deployment_serial == self.root.deployment_serial
        and snapshot.zoe_address == self:address(self.zoe)
    local controller = snapshot.controller
    local same_controller = same_context
        and self:is_valid(controller)
        and snapshot.controller_address == self:address(controller)
    local component = snapshot.component
    local same_component = same_controller
        and self:is_valid(component)
        and snapshot.component_address == self:address(component)
    local restored = same_component and pcall(function()
        component:SetComponentTickEnabled(snapshot.enabled == true)
    end)
    if restored then
        self.root.helicopter.ai_action_component_tick_restores =
            (self.root.helicopter.ai_action_component_tick_restores or 0) + 1
        self.logger:emit("INFO", "helicopter_zoe_ai_action_tick_restored", {
            component_address = snapshot.component_address,
            controller_address = snapshot.controller_address,
            reason = reason or "unspecified",
        })
        return true
    end

    self.root.helicopter.ai_action_component_tick_failures =
        (self.root.helicopter.ai_action_component_tick_failures or 0) + 1
    self.logger:emit("ERROR", "helicopter_zoe_ai_action_tick_restore_failed", {
        component_address = snapshot.component_address,
        controller_address = snapshot.controller_address,
        reason = reason or "unspecified",
        same_component = same_component,
        same_context = same_context,
        same_controller = same_controller,
    })
    return false
end

function HelicopterService:mounted_method_object_address(object, method_name)
    if not self:is_valid(object) then
        return "<owner-invalid>"
    end
    local result = self.ue:method_object(object, method_name)
    if result.ok and self:is_valid(result.value) then
        return self:address(result.value) or "<address-unavailable>"
    end
    return "<unavailable>"
end

function HelicopterService:mounted_control_snapshot()
    local controller = self.player_controller
    local marker = self.ride_marker
    local rider = self.rider_component
    local snapshot = {
        player = self:address(self.player) or "<unavailable>",
        zoe = self:address(self.zoe) or "<unavailable>",
        player_controller = self:address(controller) or "<unavailable>",
        controller_pawn = self:mounted_method_object_address(
            controller,
            "GetPawn"
        ),
        controller_rider_character = self:mounted_method_object_address(
            controller,
            "GetRiderCharacter"
        ),
        controller_control_pal = self:mounted_method_object_address(
            controller,
            "GetControlPalCharacter"
        ),
        controller_low_body_pawn = self:mounted_method_object_address(
            controller,
            "GetLowBodyPawn"
        ),
        controller_low_body_pal = self:mounted_method_object_address(
            controller,
            "GetLowBodyPalCharacter"
        ),
        controller_default_player = self:mounted_method_object_address(
            controller,
            "GetDefaultPlayerCharacter"
        ),
        rider_marker = self:mounted_method_object_address(
            rider,
            "GetRideMarker"
        ),
        marker_rider = self:mounted_method_object_address(
            marker,
            "GetRiderCharacter"
        ),
        zoe_controller = self:mounted_method_object_address(
            self.zoe,
            "GetController"
        ),
    }
    snapshot.signature = table.concat({
        snapshot.player,
        snapshot.zoe,
        snapshot.player_controller,
        snapshot.controller_pawn,
        snapshot.controller_rider_character,
        snapshot.controller_control_pal,
        snapshot.controller_low_body_pawn,
        snapshot.controller_low_body_pal,
        snapshot.controller_default_player,
        snapshot.rider_marker,
        snapshot.marker_rider,
        snapshot.zoe_controller,
    }, "|")
    return snapshot
end

function HelicopterService:mounted_performance_diagnostics_enabled()
    local explicit = nil
    if type(self.root) == "table" then
        explicit = self.root.performance_diagnostics_enabled
    end
    if type(explicit) == "boolean" then
        return explicit
    end
    return type(self.root) == "table"
        and self.root.performance_metrics_enabled == true
end

function HelicopterService:mounted_control_diagnostics_enabled()
    return self:mounted_performance_diagnostics_enabled()
        or log_enabled(self.logger, "WARN")
end

function HelicopterService:observe_mounted_control_ownership(reason, force)
    if not self:mounted_control_diagnostics_enabled() then
        return nil
    end
    local snapshot = self:mounted_control_snapshot()
    local previous = self.mounted_control_signature
    local changed = previous ~= nil and previous ~= snapshot.signature
    self.root.helicopter.mounted_control_observations =
        (self.root.helicopter.mounted_control_observations or 0) + 1
    if changed then
        self.root.helicopter.mounted_control_changes =
            (self.root.helicopter.mounted_control_changes or 0) + 1
    end
    self.mounted_control_signature = snapshot.signature
    local session = self.mounted_session
    if type(session) == "table" then
        session.last_control_snapshot = snapshot
    end
    if previous == nil or changed or force == true then
        self.logger:emit(
            changed and "WARN" or "INFO",
            changed and "helicopter_mounted_control_changed"
                or "helicopter_mounted_control_observed",
            {
                controller_control_pal = snapshot.controller_control_pal,
                controller_default_player =
                    snapshot.controller_default_player,
                controller_low_body_pal = snapshot.controller_low_body_pal,
                controller_low_body_pawn = snapshot.controller_low_body_pawn,
                controller_pawn = snapshot.controller_pawn,
                controller_rider_character =
                    snapshot.controller_rider_character,
                marker_rider = snapshot.marker_rider,
                player = snapshot.player,
                player_controller = snapshot.player_controller,
                previous_signature = previous or "<initial>",
                reason = reason or "mounted_observe",
                rider_marker = snapshot.rider_marker,
                zoe = snapshot.zoe,
                zoe_controller = snapshot.zoe_controller,
            }
        )
    end
    return snapshot
end

function HelicopterService:set_partner_toggle_ui_state(running, reason)
    running = running == true
    if not running then
        -- Restore native partner bookkeeping before publishing toggle-off or
        -- entering stock GetOff. This keeps HUD/reuse cleanup authoritative.
        self:restore_mounted_ai_action_component_tick(
            reason or "partner_toggle_stopped"
        )
        self:restore_mounted_partner_component_tick(
            reason or "partner_toggle_stopped"
        )
    end
    if not self:is_valid(self.partner_component) then
        self.partner_toggle_ui_active = false
        return false
    end
    local running_ok, running_value = reflected_call(
        self.partner_component,
        "IsRunning"
    )
    local was_running = running_ok and unwrap(running_value) == true
    if not running_ok then
        pcall(function()
            was_running = unwrap(self.partner_component.bIsRunning) == true
        end)
    end
    local publish_toggle = running ~= self.partner_toggle_ui_active
        or (not running and was_running)
    local flags_ready = pcall(function()
        self.partner_component.bIsRunning = running
        -- A permanent riding toggle is running, but it is never an executing
        -- timed effect. Keeping this flag true makes the stock HUD enter its
        -- zero-second cooldown presentation.
        self.partner_component.bIsExecuting = false
        self.partner_component.bIsOverheat = false
    end)
    -- Native Stop is deliberately not called for this permanent toggle. It
    -- would enter the cooldown presentation even with a zero-second data row.
    -- Publish only the same toggle state consumed by stock riding-skill HUDs.
    local toggle_published = true
    if publish_toggle then
        toggle_published = select(1, reflected_call(
            self.partner_component,
            "CallOnToggleExecute_ToAll",
            running
        ))
    end
    local ready = flags_ready and toggle_published
    if ready then
        self.partner_toggle_ui_active = running
    elseif not running then
        self.partner_toggle_ui_active = false
    end
    if publish_toggle or not ready then
        self.logger:emit(
            ready and "INFO" or "WARN",
            "helicopter_partner_toggle_ui_state",
            {
                running = running,
                native_stop_called = false,
                reason = reason or "partner_toggle_ui",
                success = ready,
                toggle_event_dispatched = publish_toggle,
            }
        )
    end
    return ready
end

function HelicopterService:ensure_partner_component(context)
    if self.recall_recovery_fault_latched == true then
        self.root.helicopter.partner_skill_ready = false
        return Result.ok(
            false,
            "helicopter_recall_recovery_fault_latched",
            "partner_component"
        )
    end
    if not self.active or self.user_enabled ~= true
        or self.root.map_loading == true
    then
        return Result.ok(
            false,
            "helicopter_user_disabled",
            "partner_component"
        )
    end
    if type(context) ~= "table" or not self:is_valid(context.zoe_actor) then
        return Result.ok(false, "zoe_context_unavailable", "partner_component")
    end
    local world_fault = self:sync_recall_recovery_world_fault()
    if world_fault == true
        or self.recall_recovery_fault_latched == true
    then
        self.root.helicopter.partner_skill_ready = false
        return Result.ok(
            false,
            "helicopter_recall_recovery_fault_latched",
            "partner_component"
        )
    end
    if self:is_partner_component_retry_deferred() then
        return Result.ok(
            false,
            "partner_component_retry_deferred",
            "partner_component"
        )
    end
    local mutable, mutation_reason = self:can_mutate_partner_component(
        context.zoe_actor,
        context
    )
    if not mutable then
        self.root.helicopter.partner_skill_ready = false
        self.root.helicopter.partner_component_prepared = false
        self:defer_partner_component_retry(mutation_reason)
        return Result.ok(false, mutation_reason, "partner_component")
    end
    local next_controller = context.controller
    if not self:is_valid(next_controller) and self:is_valid(context.trainer) then
        pcall(function()
            next_controller = context.trainer:GetController()
        end)
    end
    local zoe_changed = not self:is_same(context.zoe_actor, self.zoe)
    local player_changed = not self:is_same(context.trainer, self.player)
    local controller_changed = not self:is_same(next_controller, self.player_controller)
    if zoe_changed then
        -- A world/deployment transition can replace the cached Zoe before the
        -- next state-machine tick. Release Lua ownership without touching the
        -- old component; it belongs to the old actor for that actor's lifetime.
        self:destroy_session_ride_marker()
        self:destroy_session_partner_component("zoe_context_replaced")
        self.zoe_parameter = nil
        self.static_parameter = nil
    end
    if player_changed then
        self.player_parameter = nil
        self.rider_component = nil
        self.player_interact_component = nil
    end
    -- Repeated observations can wrap the same native actors in new userdata.
    -- Keep the established aliases used by mounted lifetime guards until the
    -- native identity changes; the comparisons above already prove that.
    if zoe_changed then self.zoe = context.zoe_actor end
    if player_changed then self.player = context.trainer end
    self.player_controller = next_controller
    -- BP_PalPlayerController is guaranteed to be loaded once this exact local
    -- controller exists. Register its Blueprint request event here, after world
    -- discovery has settled, instead of guessing a downstream partner-component
    -- lifecycle function during service startup.
    self:ensure_partner_coop_request_hook()
    if not self:is_valid(self.player_interact_component) then
        self.player_interact_component = self:get_component(
            self.player,
            INTERACT_COMPONENT_CLASS
        )
    end
    self.context_actor_generation = context.actor_generation
        or self.root.actor_generation
    self.context_deployment_serial = context.deployment_serial
        or self.root.deployment_serial
    local deployment_active = self:is_zoe_available_for_session()
    local current_generation = self.root.actor_generation or 0
    if self.proxy_preload_attempt_generation ~= current_generation
        or zoe_changed or player_changed or controller_changed
    then
        self.proxy_preload_attempt_generation = current_generation
        -- Diagnostic safety gate: current shipping builds can finish the Zoe
        -- party scan before a freshly mounted mod Blueprint package is safe
        -- to load. Keep the class cache empty here and let the explicit
        -- partner input resolve it after the world has settled.
        self.logger:emit("WARN", "helicopter_proxy_preload_waiting_for_input", {
            world_generation = current_generation,
        })
    end
    if not zoe_changed
        and not player_changed
        and not controller_changed
        and self.partner_component_verified
        and self:is_valid(self.partner_component)
    then
        local deployment_changed =
            self.partner_component_deployment_active ~= deployment_active
        self.partner_component_deployment_active = deployment_active
        self.root.helicopter.partner_component_prepared = true
        self.root.helicopter.partner_skill_ready =
            deployment_active
        self:clear_partner_component_retry()
        local current = Result.ok(
            self.partner_component,
            "partner_component_current",
            "partner_component"
        )
        if self.state == HelicopterService.STATES.ABSENT
            and deployment_changed
        then
            self:set_partner_toggle_ui_state(
                false,
                "partner_component_current"
            )
        end
        return current
    end
    local component = self:get_zoe_partner_component(self.zoe)
    local ensure_reason = nil
    local recovery_key = nil
    local current_mutation_key = partner_predeployment_mutation_key(self.root)
    local attempted_keys = self.partner_component_add_attempted_keys
    if not self:is_valid(component)
        and current_mutation_key ~= nil
        and type(attempted_keys) == "table"
        and attempted_keys[current_mutation_key] == true
    then
        -- AddComponentByClass may have mutated the recalled actor even when its
        -- return/readback was lost. The active fallback may re-enumerate that
        -- exact component on later settled observations, but it must never
        -- issue a second Add for the same actor lifetime.
        self.root.helicopter.partner_skill_ready = false
        self.root.helicopter.partner_component_prepared = false
        self:defer_partner_component_retry(
            "partner_component_predeployment_creation_unverified"
        )
        return Result.ok(
            false,
            "partner_component_predeployment_creation_unverified",
            "partner_component"
        )
    end
    if not self:is_valid(component) then
        -- This branch is a one-shot recovery for a hot reload or a freshly
        -- deployed Zoe. Native lifecycle hooks only publish scalar intent;
        -- component creation is always performed on this settled path.
        if deployment_active ~= true then
            self:defer_partner_component_retry(
                "partner_component_waiting_for_deployment"
            )
            return Result.ok(
                false,
                "partner_component_waiting_for_deployment",
                "partner_component"
            )
        end
        recovery_key = table.concat({
            tostring(self.root.runtime_generation or 0),
            tostring(self.root.actor_generation or 0),
            tostring(self.root.deployment_serial or 0),
            tostring(self:address(self.zoe) or "unknown"),
        }, ":")
        if self.partner_component_recovery_key == recovery_key then
            local mutation_started = current_mutation_key ~= nil
                and type(attempted_keys) == "table"
                and attempted_keys[current_mutation_key] == true
            if mutation_started then
                self:defer_partner_component_retry(
                    "partner_component_recovery_already_attempted"
                )
                return Result.ok(
                    false,
                    "partner_component_recovery_already_attempted",
                    "partner_component"
                )
            end
            -- Class/authority/identity lookup can fail before the one-way Add
            -- boundary. Such a lookup is not a mutation attempt and must not
            -- permanently consume this deployment's recovery opportunity.
            self.partner_component_recovery_key = nil
        end
        self.partner_component_recovery_key = recovery_key
        component, ensure_reason =
            self:ensure_single_zoe_partner_component(self.zoe, context)
    end
    if not self:is_valid(component) then
        local mutation_started = current_mutation_key ~= nil
            and type(attempted_keys) == "table"
            and attempted_keys[current_mutation_key] == true
        if not mutation_started
            and recovery_key ~= nil
            and self.partner_component_recovery_key == recovery_key
        then
            self.partner_component_recovery_key = nil
        end
        self:defer_partner_component_retry(
            ensure_reason or "partner_component_create_failed"
        )
        self.root.helicopter.partner_skill_ready = false
        self.root.helicopter.partner_component_prepared = false
        return Result.err(
            "partner_component_create_failed",
            "Zoe partner-skill component could not be created: "
                .. tostring(ensure_reason or "unknown"),
            "partner_component"
        )
    end
    self:clear_partner_component_retry()
    local component_changed = not self:is_same(component, self.partner_component)
    self.partner_component = component
    if component_changed then
        self.partner_component_verified = false
        self.partner_toggle_ui_active = false
    elseif self.partner_component_verified then
        self.partner_component_deployment_active = deployment_active
        self.root.helicopter.partner_component_prepared = true
        self.root.helicopter.partner_skill_ready = deployment_active
        return Result.ok(component, "partner_component_current", "partner_component")
    end

    local before_name_ok, before_name_value, before_name_error =
        reflected_call(component, "GetSkillName")
    local before_name = before_name_ok
        and reflected_value_text(before_name_value)
        or "<unavailable>"
    local name = self.ue:fname("ZoeSupportFire")
    local set_name_ok = false
    local set_name_value = nil
    local set_name_error = name.ok and nil or name.code
    if name.ok then
        set_name_ok, set_name_value, set_name_error = reflected_call(
            component,
            "SetName",
            name.value
        )
    end

    local name_ok, name_value, name_error =
        reflected_call(component, "GetSkillName")
    local skill_name = name_ok
        and reflected_value_text(name_value)
        or "<unavailable>"
    local active_ok, has_active_skill, active_error =
        reflected_call(component, "IsExistActiveSkill")
    local trigger_ok, is_player_trigger, trigger_error =
        reflected_call(component, "IsPlayerTrigger")
    local toggle_ok, is_toggle, toggle_error =
        reflected_call(component, "IsToggleKey")
    local can_exec_ok, can_exec, can_exec_error =
        reflected_call(component, "CanExec")
    local coop_ok, can_exec_coop, coop_error =
        reflected_call(component, "CanExecCoopSkill")
    local restricted_ok, restricted, restricted_error =
        reflected_call(component, "IsRestrictedByItems", self.player)
    local verified = skill_name:find("ZoeSupportFire", 1, true) ~= nil
        -- IsExistActiveSkill reports the native partner-action envelope after
        -- SetName even when the PalSchema WazaID is None. It does not identify
        -- Zoe's unrelated Weapon_Use slot, so it cannot be a readiness gate.
        and trigger_ok and is_player_trigger == true
        and toggle_ok and is_toggle == true
    self.partner_component_verified = verified
    local root_state = self.root.helicopter
    self.partner_component_deployment_active = deployment_active
    root_state.partner_component_prepared = verified
    root_state.partner_skill_ready = verified
        and deployment_active
    root_state.partner_skill_name = skill_name
    root_state.partner_skill_active = has_active_skill == true
    root_state.partner_skill_player_trigger = is_player_trigger == true
    root_state.partner_skill_toggle = is_toggle == true
    root_state.partner_skill_can_exec = can_exec == true
    root_state.partner_skill_can_exec_coop = can_exec_coop == true

    if component_changed then
        self.logger:emit(
            verified and "INFO" or "WARN",
            "helicopter_partner_component_recovered",
            {
                active_error = active_error,
                before_name = before_name,
                before_name_error = before_name_error,
                can_exec = reflected_result_value(can_exec_ok, can_exec),
                can_exec_coop = reflected_result_value(
                    coop_ok,
                    can_exec_coop
                ),
                can_exec_coop_error = coop_error,
                can_exec_error = can_exec_error,
                has_active_skill = reflected_result_value(
                    active_ok,
                    has_active_skill
                ),
                name_error = name_error,
                player_trigger = reflected_result_value(
                    trigger_ok,
                    is_player_trigger
                ),
                player_trigger_error = trigger_error,
                restricted = reflected_result_value(
                    restricted_ok,
                    restricted
                ),
                restricted_error = restricted_error,
                set_name_error = set_name_error,
                set_name_ok = set_name_ok,
                skill_name = skill_name,
                toggle = reflected_result_value(toggle_ok, is_toggle),
                toggle_error = toggle_error,
                verified = verified,
            }
        )
    end

    if not verified then
        self:defer_partner_component_retry("partner_component_unverified")
        return Result.err(
            "partner_component_unverified",
            "name=" .. skill_name
                .. ", native_active_envelope=" .. tostring(has_active_skill)
                .. ", player_trigger=" .. tostring(is_player_trigger)
                .. ", toggle=" .. tostring(is_toggle),
            "partner_component"
        )
    end
    self:clear_partner_component_retry()
    if self.state == HelicopterService.STATES.ABSENT then
        self:set_partner_toggle_ui_state(false, "partner_component_ready")
    end
    return Result.ok(component, "partner_component_ready", "partner_component")
end

function HelicopterService:release_partner_predeployment_references(reason)
    -- Recalled party actors can remain alive for a long time while the party
    -- watchdog is asleep. The component belongs to that actor, but Lua keeps
    -- only scalar identity after preparation so map travel/GC cannot leave a
    -- dormant UObject wrapper in the helicopter service.
    self:release_partner_component_references(
        reason or "partner_predeployment_released"
    )
    self.zoe = nil
    self.player = nil
    self.player_controller = nil
    self.player_interact_component = nil
    self.player_parameter = nil
    self.zoe_parameter = nil
    self.static_parameter = nil
    self.rider_component = nil
    self.context_actor_generation = nil
    self.context_deployment_serial = nil
    self.partner_component_class = nil
    self.partner_component_class_generation = nil
    self.component_class_cache[ZOE_PARTNER_COMPONENT_PATH] = nil
end

function HelicopterService:prepare_partner_component_before_deploy(context)
    local root_zoe = type(self.root.zoe) == "table" and self.root.zoe or nil
    if not self.active or self.user_enabled ~= true
        or self.root.map_loading == true
        or self.state ~= HelicopterService.STATES.ABSENT
        or root_zoe == nil
        or root_zoe.state ~= "PARTY_ZOE_RECALLED"
        or root_zoe.deployment_active ~= false
        or root_zoe.deployment_baseline_committed ~= true
        or root_zoe.context_quarantined == true
        or (tonumber(root_zoe.context_quarantine_id) or 0)
            > (tonumber(root_zoe.context_quarantine_applied_id) or 0)
        or self.recalled_deployment_retired ~= true
        or self.pending_native_partner_request ~= nil
        or self.partner_prepare_pending == true
        or self.resummon_request ~= nil
    then
        return Result.ok(
            false,
            "partner_predeployment_not_safe",
            "partner_predeployment"
        )
    end
    if self.recall_recovery_fault_latched == true then
        return Result.ok(
            false,
            "partner_predeployment_fault_latched",
            "partner_predeployment"
        )
    end
    if self.recall_action_retirement_pending == true
        or self.recall_survivor_cleanup ~= nil
    then
        return Result.ok(
            false,
            "partner_predeployment_retirement_pending",
            "partner_predeployment"
        )
    end
    if type(context) ~= "table"
        or context.zoe_actor == nil
        or context.trainer == nil
        or context.controller == nil
        or context.zoe_primary_handle == nil
        or root_zoe.primary_handle == nil
        or tostring(context.zoe_primary_handle)
            ~= tostring(root_zoe.primary_handle)
    then
        return Result.ok(
            false,
            "partner_predeployment_context_unavailable",
            "partner_predeployment"
        )
    end

    local actor_key = partner_predeployment_actor_key(self.root)
    local mutation_key = partner_predeployment_mutation_key(self.root)
    if actor_key == nil or mutation_key == nil then
        return Result.ok(
            false,
            "partner_predeployment_identity_unavailable",
            "partner_predeployment"
        )
    end
    -- A successful actor-owned component survives ordinary recall. The scalar
    -- actor/handle key lets later recalled scans skip without touching any
    -- UObject wrapper at all.
    if self.partner_predeploy_ready == true
        and self.partner_predeploy_success_key == actor_key
        and self.partner_predeploy_component_address ~= nil
    then
        return Result.ok(
            false,
            "partner_predeployment_current",
            "partner_predeployment"
        )
    end

    local runtime_generation = self.root.runtime_generation or 0
    local actor_generation = self.root.actor_generation or 0
    local deployment_serial = self.root.deployment_serial or 0
    local actor_address = tostring(root_zoe.actor_address)
    local primary_handle = tostring(root_zoe.primary_handle)
    local epoch_key = actor_key .. ":" .. tostring(deployment_serial)
    if self.partner_predeploy_epoch_key ~= epoch_key then
        self.partner_predeploy_epoch_key = epoch_key
        self.partner_predeploy_attempts = 0
        -- Retry budgeting is recall-epoch scoped, but the mutation fence is
        -- actor-lifetime scoped. Palworld normally keeps the same Zoe actor and
        -- handle across recall/redeploy, so a new deployment serial must never
        -- authorize a second ambiguous AddComponentByClass.
        self.partner_component_add_mutation_key = mutation_key
        self.partner_component_add_attempted =
            type(self.partner_component_add_attempted_keys) == "table"
            and self.partner_component_add_attempted_keys[mutation_key] == true
        self.partner_predeploy_ready = false
        self.partner_predeploy_success_key = nil
        self.partner_predeploy_component_address = nil
        self.partner_predeploy_runtime_generation = nil
        self.partner_predeploy_actor_generation = nil
        self.partner_predeploy_actor_address = nil
        self.partner_predeploy_primary_handle = nil
        self.root.helicopter.partner_component_predeploy_attempts = 0
        self.root.helicopter.partner_component_predeployed = false
    end
    if self.partner_predeploy_attempts >= PARTNER_PREDEPLOY_ATTEMPT_LIMIT then
        return Result.ok(
            false,
            "partner_predeployment_attempts_exhausted",
            "partner_predeployment"
        )
    end

    self.partner_predeploy_attempts = self.partner_predeploy_attempts + 1
    self.root.helicopter.partner_component_predeploy_attempts =
        self.partner_predeploy_attempts

    -- This is intentionally smaller than ensure_partner_component(). It does
    -- not install hooks, cache player/controller state, publish toggle events,
    -- or mark the skill ready. Its only job is to let vanilla discover the
    -- exact component during the *next* ActivateOtomo transaction.
    local dispatched, outcome = pcall(function()
        local mutable, mutation_reason = self:can_mutate_partner_component(
            context.zoe_actor,
            context
        )
        if not mutable then
            return { ready = false, reason = mutation_reason }
        end
        local context_actor_address = self:address(context.zoe_actor)
        if context_actor_address == nil
            or tostring(context_actor_address) ~= actor_address
        then
            return {
                ready = false,
                reason = "partner_predeployment_identity_mismatch",
            }
        end

        local components = self:get_zoe_partner_components(context.zoe_actor)
        if #components > 1 then
            return {
                ready = false,
                reason = "partner_predeployment_duplicate_detected",
            }
        end
        local component = components[1]
        local ensure_reason = "component_reused"
        if not self:is_valid(component) then
            if type(self.partner_component_add_attempted_keys) == "table"
                and self.partner_component_add_attempted_keys[mutation_key]
                    == true
            then
                return {
                    ready = false,
                    reason = "partner_predeployment_creation_unverified",
                }
            end
            -- Resolve and validate the class before crossing the mutation
            -- boundary. Once AddComponentByClass may have dispatched, this
            -- actor lifetime is never allowed to issue a second Add.
            local component_class = self:resolve_partner_component_class(false)
                or self:resolve_partner_component_class(true)
            if not self:is_valid(component_class) then
                return {
                    ready = false,
                    reason = "partner_predeployment_class_unavailable",
                }
            end
            component, ensure_reason =
                self:ensure_single_zoe_partner_component(
                    context.zoe_actor,
                    context
                )
        end
        if not self:is_valid(component) then
            return {
                ready = false,
                reason = ensure_reason
                    or "partner_predeployment_component_unavailable",
            }
        end

        local name = self.ue:fname("ZoeSupportFire")
        if not name.ok then
            return {
                ready = false,
                reason = "partner_predeployment_fname_unavailable",
            }
        end
        local set_name_ok, _, set_name_error = reflected_call(
            component,
            "SetName",
            name.value
        )
        if not set_name_ok then
            return {
                ready = false,
                reason = "partner_predeployment_set_name_failed:"
                    .. tostring(set_name_error or "unknown"),
            }
        end
        local name_ok, name_value, name_error =
            reflected_call(component, "GetSkillName")
        local skill_name = name_ok
            and reflected_value_text(name_value) or "<unavailable>"
        if not name_ok
            or skill_name:find("ZoeSupportFire", 1, true) == nil
        then
            return {
                ready = false,
                reason = "partner_predeployment_name_unverified:"
                    .. tostring(name_error or skill_name),
            }
        end
        local component_address = self:address(component)
        if component_address == nil then
            return {
                ready = false,
                reason = "partner_predeployment_address_unavailable",
            }
        end

        local identity_current = partner_predeployment_actor_key(self.root)
            == actor_key
            and (self.root.deployment_serial or 0) == deployment_serial
            and type(self.root.zoe) == "table"
            and self.root.zoe.state == "PARTY_ZOE_RECALLED"
            and self.root.zoe.deployment_active == false
            and self.root.map_loading ~= true
        if not identity_current then
            return {
                ready = false,
                reason = "partner_predeployment_identity_changed",
            }
        end
        return {
            ready = true,
            component_address = tostring(component_address),
        }
    end)

    local ready = dispatched == true
        and type(outcome) == "table" and outcome.ready == true
    local failure_reason = dispatched == true and type(outcome) == "table"
        and outcome.reason or tostring(outcome or "unknown")
    -- This is the finally boundary. No logging, telemetry publication or
    -- return path is allowed to retain an acquired UObject wrapper.
    self:release_partner_predeployment_references(
        ready and "partner_predeployment_complete"
            or "partner_predeployment_retry_pending"
    )
    if ready then
        self.partner_predeploy_ready = true
        self.partner_predeploy_success_key = actor_key
        self.partner_predeploy_component_address = outcome.component_address
        self.partner_predeploy_runtime_generation = runtime_generation
        self.partner_predeploy_actor_generation = actor_generation
        self.partner_predeploy_actor_address = actor_address
        self.partner_predeploy_primary_handle = primary_handle
        self.root.helicopter.partner_component_predeployed = true
        self.logger:emit("INFO", "helicopter_partner_component_predeployed", {
            actor_address = actor_address,
            actor_generation = actor_generation,
            attempts = self.partner_predeploy_attempts,
            component_address = outcome.component_address,
            deployment_serial = deployment_serial,
            primary_handle = primary_handle,
            runtime_generation = runtime_generation,
        })
    else
        self.partner_predeploy_ready = false
        self.partner_predeploy_success_key = nil
        self.partner_predeploy_component_address = nil
        self.partner_predeploy_runtime_generation = nil
        self.partner_predeploy_actor_generation = nil
        self.partner_predeploy_actor_address = nil
        self.partner_predeploy_primary_handle = nil
        self.root.helicopter.partner_component_predeployed = false
        if self.partner_predeploy_attempts == 1
            or self.partner_predeploy_attempts
                >= PARTNER_PREDEPLOY_ATTEMPT_LIMIT
        then
            self.logger:emit(
                self.partner_predeploy_attempts
                    >= PARTNER_PREDEPLOY_ATTEMPT_LIMIT and "WARN" or "INFO",
                self.partner_predeploy_attempts
                    >= PARTNER_PREDEPLOY_ATTEMPT_LIMIT
                    and "helicopter_partner_predeployment_exhausted"
                    or "helicopter_partner_predeployment_retry_pending",
                {
                    actor_address = actor_address,
                    actor_generation = actor_generation,
                    attempts = self.partner_predeploy_attempts,
                    creation_attempted =
                        type(self.partner_component_add_attempted_keys)
                            == "table"
                        and self.partner_component_add_attempted_keys[
                            mutation_key
                        ] == true,
                    deployment_serial = deployment_serial,
                    reason = failure_reason,
                    runtime_generation = runtime_generation,
                }
            )
        end
    end
    if ready then
        return Result.ok(
            true,
            "partner_component_predeployed",
            "partner_predeployment"
        )
    end
    return Result.ok(
        false,
        self.partner_predeploy_attempts >= PARTNER_PREDEPLOY_ATTEMPT_LIMIT
            and "partner_predeployment_attempts_exhausted"
            or "partner_predeployment_retry_pending",
        "partner_predeployment"
    )
end

function HelicopterService:is_current_partner_component_fast(component_parameter)
    local component = unwrap(component_parameter)
    local current = unwrap(self.partner_component)
    if component == nil then
        return false
    end
    -- These UI queries run inside another native ProcessEvent. Compare only
    -- UE4SS pointer accessors here; do not invoke IsValid/GetOwner recursively.
    local component_ok, component_address = pcall(function()
        return component:GetAddress()
    end)
    local current_ok = false
    local current_address = nil
    if current ~= nil then
        current_ok, current_address = pcall(function()
            return current:GetAddress()
        end)
    elseif self.partner_predeploy_ready == true
        and self.root.map_loading ~= true
        and self.recall_recovery_fault_latched ~= true
        and self.partner_predeploy_success_key
            == partner_predeployment_actor_key(self.root)
        and self.partner_predeploy_runtime_generation
            == (self.root.runtime_generation or 0)
        and self.partner_predeploy_actor_generation
            == (self.root.actor_generation or 0)
        and tostring(self.partner_predeploy_actor_address)
            == tostring(type(self.root.zoe) == "table"
                and self.root.zoe.actor_address or nil)
        and tostring(self.partner_predeploy_primary_handle)
            == tostring(type(self.root.zoe) == "table"
                and self.root.zoe.primary_handle or nil)
        and self.partner_predeploy_component_address ~= nil
    then
        current_ok = true
        current_address = self.partner_predeploy_component_address
    end
    local same = component_ok and current_ok
        and tostring(component_address) == tostring(current_address)
    return same, component_ok and tostring(component_address) or nil
end

function HelicopterService:is_current_player_controller_fast(
    controller_parameter
)
    local controller = unwrap(controller_parameter)
    local current = unwrap(self.player_controller)
    if controller == nil or current == nil then
        return false
    end
    -- This is a Blueprint ProcessEvent pre-hook. Compare only UE4SS pointer
    -- accessors here; reflected controller/gameplay calls are deferred to the
    -- stable service tick.
    local controller_ok, controller_address = pcall(function()
        return controller:GetAddress()
    end)
    local current_ok, current_address = pcall(function()
        return current:GetAddress()
    end)
    local same = controller_ok and current_ok
        and tostring(controller_address) == tostring(current_address)
    return same, controller_ok and tostring(controller_address) or nil
end

-- The shipping BP overrides the native controller event and routes every
-- keyboard, gamepad and remapped partner command through this exact request
-- boundary before any PalPartnerSkillParameterComponent lifecycle begins.
-- Its UE4SS script post-hook is unreliable on this build, so capture the pre
-- event, store scalar identity only, and enter the existing toggle queue on the
-- next stable helicopter tick.
function HelicopterService:on_native_partner_coop_requested(
    controller_parameter
)
    if not self.active
        or self.user_enabled ~= true
        or self.root.map_loading == true
        or (self.state == HelicopterService.STATES.ABSENT
            and self.root.zoe.deployment_active ~= true
            and not self:has_post_dismount_reboard_lease(nil))
        or self.partner_component_verified ~= true
        or self.state == HelicopterService.STATES.DISMOUNTING
        or self.state == HelicopterService.STATES.DESTROYED
    then
        return nil
    end
    local current_controller, controller_address =
        self:is_current_player_controller_fast(controller_parameter)
    local current_component, component_address =
        self:is_current_partner_component_fast(self.partner_component)
    if not current_controller or controller_address == nil
        or not current_component or component_address == nil
    then
        return nil
    end

    local runtime_generation = self.root.runtime_generation or 0
    local actor_generation = self.root.actor_generation or 0
    local deployment_serial = self.root.deployment_serial or 0
    local pending = self.pending_native_partner_request
    if type(pending) == "table"
        and pending.runtime_generation == runtime_generation
        and pending.actor_generation == actor_generation
        and pending.deployment_serial == deployment_serial
        and pending.controller_address == controller_address
        and pending.component_address == component_address
    then
        self.root.helicopter.native_partner_request_coalesces =
        self.root.helicopter.native_partner_request_coalesces + 1
        return nil
    end
    -- The mapped-input fallback can reach the stable tick a fraction earlier
    -- than this Blueprint request on the same physical hold.  Its cycle latch
    -- is scalar-only, so coalesce the late native echo here instead of queuing
    -- a second toggle that would immediately return the fresh helicopter.
    if self.state == HelicopterService.STATES.ABSENT
        and self.partner_hold_cycle_active == true
        and self.partner_hold_consumed == true
    then
        self.root.helicopter.native_partner_request_coalesces =
            self.root.helicopter.native_partner_request_coalesces + 1
        self.root.helicopter.partner_hold_native_coalesces =
            self.root.helicopter.partner_hold_native_coalesces + 1
        return nil
    end

    self.pending_native_partner_request = {
        runtime_generation = runtime_generation,
        actor_generation = actor_generation,
        deployment_serial = deployment_serial,
        controller_address = controller_address,
        component_address = component_address,
        eligible_tick = (self.tick_serial or 0) + 1,
    }
    self.root.helicopter.native_partner_requests =
        self.root.helicopter.native_partner_requests + 1
    self.root.helicopter.native_partner_request_pending = true
    -- Suppress the fallback for this exact held-input cycle.  The stable tick
    -- clears both scalars only after it observes the mapped key released.
    if self.state == HelicopterService.STATES.ABSENT then
        self.partner_hold_cycle_active = true
        self.partner_hold_consumed = true
    end
    self.logger:emit("INFO", "helicopter_native_partner_request_queued", {
        component_address = component_address,
        controller_address = controller_address,
        eligible_tick = (self.tick_serial or 0) + 1,
        state = self.state,
    })
    self:wake_tick_driver("native_partner_skill_request")
    return nil
end

function HelicopterService:dispatch_pending_native_partner_request(
    sampled_ride_active
)
    if self.user_enabled ~= true then
        self.pending_native_partner_request = nil
        self.root.helicopter.native_partner_request_pending = false
        return false
    end
    local request = self.pending_native_partner_request
    if type(request) ~= "table" then
        return false
    end
    if (self.tick_serial or 0) < (request.eligible_tick or 0) then
        return false
    end

    self.pending_native_partner_request = nil
    self.root.helicopter.native_partner_request_pending = false
    local current_component_address = self:address(self.partner_component)
    local current_controller_address = self:address(self.player_controller)
    local current = request.runtime_generation
            == (self.root.runtime_generation or 0)
        and request.actor_generation == (self.root.actor_generation or 0)
        and request.deployment_serial == (self.root.deployment_serial or 0)
        and current_controller_address ~= nil
        and current_controller_address == request.controller_address
        and current_component_address ~= nil
        and tostring(current_component_address) == request.component_address
    if not current
        or not self:partner_ready_for_contextual_input(sampled_ride_active)
    then
        self.root.helicopter.native_partner_request_rejections =
            self.root.helicopter.native_partner_request_rejections + 1
        self.logger:emit("INFO", "helicopter_native_partner_request_rejected", {
            component_current = current,
            reason = current and "partner_not_ready" or "context_changed",
            state = self.state,
        })
        return false
    end

    if self.state == HelicopterService.STATES.ABSENT then
        local gliding, glider_reason = self:partner_summon_gliding_state()
        if gliding ~= false then
            self.root.helicopter.native_partner_request_rejections =
                self.root.helicopter.native_partner_request_rejections + 1
            self.root.helicopter.partner_hold_glider_blocks =
                self.root.helicopter.partner_hold_glider_blocks + 1
            self.logger:emit("INFO", "helicopter_partner_summon_glider_blocked", {
                reason = glider_reason or "glider_state_unknown",
                source = "native_partner_skill_request",
            })
            return false
        end
    end

    self.root.helicopter.native_partner_request_dispatches =
        self.root.helicopter.native_partner_request_dispatches + 1
    return self:schedule_partner_toggle({
        desired = (self.state == HelicopterService.STATES.ABSENT
                or self.state == HelicopterService.STATES.RETURNING)
            and "start" or "stop",
    }, "native_partner_skill_request")
end

function HelicopterService:partner_summon_hold_fallback_ready(
    sampled_ride_active
)
    if self.state ~= HelicopterService.STATES.ABSENT
        or self.pending_native_partner_request ~= nil
        or self.partner_prepare_pending == true
        or not self:partner_ready_for_contextual_input(sampled_ride_active)
    then
        return false
    end

    -- A controller-wide Coop request cannot identify which party entry owns
    -- the UI.  The fallback is therefore narrower than that native path: it is
    -- armed only for the exact Zoe actor and handle authorized by the current
    -- party census.  This keeps another Pal's partner/passive skill untouched.
    local context = self.root.observation_context
    local root_zoe = type(self.root.zoe) == "table" and self.root.zoe or nil
    if type(context) ~= "table" or root_zoe == nil
        or context.zoe_primary_handle == nil
        or root_zoe.primary_handle == nil
        or tostring(context.zoe_primary_handle)
            ~= tostring(root_zoe.primary_handle)
        or not self:is_valid(context.zoe_actor)
        or not self:is_valid(self.zoe)
        or not self:is_same(context.zoe_actor, self.zoe)
        or self.context_actor_generation ~= self.root.actor_generation
        or self.context_deployment_serial ~= self.root.deployment_serial
    then
        return false
    end
    return true
end

function HelicopterService:is_partner_summon_interaction_active()
    if self.partner_interaction_latched == true then
        return true, "interaction_started"
    end

    local checks = {
        { self.player_controller, "IsCooping", "controller_coop" },
        { self.player, "IsCooping", "player_coop" },
        { self.player_interact_component, "IsInteracting", "interacting" },
        {
            self.player_interact_component,
            "IsOnePushInteracting",
            "one_push_interacting",
        },
        {
            self.player_interact_component,
            "IsToggleInteracting",
            "toggle_interacting",
        },
    }
    for _, check in ipairs(checks) do
        if self:is_valid(check[1]) then
            local ok, value = reflected_call(check[1], check[2])
            if ok and unwrap(value) == true then
                return true, check[3]
            end
        end
    end

    local construction_open = false
    if self:is_valid(self.player_controller) then
        pcall(function()
            construction_open =
                unwrap(self.player_controller.isOpenConstructionMenu) == true
        end)
    end
    if construction_open then
        return true, "construction_menu"
    end
    return false, nil
end

function HelicopterService:partner_summon_gliding_state()
    if not self:is_valid(self.player) then
        return nil, "player_unavailable"
    end
    local component = nil
    local member_ok = pcall(function()
        component = unwrap(self.player.BP_GliderComponent)
    end)
    if not member_ok or not self:is_valid(component) then
        return nil, "glider_component_unavailable"
    end
    local called, value = reflected_call(component, "IsGliding")
    value = unwrap(value)
    if not called or type(value) ~= "boolean" then
        return nil, "glider_state_unavailable"
    end
    if value then
        return true, "player_is_gliding"
    end
    return false, "player_not_gliding"
end

-- Some non-leading party slots expose only Zoe's individual handle until she
-- is deployed.  In that ordering the component can be recovered safely on the
-- settled 100 ms path, but vanilla has already missed its first UI/request
-- enumeration.  Keep OnStartCoopRequest primary and repair only that missing
-- summon: mapped Coop/ReloadAndCoop input, exact current Zoe context, one hold
-- per release, and no UObject mutation inside a lifecycle hook.
function HelicopterService:update_partner_summon_hold_fallback(
    now,
    sampled_ride_active
)
    local ready = self:partner_summon_hold_fallback_ready(sampled_ride_active)
    local should_sample = ready or self.partner_hold_cycle_active == true
    if not should_sample then
        self.partner_hold_armed = false
        return false
    end

    local down, held_seconds = self:primary_interact_input_state(now)
    if not down then
        -- A release after readiness arms the next cycle.  A key that was held
        -- while Zoe/component discovery settled can never summon accidentally.
        self.partner_hold_armed = ready
        self.partner_hold_consumed = false
        self.partner_hold_cycle_active = false
        self.partner_interaction_latched = false
        return false
    end

    self.partner_hold_cycle_active = true
    if not ready or self.partner_hold_armed ~= true
        or self.partner_hold_consumed == true
        or self.pending_native_partner_request ~= nil
    then
        return false
    end

    local interacting, interaction_reason =
        self:is_partner_summon_interaction_active()
    if interacting then
        self.partner_hold_consumed = true
        self.root.helicopter.partner_hold_interaction_blocks =
            self.root.helicopter.partner_hold_interaction_blocks + 1
        self.logger:emit(
            "INFO",
            "helicopter_partner_hold_blocked_by_interaction",
            { reason = interaction_reason or "interaction" }
        )
        return false
    end
    if held_seconds < CONFIG.partner_hold_seconds then
        return false
    end

    local gliding, glider_reason = self:partner_summon_gliding_state()
    if gliding ~= false then
        self.partner_hold_consumed = true
        self.root.helicopter.partner_hold_glider_blocks =
            self.root.helicopter.partner_hold_glider_blocks + 1
        self.logger:emit("INFO", "helicopter_partner_summon_glider_blocked", {
            reason = glider_reason or "glider_state_unknown",
            source = "mapped_partner_summon_hold_fallback",
        })
        return false
    end

    self.partner_hold_consumed = true
    self.root.helicopter.partner_hold_fallback_dispatches =
        self.root.helicopter.partner_hold_fallback_dispatches + 1
    return self:schedule_partner_toggle(
        { desired = "start" },
        "mapped_partner_summon_hold_fallback"
    )
end

function HelicopterService:on_partner_restriction_query(
    component_parameter,
    return_value_parameter,
    _trainer_parameter
)
    -- ZoeSupportFire has no item requirements. The stock GrassBoss component
    -- otherwise reports locked because human companions are outside the
    -- ordinary ride-Pal item path.
    if not self.active or self.user_enabled ~= true
        or self.root.map_loading == true
        or self.recall_recovery_fault_latched == true
        or not self:is_current_partner_component_fast(component_parameter)
    then
        return nil
    end
    local changed, error_message = pcall(function()
        if return_value_parameter == nil then
            error("return value parameter is unavailable")
        end
        return_value_parameter:set(false)
    end)
    local root_state = self.root.helicopter
    if changed then
        root_state.partner_restriction_overrides =
            root_state.partner_restriction_overrides + 1
        if not self.partner_restriction_override_logged then
            self.partner_restriction_override_logged = true
            self.logger:emit(
                "INFO",
                "helicopter_partner_restriction_overridden",
                { value = false }
            )
        end
    else
        root_state.partner_restriction_override_failures =
            root_state.partner_restriction_override_failures + 1
        if not self.partner_restriction_override_failure_logged then
            self.partner_restriction_override_failure_logged = true
            self.logger:emit(
                "WARN",
                "helicopter_partner_restriction_override_failed",
                { error = reflected_value_text(error_message) }
            )
        end
    end
    return nil
end

function HelicopterService:is_current_player_interact_component_fast(
    component_parameter
)
    local component = unwrap(component_parameter)
    local current = unwrap(self.player_interact_component)
    if component == nil or current == nil then
        return false
    end
    -- This predicate runs from inside the component's native ProcessEvent.
    -- Pointer access avoids recursive reflected component or owner queries.
    local component_ok, component_address = pcall(function()
        return component:GetAddress()
    end)
    local current_ok, current_address = pcall(function()
        return current:GetAddress()
    end)
    return component_ok and current_ok
        and tostring(component_address) == tostring(current_address)
end

function HelicopterService:partner_ready_for_contextual_input(
    sampled_ride_active
)
    if not self.active
        or self.user_enabled ~= true
        or self.recall_recovery_fault_latched == true
        or self.recall_survivor_cleanup ~= nil
        or self.root.map_loading == true
        or self.partner_component == nil
        or self.partner_component_verified ~= true
        or self.dismount_blocked == true
        or self.dismount_contained == true
        or self.proxy_cleanup_blocked == true
        or (self.proxy_cleanup_transaction ~= nil
            and self.proxy_cleanup_pending ~= true)
        or self.visual_restore_blocked == true
        or self.state == HelicopterService.STATES.DISMOUNTING
        or self.state == HelicopterService.STATES.DESTROYED
    then
        return false
    end
    if self:is_zoe_available_for_session(sampled_ride_active) then
        return true
    end
    -- This runs only on the stable service tick, never inside a native input
    -- hook. A detached proxy may still be returning after native GetOff has
    -- cleared the holder cache, so accept one deliberate queued summon there.
    return self.state == HelicopterService.STATES.APPROACHING
        or self.state == HelicopterService.STATES.BOARDING
        or self.state == HelicopterService.STATES.MOUNTED
        or self.state == HelicopterService.STATES.RETURNING
end

function HelicopterService:reset_partner_ready(reason)
    self:set_partner_toggle_ui_state(false, reason or "partner_reset")
    self.root.helicopter.last_reason = reason or "partner_reset"
end

function HelicopterService:on_skill_start()
    if not self:partner_ready() then
        return Result.ok(false, "skill_start_not_ready", "helicopter_skill")
    end
    self:wake_tick_driver("partner_skill_start")
    if self.state ~= HelicopterService.STATES.ABSENT then
        return self:begin_return("partner_skill_reactivated")
    end
    local dodge = self.root.dodge_counter_service
    if type(dodge) == "table"
        and type(dodge.cancel_for_helicopter) == "function"
    then
        local cancelled = dodge:cancel_for_helicopter(
            "helicopter_session_started"
        )
        if type(cancelled) == "table" and cancelled.ok ~= true then
            self.logger:result(
                "WARN",
                "helicopter_dodge_cancel_failed",
                cancelled,
                { gameplay_continues = true }
            )
        end
    end
    -- 진행 중이던 미사일 살보는 세션 시작 시 즉시 취소한다. E1' 이후
    -- 살보는 비장착 직접 생성이라 무기·AI 상태에 되돌릴 것이 없다.
    local salvo_service = self.root.missile_salvo_service
    if type(salvo_service) == "table"
        and type(salvo_service.quiesce_for_helicopter) == "function"
    then
        salvo_service:quiesce_for_helicopter("helicopter_session_started")
    end
    local summoned = self:spawn_session()
    if not summoned.ok then
        self.logger:result("WARN", "helicopter_summon_rejected", summoned)
        self:reset_partner_ready(summoned.code)
    else
        self:set_partner_toggle_ui_state(true, "partner_skill_start")
    end
    return summoned
end

function HelicopterService:on_skill_stop()
    if self.state == HelicopterService.STATES.ABSENT then
        return Result.ok(false, "already_absent", "helicopter_skill")
    end
    return self:begin_return("partner_skill_stop")
end

function HelicopterService:request_resummon(source)
    if self.user_enabled ~= true
        or self.recall_recovery_fault_latched == true
    then
        return Result.ok(
            false,
            self.recall_recovery_fault_latched == true
                and "helicopter_recall_recovery_fault_latched"
                or "helicopter_user_disabled",
            "helicopter_resummon"
        )
    end
    if type(self.resummon_request) == "table" then
        return Result.ok(
            false,
            "helicopter_resummon_already_queued",
            "helicopter_resummon"
        )
    end
    local now = self:clock_now()
    self.resummon_request = {
        requested_at = now,
        deadline = now + CONFIG.resummon_request_timeout_seconds,
        eligible_tick = (self.tick_serial or 0) + 1,
        source = source or "unknown",
    }
    self.root.helicopter.resummon_requests =
        self.root.helicopter.resummon_requests + 1
    self:wake_tick_driver("resummon_requested")
    return Result.ok(false, "helicopter_resummon_queued", "helicopter_resummon")
end

function HelicopterService:expire_resummon_request(code, message)
    local request = self.resummon_request
    self.resummon_request = nil
    self.root.helicopter.resummon_expirations =
        self.root.helicopter.resummon_expirations + 1
    return Result.err(
        code or "helicopter_resummon_expired",
        message or "the queued summon did not become safe before its deadline",
        "helicopter_resummon",
        {
            source = type(request) == "table" and request.source or "unknown",
        }
    )
end

function HelicopterService:try_dispatch_resummon()
    if self.user_enabled ~= true then
        self.resummon_request = nil
        return Result.ok(
            false,
            "helicopter_user_disabled",
            "helicopter_resummon"
        )
    end
    local request = self.resummon_request
    if type(request) ~= "table" then
        return Result.ok(false, "helicopter_resummon_not_queued", "helicopter_resummon")
    end
    local now = self:clock_now()
    if now >= (request.deadline or 0.0) then
        return self:expire_resummon_request()
    end
    if (self.tick_serial or 0) < (request.eligible_tick or 0) then
        return Result.ok(
            false,
            "helicopter_resummon_waiting_for_next_tick",
            "helicopter_resummon"
        )
    end
    if self.dismount_blocked == true or self.dismount_contained == true then
        return self:expire_resummon_request(
            "helicopter_resummon_dismount_blocked",
            "the prior native dismount remains unconfirmed"
        )
    end
    if self.proxy_cleanup_blocked == true then
        return self:expire_resummon_request(
            "helicopter_resummon_proxy_cleanup_blocked",
            "the retired helicopter proxy could not be verified as removed"
        )
    end
    if type(self.proxy_cleanup_transaction) == "table"
        and self.proxy_cleanup_pending ~= true
    then
        return self:expire_resummon_request(
            "helicopter_resummon_proxy_transaction_blocked",
            "the prior proxy cleanup transaction remains terminal"
        )
    end
    if self.visual_restore_blocked == true then
        return self:expire_resummon_request(
            "helicopter_resummon_visual_restore_blocked",
            "the prior passenger visibility restore did not complete"
        )
    end
    if self.state == HelicopterService.STATES.RETURNING then
        return Result.ok(false, "helicopter_resummon_waiting_for_return", "helicopter_resummon")
    end
    if self.state ~= HelicopterService.STATES.ABSENT then
        return self:expire_resummon_request(
            "helicopter_resummon_state_changed",
            "another helicopter session became active"
        )
    end

    if self.proxy_cleanup_pending == true then
        return Result.ok(
            false,
            "helicopter_resummon_waiting_for_proxy_cleanup",
            "helicopter_resummon"
        )
    end

    if self.player_visual_restore_snapshot ~= nil
        or self.zoe_visual_restore_snapshot ~= nil
    then
        return Result.ok(
            false,
            "helicopter_resummon_waiting_for_visual_cleanup",
            "helicopter_resummon"
        )
    end
    if not self:partner_ready() then
        return Result.ok(
            false,
            "helicopter_resummon_waiting_for_partner",
            "helicopter_resummon"
        )
    end

    self.resummon_request = nil
    local dispatched = self:on_skill_start()
    if dispatched.ok and dispatched.value == true then
        self.root.helicopter.resummon_dispatches =
            self.root.helicopter.resummon_dispatches + 1
    end
    return dispatched
end

function HelicopterService:schedule_partner_toggle(request, source)
    if type(request) ~= "table"
        or not self:partner_ready_for_contextual_input()
    then
        return Result.ok(
            false,
            "partner_toggle_not_ready",
            "helicopter_skill_adapter"
        )
    end
    self.root.helicopter.partner_toggle_dispatches =
        self.root.helicopter.partner_toggle_dispatches + 1
    self.logger:emit("INFO", "helicopter_partner_toggle_dispatched", {
        desired = request.desired,
        source = source or "unknown",
        state = self.state,
    })
    -- This adapter already runs on the stable service tick. Calling the native
    -- partner OnExec/Start lifecycle would treat the permanent ride as a timed
    -- zero-second skill, immediately emit OnOverheat, and paint the HUD as a
    -- purple 0-second cooldown. The helicopter owns only its summon state and
    -- publishes the separate toggle delegate in set_partner_toggle_ui_state.
    if request.desired == "stop" then
        return self:on_skill_stop()
    end
    local transition_pending = self.state == HelicopterService.STATES.RETURNING
        or self.proxy_cleanup_pending == true
        or type(self.proxy_cleanup_transaction) == "table"
        or self.player_visual_restore_snapshot ~= nil
        or self.zoe_visual_restore_snapshot ~= nil
    if not transition_pending then
        return self:on_skill_start()
    end
    self:request_resummon(source)
    return self:try_dispatch_resummon()
end

function HelicopterService:on_player_interaction_started(context)
    if not self.active or self.user_enabled ~= true
        or self.root.map_loading == true
    then
        return nil
    end
    if self.mounted_interact_dispatch_active == true then
        -- This is the mod's own mounted dispatch re-entering the hook. The
        -- latch must keep meaning "the native input route delivered this
        -- press", so the mod's replayed trigger is not recorded.
        return nil
    end
    if self:is_current_player_interact_component_fast(context) then
        -- Consume the entire mapped primary-interaction cycle in the stable
        -- service tick. This hook never performs reflected calls from inside
        -- native ProcessEvent.
        self.partner_interaction_latched = true
        if self.state == HelicopterService.STATES.MOUNTED then
            -- Evidence flag for the mounted interact adapter: the shipping
            -- input path did deliver a mounted StartTriggerInteract.
            self.mounted_native_interact_seen = true
        end
    end
    return nil
end

function HelicopterService:update_mounted_interact_adapter(now)
    local down, held_seconds = self:primary_interact_input_state(now)
    local cycle = self.mounted_interact_cycle
    if down then
        if cycle == nil then
            cycle = {
                pressed_at = now,
                native_seen = self.partner_interaction_latched == true
                    or self.mounted_native_interact_seen == true,
                held_seconds = held_seconds,
            }
            self.mounted_interact_cycle = cycle
            self.mounted_native_interact_seen = false
            -- A tap is the moment the player expects interaction to work, so
            -- a re-disabled entry flag is re-cleared before the release edge.
            self:clear_mounted_interact_disable_flags("mounted_tap")
        end
        if self.partner_interaction_latched == true
            or self.mounted_native_interact_seen == true
        then
            cycle.native_seen = true
        end
        if held_seconds > cycle.held_seconds then
            cycle.held_seconds = held_seconds
        end
        return false
    end
    -- 릴리스 에지: 마지막 표본과 릴리스 사이에 도착한 네이티브 전달을
    -- 사이클에 접은 뒤에 상태를 지운다 - 안 접으면 스톡 전달이 살아나는
    -- 날 이중 디스패치가 된다.
    if self.mounted_native_interact_seen == true and cycle ~= nil then
        cycle.native_seen = true
    end
    self.mounted_interact_cycle = nil
    self.mounted_native_interact_seen = false
    if cycle == nil then
        return false
    end
    if cycle.native_seen then
        self.root.helicopter.mounted_interact_native_cycles =
            self.root.helicopter.mounted_interact_native_cycles + 1
        return false
    end
    if cycle.held_seconds >= CONFIG.partner_hold_seconds then
        return false
    end
    return self:dispatch_mounted_interact(cycle)
end

function HelicopterService:dispatch_mounted_interact(cycle)
    local helicopter = self.root.helicopter
    -- 디스패치 표적: 후보를 실제로 쥔 컴포넌트가 우선이다. 바닐라
    -- 탑승 의미론상 후보는 탈것(조이) 쪽 컴포넌트로 모이고, 플레이어
    -- 쪽은 폴백이다.
    local component = nil
    local dispatch_target = "none"
    local zoe_component = self.zoe_interact_component
    if self:is_valid(zoe_component) then
        local zoe_probe = self:mounted_interact_probe(zoe_component)
        if type(zoe_probe.candidates) == "number"
            and zoe_probe.candidates > 0
        then
            component = zoe_component
            dispatch_target = "ride_actor"
        end
    end
    if component == nil and self:is_valid(self.player_interact_component) then
        component = self.player_interact_component
        dispatch_target = "player"
    end
    if component == nil and self:is_valid(zoe_component) then
        component = zoe_component
        dispatch_target = "ride_actor_fallback"
    end
    self.last_mounted_interact_dispatch_target = dispatch_target
    if not self:is_valid(component) then
        helicopter.mounted_interact_dispatch_failures =
            helicopter.mounted_interact_dispatch_failures + 1
        self.logger:emit(
            "WARN",
            "helicopter_mounted_interact_component_missing",
            { gameplay_continues = true }
        )
        return false
    end
    -- Never stack a replayed trigger onto an interaction that is already in
    -- progress (an open statue menu keeps IsInteracting true, and raw
    -- IsInputKeyDown still samples F while UI input mode owns the key).
    local busy_checks =
        { "IsInteracting", "IsOnePushInteracting", "IsToggleInteracting" }
    for _, method_name in ipairs(busy_checks) do
        local ok, value = reflected_call(component, method_name)
        if ok and unwrap(value) == true then
            return false
        end
    end
    self.mounted_interact_dispatch_active = true
    local started = pcall(function()
        component:StartTriggerInteract(PRIMARY_INTERACT_ACTION_TYPE, false)
    end)
    local ended = pcall(function()
        component:EndTriggerInteract(PRIMARY_INTERACT_ACTION_TYPE)
    end)
    self.mounted_interact_dispatch_active = false
    if started then
        helicopter.mounted_interact_dispatches =
            helicopter.mounted_interact_dispatches + 1
    else
        helicopter.mounted_interact_dispatch_failures =
            helicopter.mounted_interact_dispatch_failures + 1
    end
    -- The selected component probe, both capsule overlap enumerations and the
    -- reverse rider lookup below exist only to explain this INFO event. Keep
    -- them out of the production tap path when diagnostics and metrics are off.
    if self:mounted_interact_diagnostics_enabled() then
        local probe = self:mounted_interact_probe(component)
        local player_census = self:capsule_overlap_census(self.player)
        local zoe_census = self:capsule_overlap_census(self.zoe)
        self.logger:emit("INFO", "helicopter_mounted_interact_dispatched", {
            candidates = probe.candidates,
            dispatch_target = self.last_mounted_interact_dispatch_target,
            interact_enabled = probe.interact_enabled,
            disable_flags = probe.disable_flags,
            player_capsule_profile = probe.player_capsule_profile,
            zoe_capsule_profile = probe.zoe_capsule_profile,
            player_overlaps = player_census.total,
            player_interact_overlaps = player_census.interactive,
            zoe_overlaps = zoe_census.total,
            zoe_interact_overlaps = zoe_census.interactive,
            first_interactive = zoe_census.first_interactive ~= "none"
                and zoe_census.first_interactive
                or player_census.first_interactive,
            rider_resolution = self:rider_resolution_probe(),
            held_ms = math.floor(
                (cycle.held_seconds or 0.0) * 1000.0 + 0.5
            ),
            start_ok = started,
            end_ok = ended,
        })
    end
    return started
end

-- 진단 프로브. 후보 수집(오버랩)과 입력 전달 중 어느 쪽이 죽어 있는지를
-- 한 번의 실게임 탭으로 판별하기 위한 읽기 전용 스냅샷이다. 후보 수가
-- 0 이면 수집 결함(충돌 프로파일 계열), 후보가 있는데 상호작용이 안 되면
-- 전달 결함이 확정된다.
-- InteractDisableFlags 판독. FFlagContainer 는 TMap<FName, bool> Flags
-- 하나이며 어떤 이름이든 true 로 남아 있으면 IsEnableInteract 가 false 다.
-- 반환은 { [이름 문자열] = boolean } 이고 판독 실패면 nil 이다.
function HelicopterService:read_interact_disable_flags(component)
    local collected = nil
    pcall(function()
        local container = unwrap(component.InteractDisableFlags)
        if container == nil then
            return
        end
        local map = unwrap(container.Flags)
        if map == nil then
            return
        end
        local flags = {}
        if type(map) == "table" and type(map.ForEach) ~= "function" then
            for name, value in pairs(map) do
                flags[reflected_value_text(name)] = unwrap(value) == true
            end
            collected = flags
        elseif type(map.ForEach) == "function" then
            map:ForEach(function(key, value)
                flags[reflected_value_text(key)] = unwrap(value) == true
            end)
            collected = flags
        end
    end)
    return collected
end

function HelicopterService:interact_disable_flags_text(flags)
    if type(flags) ~= "table" then
        return "unreadable"
    end
    local parts = {}
    for name, value in pairs(flags) do
        parts[#parts + 1] = tostring(name) .. "=" .. tostring(value)
    end
    if #parts == 0 then
        return "none"
    end
    table.sort(parts)
    return table.concat(parts, ",")
end

-- 탑승 진입이 남긴 인터랙트 비활성 플래그를 정확히 해제한다. 도보에서는
-- 상호작용 훅이 발화하므로 IsEnableInteract 는 true 인데, 2026-08-20
-- 실게임 baseline 4회 전부 탑승 확정 시점에 false 였다. 휴먼 파트너
-- 탑승은 스톡 재활성 경로가 실행되지 않는 계열이므로, 확정 시점에
-- true 로 관찰된 그 이름들만 세션 목록에 담아 해제하고, 이후에는 같은
-- 이름이 재설정될 때만 다시 해제한다. RMB 조준처럼 세션 중 새로
-- 나타나는 이름은 목록에 없으므로 그대로 존중되고, 하차 후에는 아무
-- 것도 복구하지 않아 스톡 경로가 자기 플래그를 그대로 소유한다.
function HelicopterService:clear_mounted_interact_disable_flags(reason)
    local helicopter = self.root.helicopter
    local component = self.player_interact_component
    if not self:is_valid(component) then
        return false
    end
    local ok, value = reflected_call(component, "IsEnableInteract")
    if ok and unwrap(value) == true then
        return false
    end
    local flags = self:read_interact_disable_flags(component)
    local names = {}
    if type(flags) == "table" then
        for name, flagged in pairs(flags) do
            if flagged == true then
                names[#names + 1] = name
            end
        end
        table.sort(names)
    end
    local entry_set = self.mounted_interact_cleared_flags
    local first_call = entry_set == nil
    if first_call then
        entry_set = {}
        self.mounted_interact_cleared_flags = entry_set
    end
    local cleared = {}
    for _, name in ipairs(names) do
        if first_call or entry_set[name] == true then
            local flag_name = name
            local fname = self.ue:fname(name)
            if fname.ok and fname.value ~= nil then
                flag_name = fname.value
            end
            local dispatched = pcall(function()
                component:SetEnableInteractByFlagName(flag_name, true, false)
            end)
            if dispatched then
                entry_set[name] = true
                cleared[#cleared + 1] = name
            end
        end
    end
    local default_slot_used = false
    local after_ok, after_value = reflected_call(component, "IsEnableInteract")
    local after = after_ok and unwrap(after_value) == true
    if not after and #cleared == 0 then
        -- 이름 있는 차단자가 관찰되지 않는데도 비활성이면 기본 슬롯을
        -- 해제한다. 0.6.2 실게임이 차단자가 바로 이 무명 기본 슬롯임을
        -- 증명했으므로(TMap 에 안 보임), 첫 호출 1회 제한은 스톡이
        -- 탑승 후 그 슬롯을 다시 잠그면 조용히 영구 비활성이 되는
        -- 구조적 구멍이었다 - 호출 케이던스는 호출자(탑승 확정·탭·
        -- 0.5초 감시견)가 이미 묶고, 이미 활성이면 위의 조기 반환이
        -- 스팸을 막는다.
        default_slot_used = pcall(function()
            component:SetEnableInteract(true, false)
        end)
        local retry_ok, retry_value =
            reflected_call(component, "IsEnableInteract")
        after = retry_ok and unwrap(retry_value) == true
    end
    if #cleared > 0 or default_slot_used then
        helicopter.mounted_interact_flag_clears =
            (helicopter.mounted_interact_flag_clears or 0) + #cleared
        self.logger:emit("INFO", "helicopter_mounted_interact_flags_cleared", {
            reason = reason or "unspecified",
            flags_before = self:interact_disable_flags_text(flags),
            cleared = #cleared > 0
                and table.concat(cleared, ",") or "none",
            default_slot_used = default_slot_used,
            interact_enabled_after = after == true,
        })
    end
    if not after then
        -- 침묵 금지: 해제가 끝났는데도 비활성이면 그 자체가 다음
        -- 수선의 결정 근거다.
        self.logger:emit("WARN", "helicopter_mounted_interact_still_disabled", {
            cleared_count = #cleared,
            default_slot_used = default_slot_used,
            first_call = first_call,
            flags_before = self:interact_disable_flags_text(flags),
            reason = reason or "unspecified",
        })
    end
    return after == true
end

function HelicopterService:mounted_interact_probe(component)
    local probe = {
        candidates = "unavailable",
        interact_enabled = "unavailable",
        disable_flags = self:interact_disable_flags_text(
            self:read_interact_disable_flags(component)
        ),
        player_capsule_profile = self:capsule_profile_text(self.player),
        zoe_capsule_profile = self:capsule_profile_text(self.zoe),
    }
    pcall(function()
        local objects = component.InteractiveObjects
        if objects == nil then
            return
        end
        local count = 0
        if type(objects) == "table"
            and type(objects.ForEach) ~= "function"
        then
            for _ in pairs(objects) do
                count = count + 1
            end
        elseif type(objects.ForEach) == "function" then
            objects:ForEach(function()
                count = count + 1
            end)
        else
            return
        end
        probe.candidates = count
    end)
    local ok, value = reflected_call(component, "IsEnableInteract")
    if ok then
        probe.interact_enabled = unwrap(value) == true
    end
    return probe
end

function HelicopterService:capsule_profile_text(actor)
    local text = "unavailable"
    pcall(function()
        if not self:is_valid(actor) then
            return
        end
        local capsule = unwrap(
            self:get_component(actor, CAPSULE_COMPONENT_CLASS)
        )
        if not self:is_valid(capsule) then
            return
        end
        local name = unwrap(capsule:GetCollisionProfileName())
        if name == nil then
            return
        end
        local converted, value = pcall(function()
            return name:ToString()
        end)
        if converted and type(value) == "string" then
            text = value
        else
            text = tostring(name)
        end
    end)
    return text
end

-- 탭 시점 진단: 캡슐과 실제로 겹쳐 있는 프리미티브 수와 그중 상호작용
-- 트리거로 보이는 컴포넌트 수를 센다. enable=true 인데 candidates=0 인
-- 현재 판정에서, 물리 오버랩 자체가 없는지(고도·트리거 반경 계열)
-- 오버랩은 있는데 등록이 안 되는지(라이더 해석 계열)를 가른다.
function HelicopterService:capsule_overlap_census(actor)
    local census = {
        total = "unavailable",
        interactive = "unavailable",
        first_interactive = "none",
    }
    pcall(function()
        local capsule = unwrap(
            self:get_component(actor, CAPSULE_COMPONENT_CLASS)
        )
        if not self:is_valid(capsule) then
            return
        end
        -- 반환 형태 관용(0.7.4 라이브: 단일 unwrap 은 unavailable 로
        -- 죽었다). out 배열이 첫 반환·둘째 반환·래퍼 어느 형태로 와도
        -- 받는다.
        local returns = table.pack(
            pcall(capsule.GetOverlappingComponents, capsule)
        )
        if returns[1] ~= true then
            return
        end
        local overlaps = nil
        for index = 2, returns.n do
            local candidate = unwrap(returns[index])
            if candidate ~= nil then
                overlaps = candidate
                break
            end
        end
        if overlaps == nil then
            return
        end
        local total = 0
        local interactive = 0
        local first = nil
        local function visit(component)
            component = unwrap(component)
            if component == nil then
                return
            end
            total = total + 1
            local full_name = ""
            pcall(function()
                full_name = tostring(component:GetClass():GetFullName())
            end)
            if full_name:find("Interact", 1, true) ~= nil then
                interactive = interactive + 1
                if first == nil then
                    first = full_name
                end
            end
        end
        local counted = false
        if type(overlaps) == "table"
            and type(overlaps.ForEach) ~= "function"
        then
            for _, component in ipairs(overlaps) do
                visit(component)
            end
            counted = true
        elseif type(overlaps.ForEach) == "function" then
            overlaps:ForEach(function(_, component)
                visit(component)
            end)
            counted = true
        else
            -- TArray 유저데이터: 길이·색인 프로토콜로 순회한다.
            local length_ok, length = pcall(function()
                return #overlaps
            end)
            if length_ok and type(length) == "number" then
                for index = 1, length do
                    pcall(function()
                        visit(overlaps[index])
                    end)
                end
                counted = true
            end
        end
        if not counted then
            return
        end
        census.total = total
        census.interactive = interactive
        census.first_interactive = first or "none"
    end)
    return census
end

-- 월드 차원의 라이더 해석 검증. 네이티브 Ride 는 확정돼 있어도
-- (rider/controller IsRiding=true), 트리거·줍기류가 쓰는 역방향 조회
-- PalUtility.FindRiderByRidingActor(조이) 가 이 탑승을 플레이어로
-- 해석하는지는 별개다. "player" 가 아니면 스톡 세계가 이 기체를 탑승
-- 관계로 인식하지 못하는 것이 실증된다.
function HelicopterService:rider_resolution_probe()
    local resolution = "unavailable"
    pcall(function()
        local utility = self:pal_utility_default()
        if not self:is_valid(utility) or not self:is_valid(self.zoe) then
            return
        end
        local called, value = reflected_call(
            utility,
            "FindRiderByRidingActor",
            self.zoe
        )
        if not called then
            return
        end
        value = unwrap(value)
        if value == nil then
            resolution = "nil"
        elseif self:is_same(value, self.player) then
            resolution = "player"
        else
            resolution = "other"
        end
    end)
    return resolution
end

-- Interaction census work is diagnostic-only. Logger mocks without an
-- is_enabled method retain the historical always-enabled behavior, while the
-- production OFF logger skips it unless explicit runtime metrics are armed.
function HelicopterService:mounted_interact_diagnostics_enabled()
    return log_enabled(self.logger, "INFO")
        or self:mounted_performance_diagnostics_enabled()
end

-- 1 Hz 탑승 인구조사. 기존 프로브 3종을 한 이벤트로 묶는다 - 탭 없이도
-- 후보 0 의 원인 가지(물리 미중첩/등록 차단/재비활성/조이 쪽 수집)가
-- 다음 탑승 로그만으로 갈리게 한다.
function HelicopterService:emit_mounted_interact_census()
    local helicopter = self.root.helicopter
    local component = self.player_interact_component
    local fields = {
        candidates = "unavailable",
        disable_flags = "unavailable",
        dispatch_failures = helicopter.mounted_interact_dispatch_failures or 0,
        dispatches = helicopter.mounted_interact_dispatches or 0,
        flag_clears = helicopter.mounted_interact_flag_clears or 0,
        interact_enabled = "unavailable",
        native_cycles = helicopter.mounted_interact_native_cycles or 0,
        rider_resolution = self:rider_resolution_probe(),
    }
    if self:is_valid(component) then
        local probe = self:mounted_interact_probe(component)
        fields.candidates = probe.candidates
        fields.disable_flags = probe.disable_flags
        fields.interact_enabled = probe.interact_enabled
        fields.player_capsule_profile = probe.player_capsule_profile
        fields.zoe_capsule_profile = probe.zoe_capsule_profile
    end
    -- 탈것(조이) 쪽 컴포넌트가 바닐라 탑승 상호작용의 실제 표면이다.
    fields.zoe_interact_candidates = "absent"
    fields.zoe_interact_enabled = "absent"
    if self:is_valid(self.zoe_interact_component) then
        local zoe_probe = self:mounted_interact_probe(
            self.zoe_interact_component
        )
        fields.zoe_interact_candidates = zoe_probe.candidates
        fields.zoe_interact_enabled = zoe_probe.interact_enabled
    end
    local player_census = self:capsule_overlap_census(self.player)
    fields.player_overlaps = player_census.total
    fields.player_interact_overlaps = player_census.interactive
    fields.player_first_interactive = player_census.first_interactive
    local zoe_census = self:capsule_overlap_census(self.zoe)
    fields.zoe_overlaps = zoe_census.total
    fields.zoe_interact_overlaps = zoe_census.interactive
    fields.zoe_first_interactive = zoe_census.first_interactive
    self.logger:emit("INFO", "helicopter_mounted_interact_census", fields)
end

function HelicopterService:maybe_emit_mounted_interact_census(now)
    if now < (self.next_mounted_interact_census_at or 0.0) then
        return false
    end
    self.next_mounted_interact_census_at = now + 1.0
    if not self:mounted_interact_diagnostics_enabled() then
        return false
    end
    self:emit_mounted_interact_census()
    return true
end

-- Ride/GetOff synchronously changes the holder's active-partner bookkeeping
-- while the same live Zoe actor and its components remain owned by this
-- session. The dispatcher reads only this scalar latch from its native
-- lifecycle pre-hook; it must never infer the transition from BOARDING or
-- MOUNTED state because a real recall can occur in either state.
function HelicopterService:is_native_ride_lifecycle_transition()
    return type(self.native_ride_lifecycle_transition_depth) == "number"
        and self.native_ride_lifecycle_transition_depth > 0
end

-- A party observation already queued before Ride can run during the short
-- BOARDING confirmation window. Expose only the scalar identity of an accepted
-- native Ride session so runtime can defer that one destructive holder scan.
-- A real recall advances deployment_serial first and therefore fails closed.
function HelicopterService:is_native_ride_party_observation_current()
    if self.active ~= true
        or self.root.map_loading == true
        or self.recalled_deployment_retired == true
    then
        return false
    end
    local root_zoe = self.root.zoe
    local actor_address = type(root_zoe) == "table"
        and root_zoe.actor_address or nil
    if type(actor_address) ~= "string" then
        return false
    end

    local state = self.state
    if state == HelicopterService.STATES.BOARDING
        or state == HelicopterService.STATES.MOUNTED
    then
        local session = self.mounted_session
        if type(session) ~= "table" or session.phase ~= state then
            return false
        end
        local token_type = type(session.token)
        local owner_token_type = type(session.owner_session_token)
        local current_token_type = type(self.session_token)
        local zoe_address_type = type(session.zoe_address)
        local mount_count = self.root.helicopter.mount_count
        if token_type ~= "string"
            or owner_token_type ~= "string"
            or current_token_type ~= "string"
            or zoe_address_type ~= "string"
            or type(mount_count) ~= "number"
            or type(session.serial) ~= "number"
        then
            return false
        end
        local expected_serial = state == HelicopterService.STATES.BOARDING
            and (mount_count + 1) or mount_count
        local expected_token = session.owner_session_token
            .. ":mount:" .. expected_serial
        local phase_shape_current =
            (state == HelicopterService.STATES.BOARDING
                and type(self.pending_boarding) == "table")
            or (state == HelicopterService.STATES.MOUNTED
                and self.pending_boarding == nil)
        return type(session.runtime_generation) == "number"
            and session.runtime_generation == self.root.runtime_generation
            and type(session.actor_generation) == "number"
            and session.actor_generation == self.root.actor_generation
            and type(session.deployment_serial) == "number"
            and session.deployment_serial == self.root.deployment_serial
            and self.context_actor_generation == self.root.actor_generation
            and self.context_deployment_serial
                == self.root.deployment_serial
            and token_type == "string"
            and session.serial == expected_serial
            and session.token == expected_token
            and phase_shape_current
            and owner_token_type == "string"
            and current_token_type == "string"
            and session.owner_session_token == self.session_token
            and zoe_address_type == "string"
            and session.zoe_address == actor_address
    end

    local lease = self.post_dismount_reboard_lease
    if (state ~= HelicopterService.STATES.RETURNING
            and state ~= HelicopterService.STATES.APPROACHING)
        or type(lease) ~= "table"
    then
        return false
    end
    local lease_address_type = type(lease.zoe_address)
    local current_token_type = type(self.session_token)
    local source_token_type = type(lease.source_session_token)
    local common_current = type(lease.runtime_generation) == "number"
        and lease.runtime_generation == self.root.runtime_generation
        and type(lease.actor_generation) == "number"
        and lease.actor_generation == self.root.actor_generation
        and type(lease.deployment_serial) == "number"
        and lease.deployment_serial == self.root.deployment_serial
        and self.context_actor_generation == self.root.actor_generation
        and self.context_deployment_serial == self.root.deployment_serial
        and lease_address_type == "string"
        and lease.zoe_address == actor_address
        and source_token_type == "string"
        and current_token_type == "string"
    if not common_current then
        return false
    end
    if state == HelicopterService.STATES.RETURNING then
        return lease.session_token == nil
            and lease.source_session_token == self.session_token
    end
    local bound_token_type = type(lease.session_token)
    return bound_token_type == "string"
        and lease.session_token == self.session_token
end

function HelicopterService:is_native_ride_boarding_session_current()
    return self.state == HelicopterService.STATES.BOARDING
        and self:is_native_ride_party_observation_current()
end

-- Recall runs before vanilla is allowed to tear down Zoe. This lifetime fence
-- closes only the scalar native SP token, traverses no UObject snapshot,
-- validates no wrapper, calls no reflected method, and schedules/cancels nothing. Mutable callback contexts
-- are poisoned in place first so even a callback already copied out of the
-- registry cannot retain or reach its deployment-owned UObject.
function HelicopterService:retire_recalled_deployment(reason)
    if self.recalled_deployment_retired == true then
        return false
    end
    self:release_mounted_sp_lease(self.mounted_session)
    local helicopter = self.root.helicopter
    local retired_state = self.state
    local previous_cleanup = self.recall_survivor_cleanup
    local previous_is_table = type(previous_cleanup) == "table"
    local recovery_world_address = previous_is_table
        and previous_cleanup.recovery_world_address or nil
    local central_cleanup = self.proxy_cleanup_transaction
    local central_cleanup_is_table = type(central_cleanup) == "table"
    local proxy_records = {}
    local proxy_record_dropped = false
    if previous_is_table
        and type(previous_cleanup.proxy_records) == "table"
    then
        for _, record in ipairs(previous_cleanup.proxy_records) do
            if type(record) == "table"
                and type(record.address) == "string"
                and type(record.session_token) == "string"
                and type(record.recovery_tag) == "string"
                and type(record.world_address) == "string"
                and type(record.player_address) == "string"
                and type(record.runtime_generation) == "number"
                and type(record.actor_generation) == "number"
                and type(record.deployment_serial) == "number"
            then
                proxy_records[#proxy_records + 1] = {
                    address = record.address,
                    actor_generation = record.actor_generation,
                    counted_destroy_dispatches = tonumber(
                        record.counted_destroy_dispatches
                    ) or 0,
                    deployment_serial = record.deployment_serial,
                    destroy_identity_verified =
                        record.destroy_identity_verified == true,
                    destroy_boundary_state = type(
                        record.destroy_boundary_state
                    ) == "string" and record.destroy_boundary_state or nil,
                    destroy_dispatches = tonumber(record.destroy_dispatches)
                        or 0,
                    phase = type(record.phase) == "string"
                        and record.phase or "DISCOVER",
                    player_address = record.player_address,
                    query_contract_verified =
                        record.query_contract_verified == true,
                    recovery_tag = record.recovery_tag,
                    runtime_generation = record.runtime_generation,
                    session_token = record.session_token,
                    verified_identity_key =
                        type(record.verified_identity_key) == "string"
                        and record.verified_identity_key or nil,
                    verify_after_attempt = tonumber(
                        record.verify_after_attempt
                    ),
                    world_address = record.world_address,
                }
            else
                proxy_record_dropped = true
            end
        end
    end
    -- finish_session may already have crossed K2_DestroyActor and cleared all
    -- public aliases when native recall begins. Inherit only the central
    -- transaction's scalar identity. The recalled pre-hook remains a pure
    -- reference retirement path and never reads the consumed wrapper.
    if central_cleanup_is_table then
        local central_address = rawget(central_cleanup, "proxy_address")
        local central_actor_generation = rawget(
            central_cleanup,
            "actor_generation"
        )
        local central_deployment_serial = rawget(
            central_cleanup,
            "deployment_serial"
        )
        local central_player_address = rawget(
            central_cleanup,
            "player_address"
        )
        local central_recovery_tag = rawget(
            central_cleanup,
            "recovery_tag"
        )
        local central_runtime_generation = rawget(
            central_cleanup,
            "runtime_generation"
        )
        local central_session_token = rawget(
            central_cleanup,
            "session_token"
        )
        local central_world_address = rawget(
            central_cleanup,
            "world_address"
        )
        local central_complete = type(central_address) == "string"
            and type(central_actor_generation) == "number"
            and type(central_deployment_serial) == "number"
            and type(central_player_address) == "string"
            and type(central_recovery_tag) == "string"
            and type(central_runtime_generation) == "number"
            and type(central_session_token) == "string"
            and type(central_world_address) == "string"
        if central_complete then
            local central_destroy_state = rawget(
                central_cleanup,
                "destroy_state"
            )
            local central_phase = rawget(central_cleanup, "phase")
            local central_destroy_dispatches = tonumber(rawget(
                central_cleanup,
                "destroy_dispatches"
            )) or 0
            local central_destroy_started = central_destroy_dispatches > 0
                or central_destroy_state == "DISPATCHED"
                or central_destroy_state == "AMBIGUOUS"
                or central_phase == "FENCE"
                or central_phase == "DESTROY_DISPATCH_AMBIGUOUS"
            if central_destroy_started and central_destroy_dispatches < 1 then
                central_destroy_dispatches = 1
            end
            local central_boundary_state = central_destroy_state
            if central_destroy_started
                and central_boundary_state ~= "DISPATCHED"
                and central_boundary_state ~= "AMBIGUOUS"
                and central_boundary_state ~= "ALREADY_GONE"
            then
                central_boundary_state = central_phase
                        == "DESTROY_DISPATCH_AMBIGUOUS"
                    and "AMBIGUOUS" or "DISPATCHED"
            end
            local record = {
                address = central_address,
                actor_generation = central_actor_generation,
                counted_destroy_dispatches = central_destroy_dispatches,
                deployment_serial = central_deployment_serial,
                destroy_boundary_state = central_boundary_state,
                destroy_identity_verified = rawget(
                    central_cleanup,
                    "identity_verified"
                ) == true,
                destroy_dispatches = central_destroy_dispatches,
                phase = central_destroy_started
                    and "VERIFY_ABSENT" or "DISCOVER",
                player_address = central_player_address,
                -- Direct central cleanup verifies the actor identity, not the
                -- UE4SS out-array binding used by deferred recall recovery.
                -- An initially empty tag query must therefore remain UNKNOWN.
                query_contract_verified = false,
                recovery_tag = central_recovery_tag,
                runtime_generation = central_runtime_generation,
                session_token = central_session_token,
                world_address = central_world_address,
            }
            local record_key = proxy_recovery_identity_key(record)
            local duplicate = nil
            local identity_conflict = false
            for _, existing_record in ipairs(proxy_records) do
                local existing_key =
                    proxy_recovery_identity_key(existing_record)
                if existing_key == record_key then
                    duplicate = existing_record
                    break
                elseif existing_record.address == record.address
                    and existing_record.recovery_tag == record.recovery_tag
                    and existing_record.session_token == record.session_token
                then
                    -- Matching short identity with different world/player or
                    -- generations is an address-reuse conflict, not a record
                    -- that may inherit this destroy proof.
                    identity_conflict = true
                    break
                end
            end
            if identity_conflict then
                proxy_record_dropped = true
            elseif duplicate == nil then
                proxy_records[#proxy_records + 1] = record
            elseif central_destroy_started then
                duplicate.phase = "VERIFY_ABSENT"
                duplicate.destroy_dispatches = math.max(
                    tonumber(duplicate.destroy_dispatches) or 0,
                    central_destroy_dispatches
                )
                duplicate.counted_destroy_dispatches = math.max(
                    tonumber(duplicate.counted_destroy_dispatches) or 0,
                    central_destroy_dispatches
                )
                if record.query_contract_verified == true then
                    duplicate.query_contract_verified = true
                    duplicate.verified_identity_key =
                        record.verified_identity_key
                end
                duplicate.destroy_identity_verified =
                    duplicate.destroy_identity_verified == true
                    or record.destroy_identity_verified == true
                duplicate.destroy_boundary_state =
                    duplicate.destroy_boundary_state
                    or record.destroy_boundary_state
            end
            if type(recovery_world_address) ~= "string" then
                recovery_world_address = central_world_address
            end
        else
            proxy_record_dropped = true
        end
    end
    local proxy_address = type(helicopter) == "table"
        and helicopter.proxy_address or nil
    local proxy_recovery_tag = self.proxy_recovery_tag
    if type(proxy_recovery_tag) ~= "string"
        and type(helicopter) == "table"
    then
        proxy_recovery_tag = helicopter.proxy_recovery_tag
    end
    local proxy_address_type = type(proxy_address)
    local proxy_token_type = type(self.session_token)
    local proxy_tag_type = type(proxy_recovery_tag)
    local proxy_identity_complete = type(self.proxy_world_address) == "string"
        and type(self.proxy_player_address) == "string"
        and type(self.proxy_runtime_generation) == "number"
        and type(self.proxy_actor_generation) == "number"
        and type(self.proxy_deployment_serial) == "number"
    if proxy_address_type == "string"
        and proxy_token_type == "string"
        and proxy_tag_type == "string"
        and proxy_identity_complete
    then
        local current_record = {
            address = proxy_address,
            actor_generation = self.proxy_actor_generation,
            deployment_serial = self.proxy_deployment_serial,
            destroy_dispatches = 0,
            phase = "DISCOVER",
            player_address = self.proxy_player_address,
            query_contract_verified = false,
            recovery_tag = proxy_recovery_tag,
            runtime_generation = self.proxy_runtime_generation,
            session_token = self.session_token,
            world_address = self.proxy_world_address,
        }
        local current_key = proxy_recovery_identity_key(current_record)
        local duplicate = false
        local identity_conflict = false
        for _, record in ipairs(proxy_records) do
            local existing_key = proxy_recovery_identity_key(record)
            if existing_key == current_key then
                duplicate = true
                break
            elseif record.address == proxy_address
                and record.recovery_tag == proxy_recovery_tag
                and record.session_token == self.session_token
            then
                identity_conflict = true
                break
            end
        end
        if identity_conflict then
            proxy_record_dropped = true
        elseif not duplicate then
            proxy_records[#proxy_records + 1] = current_record
        end
    elseif self.controller_actor ~= nil or self.helicopter_actor ~= nil then
        proxy_record_dropped = true
    end
    if type(recovery_world_address) ~= "string" then
        if type(self.proxy_world_address) == "string" then
            recovery_world_address = self.proxy_world_address
        elseif type(proxy_records[1]) == "table" then
            recovery_world_address = proxy_records[1].world_address
        end
    end

    local sphere_records = {}
    local sphere_record_dropped = false
    if previous_is_table
        and type(previous_cleanup.sphere_records) == "table"
    then
        for _, record in ipairs(previous_cleanup.sphere_records) do
            if type(record) == "table"
                and type(record.address) == "string"
                and type(record.owner_address) == "string"
                and type(record.recovery_tag) == "string"
            then
                sphere_records[#sphere_records + 1] = {
                    address = record.address,
                    owner_address = record.owner_address,
                    recovery_tag = record.recovery_tag,
                }
            else
                sphere_record_dropped = true
            end
        end
    end
    local sphere_tag = self.player_interact_sphere_tag
    local sphere_address = self.player_interact_sphere_address
    local sphere_owner_address = self.player_interact_sphere_owner_address
    if self.player_interact_sphere ~= nil
        and type(sphere_address) == "string"
        and type(sphere_tag) == "string"
        and type(sphere_owner_address) == "string"
    then
        local duplicate = false
        for _, record in ipairs(sphere_records) do
            duplicate = duplicate
                or (record.address == sphere_address
                    and record.owner_address == sphere_owner_address
                    and record.recovery_tag == sphere_tag)
        end
        if not duplicate then
            sphere_records[#sphere_records + 1] = {
                address = sphere_address,
                owner_address = sphere_owner_address,
                recovery_tag = sphere_tag,
            }
        end
    end

    local current_detach_player = self.player_attached == true
        or retired_state == HelicopterService.STATES.BOARDING
        or retired_state == HelicopterService.STATES.MOUNTED
        or retired_state == HelicopterService.STATES.DISMOUNTING
    local current_restore_visibility = self.player_visual_owned == true
        or self.player_attached == true
    local current_release_shoot = self.mounted_player_shoot_blocked == true
        or self.mounted_player_shooter_address ~= nil
    local current_restore_camera =
        self.mounted_camera_framing_active == true
    local detach_player = (previous_is_table
            and previous_cleanup.detach_player == true)
        or current_detach_player
    local restore_player_visibility = (previous_is_table
            and previous_cleanup.restore_player_visibility == true)
        or current_restore_visibility
    local release_player_shoot_flag = (previous_is_table
            and previous_cleanup.release_player_shoot_flag == true)
        or current_release_shoot
    local restore_camera_offset = (previous_is_table
            and previous_cleanup.restore_camera_offset == true)
        or current_restore_camera
    local player_recovery_needed = detach_player
        or restore_player_visibility
        or release_player_shoot_flag
        or restore_camera_offset
    local expected_player_address = previous_is_table
        and previous_cleanup.expected_player_address or nil
    local expected_player_session_token = previous_is_table
        and previous_cleanup.expected_player_session_token or nil
    local expected_player_mount_token = previous_is_table
        and previous_cleanup.expected_player_mount_token or nil
    local expected_player_runtime_generation = previous_is_table
        and previous_cleanup.expected_player_runtime_generation or nil
    local expected_player_actor_generation = previous_is_table
        and previous_cleanup.expected_player_actor_generation or nil
    local expected_player_deployment_serial = previous_is_table
        and previous_cleanup.expected_player_deployment_serial or nil
    local player_identity_missing = previous_is_table
        and previous_cleanup.player_identity_missing == true or false
    local player_identity_conflict = previous_is_table
        and previous_cleanup.player_identity_conflict == true or false
    local session_player_address = nil
    local session_owner_token = nil
    local session_mount_token = nil
    local session_runtime_generation = nil
    local session_actor_generation = nil
    local session_deployment_serial = nil
    if type(self.mounted_session) == "table" then
        session_player_address = rawget(
            self.mounted_session,
            "player_address"
        )
        session_owner_token = rawget(
            self.mounted_session,
            "owner_session_token"
        )
        session_mount_token = rawget(self.mounted_session, "token")
        session_runtime_generation = rawget(
            self.mounted_session,
            "runtime_generation"
        )
        session_actor_generation = rawget(
            self.mounted_session,
            "actor_generation"
        )
        session_deployment_serial = rawget(
            self.mounted_session,
            "deployment_serial"
        )
    end
    local current_player_recovery_needed = current_detach_player
        or current_restore_visibility
        or current_release_shoot
        or current_restore_camera
    if current_player_recovery_needed then
        local current_session_token = self.session_token
        local session_identity_complete =
            type(session_player_address) == "string"
            and type(session_owner_token) == "string"
            and type(session_mount_token) == "string"
            and type(session_runtime_generation) == "number"
            and type(session_actor_generation) == "number"
            and type(session_deployment_serial) == "number"
        if not session_identity_complete then
            player_identity_missing = true
        elseif type(current_session_token) ~= "string"
            or session_owner_token ~= current_session_token
            or session_mount_token:sub(
                1,
                #session_owner_token + #":mount:"
            ) ~= session_owner_token .. ":mount:"
        then
            -- An internally consistent mounted_session is not sufficient: it
            -- must still belong to the exact helicopter session being retired.
            -- This comparison remains scalar-only inside the native pre-hook.
            player_identity_conflict = true
        elseif (type(expected_player_address) == "string"
                and expected_player_address ~= session_player_address)
            or (type(expected_player_session_token) == "string"
                and expected_player_session_token ~= session_owner_token)
            or (type(expected_player_mount_token) == "string"
                and expected_player_mount_token ~= session_mount_token)
            or (type(expected_player_runtime_generation) == "number"
                and expected_player_runtime_generation
                    ~= session_runtime_generation)
            or (type(expected_player_actor_generation) == "number"
                and expected_player_actor_generation
                    ~= session_actor_generation)
            or (type(expected_player_deployment_serial) == "number"
                and expected_player_deployment_serial
                    ~= session_deployment_serial)
        then
            player_identity_conflict = true
        else
            expected_player_address = session_player_address
            expected_player_session_token = session_owner_token
            expected_player_mount_token = session_mount_token
            expected_player_runtime_generation = session_runtime_generation
            expected_player_actor_generation = session_actor_generation
            expected_player_deployment_serial = session_deployment_serial
        end
    end
    if player_recovery_needed
        and (type(expected_player_address) ~= "string"
            or type(expected_player_session_token) ~= "string"
            or type(expected_player_mount_token) ~= "string"
            or type(expected_player_runtime_generation) ~= "number"
            or type(expected_player_actor_generation) ~= "number"
            or type(expected_player_deployment_serial) ~= "number")
    then
        player_identity_missing = true
    end
    self.recall_survivor_cleanup = {
        actor_generation = self.root.actor_generation,
        deployment_serial = self.root.deployment_serial,
        runtime_generation = self.root.runtime_generation,
        recovery_world_address = recovery_world_address,
        retirement_reason = reason or "zoe_recall_pre_hook",
        retirement_state = retired_state,
        detach_player = detach_player,
        expected_player_address = expected_player_address,
        expected_player_actor_generation =
            expected_player_actor_generation,
        expected_player_deployment_serial =
            expected_player_deployment_serial,
        expected_player_mount_token = expected_player_mount_token,
        expected_player_runtime_generation =
            expected_player_runtime_generation,
        expected_player_session_token = expected_player_session_token,
        player_identity_conflict = player_identity_conflict,
        player_identity_missing = player_identity_missing,
        release_player_shoot_flag = release_player_shoot_flag,
        restore_camera_offset = restore_camera_offset,
        restore_player_visibility = restore_player_visibility,
        sphere_cleanup_needed = #sphere_records > 0,
        sphere_identity_missing = (previous_is_table
                and previous_cleanup.sphere_identity_missing == true)
            or sphere_record_dropped
            or (self.player_interact_sphere ~= nil
                and #sphere_records == 0),
        sphere_records = sphere_records,
        proxy_cleanup_needed = #proxy_records > 0,
        proxy_identity_missing = (previous_is_table
                and previous_cleanup.proxy_identity_missing == true)
            or proxy_record_dropped
            or ((self.controller_actor ~= nil
                    or self.helicopter_actor ~= nil)
                and #proxy_records == 0),
        proxy_records = proxy_records,
        release_damage_hook = (previous_is_table
                and previous_cleanup.release_damage_hook == true)
            or
            self.mounted_damage_reaction_hook_installed == true,
    }
    self.recall_retirement_serial =
        (self.recall_retirement_serial or 0) + 1
    self.recall_survivor_cleanup.retirement_serial =
        self.recall_retirement_serial
    self.recalled_deployment_retired = true
    self.recall_action_retirement_pending = true

    local fire_context = self.mounted_machinegun_fire_callback_context
    if type(fire_context) == "table" then
        rawset(fire_context, "retired", true)
        rawset(fire_context, "component", nil)
    end
    local map_context = self.map_icon_local_restore_context
    if type(map_context) == "table" then
        rawset(map_context, "retired", true)
        rawset(map_context, "widget", nil)
    end
    local landing_assist = self.landing_assist_active
    if type(landing_assist) == "table" then
        rawset(landing_assist, "finished", true)
        rawset(landing_assist, "retired", true)
        rawset(landing_assist, "zoe", nil)
        rawset(landing_assist, "ai_component", nil)
        rawset(landing_assist, "restore_ai", nil)
    end
    self.landing_ai_restore_pending = nil
    local destroyed_visual = self.destroyed_visual_transaction
    if type(destroyed_visual) == "table" then
        rawset(destroyed_visual, "retired", true)
        rawset(destroyed_visual, "phase", "RETIRED")
    end
    self.destroyed_visual_transaction = nil
    for _, visual_context in pairs(
        self.character_visual_restore_contexts or {}
    ) do
        if type(visual_context) == "table" then
            rawset(visual_context, "retired", true)
            rawset(visual_context, "snapshot", nil)
        end
    end
    self.character_visual_restore_contexts = {}

    self.component_class_cache = {}
    self.proxy_class = nil
    self.proxy_class_generation = nil
    self.proxy_preload_attempt_generation = nil
    self.controller_actor = nil
    self.helicopter_actor = nil
    self.helicopter_visual = nil
    self.helicopter_skeletal_mesh = nil
    self.helicopter_animation = nil
    self.helicopter_body_material = nil
    self.zoe_helicopter_body_texture = nil
    self.session_token = nil
    self.proxy_recovery_tag = nil
    self.proxy_world_address = nil
    self.proxy_player_address = nil
    self.proxy_runtime_generation = nil
    self.proxy_actor_generation = nil
    self.proxy_deployment_serial = nil
    self.clearance_repositioned = false

    self.zoe_camera_collision_snapshot = nil
    self.zoe_state_snapshot = nil
    self.zoe_shooter_snapshot = nil
    self.ride_target_override_lease = nil
    self.mounted_camera_booms = {}
    self.mounted_camera_framing_active = false
    self.player_visual_snapshot = nil
    self.player_visual_restore_snapshot = nil
    self.player_visual_owned = false
    self.zoe_visual_snapshot = nil
    self.zoe_visual_restore_snapshot = nil
    self.zoe_visual_owned = false
    self.mounted_zoe_mesh_tick_snapshot = nil
    self.mounted_partner_component_tick_snapshot = nil
    self.mounted_ai_action_component_tick_snapshot = nil
    self.mounted_damage_reaction_lease = nil
    self.visual_restore_blocked = false

    self.player = nil
    self.player_controller = nil
    self.player_interact_component = nil
    self.player_interact_sphere = nil
    self.player_interact_sphere_address = nil
    self.player_interact_sphere_tag = nil
    self.player_interact_sphere_owner_address = nil
    self.zoe_interact_component = nil
    self.zoe_interact_component_created = false
    self.zoe = nil
    self.player_parameter = nil
    self.zoe_parameter = nil
    self.static_parameter = nil
    self.movement = nil

    self.partner_component = nil
    self.partner_component_created = false
    self.partner_component_class = nil
    self.partner_component_class_generation = nil
    self.partner_component_deployment_active = nil
    self.partner_component_recovery_key = nil
    self.partner_component_retry_after = 0.0
    self.partner_component_retry_actor_generation = nil
    self.partner_component_retry_deployment_serial = nil
    self.root.helicopter.partner_component_retry_after = 0.0
    self.root.helicopter.partner_component_retry_reason = nil
    self.partner_component_verified = false
    self.partner_prepare_deployment_serial = nil
    self.partner_prepare_generation = nil
    self.partner_prepare_pending = false
    self.partner_prepare_scheduled_serial = nil
    self.partner_interaction_latched = false
    self.partner_hold_armed = false
    self.partner_hold_consumed = false
    self.partner_hold_cycle_active = false
    self.partner_toggle_ui_active = false
    self.pending_native_partner_request = nil

    self.gameplay_statics = nil
    self.kismet_system = nil
    self.pal_utility = nil
    self.pal_master_data_tables = nil
    self.pal_game_setting = nil
    self.ak_gameplay_statics = nil
    self.propeller_event = nil
    self.propeller_actor = nil
    self.propeller_playing_id = nil
    self.rider_component = nil
    self.ride_marker = nil
    self.ride_marker_created = false

    self.mounted_active_skill_slot = nil
    self.mounted_active_skill_slot_address = nil
    self.mounted_player_shooter = nil
    self.mounted_player_shooter_address = nil
    self.mounted_player_shoot_blocked = false
    self.mounted_player_shoot_leases = {}
    self.mounted_zoe_shooter = nil
    self.mounted_zoe_shooter_address = nil
    self.mounted_zoe_shoot_blocked = false
    self.mounted_zoe_shoot_leases = {}
    self.mounted_machinegun_component = nil
    self.mounted_machinegun_component_address = nil
    self.mounted_machinegun_component_created = false
    self.mounted_machinegun_fixed_damage = nil
    self.mounted_machinegun_class = nil
    self.machinegun_static_mesh = nil
    self.mounted_machinegun_aim_mesh = nil
    self.mounted_machinegun_aim_mesh_address = nil
    self.mounted_machinegun_aim_mesh_created = false
    self.mounted_machinegun_muzzle_socket_verified = false
    self.mounted_machinegun_muzzle_local_offset = nil
    self.mounted_machinegun_trigger_down = false
    self.mounted_machinegun_fire_loop_active = false
    self.mounted_machinegun_fire_loop_component_address = nil
    self.mounted_machinegun_fire_loop_session_token = nil
    self.mounted_machinegun_fire_loop_mount_serial = nil
    self.mounted_machinegun_fire_next_shot_at = nil
    self.mounted_machinegun_fire_callback_context = nil
    self.mounted_machinegun_direct_shot_consecutive_failures = 0
    self.mounted_machinegun_fire_fault_latched = false
    self.mounted_machinegun_fire_key_names = {}
    self.mounted_machinegun_fire_mapping_player_input_address = nil
    self.mounted_machinegun_fire_mapping_signature = nil
    self.mounted_machinegun_sound_events = {}
    self.mounted_machinegun_sound_actor = nil
    self.mounted_machinegun_sound_playing = false
    self.mounted_machinegun_sound_playing_id = nil
    self.rocket_projectile_class = nil
    self.rocket_weapon = nil
    self.bullet_creator = nil
    self.next_rocket_muzzle_index = 1
    self.pending_machinegun_shots = {}

    self.mounted_session = nil
    self.pending_boarding = nil
    self.native_ride_lost_since = nil
    self.native_ride_lifecycle_transition_depth = 0
    self.native_getoff_transaction = nil
    self.dismount_reason = nil
    self.dismount_next_state = nil
    self.dismount_attempts = 0
    self.dismount_blocked = false
    self.dismount_contained = false
    self.dismount_stale_retained = false
    self.dismount_deadline = 0.0
    self.next_dismount_retry_at = 0.0
    self.proxy_cleanup_pending = false
    self.proxy_cleanup_blocked = false
    self.proxy_cleanup_actor = nil
    self.proxy_cleanup_transaction = nil
    self.proxy_cleanup_attempts = 0
    self.proxy_cleanup_deadline = 0.0
    self.next_proxy_cleanup_at = 0.0
    self.proxy_cleanup_release_tick = 0
    self.proxy_spawn_in_progress_token = nil
    self.resummon_request = nil
    self.post_dismount_reboard_lease = nil
    self.landing_assist_active = nil
    self.landing_assist_serial = (self.landing_assist_serial or 0) + 1
    self.map_icon_local_restore_context = nil

    self.view_snapshot = nil
    self.zoe_movement_snapshot = nil
    self.ride_aim_speed_rate_snapshot = nil
    self.zoe_receive_damage_rate_snapshot = nil
    self.mounted_damage_mode = nil
    self.boarding_destination = nil
    self.boarding_weapon_wait_signature = nil
    self.passengers_hidden_at = nil
    self.player_attached = false
    self.zoe_attached = false
    self.last_mounted_interact_dispatch_target = nil
    self.mounted_interact_cycle = nil
    self.mounted_interact_dispatch_active = false
    self.mounted_native_interact_seen = false
    self.mounted_interact_cleared_flags = nil
    self.mounted_player_name = nil
    self.input_keys = {}
    self.mounted_control_signature = nil
    self.pawn_heading_sync = nil
    self.context_actor_generation = nil
    self.context_deployment_serial = nil
    self.last_distance = nil
    self.last_progress_at = nil
    self.approach_started_at = nil
    self.return_started_at = nil
    self.last_tick_clock = nil
    self.tick_driver = "retirement_pending"
    self.state = HelicopterService.STATES.ABSENT

    if type(helicopter) == "table" then
        helicopter.active = false
        helicopter.state = HelicopterService.STATES.ABSENT
        helicopter.controller_address = nil
        helicopter.helicopter_address = nil
        helicopter.proxy_address = nil
        helicopter.proxy_recovery_tag = nil
        helicopter.proxy_world_address = nil
        helicopter.proxy_player_address = nil
        helicopter.proxy_runtime_generation = nil
        helicopter.proxy_actor_generation = nil
        helicopter.proxy_deployment_serial = nil
        helicopter.partner_skill_ready = false
        helicopter.partner_component_prepared = false
        helicopter.partner_component_prepare_pending = false
        helicopter.partner_component_tick_isolated = false
        helicopter.ai_action_component_tick_isolated = false
        helicopter.partner_skill_active = false
        helicopter.partner_skill_player_trigger = false
        helicopter.partner_skill_toggle = false
        helicopter.partner_skill_can_exec = false
        helicopter.partner_skill_can_exec_coop = false
        helicopter.mounted_combat_context_ready = false
        helicopter.active_skill_slot_address = nil
        helicopter.mounted_player_shooter_address = nil
        helicopter.mounted_zoe_shooter_address = nil
        helicopter.machinegun_muzzle_socket_verified = false
        helicopter.mounted_machinegun_fire_loop_active = false
        helicopter.mounted_machinegun_sound_playing = false
        helicopter.propeller_playing_id = nil
        helicopter.rocket_pending_shots = 0
        helicopter.native_partner_request_pending = false
        helicopter.tick_driver = "retirement_pending"
        helicopter.last_reason = reason or "zoe_recall_pre_hook"
        helicopter.recall_retirement_serial =
            self.recall_retirement_serial
    end
    return true
end

function HelicopterService:cancel_recalled_deployment_actions()
    if self.recall_action_retirement_pending ~= true then
        return false
    end
    self.recall_action_retirement_pending = false
    self.actions:cancel(PARTNER_PREPARE_KEY, "zoe_recall_retired")
    self.actions:cancel(MACHINEGUN_FIRE_KEY, "zoe_recall_retired")
    self.actions:cancel(DESTROY_FINISH_KEY, "zoe_recall_retired")
    self.actions:cancel(PLAYER_VISUAL_RESTORE_KEY, "zoe_recall_retired")
    self.actions:cancel(ZOE_VISUAL_RESTORE_KEY, "zoe_recall_retired")
    self.actions:cancel("zsf_map_icon_local_restore", "zoe_recall_retired")
    self.actions:cancel(
        RECALL_SURVIVOR_RECOVERY_KEY,
        "zoe_recall_retired"
    )
    self.actions:cancel(TICK_KEY, "zoe_recall_retired")
    self.tick_driver = "dormant"
    self.root.helicopter.tick_driver = "dormant"
    return true
end

-- Terminal recall uncertainty is scoped to the positively identified UWorld,
-- not merely this Lua service instance. The table stores scalars only so a
-- runtime/service recreation cannot forget an unverified live proxy while no
-- recalled UObject wrapper is kept reachable.
function HelicopterService:latch_recall_recovery_fault(reason, cleanup)
    local already_latched = self.recall_recovery_fault_latched == true
    local fault_reason = already_latched
        and self.recall_recovery_fault_reason
        or reason or "recall_survivor_unknown"
    local world_addresses = {}
    local seen_world_addresses = {}
    local function add_world_address(address)
        if type(address) == "string"
            and address ~= ""
            and seen_world_addresses[address] ~= true
        then
            seen_world_addresses[address] = true
            world_addresses[#world_addresses + 1] = address
        end
    end
    if type(cleanup) == "table" then
        add_world_address(cleanup.recovery_world_address)
        for _, record in ipairs(cleanup.proxy_records or {}) do
            if type(record) == "table" then
                add_world_address(record.world_address)
            end
        end
    end
    add_world_address(self.proxy_world_address)
    local faults = recall_world_faults()
    for _, world_address in ipairs(world_addresses) do
        faults[world_address] = {
            reason = fault_reason,
            runtime_generation = self.root.runtime_generation,
            world_address = world_address,
        }
    end
    if self.recall_recovery_fault_world_address == nil then
        self.recall_recovery_fault_world_address = world_addresses[1]
    end
    self.root.helicopter.recall_recovery_fault_world_address =
        self.recall_recovery_fault_world_address
    if already_latched then
        self.root.helicopter.recall_recovery_fault_latched = true
        self.root.helicopter.recall_recovery_fault_reason = fault_reason
        self.root.helicopter.partner_skill_ready = false
        return false
    end
    self.recall_recovery_fault_latched = true
    self.recall_recovery_fault_reason = fault_reason
    self.resummon_request = nil
    local helicopter = self.root.helicopter
    helicopter.recall_recovery_fault_latched = true
    helicopter.recall_recovery_fault_reason = fault_reason
    helicopter.recall_recovery_fault_latches =
        (helicopter.recall_recovery_fault_latches or 0) + 1
    helicopter.partner_skill_ready = false
    helicopter.partner_skill_active = false
    helicopter.partner_skill_can_exec = false
    helicopter.partner_skill_can_exec_coop = false
    helicopter.last_reason = "helicopter_recall_recovery_fault_latched"
    self.logger:emit("ERROR", "helicopter_recall_recovery_fault_latched", {
        actor_generation = type(cleanup) == "table"
            and cleanup.actor_generation or "unavailable",
        attempts = type(cleanup) == "table"
            and cleanup.attempts or 0,
        deployment_serial = type(cleanup) == "table"
            and cleanup.deployment_serial or "unavailable",
        reason = fault_reason,
        retirement_serial = type(cleanup) == "table"
            and cleanup.retirement_serial or "unavailable",
        runtime_generation = self.root.runtime_generation,
        world_address = self.recall_recovery_fault_world_address
            or "unavailable",
    })
    return true
end

-- Revalidate a world-scoped terminal latch using a fresh local-player-zero
-- lookup. A cached player is never sufficient to clear a latch. A latch is
-- released only when that lookup positively identifies a different UWorld
-- which has no terminal recall fault of its own.
function HelicopterService:sync_recall_recovery_world_fault()
    local faults = recall_world_faults()
    if self.recall_recovery_fault_latched ~= true
        and next(faults) == nil
    then
        -- The normal healthy path pays no UObject lookup cost.
        return false, nil
    end
    local _, _, evidence = self:fresh_local_player_for_recall_recovery()
    local world_address = type(evidence) == "table"
        and evidence.world_address or nil
    if type(world_address) ~= "string" then
        if self.recall_recovery_fault_latched == true then
            return true, nil
        end
        -- With a persisted terminal fault somewhere in the process, failure
        -- to identify the current local UWorld is not permission to assume it
        -- is a different clean world. This is a transient fail-closed gate;
        -- the next call retries fresh evidence without creating a broad latch.
        return next(faults) ~= nil, nil
    end
    local persisted = faults[world_address]
    if type(persisted) == "table" then
        if self.recall_recovery_fault_latched == true
            and type(self.recall_recovery_fault_world_address) == "string"
            and self.recall_recovery_fault_world_address ~= world_address
        then
            self.recall_recovery_fault_latched = false
            self.recall_recovery_fault_reason = nil
            self.recall_recovery_fault_world_address = nil
        end
        self:latch_recall_recovery_fault(
            type(persisted.reason) == "string"
                and persisted.reason or "persisted_world_recall_fault",
            {
                recovery_world_address = world_address,
                runtime_generation = self.root.runtime_generation,
            }
        )
        return true, world_address
    end
    if self.recall_recovery_fault_latched == true
        and type(self.recall_recovery_fault_world_address) == "string"
        and self.recall_recovery_fault_world_address ~= world_address
    then
        -- Fresh local-player-zero evidence proves the old UWorld is no longer
        -- current for this service. Retire its scalar process entry as part of
        -- the same transition so stale pointer-text cannot accumulate or later
        -- collide with an unrelated UWorld allocation.
        faults[self.recall_recovery_fault_world_address] = nil
        self.recall_recovery_fault_latched = false
        self.recall_recovery_fault_reason = nil
        self.recall_recovery_fault_world_address = nil
        local helicopter = self.root.helicopter
        helicopter.recall_recovery_fault_latched = false
        helicopter.recall_recovery_fault_reason = nil
        helicopter.recall_recovery_fault_world_address = nil
    end
    return self.recall_recovery_fault_latched == true, world_address
end

function HelicopterService:next_recall_survivor_recovery_delay()
    local cleanup = self.recall_survivor_cleanup
    if type(cleanup) ~= "table" then
        return nil
    end
    local attempts = tonumber(cleanup.attempts) or 0
    local delay = RECALL_SURVIVOR_RECOVERY_BACKOFF_MS[attempts]
    if delay ~= nil then
        return delay
    end
    for _, record in ipairs(cleanup.proxy_records or {}) do
        if type(record) == "table"
            and record.phase == "VERIFY_ABSENT"
            and tonumber(record.verify_after_attempt) == attempts
        then
            -- A proxy first discovered at the end of the ordinary two-second
            -- window still receives exactly one later absence query.
            return 100
        end
    end
    return nil
end

-- The native pre-hook deliberately retained only scalar cleanup intent. This
-- deferred path runs from LifecycleDispatcher's 0 ms game-thread action and
-- reacquires the local player and live proxy through the current world. It
-- never consults a wrapper retired by retire_recalled_deployment().
function HelicopterService:schedule_recalled_survivor_recovery(delay_ms)
    if type(self.recall_survivor_cleanup) ~= "table" then
        return Result.ok(
            false,
            "recall_survivor_recovery_not_pending",
            "helicopter_recall_recovery"
        )
    end
    local retirement_serial = self.recall_retirement_serial or 0
    local token = self.root:make_runtime_token(self.root:next_action_id())
    local scheduled = self.actions:schedule(
        RECALL_SURVIVOR_RECOVERY_KEY,
        tonumber(delay_ms) or 0,
        token,
        function()
            if self.recall_retirement_serial ~= retirement_serial then
                return Result.ok(
                    false,
                    "recall_survivor_recovery_deployment_retired",
                    "helicopter_recall_recovery"
                )
            end
            local recovered = self:recover_recalled_survivors()
            if type(self.recall_survivor_cleanup) == "table" then
                local retry_delay =
                    self:next_recall_survivor_recovery_delay()
                if retry_delay ~= nil then
                    self:schedule_recalled_survivor_recovery(retry_delay)
                else
                    local cleanup = self.recall_survivor_cleanup
                    self:latch_recall_recovery_fault(
                        "retry_schedule_exhausted",
                        cleanup
                    )
                    self.recall_survivor_cleanup = nil
                end
            end
            return Result.ok(
                recovered,
                recovered and "recall_survivor_recovery_complete"
                    or "recall_survivor_recovery_pending",
                "helicopter_recall_recovery"
            )
        end
    )
    if not scheduled.ok or scheduled.value == false then
        local cleanup = self.recall_survivor_cleanup
        self:latch_recall_recovery_fault(
            "recovery_schedule_failed",
            cleanup
        )
        self.recall_survivor_cleanup = nil
    end
    return scheduled
end

function HelicopterService:fresh_local_player_for_recall_recovery()
    local seed_found = self.ue:find_first("PalPlayerCharacter")
    if not seed_found.ok or not self:is_valid(seed_found.value) then
        return nil, nil, nil
    end
    local seed = unwrap(seed_found.value)
    local function world_address(actor)
        local read, world = pcall(function()
            return unwrap(actor:GetWorld())
        end)
        if not read or not self:is_valid(world) then
            return nil
        end
        return self:address(world)
    end
    local seed_world_address = world_address(seed)
    if type(seed_world_address) ~= "string" then
        return nil, nil, nil
    end
    local statics_found = self.ue:static_find(GAMEPLAY_STATICS_DEFAULT)
    local statics = statics_found.ok and statics_found.value or nil
    if not self:is_valid(statics) then
        return nil, nil, nil
    end
    -- The first UObject is only a same-world seed. GameplayStatics index 0 is
    -- the engine's local pawn on a client/listen host, so no global player
    -- array (and no unrelated pending-kill wrapper) crosses into Lua.
    local queried, returned = pcall(function()
        return statics:GetPlayerCharacter(seed, 0)
    end)
    local player = queried and unwrap(returned) or nil
    if not self:is_valid(player) then
        return nil, nil, nil
    end
    local player_address = self:address(player)
    local player_world_address = world_address(player)
    if type(player_address) ~= "string"
        or type(player_world_address) ~= "string"
        or player_world_address ~= seed_world_address
    then
        return nil, nil, nil
    end
    local controller = nil
    pcall(function()
        controller = unwrap(player:GetController())
    end)
    if not self:is_valid(controller) then
        pcall(function()
            controller = unwrap(player.Controller)
        end)
    end
    if not self:is_local_authority(player, controller) then
        return nil, nil, nil
    end
    return player, controller, {
        player_address = player_address,
        world_address = player_world_address,
    }
end

function HelicopterService:recover_recalled_player_sphere(record, player)
    if type(record) ~= "table"
        or type(record.address) ~= "string"
        or type(record.owner_address) ~= "string"
        or type(record.recovery_tag) ~= "string"
        or not self:is_valid(player)
        or self:address(player) ~= record.owner_address
    then
        return false
    end
    local sphere_class = self:get_component_class(SPHERE_COMPONENT_CLASS)
    local tag = self.ue:fname(record.recovery_tag)
    if not self:is_valid(sphere_class) or not tag.ok then
        return false
    end
    local components = {}
    local queried, returned = pcall(function()
        return player:GetComponentsByTag(
            sphere_class,
            tag.value
        )
    end)
    returned = queried and unwrap(returned) or nil
    local collection_readable = false
    if type(returned) == "table"
        and type(returned.ForEach) ~= "function"
    then
        components = returned
        collection_readable = true
    elseif returned ~= nil then
        collection_readable = pcall(function()
            returned:ForEach(function(_, element)
                components[#components + 1] = unwrap(element)
            end)
        end)
    end
    if not queried or not collection_readable then
        return false
    end
    local matching_count = 0
    for _, component in ipairs(components) do
        component = unwrap(component)
        if self:is_valid(component)
            and self:address(component) == record.address
        then
            local tag_ok, owns_tag = pcall(function()
                return component:ComponentHasTag(tag.value)
            end)
            if tag_ok and unwrap(owns_tag) == true then
                matching_count = matching_count + 1
                pcall(function()
                    component:K2_DetachFromComponent(1, 1, 1, false)
                end)
                -- One-way boundary: never validate or read component again.
                return pcall(function()
                    component:K2_DestroyComponent(component)
                end) == true
            end
        end
    end
    -- An empty exact-tag query means owner teardown already consumed it. A
    -- non-empty query with another address is an identity mismatch.
    return matching_count == 0 and #components == 0
end

function HelicopterService:recover_recalled_player_shoot_flag(player)
    local shooters = self:get_components(player, SHOOTER_COMPONENT_CLASS)
    local restored = 0
    for _, shooter in ipairs(shooters) do
        local changed = self:write_mounted_player_shoot_flag(shooter, false)
        if changed.ok then
            restored = restored + 1
        end
    end
    return restored > 0
end

function HelicopterService:recover_recalled_camera_offset(player, _controller)
    local flag = self.ue:fname(MOUNTED_CAMERA_FLAG)
    if not flag.ok then
        return false
    end
    local actors = { player }
    local seen = {}
    local restored = 0
    for _, actor in ipairs(actors) do
        for _, boom in ipairs(
            self:get_components(actor, SHOOTER_SPRING_ARM_COMPONENT_CLASS)
        ) do
            local address = self:is_valid(boom) and self:address(boom) or nil
            if address ~= nil and seen[address] ~= true then
                seen[address] = true
                local ok = pcall(function()
                    boom:UnregisterAdditionalOffset(flag.value)
                    boom:ResetCameraInterp()
                end)
                if ok then
                    restored = restored + 1
                end
            end
        end
    end
    return restored > 0
end

function HelicopterService:proxy_recovery_world_contract_current(
    proxy_record,
    player,
    world_evidence
)
    local identity_key = proxy_recovery_identity_key(proxy_record)
    if identity_key == nil
        or type(world_evidence) ~= "table"
        or type(world_evidence.player_address) ~= "string"
        or type(world_evidence.world_address) ~= "string"
        or proxy_record.runtime_generation ~= self.root.runtime_generation
        or proxy_record.player_address ~= world_evidence.player_address
        or proxy_record.world_address ~= world_evidence.world_address
        or not self:is_valid(player)
        or self:address(player) ~= proxy_record.player_address
    then
        return false, nil
    end
    return true, identity_key
end

function HelicopterService:recover_recalled_proxy(
    proxy_record,
    player,
    world_evidence
)
    if type(proxy_record) ~= "table" then
        return false
    end
    local contract_current, identity_key =
        self:proxy_recovery_world_contract_current(
            proxy_record,
            player,
            world_evidence
        )
    if not contract_current then
        proxy_record.last_query_state = "WORLD_OR_IDENTITY_UNKNOWN"
        return false
    end
    local recovery_tag = self.ue:fname(proxy_record.recovery_tag)
    if not recovery_tag.ok then
        proxy_record.last_query_state = "TAG_BINDING_UNKNOWN"
        return false
    end
    local statics_found = self.ue:static_find(GAMEPLAY_STATICS_DEFAULT)
    local statics = statics_found.ok and statics_found.value or nil
    if not self:is_valid(statics) then
        proxy_record.last_query_state = "STATICS_UNKNOWN"
        return false
    end
    local actors = {}
    -- The engine performs the exact tag filter in the positively identified
    -- UWorld. No class-wide proxy population, and therefore no unrelated
    -- pending-kill wrapper, is ever enumerated by Lua.
    local queried, returned = pcall(function()
        return statics:GetAllActorsWithTag(
            player,
            recovery_tag.value,
            actors
        )
    end)
    returned = queried and unwrap(returned) or nil
    if type(returned) == "table" and #returned > 0 then
        actors = returned
    end
    if not queried or type(actors) ~= "table" then
        proxy_record.last_query_state = "QUERY_UNKNOWN"
        return false
    end
    if #actors == 0 then
        -- A silent/unsupported out-array binding is indistinguishable from an
        -- empty world until this same recovery first observed the exact live
        -- address/tag/token in the same player/world/session contract. Only a
        -- later callback after DestroyActor may consume that proof.
        local boundary_state = proxy_record.destroy_boundary_state
        local boundary_crossed = boundary_state == "DISPATCHED"
            or boundary_state == "AMBIGUOUS"
            or boundary_state == "ALREADY_GONE"
        if proxy_record.phase == "VERIFY_ABSENT"
            and proxy_record.query_contract_verified == true
            and proxy_record.verified_identity_key == identity_key
            and proxy_record.destroy_identity_verified == true
            and boundary_crossed
        then
            proxy_record.last_query_state = "ABSENT_VERIFIED"
            return true
        end
        proxy_record.last_query_state = "EMPTY_UNVERIFIED"
        return false
    end
    if proxy_record.phase == "VERIFY_ABSENT" then
        -- The exact query may transiently return the just-destroyed actor's
        -- pending-kill wrapper. Never validate, address or otherwise touch an
        -- element after the one-way destroy boundary. A non-empty engine-side
        -- tag result does prove that this out-array binding works, so a later
        -- empty result can verify absence without inspecting the wrapper.
        if proxy_record.destroy_identity_verified == true then
            proxy_record.query_contract_verified = true
            proxy_record.verified_identity_key = identity_key
        end
        proxy_record.last_query_state = "PRESENT_AFTER_DESTROY"
        return false
    end
    if #actors ~= 1 then
        proxy_record.last_query_state = "AMBIGUOUS_TAG_RESULT"
        return false
    end
    local actor = unwrap(actors[1])
    if not self:is_valid(actor)
        or self:address(actor) ~= proxy_record.address
    then
        proxy_record.last_query_state = "ADDRESS_UNKNOWN"
        return false
    end
    local token_ok, session_token = pcall(function()
        return actor.SessionToken
    end)
    local tag_ok, owns_tag = pcall(function()
        return actor:ActorHasTag(recovery_tag.value)
    end)
    if not token_ok
        or reflected_value_text(session_token) ~= proxy_record.session_token
        or not tag_ok
        or unwrap(owns_tag) ~= true
    then
        proxy_record.last_query_state = "SESSION_IDENTITY_UNKNOWN"
        return false
    end
    proxy_record.query_contract_verified = true
    proxy_record.verified_identity_key = identity_key
    proxy_record.destroy_identity_verified = true
    pcall(function() actor.TargetActor = nil end)
    pcall(function() actor.MotionSourceActor = nil end)
    pcall(function() actor:SetActorHiddenInGame(true) end)
    pcall(function() actor:SetActorEnableCollision(false) end)
    pcall(function() actor:SetActorTickEnabled(false) end)
    pcall(function() actor:K2_DetachFromActor(1, 1, 1) end)
    proxy_record.phase = "VERIFY_ABSENT"
    local cleanup = self.recall_survivor_cleanup
    proxy_record.verify_after_attempt = type(cleanup) == "table"
        and (tonumber(cleanup.attempts) or 0) or 0
    -- Use the same one-way dispatch boundary as ordinary session cleanup.
    -- ALREADY_GONE, DISPATCHED and AMBIGUOUS all consume this Lua alias; none
    -- permits a retry or a post-dispatch wrapper read.
    local destroy_state, attempted = self:destroy_actor(actor)
    actor = nil
    proxy_record.destroy_boundary_state = destroy_state
    proxy_record.destroy_dispatches =
        (tonumber(proxy_record.destroy_dispatches) or 0)
        + (tonumber(attempted) or 0)
    if destroy_state == "DISPATCHED" then
        proxy_record.last_query_state = "DESTROY_DISPATCHED"
    elseif destroy_state == "ALREADY_GONE" then
        proxy_record.last_query_state = "DESTROY_ALREADY_GONE"
    else
        proxy_record.last_query_state = "DESTROY_DISPATCH_AMBIGUOUS"
    end
    return false
end

function HelicopterService:recover_recalled_survivors()
    local cleanup = self.recall_survivor_cleanup
    if type(cleanup) ~= "table" then
        return true
    end
    local helicopter = self.root.helicopter
    cleanup.attempts = (cleanup.attempts or 0) + 1
    helicopter.recall_survivor_recovery_attempts =
        (helicopter.recall_survivor_recovery_attempts or 0) + 1
    local identity_current = cleanup.runtime_generation
            == self.root.runtime_generation
        and cleanup.retirement_serial == self.recall_retirement_serial
    if not identity_current then
        self.recall_survivor_cleanup = nil
        helicopter.recall_survivor_recovery_failures =
            (helicopter.recall_survivor_recovery_failures or 0) + 1
        return false
    end

    if cleanup.release_damage_hook == true then
        self:release_mounted_damage_reaction_hook(
            "zoe_recall_survivor_recovery"
        )
        cleanup.release_damage_hook = false
    end
    local needs_world_context = cleanup.detach_player == true
        or cleanup.restore_player_visibility == true
        or cleanup.release_player_shoot_flag == true
        or cleanup.restore_camera_offset == true
        or cleanup.sphere_cleanup_needed == true
        or cleanup.proxy_cleanup_needed == true
    local player, controller, world_evidence = nil, nil, nil
    if needs_world_context then
        player, controller, world_evidence =
            self:fresh_local_player_for_recall_recovery()
    end
    local fresh_world_address = type(world_evidence) == "table"
        and world_evidence.world_address or nil
    if type(fresh_world_address) == "string" then
        if cleanup.recovery_world_address == nil then
            cleanup.recovery_world_address = fresh_world_address
        elseif cleanup.recovery_world_address ~= fresh_world_address then
            cleanup.recovery_world_conflict = true
        end
    end
    local fresh_player_address = type(world_evidence) == "table"
        and world_evidence.player_address or nil
    local player_mutation_needed = cleanup.detach_player == true
        or cleanup.restore_player_visibility == true
        or cleanup.release_player_shoot_flag == true
        or cleanup.restore_camera_offset == true
    local expected_mount_prefix =
        type(cleanup.expected_player_session_token) == "string"
        and cleanup.expected_player_session_token .. ":mount:" or nil
    local player_scalar_identity_current =
        type(cleanup.expected_player_address) == "string"
        and type(cleanup.expected_player_session_token) == "string"
        and type(cleanup.expected_player_mount_token) == "string"
        and type(cleanup.expected_player_runtime_generation) == "number"
        and type(cleanup.expected_player_actor_generation) == "number"
        and type(cleanup.expected_player_deployment_serial) == "number"
        and cleanup.expected_player_runtime_generation
            == self.root.runtime_generation
        and cleanup.expected_player_mount_token:sub(
            1,
            #expected_mount_prefix
        ) == expected_mount_prefix
    local player_identity_current = not player_mutation_needed
        or (player_scalar_identity_current
            and cleanup.player_identity_missing ~= true
            and cleanup.player_identity_conflict ~= true
            and fresh_player_address == cleanup.expected_player_address)
    if player ~= nil
        and player_mutation_needed
        and not player_identity_current
        and cleanup.player_identity_reported ~= true
    then
        cleanup.player_identity_reported = true
        helicopter.recall_player_identity_mismatches =
            (helicopter.recall_player_identity_mismatches or 0) + 1
    end
    local detached = cleanup.detach_player ~= true
    local visible = cleanup.restore_player_visibility ~= true
    local shoot_flag = cleanup.release_player_shoot_flag ~= true
    local camera = cleanup.restore_camera_offset ~= true
    local sphere = cleanup.sphere_cleanup_needed ~= true
    local proxy = cleanup.proxy_cleanup_needed ~= true
    local proxy_query_state = "not_pending"
    if player ~= nil and player_identity_current then
        if cleanup.detach_player == true then
            detached = pcall(function()
                player:K2_DetachFromActor(1, 1, 1)
            end) == true
            if detached then cleanup.detach_player = false end
        end
        if cleanup.restore_player_visibility == true then
            visible = self:force_character_visible(player)
            if visible then cleanup.restore_player_visibility = false end
        end
        if cleanup.release_player_shoot_flag == true then
            shoot_flag = self:recover_recalled_player_shoot_flag(player)
            if shoot_flag then cleanup.release_player_shoot_flag = false end
        end
        if cleanup.restore_camera_offset == true then
            camera = self:recover_recalled_camera_offset(player, controller)
            if camera then cleanup.restore_camera_offset = false end
        end
    end
    if player ~= nil then
        if cleanup.sphere_cleanup_needed == true then
            sphere = true
            local remaining_sphere_records = {}
            for _, sphere_record in ipairs(cleanup.sphere_records or {}) do
                local sphere_recovered =
                    self:recover_recalled_player_sphere(
                        sphere_record,
                        player
                    )
                sphere = sphere and sphere_recovered
                if sphere_recovered then
                    helicopter.recall_player_sphere_recovery_successes =
                        (helicopter.recall_player_sphere_recovery_successes
                            or 0) + 1
                else
                    remaining_sphere_records[
                        #remaining_sphere_records + 1
                    ] = sphere_record
                end
            end
            cleanup.sphere_records = remaining_sphere_records
            cleanup.sphere_cleanup_needed = #remaining_sphere_records > 0
        end
        if cleanup.proxy_cleanup_needed == true then
            proxy = true
            local remaining_proxy_records = {}
            for _, proxy_record in ipairs(cleanup.proxy_records or {}) do
                local proxy_recovered = self:recover_recalled_proxy(
                    proxy_record,
                    player,
                    world_evidence
                )
                proxy_query_state = proxy_record.last_query_state
                    or "unknown"
                proxy = proxy and proxy_recovered
                if proxy_recovered then
                    helicopter.recall_proxy_recovery_successes =
                        (helicopter.recall_proxy_recovery_successes or 0) + 1
                    helicopter.recall_proxy_absence_verifications =
                        (helicopter.recall_proxy_absence_verifications or 0) + 1
                else
                    local previous_dispatches = tonumber(
                        proxy_record.counted_destroy_dispatches
                    ) or 0
                    local current_dispatches = tonumber(
                        proxy_record.destroy_dispatches
                    ) or 0
                    if current_dispatches > previous_dispatches then
                        helicopter.recall_proxy_destroy_dispatches =
                            (helicopter.recall_proxy_destroy_dispatches or 0)
                            + (current_dispatches - previous_dispatches)
                        proxy_record.counted_destroy_dispatches =
                            current_dispatches
                    end
                    remaining_proxy_records[#remaining_proxy_records + 1] =
                        proxy_record
                end
            end
            cleanup.proxy_records = remaining_proxy_records
            cleanup.proxy_cleanup_needed = #remaining_proxy_records > 0
        end
    end
    if cleanup.sphere_identity_missing == true
        and cleanup.sphere_identity_reported ~= true
    then
        -- A sphere created before ownership tags existed cannot be
        -- distinguished from another mod's generic SphereComponent. Keep the
        -- fail-closed diagnostic, but every newly created sphere is tagged.
        cleanup.sphere_identity_reported = true
        helicopter.recall_player_sphere_orphans =
            (helicopter.recall_player_sphere_orphans or 0) + 1
    end
    local retry_pending = cleanup.detach_player == true
        or cleanup.restore_player_visibility == true
        or cleanup.release_player_shoot_flag == true
        or cleanup.restore_camera_offset == true
        or cleanup.sphere_cleanup_needed == true
        or cleanup.proxy_cleanup_needed == true
        or cleanup.proxy_identity_missing == true
        or cleanup.sphere_identity_missing == true
        or cleanup.recovery_world_conflict == true
    local post_destroy_verification_due = false
    for _, record in ipairs(cleanup.proxy_records or {}) do
        if type(record) == "table"
            and record.phase == "VERIFY_ABSENT"
            and tonumber(record.verify_after_attempt) == cleanup.attempts
        then
            post_destroy_verification_due = true
            break
        end
    end
    if retry_pending
        and (cleanup.attempts < RECALL_SURVIVOR_RECOVERY_ATTEMPT_LIMIT
            or post_destroy_verification_due)
    then
        helicopter.partner_skill_ready = false
        return false
    end

    self.recall_survivor_cleanup = nil
    local recovered = not retry_pending
        and cleanup.proxy_identity_missing ~= true
        and cleanup.sphere_identity_missing ~= true
        and cleanup.player_identity_missing ~= true
        and cleanup.player_identity_conflict ~= true
    local counter = recovered and "recall_survivor_recovery_successes"
        or "recall_survivor_recovery_failures"
    helicopter[counter] = (helicopter[counter] or 0) + 1
    if recovered
        and self.user_enabled == true
        and self.root.zoe.deployment_active == true
        and self.partner_component_verified == true
    then
        -- A rapid re-deploy may finish settled component preparation while the
        -- old proxy is still crossing its destroy fence. Restore the already
        -- verified scalar UI readiness once that fence closes.
        helicopter.partner_skill_ready = true
    elseif not recovered then
        local fault_reason = "survivor_cleanup_unknown"
        if cleanup.proxy_cleanup_needed == true
            or cleanup.proxy_identity_missing == true
        then
            fault_reason = "proxy_absence_unknown"
        elseif player_mutation_needed
            and not player_identity_current
        then
            fault_reason = "player_identity_unknown"
        elseif cleanup.sphere_cleanup_needed == true
            or cleanup.sphere_identity_missing == true
        then
            fault_reason = "player_sphere_absence_unknown"
        end
        self:latch_recall_recovery_fault(fault_reason, cleanup)
    end
    self.logger:emit(
        recovered and "INFO" or "WARN",
        "helicopter_recall_survivor_recovery",
        {
            attempts = cleanup.attempts,
            camera = camera,
            detached = detached,
            player_found = player ~= nil,
            player_sphere_orphaned =
                cleanup.sphere_identity_missing == true,
            player_identity_current = player_identity_current,
            proxy = proxy,
            proxy_identity_missing =
                cleanup.proxy_identity_missing == true,
            proxy_query_state = proxy_query_state,
            recall_fault_latched =
                self.recall_recovery_fault_latched == true,
            retry_exhausted = retry_pending,
            shoot_flag = shoot_flag,
            sphere = sphere,
            visible = visible,
        }
    )
    return recovered
end

function HelicopterService:is_native_ride_lifecycle_event(event)
    return self:is_native_ride_lifecycle_transition()
        or (type(event) == "table"
            and event.active == false
            and event.ownership_transition == true)
end

function HelicopterService:call_with_native_ride_lifecycle_transition(callback)
    local previous_depth =
        type(self.native_ride_lifecycle_transition_depth) == "number"
        and self.native_ride_lifecycle_transition_depth or 0
    self.native_ride_lifecycle_transition_depth = previous_depth + 1
    local returned = table.pack(pcall(callback))
    -- pcall is the finally boundary: even a reflected dispatch error cannot
    -- leave later, genuine recalls misclassified as native Ride bookkeeping.
    self.native_ride_lifecycle_transition_depth = previous_depth
    return table.unpack(returned, 1, returned.n)
end

function HelicopterService:record_partner_lifecycle_intent(active, event)
    if type(active) ~= "boolean" then
        return false
    end
    if active == false and self:is_native_ride_lifecycle_event(event) then
        return true
    end
    self.partner_lifecycle_serial = (self.partner_lifecycle_serial or 0) + 1
    self.partner_prepare_generation = self.root.actor_generation or 0
    self.partner_prepare_deployment_serial = self.root.deployment_serial or 0
    self.partner_prepare_pending = active == true
    self.partner_prepare_scheduled_serial = nil
    self.root.helicopter.partner_component_prepare_pending = active == true
    self.root.helicopter.partner_lifecycle_serial = self.partner_lifecycle_serial
    if active == true then
        -- A new deployment may reuse the service object, but never any retired
        -- wrapper or callback serial from the preceding actor lifetime.
        self.recalled_deployment_retired = false
    end
    return true
end

function HelicopterService:partner_preparation_current(
    serial,
    actor_generation,
    deployment_serial
)
    return self.active == true
        and self.user_enabled == true
        and self.root.map_loading ~= true
        and self.partner_prepare_pending == true
        and self.partner_lifecycle_serial == serial
        and (self.root.actor_generation or 0) == actor_generation
        and (self.root.deployment_serial or 0) == deployment_serial
        and type(self.root.zoe) == "table"
        and self.root.zoe.deployment_active == true
end

function HelicopterService:owns_partner_preparation(
    serial,
    actor_generation,
    deployment_serial
)
    return self.partner_prepare_pending == true
        and self.partner_lifecycle_serial == serial
        and self.partner_prepare_generation == actor_generation
        and self.partner_prepare_deployment_serial == deployment_serial
end

function HelicopterService:release_partner_preparation(
    serial,
    actor_generation,
    deployment_serial,
    reason
)
    if not self:owns_partner_preparation(
        serial,
        actor_generation,
        deployment_serial
    ) then
        return false
    end
    if self.partner_prepare_scheduled_serial == serial then
        self.partner_prepare_scheduled_serial = nil
    end
    self.partner_prepare_pending = false
    self.root.helicopter.partner_component_prepare_pending = false
    self.logger:emit("INFO", "helicopter_partner_preparation_released", {
        actor_generation = actor_generation,
        deployment_serial = deployment_serial,
        reason = reason or "completed",
        serial = serial,
    })
    return true
end

function HelicopterService:retire_stale_partner_preparation(reason)
    if self.partner_prepare_pending ~= true then
        return false
    end
    local serial = self.partner_lifecycle_serial or 0
    local actor_generation = self.partner_prepare_generation
    local deployment_serial = self.partner_prepare_deployment_serial
    if actor_generation == (self.root.actor_generation or 0)
        and deployment_serial == (self.root.deployment_serial or 0)
    then
        return false
    end
    self.actions:cancel(
        PARTNER_PREPARE_KEY,
        reason or "partner_preparation_stale"
    )
    local released = self:release_partner_preparation(
        serial,
        actor_generation,
        deployment_serial,
        reason or "partner_preparation_stale"
    )
    if released then
        self:wake_tick_driver("partner_preparation_stale_released")
    end
    return released
end

function HelicopterService:schedule_partner_preparation(reason)
    if not self.active or self.user_enabled ~= true
        or self.root.map_loading == true
        or self.partner_prepare_pending ~= true
    then
        return Result.ok(
            false,
            "partner_preparation_not_scheduled",
            "partner_component"
        )
    end
    local serial = self.partner_lifecycle_serial or 0
    if self.partner_prepare_scheduled_serial == serial then
        return Result.ok(
            false,
            "partner_preparation_already_scheduled",
            "partner_component"
        )
    end
    local actor_generation = self.partner_prepare_generation
        or self.root.actor_generation or 0
    local deployment_serial = self.partner_prepare_deployment_serial
        or self.root.deployment_serial or 0
    local token = self.root:make_actor_token(self.root:next_action_id())
    local scheduled = self.actions:schedule(
        PARTNER_PREPARE_KEY,
        PARTNER_PREPARE_DELAY_MS,
        token,
        function()
            if not self:partner_preparation_current(
                serial,
                actor_generation,
                deployment_serial
            ) then
                local released = self:release_partner_preparation(
                    serial,
                    actor_generation,
                    deployment_serial,
                    "partner_preparation_retired"
                )
                if released then
                    self:wake_tick_driver(
                        "partner_preparation_retired_released"
                    )
                end
                return Result.ok(
                    false,
                    "partner_preparation_retired",
                    "partner_component"
                )
            end
            local context = self.root.observation_context
            if type(context) ~= "table" then
                self:release_partner_preparation(
                    serial,
                    actor_generation,
                    deployment_serial,
                    "partner_preparation_context_unavailable"
                )
                self:wake_tick_driver(
                    "partner_preparation_context_retry"
                )
                return Result.ok(
                    false,
                    "partner_preparation_context_unavailable",
                    "partner_component"
                )
            end
            local guarded = Result.call(
                "partner_component_prepare_callback",
                function()
                    return self:ensure_partner_component(context)
                end
            )
            local prepared = guarded.ok and guarded.value or Result.err(
                "partner_component_prepare_threw",
                guarded.message or guarded.code,
                "partner_component"
            )
            if type(prepared) ~= "table"
                or type(prepared.ok) ~= "boolean"
            then
                prepared = Result.err(
                    "partner_component_prepare_invalid_result",
                    "ensure_partner_component returned no Result",
                    "partner_component"
                )
            end
            local release_reason = prepared.ok and prepared.value ~= false
                and "partner_component_prepared"
                or "partner_component_prepare_retry"
            self:release_partner_preparation(
                serial,
                actor_generation,
                deployment_serial,
                release_reason
            )
            self:wake_tick_driver(release_reason)
            return prepared
        end
    )
    if scheduled.ok and scheduled.value ~= false
        and self:owns_partner_preparation(
            serial,
            actor_generation,
            deployment_serial
        )
    then
        self.partner_prepare_scheduled_serial = serial
        self.logger:emit("INFO", "helicopter_partner_preparation_scheduled", {
            actor_generation = actor_generation,
            deployment_serial = deployment_serial,
            delay_ms = PARTNER_PREPARE_DELAY_MS,
            reason = reason or "zoe_lifecycle_active",
            serial = serial,
        })
    elseif not scheduled.ok or scheduled.value == false then
        local released = self:release_partner_preparation(
            serial,
            actor_generation,
            deployment_serial,
            "partner_preparation_schedule_failed"
        )
        if released then
            self:wake_tick_driver("partner_preparation_schedule_retry")
        end
    end
    return scheduled
end

function HelicopterService:on_otomo_active_changed(
    event_parameter,
    _actor_parameter,
    active_parameter
)
    if not self.active then
        return nil
    end
    local lifecycle_event = type(event_parameter) == "table"
        and event_parameter.is_zoe == true and event_parameter or nil
    local active = nil
    if lifecycle_event ~= nil then
        active = lifecycle_event.active
    elseif type(active_parameter) == "boolean" then
        active = active_parameter
    end
    if active == false then
        if self:is_native_ride_lifecycle_event(lifecycle_event) then
            return nil
        end
        -- Reference retirement remains permitted while the option is OFF; it
        -- is cleanup only and prevents a component cached before the option
        -- transition from surviving owner teardown.
        self.partner_prepare_pending = false
        self.partner_prepare_scheduled_serial = nil
        self.root.helicopter.partner_component_prepare_pending = false
        self:cancel_recalled_deployment_actions()
        self:schedule_recalled_survivor_recovery(0)
        self:release_partner_component_references("zoe_recall_after")
        return nil
    end
    if active == true and type(self.recall_survivor_cleanup) == "table" then
        -- Survivor cleanup is safety work, not feature preparation. A rapid
        -- re-deploy changes the deployment-scoped runtime token even while the
        -- user option is OFF, so re-arm cleanup with the current token before
        -- the option gate. No partner component work crosses that gate.
        self:cancel_recalled_deployment_actions()
        self:schedule_recalled_survivor_recovery(0)
    end
    if self.root.map_loading == true then
        return nil
    end
    if self.user_enabled ~= true then
        return nil
    end
    if active == true then
        if self.partner_prepare_pending ~= true then
            -- Defensive fallback for direct tests/legacy callers. Production
            -- lifecycle dispatch always records the intent in the pre-hook.
            self:record_partner_lifecycle_intent(true)
        end
        local scheduled = self:schedule_partner_preparation(
            "zoe_lifecycle_after"
        )
        if not scheduled.ok then
            self.logger:result(
                "WARN",
                "helicopter_partner_preparation_schedule_failed",
                scheduled
            )
        end
    end
    return nil
end

function HelicopterService:on_zoe_lifecycle_changed(event)
    return self:on_otomo_active_changed(event)
end

function HelicopterService:on_otomo_active_changing(
    event_parameter,
    _actor_parameter,
    active_parameter
)
    if not self.active then
        return nil
    end
    local lifecycle_event = type(event_parameter) == "table"
        and event_parameter.is_zoe == true and event_parameter or nil
    local active = nil
    if lifecycle_event ~= nil then
        active = lifecycle_event.active
    elseif type(active_parameter) == "boolean" then
        active = active_parameter
    end
    if lifecycle_event ~= nil and active == false then
        if self:is_native_ride_lifecycle_event(lifecycle_event) then
            return nil
        end
        self:record_partner_lifecycle_intent(false, lifecycle_event)
        self:retire_recalled_deployment("zoe_recall_pre_hook")
        return nil
    end
    if self.root.map_loading == true then
        return nil
    end
    if self.user_enabled ~= true then
        return nil
    end
    -- This callback runs inside native OnChangeOtomoActive. It is deliberately
    -- scalar-only: no unwrap, IsValid, address, component enumeration,
    -- AddComponentByClass, SetName, snapshot, scheduling, or UObject caching.
    -- The after listener schedules all preparation from the fresh root context.
    if lifecycle_event ~= nil then
        self:record_partner_lifecycle_intent(active)
    end
    return nil
end

function HelicopterService:on_zoe_lifecycle_changing(event)
    return self:on_otomo_active_changing(event)
end

function HelicopterService:observe_partner_after_vanilla_activation(
    event_parameter,
    active_parameter
)
    if not self.active then
        return nil
    end
    local lifecycle_event = type(event_parameter) == "table"
        and event_parameter.is_zoe == true and event_parameter or nil
    local active = nil
    if lifecycle_event ~= nil then
        active = lifecycle_event.active
    elseif type(active_parameter) == "boolean" then
        active = active_parameter
    end
    if active == false then
        if self:is_native_ride_lifecycle_event(lifecycle_event) then
            return nil
        end
        self:cancel_recalled_deployment_actions()
        self:release_partner_component_references("zoe_recall_observe_after")
        return nil
    end
    if self.root.map_loading == true then
        return nil
    end
    if self.user_enabled ~= true then
        return nil
    end
    if active == true then
        return self:schedule_partner_preparation(
            "zoe_lifecycle_observe_after"
        )
    end
    return nil
end

function HelicopterService:observe_partner_after_lifecycle(event)
    return self:observe_partner_after_vanilla_activation(event)
end

function HelicopterService:write_mounted_player_shoot_flag(
    shooter,
    blocked
)
    if not self:is_valid(shooter) then
        return Result.err(
            "mounted_player_shooter_invalid",
            "player Shooter is unavailable",
            "mounted_player_shoot_flag"
        )
    end
    local flag = self.ue:fname(PLAYER_SHOOT_DISABLE_FLAG)
    return flag.ok and self.ue:method(
        shooter,
        "SetDisableShootFlag",
        nil,
        flag.value,
        blocked == true
    ) or flag
end

function HelicopterService:acquire_mounted_player_shoot_block(
    shooter,
    reason
)
    local shooter_address = self:is_valid(shooter)
        and self:address(shooter) or nil
    if shooter_address == nil then
        self.root.helicopter.mounted_player_shoot_block_failures =
            self.root.helicopter.mounted_player_shoot_block_failures + 1
        return false
    end
    local leases = self.mounted_player_shoot_leases
    if type(leases) ~= "table" then
        leases = {}
        self.mounted_player_shoot_leases = leases
    end
    local existing = leases[shooter_address]
    local reacquired = type(existing) == "table"
        and self:is_same(existing.object, shooter)
    local changed = self:write_mounted_player_shoot_flag(shooter, true)
    if not changed.ok then
        self.root.helicopter.mounted_player_shoot_block_failures =
            self.root.helicopter.mounted_player_shoot_block_failures + 1
        self.logger:result(
            "WARN",
            "helicopter_player_weapon_block_failed",
            changed,
            {
                reason = reason or "unspecified",
                shooter_address = shooter_address,
            }
        )
        return false
    end
    leases[shooter_address] = {
        address = shooter_address,
        object = shooter,
    }
    if reacquired then
        self.root.helicopter.mounted_player_shoot_reapplications =
            self.root.helicopter.mounted_player_shoot_reapplications + 1
    else
        self.root.helicopter.mounted_player_shoot_blocks =
            self.root.helicopter.mounted_player_shoot_blocks + 1
        self.logger:emit("INFO", "helicopter_player_weapon_blocked", {
            reason = reason or "unspecified",
            shooter_address = shooter_address,
        })
    end
    return true
end

function HelicopterService:refresh_mounted_player_shoot_blocks(reason)
    local shooters = {}
    local seen = {}
    local function add(shooter)
        local address = self:is_valid(shooter) and self:address(shooter) or nil
        if address ~= nil and seen[address] == nil then
            seen[address] = true
            shooters[#shooters + 1] = shooter
        end
    end
    add(self:get_component(self.player, SHOOTER_COMPONENT_CLASS))
    for _, shooter in ipairs(
        self:get_components(self.player, SHOOTER_COMPONENT_CLASS)
    ) do
        add(shooter)
    end

    local previous_address = self.mounted_player_shooter_address
    local primary = nil
    local primary_address = nil
    local acquired = 0
    for _, shooter in ipairs(shooters) do
        if self:acquire_mounted_player_shoot_block(shooter, reason) then
            acquired = acquired + 1
            if primary == nil then
                primary = shooter
                primary_address = self:address(shooter)
            end
        end
    end
    self.mounted_player_shooter = primary
    self.mounted_player_shooter_address = primary_address
    self.mounted_player_shoot_blocked =
        next(self.mounted_player_shoot_leases) ~= nil
    if previous_address ~= nil and primary_address ~= nil
        and previous_address ~= primary_address
    then
        self.root.helicopter.mounted_player_shooter_replacements =
            self.root.helicopter.mounted_player_shooter_replacements + 1
        self.logger:emit("INFO", "helicopter_player_shooter_replaced", {
            from = previous_address,
            reason = reason or "unspecified",
            to = primary_address,
        })
    end
    if acquired == 0 then
        self.root.helicopter.mounted_player_shoot_block_failures =
            self.root.helicopter.mounted_player_shoot_block_failures + 1
        return false
    end
    return true
end

function HelicopterService:release_mounted_player_shoot_blocks(reason)
    local leases = self.mounted_player_shoot_leases
    if type(leases) ~= "table" then
        leases = {}
    end
    if next(leases) == nil and self:is_valid(self.mounted_player_shooter) then
        local address = self:address(self.mounted_player_shooter)
        if address ~= nil then
            leases[address] = {
                address = address,
                object = self.mounted_player_shooter,
            }
        end
    end
    local remaining = {}
    local failed = 0
    for shooter_address, lease in pairs(leases) do
        local shooter = type(lease) == "table" and lease.object or nil
        if self:is_valid(shooter)
            and self:address(shooter) == tostring(shooter_address)
        then
            local changed = self:write_mounted_player_shoot_flag(
                shooter,
                false
            )
            if changed.ok then
                self.root.helicopter.mounted_player_shoot_restores =
                    self.root.helicopter.mounted_player_shoot_restores + 1
                self.logger:emit("INFO", "helicopter_player_weapon_restored", {
                    reason = reason or "unspecified",
                    shooter_address = tostring(shooter_address),
                })
            else
                failed = failed + 1
                remaining[tostring(shooter_address)] = lease
                self.root.helicopter.mounted_player_shoot_block_failures =
                    self.root.helicopter.mounted_player_shoot_block_failures + 1
                self.logger:result(
                    "WARN",
                    "helicopter_player_weapon_restore_failed",
                    changed,
                    {
                        reason = reason or "unspecified",
                        shooter_address = tostring(shooter_address),
                    }
                )
            end
        end
    end
    self.mounted_player_shoot_leases = remaining
    self.mounted_player_shooter = nil
    self.mounted_player_shooter_address = nil
    self.mounted_player_shoot_blocked = next(remaining) ~= nil
    return failed == 0
end

function HelicopterService:set_mounted_player_shoot_blocked(blocked, reason)
    if blocked == true then
        return self:refresh_mounted_player_shoot_blocks(reason)
    end
    return self:release_mounted_player_shoot_blocks(reason)
end

function HelicopterService:write_mounted_zoe_shoot_flag(shooter, blocked)
    if not self:is_valid(shooter) then
        return Result.err(
            "mounted_zoe_shooter_invalid",
            "Zoe Shooter is unavailable",
            "mounted_zoe_shoot_flag"
        )
    end
    local flag = self.ue:fname(ZOE_BASE_SHOOT_DISABLE_FLAG)
    return flag.ok and self.ue:method(
        shooter,
        "SetDisableShootFlag",
        nil,
        flag.value,
        blocked == true
    ) or flag
end

-- Native Ride can re-open Zoe's ordinary PalShooter after the pre-Ride raw
-- trigger quiesce. Own one compositional FName flag on every exact Shooter
-- generation seen during this mount, leaving E/C skill slots and the equipped
-- ground rifle itself untouched.
function HelicopterService:acquire_mounted_zoe_shoot_block(shooter, reason)
    local context = self:capture_shooter_operation_context()
    local shooter_address = self:is_valid(shooter)
        and self:address(shooter) or nil
    if shooter_address == nil then
        self.root.helicopter.mounted_zoe_shoot_block_failures =
            self.root.helicopter.mounted_zoe_shoot_block_failures + 1
        return false
    end
    local leases = self.mounted_zoe_shoot_leases
    if type(leases) ~= "table" then
        leases = {}
        self.mounted_zoe_shoot_leases = leases
    end
    local existing = leases[shooter_address]
    local reacquired = type(existing) == "table"
        and self:is_same(existing.object, shooter)
    local changed = self:write_mounted_zoe_shoot_flag(shooter, true)
    if not self:is_shooter_operation_context_current(context) then return false end
    if not changed.ok then
        self.root.helicopter.mounted_zoe_shoot_block_failures =
            self.root.helicopter.mounted_zoe_shoot_block_failures + 1
        self.logger:result(
            "WARN",
            "helicopter_zoe_base_weapon_block_failed",
            changed,
            {
                reason = reason or "unspecified",
                shooter_address = shooter_address,
            }
        )
        return false
    end

    -- The named flag prevents a new stock pull, but it does not clear a burst
    -- already latched inside PalShooter. Reassert both halves on every 2 Hz
    -- refresh so a native Ride callback cannot reopen the ordinary rifle.
    self:quiesce_zoe_shooter_trigger(
        shooter,
        reason or "mounted_zoe_shoot_block"
    )
    if not self:is_shooter_operation_context_current(context)
        or not self:is_valid(shooter)
    then
        return false
    end
    leases[shooter_address] = {
        address = shooter_address,
        object = shooter,
    }
    if reacquired then
        self.root.helicopter.mounted_zoe_shoot_reapplications =
            self.root.helicopter.mounted_zoe_shoot_reapplications + 1
    else
        self.root.helicopter.mounted_zoe_shoot_blocks =
            self.root.helicopter.mounted_zoe_shoot_blocks + 1
        self.logger:emit("INFO", "helicopter_zoe_base_weapon_blocked", {
            reason = reason or "unspecified",
            shooter_address = shooter_address,
        })
    end
    return true, shooter_address
end

function HelicopterService:refresh_mounted_zoe_shoot_block(reason)
    local context = self:capture_shooter_operation_context()
    local shooters = {}
    local seen = {}
    local function add(shooter)
        if not self:is_shooter_operation_context_current(context) then return end
        local address = self:is_valid(shooter) and self:address(shooter) or nil
        if address ~= nil and seen[address] == nil then
            seen[address] = true
            shooters[#shooters + 1] = shooter
        end
    end
    add(self:get_component(self.zoe, SHOOTER_COMPONENT_CLASS))
    if not self:is_shooter_operation_context_current(context) then return false end
    for _, shooter in ipairs(
        self:get_components(self.zoe, SHOOTER_COMPONENT_CLASS)
    ) do
        add(shooter)
    end

    local previous_address = self.mounted_zoe_shooter_address
    local primary = nil
    local primary_address = nil
    local acquired = 0
    for _, shooter in ipairs(shooters) do
        if not self:is_shooter_operation_context_current(context) then return false end
        local accepted, shooter_address = self:acquire_mounted_zoe_shoot_block(shooter, reason)
        if not self:is_shooter_operation_context_current(context) then return false end
        if accepted then
            acquired = acquired + 1
            if primary == nil then
                primary = shooter
                primary_address = shooter_address
            end
        end
    end
    self.mounted_zoe_shooter = primary
    self.mounted_zoe_shooter_address = primary_address
    self.mounted_zoe_shoot_blocked =
        next(self.mounted_zoe_shoot_leases) ~= nil
    self.root.helicopter.mounted_zoe_shooter_address = primary_address
    if previous_address ~= nil and primary_address ~= nil
        and previous_address ~= primary_address
    then
        self.root.helicopter.mounted_zoe_shooter_replacements =
            self.root.helicopter.mounted_zoe_shooter_replacements + 1
        self.logger:emit("INFO", "helicopter_zoe_shooter_replaced", {
            from = previous_address,
            reason = reason or "unspecified",
            to = primary_address,
        })
    end
    if acquired == 0 then
        self.root.helicopter.mounted_zoe_shoot_block_failures =
            self.root.helicopter.mounted_zoe_shoot_block_failures + 1
        return false
    end
    return true
end

function HelicopterService:release_mounted_zoe_shoot_blocks(reason)
    local context = self:capture_shooter_operation_context()
    local leases = self.mounted_zoe_shoot_leases
    if type(leases) ~= "table" then
        leases = {}
    end
    if next(leases) == nil and self:is_valid(self.mounted_zoe_shooter) then
        local address = self:address(self.mounted_zoe_shooter)
        if address ~= nil then
            leases[address] = {
                address = address,
                object = self.mounted_zoe_shooter,
            }
        end
    end

    local remaining = {}
    local failed = 0
    for shooter_address, lease in pairs(leases) do
        if not self:is_shooter_operation_context_current(context) then return false end
        local shooter = type(lease) == "table" and lease.object or nil
        if self:is_valid(shooter)
            and self:address(shooter) == tostring(shooter_address)
        then
            -- Close the stock burst before and after reopening the named gate.
            -- The second close covers a Ride request queued behind the flag.
            self:quiesce_zoe_shooter_trigger(
                shooter,
                (reason or "unspecified") .. "_before_flag_restore"
            )
            if not self:is_shooter_operation_context_current(context) then return false end
            local changed = self:write_mounted_zoe_shoot_flag(shooter, false)
            if not self:is_shooter_operation_context_current(context) then return false end
            if changed.ok then
                self:quiesce_zoe_shooter_trigger(
                    shooter,
                    (reason or "unspecified") .. "_after_flag_restore"
                )
                if not self:is_shooter_operation_context_current(context) then return false end
                self.root.helicopter.mounted_zoe_shoot_restores =
                    self.root.helicopter.mounted_zoe_shoot_restores + 1
                self.logger:emit("INFO", "helicopter_zoe_base_weapon_restored", {
                    reason = reason or "unspecified",
                    shooter_address = tostring(shooter_address),
                })
            else
                failed = failed + 1
                remaining[tostring(shooter_address)] = lease
                self.root.helicopter.mounted_zoe_shoot_block_failures =
                    self.root.helicopter.mounted_zoe_shoot_block_failures + 1
                self.logger:result(
                    "WARN",
                    "helicopter_zoe_base_weapon_restore_failed",
                    changed,
                    {
                        reason = reason or "unspecified",
                        shooter_address = tostring(shooter_address),
                    }
                )
            end
        end
    end
    self.mounted_zoe_shoot_leases = remaining
    self.mounted_zoe_shooter = nil
    self.mounted_zoe_shooter_address = nil
    self.mounted_zoe_shoot_blocked = next(remaining) ~= nil
    self.root.helicopter.mounted_zoe_shooter_address = nil
    if next(remaining) ~= nil then
        for shooter_address, lease in pairs(remaining) do
            self.mounted_zoe_shooter_address = tostring(shooter_address)
            self.mounted_zoe_shooter = lease.object
            self.root.helicopter.mounted_zoe_shooter_address =
                tostring(shooter_address)
            break
        end
    end
    return failed == 0
end

function HelicopterService:load_machinegun_static_mesh()
    if self:is_valid(self.machinegun_static_mesh) then
        return self.machinegun_static_mesh
    end
    self.machinegun_static_mesh = self:load_object(
        HELICOPTER_MACHINE_GUN_MESH_ASSET
    )
    return self:is_valid(self.machinegun_static_mesh)
        and self.machinegun_static_mesh or nil
end

function HelicopterService:verify_machinegun_muzzle_socket(aim_mesh)
    if not self:is_valid(aim_mesh) then
        return false, "machinegun_aim_mesh_unavailable"
    end
    local socket_name = self.ue:fname(
        HELICOPTER_MACHINE_GUN_MUZZLE_SOCKET
    )
    if not socket_name.ok then
        return false, "machinegun_muzzle_socket_name_unavailable"
    end
    local exists = self.ue:method(
        aim_mesh,
        "DoesSocketExist",
        function(value)
            return unwrap(value) == true,
                "stock machine-gun muzzle socket is missing"
        end,
        socket_name.value
    )
    if not exists.ok then
        return false, "machinegun_muzzle_socket_missing"
    end
    -- RTS_Component (2) makes the readback independent of Zoe's current world
    -- transform and proves that the stock mesh, not the empty-component socket
    -- fallback, owns the muzzle.
    local socket = self.ue:method(
        aim_mesh,
        "GetSocketTransform",
        non_nil,
        socket_name.value,
        2
    )
    if not socket.ok then
        return false, "machinegun_muzzle_socket_transform_unavailable"
    end
    local copied, local_offset = pcall(function()
        return copy_vector(socket.value.Translation)
    end)
    if not copied or not same_vector(
        local_offset,
        HELICOPTER_MACHINE_GUN_MUZZLE_LOCAL_OFFSET,
        HELICOPTER_MACHINE_GUN_MUZZLE_OFFSET_TOLERANCE
    ) then
        return false, "machinegun_muzzle_socket_offset_mismatch", local_offset
    end
    return true, "machinegun_muzzle_socket_verified", local_offset
end

-- The mounted weapon is a transient copy of the stock rapid-fire component.
-- Its GunMesh is the original hidden CombatHeli_HeliMG static mesh, so the
-- copied Blueprint resolves the real Socket_Muzzle instead of falling back to
-- the component pivot inside the fuselage.
function HelicopterService:ensure_mounted_machinegun_component()
    if not self:is_valid(self.zoe)
        or not self:is_valid(self.helicopter_visual)
    then
        return false, "machinegun_owner_or_visual_unavailable"
    end
    if self:is_valid(self.mounted_machinegun_component)
        and self:is_valid(self.mounted_machinegun_aim_mesh)
        and self.mounted_machinegun_fixed_damage == MACHINEGUN_FIXED_DAMAGE
        and self.mounted_machinegun_muzzle_socket_verified == true
    then
        return true, "machinegun_component_reused"
    end

    self:release_mounted_machinegun_context(
        "machinegun_component_recreate",
        false
    )
    local rapid_class = self:load_runtime_class(
        HELICOPTER_RAPID_WEAPON_PACKAGE,
        HELICOPTER_RAPID_WEAPON_CLASS_NAME,
        HELICOPTER_RAPID_WEAPON_CLASS
    )
    local aim_class = self:get_component_class(
        HELICOPTER_AIM_MESH_COMPONENT_CLASS
    )
    local gun_mesh = self:load_machinegun_static_mesh()
    if not self:is_valid(rapid_class)
        or not self:is_valid(aim_class)
        or not self:is_valid(gun_mesh)
    then
        self.root.helicopter.mounted_machinegun_component_failures =
            self.root.helicopter.mounted_machinegun_component_failures + 1
        return false, self:is_valid(gun_mesh)
            and "machinegun_component_class_unavailable"
            or "machinegun_static_mesh_unavailable"
    end

    local zero_transform = spawn_transform(
        { X = 0.0, Y = 0.0, Z = 0.0 },
        { Pitch = 0.0, Yaw = 0.0, Roll = 0.0 }
    )
    local aim_created = self.ue:method_object(
        self.zoe,
        "AddComponentByClass",
        aim_class,
        false,
        zero_transform,
        false
    )
    if not aim_created.ok or not self:is_valid(aim_created.value) then
        self.root.helicopter.mounted_machinegun_component_failures =
            self.root.helicopter.mounted_machinegun_component_failures + 1
        return false, "machinegun_aim_mesh_create_failed"
    end
    local aim_mesh = aim_created.value
    local mesh_applied = self.ue:method(
        aim_mesh,
        "SetStaticMesh",
        nil,
        gun_mesh
    )
    if not mesh_applied.ok then
        pcall(function() aim_mesh:K2_DestroyComponent(aim_mesh) end)
        self.root.helicopter.mounted_machinegun_component_failures =
            self.root.helicopter.mounted_machinegun_component_failures + 1
        return false, "machinegun_static_mesh_apply_failed"
    end
    local aim_configured = pcall(function()
        aim_mesh:SetVisibility(false, true)
        aim_mesh:SetHiddenInGame(true, true)
        aim_mesh:SetCollisionEnabled(0)
        aim_mesh:SetGenerateOverlapEvents(false)
        aim_mesh:SetComponentTickEnabled(false)
    end)
    if not aim_configured then
        pcall(function() aim_mesh:K2_DestroyComponent(aim_mesh) end)
        self.root.helicopter.mounted_machinegun_component_failures =
            self.root.helicopter.mounted_machinegun_component_failures + 1
        return false, "machinegun_aim_mesh_configure_failed"
    end
    local socket_verified, socket_reason, socket_offset =
        self:verify_machinegun_muzzle_socket(aim_mesh)
    if not socket_verified then
        pcall(function() aim_mesh:K2_DestroyComponent(aim_mesh) end)
        self.root.helicopter.mounted_machinegun_component_failures =
            self.root.helicopter.mounted_machinegun_component_failures + 1
        self.logger:emit("ERROR", "helicopter_machinegun_muzzle_socket_invalid", {
            mesh = HELICOPTER_MACHINE_GUN_MESH_ASSET,
            reason = socket_reason,
            socket = HELICOPTER_MACHINE_GUN_MUZZLE_SOCKET,
        })
        return false, socket_reason
    end

    local component_created = self.ue:method_object(
        self.zoe,
        "AddComponentByClass",
        rapid_class,
        false,
        zero_transform,
        false
    )
    if not component_created.ok
        or not self:is_valid(component_created.value)
    then
        pcall(function() aim_mesh:K2_DestroyComponent(aim_mesh) end)
        self.root.helicopter.mounted_machinegun_component_failures =
            self.root.helicopter.mounted_machinegun_component_failures + 1
        return false, "machinegun_rapid_component_create_failed"
    end
    local component = component_created.value
    local configured = pcall(function()
        component:SetGunMesh(aim_mesh)
        component:ReleaseTrigger()
    end)
    if not configured then
        pcall(function() component:K2_DestroyComponent(component) end)
        pcall(function() aim_mesh:K2_DestroyComponent(aim_mesh) end)
        self.root.helicopter.mounted_machinegun_component_failures =
            self.root.helicopter.mounted_machinegun_component_failures + 1
        return false, "machinegun_rapid_component_configure_failed"
    end

    -- These four fixed values are baked into the sole Blueprint CDO. There is
    -- no damage option, post-construction write or damage-class swap path.
    local stats_ok, shoot_interval_readback, damage_readback,
        bullet_speed_readback, bullet_angle_readback = pcall(function()
            return tonumber(unwrap(component.Const_ShootInterval)),
                tonumber(unwrap(component.Const_WeaponDamage)),
                tonumber(unwrap(component.Const_BulletSpeed)),
                tonumber(unwrap(component.Const_BulletAngle))
        end)
    local stats_match = stats_ok
        and shoot_interval_readback ~= nil
        and math.abs(
            shoot_interval_readback - CONFIG.machinegun_shoot_interval
        ) < 0.000001
        and damage_readback == MACHINEGUN_FIXED_DAMAGE
        and bullet_speed_readback ~= nil
        and math.abs(
            bullet_speed_readback - CONFIG.machinegun_bullet_speed
        ) < 0.000001
        and bullet_angle_readback ~= nil
        and math.abs(
            bullet_angle_readback - CONFIG.machinegun_bullet_angle
        ) < 0.000001
    if not stats_match then
        pcall(function() component:K2_DestroyComponent(component) end)
        pcall(function() aim_mesh:K2_DestroyComponent(aim_mesh) end)
        self.root.helicopter.mounted_machinegun_component_failures =
            self.root.helicopter.mounted_machinegun_component_failures + 1
        self.logger:emit("ERROR", "helicopter_machinegun_blueprint_stats_mismatch", {
            component_class = HELICOPTER_RAPID_WEAPON_CLASS,
            damage_expected = MACHINEGUN_FIXED_DAMAGE,
            damage_readback = damage_readback or "unavailable",
            shoot_interval_expected = CONFIG.machinegun_shoot_interval,
            shoot_interval_readback = shoot_interval_readback or "unavailable",
            stats_source = "blueprint_cdo_fixed",
        })
        return false, "machinegun_blueprint_stats_mismatch"
    end

    self.mounted_machinegun_component = component
    self.mounted_machinegun_component_address = self:address(component)
    self.mounted_machinegun_component_created = true
    self.mounted_machinegun_fixed_damage = MACHINEGUN_FIXED_DAMAGE
    self.mounted_machinegun_class = HELICOPTER_RAPID_WEAPON_CLASS
    self.mounted_machinegun_aim_mesh = aim_mesh
    self.mounted_machinegun_aim_mesh_address = self:address(aim_mesh)
    self.mounted_machinegun_aim_mesh_created = true
    self.mounted_machinegun_muzzle_socket_verified = true
    self.mounted_machinegun_muzzle_local_offset = socket_offset
    self.root.helicopter.machinegun_muzzle_socket_verified = true
    self.mounted_machinegun_trigger_down = false
    self.mounted_machinegun_fire_loop_active = false
    self.mounted_machinegun_fire_loop_component_address = nil
    self.mounted_machinegun_fire_loop_session_token = nil
    self.mounted_machinegun_fire_loop_mount_serial = nil
    self.mounted_machinegun_fire_next_shot_at = nil
    self.mounted_machinegun_direct_shot_consecutive_failures = 0
    self.mounted_machinegun_fire_fault_latched = false
    self.mounted_machinegun_fire_key_names = {}
    self.mounted_machinegun_fire_mapping_player_input_address = nil
    self.mounted_machinegun_fire_mapping_signature = nil
    self.next_mounted_machinegun_fire_mapping_refresh_at = 0.0
    self.root.helicopter.mounted_machinegun_fire_mapping_keys = "unresolved"
    self.mounted_machinegun_next_trial_at = 0.0
    self.mounted_machinegun_cadence_last_at = nil
    self.mounted_machinegun_cadence_last_count = nil
    self.mounted_machinegun_cadence_next_at = 0.0
    self.next_rocket_muzzle_index = 1
    self.root.helicopter.mounted_machinegun_component_creates =
        self.root.helicopter.mounted_machinegun_component_creates + 1
    local session = self.mounted_session
    if type(session) == "table" then
        session.machinegun_component_address =
            self.mounted_machinegun_component_address
    end
    self.root.helicopter.mounted_machinegun_shoot_interval_readback =
        shoot_interval_readback
    self.root.helicopter.mounted_machinegun_damage_readback = damage_readback
    self.root.helicopter.mounted_machinegun_class =
        HELICOPTER_RAPID_WEAPON_CLASS
    self.logger:emit("INFO", "helicopter_machinegun_component_ready", {
        aim_mesh_address = self.mounted_machinegun_aim_mesh_address
            or "unavailable",
        ammo_model = "component_unlimited_no_magazine",
        bullet_angle = CONFIG.machinegun_bullet_angle,
        bullet_speed = CONFIG.machinegun_bullet_speed,
        component_address = self.mounted_machinegun_component_address
            or "unavailable",
        component_class = HELICOPTER_RAPID_WEAPON_CLASS,
        damage = damage_readback,
        guide_local_x = MACHINE_GUN_GUIDE_LOCAL_LOCATION.X,
        guide_local_y = MACHINE_GUN_GUIDE_LOCAL_LOCATION.Y,
        guide_local_z = MACHINE_GUN_GUIDE_LOCAL_LOCATION.Z,
        guide_reference = MACHINE_GUN_GUIDE_REFERENCE,
        muzzle_local_x = socket_offset.X,
        muzzle_local_y = socket_offset.Y,
        muzzle_local_z = socket_offset.Z,
        muzzle_mesh = HELICOPTER_MACHINE_GUN_MESH_ASSET,
        muzzle_socket = HELICOPTER_MACHINE_GUN_MUZZLE_SOCKET,
        muzzle_socket_verified = true,
        shoot_interval = CONFIG.machinegun_shoot_interval,
        shoot_interval_readback = shoot_interval_readback,
        stats_source = "blueprint_cdo_fixed",
    })
    return true, "machinegun_component_created"
end

function HelicopterService:update_mounted_machinegun_aim()
    local aim_mesh = self.mounted_machinegun_aim_mesh
    if not self:is_valid(aim_mesh) then
        return false, "machinegun_aim_mesh_unavailable"
    end
    local snapshot = self:capture_view_snapshot()
    local guide_origin = self:machinegun_guide_location()
    local aim_point, aim_point_source =
        self:trace_machinegun_aim_point(snapshot)
    if type(snapshot) == "table" and aim_point ~= nil then
        snapshot.aim_point = aim_point
    end
    self.root.helicopter.mounted_machinegun_aim_point_source =
        aim_point_source or "unavailable"
    local direction = type(snapshot) == "table" and guide_origin ~= nil
        and normalized_direction(subtract(snapshot.aim_point, guide_origin))
        or nil
    if direction == nil then
        self.root.helicopter.mounted_machinegun_aim_failures =
            self.root.helicopter.mounted_machinegun_aim_failures + 1
        return false, "machinegun_aim_direction_unavailable"
    end
    local transformed = self.ue:method(
        aim_mesh,
        "K2_SetWorldTransform",
        nil,
        direction_transform(guide_origin, direction),
        false,
        {},
        true
    )
    if not transformed.ok then
        self.root.helicopter.mounted_machinegun_aim_failures =
            self.root.helicopter.mounted_machinegun_aim_failures + 1
        return false, transformed.code or "machinegun_aim_transform_failed"
    end
    self.root.helicopter.mounted_machinegun_aim_updates =
        self.root.helicopter.mounted_machinegun_aim_updates + 1
    return true, direction
end

function HelicopterService:queue_mounted_machinegun_shot()
    local session = self.mounted_session
    if self.state ~= HelicopterService.STATES.MOUNTED
        or type(session) ~= "table"
        or session.phase ~= HelicopterService.STATES.MOUNTED
        or not self:is_valid(self.mounted_machinegun_component)
        or session.machinegun_component_address
            ~= self.mounted_machinegun_component_address
    then
        return false
    end
    if #self.pending_machinegun_shots >= CONFIG.bonus_rocket_queue_limit then
        self.root.helicopter.rocket_queue_drops =
            self.root.helicopter.rocket_queue_drops + 1
        return false
    end
    self.pending_machinegun_shots[#self.pending_machinegun_shots + 1] = {
        actor_generation = self.root.actor_generation,
        deployment_serial = self.root.deployment_serial,
        component_address = self.mounted_machinegun_component_address,
        mount_serial = self.root.helicopter.mount_count,
        runtime_generation = self.root.runtime_generation,
        session_token = session.token,
    }
    self.root.helicopter.rocket_shots_queued =
        self.root.helicopter.rocket_shots_queued + 1
    self.root.helicopter.rocket_pending_shots =
        #self.pending_machinegun_shots
    return true
end

-- CurrentShootCount is retained only as a non-authoritative diagnostic. In the
-- 0.9.27 user session it stayed at zero while the dispatched ShootBullet calls
-- produced visible projectiles, so it must never stop or validate firing.
function HelicopterService:read_mounted_machinegun_shot_count()
    local component = self.mounted_machinegun_component
    if not self:is_valid(component) then
        return nil
    end
    local ok, value = pcall(function()
        return tonumber(unwrap(component.CurrentShootCount))
    end)
    if not ok or value == nil or value < 0 then
        return nil
    end
    return math.floor(value + 0.5)
end

function HelicopterService:start_mounted_machinegun_cadence(now)
    now = tonumber(now) or self:clock_now()
    self.mounted_machinegun_cadence_last_at = now
    self.mounted_machinegun_cadence_last_count =
        self.root.helicopter.mounted_machinegun_direct_shots
    self.mounted_machinegun_cadence_next_at = now + 1.0
end

function HelicopterService:observe_mounted_machinegun_cadence(now, final)
    now = tonumber(now) or self:clock_now()
    local last_at = tonumber(self.mounted_machinegun_cadence_last_at)
    local last_count = tonumber(self.mounted_machinegun_cadence_last_count)
    if last_at == nil or last_count == nil then
        if final == true then
            self.mounted_machinegun_cadence_last_at = nil
            self.mounted_machinegun_cadence_last_count = nil
            self.mounted_machinegun_cadence_next_at = 0.0
        end
        return false
    end
    if final ~= true
        and now + 0.002 < (self.mounted_machinegun_cadence_next_at or 0.0)
    then
        return false
    end
    local count = tonumber(
        self.root.helicopter.mounted_machinegun_direct_shots
    ) or 0
    local elapsed = math.max(0.0, now - last_at)
    local shots = count >= last_count and (count - last_count) or count
    if elapsed >= 0.20 then
        local shots_per_second = shots / elapsed
        local expected = 1.0 / CONFIG.machinegun_shoot_interval
        self.root.helicopter.mounted_machinegun_cadence_samples =
            self.root.helicopter.mounted_machinegun_cadence_samples + 1
        self.root.helicopter.mounted_machinegun_cadence_observed_shots =
            self.root.helicopter.mounted_machinegun_cadence_observed_shots
                + shots
        self.root.helicopter.mounted_machinegun_cadence_last_rps =
            shots_per_second
        self.root.helicopter.mounted_machinegun_cadence_peak_rps = math.max(
            self.root.helicopter.mounted_machinegun_cadence_peak_rps,
            shots_per_second
        )
        -- The Blueprint counter is diagnostic-only. Keep dispatch metrics
        -- current without reflecting the component for a filtered INFO line.
        if log_enabled(self.logger, "INFO") then
            self.logger:emit(
                "INFO",
                "helicopter_machinegun_dispatch_cadence_observed",
                {
                    blueprint_counter = self:read_mounted_machinegun_shot_count()
                        or "unavailable",
                    blueprint_counter_authoritative = false,
                    dispatch_count = count,
                    expected_shots_per_second = expected,
                    final = final == true,
                    interval_seconds = elapsed,
                    observed_dispatches = shots,
                    observed_dispatches_per_second = shots_per_second,
                }
            )
        end
    end
    if final == true then
        self.mounted_machinegun_cadence_last_at = nil
        self.mounted_machinegun_cadence_last_count = nil
        self.mounted_machinegun_cadence_next_at = 0.0
    else
        self.mounted_machinegun_cadence_last_at = now
        self.mounted_machinegun_cadence_last_count = count
        self.mounted_machinegun_cadence_next_at = now + 1.0
    end
    return true
end

function HelicopterService:is_mounted_machinegun_fire_context_current(
    component,
    component_address,
    session_token,
    mount_serial
)
    local session = self.mounted_session
    return self.mounted_machinegun_trigger_down == true
        and self.mounted_machinegun_fire_loop_active == true
        and self.mounted_machinegun_fire_loop_component_address
            == component_address
        and self.mounted_machinegun_fire_loop_session_token == session_token
        and self.mounted_machinegun_fire_loop_mount_serial == mount_serial
        and self.state == HelicopterService.STATES.MOUNTED
        and type(session) == "table"
        and session.phase == HelicopterService.STATES.MOUNTED
        and session.token == session_token
        and session.machinegun_component_address == component_address
        and self.root.helicopter.mount_count == mount_serial
        and self.mounted_machinegun_component == component
        and self.mounted_machinegun_component_address == component_address
        and self:is_valid(component)
end

function HelicopterService:latch_mounted_machinegun_fire_fault(reason)
    if self.mounted_machinegun_fire_fault_latched == true then
        return false
    end
    self.mounted_machinegun_fire_fault_latched = true
    self.root.helicopter.mounted_machinegun_fire_fault_latches =
        self.root.helicopter.mounted_machinegun_fire_fault_latches + 1
    self.logger:emit("WARN", "helicopter_machinegun_fire_fault_latched", {
        reason = reason or "unspecified",
        reset = "mapped_weapon_use_release",
    })
    return true
end

function HelicopterService:run_mounted_machinegun_fire_step(
    component,
    component_address,
    session_token,
    mount_serial
)
    -- A retired native-loop callback can remain strongly referenced for its
    -- cancellation grace period. Scalar loop ownership is checked first so an
    -- old callback can never stop or fire a newer mounted session.
    if self.mounted_machinegun_fire_loop_component_address
            ~= component_address
        or self.mounted_machinegun_fire_loop_session_token ~= session_token
        or self.mounted_machinegun_fire_loop_mount_serial ~= mount_serial
    then
        return false
    end
    if not self:is_mounted_machinegun_fire_context_current(
        component,
        component_address,
        session_token,
        mount_serial
    ) then
        self:stop_mounted_machinegun_fire("fire_loop_context_stale")
        return false
    end
    if not self:mounted_machinegun_fire_input_down() then
        self:stop_mounted_machinegun_fire("input_released")
        return false
    end

    local fired = self.ue:method(component, "ShootBullet", nil)
    if fired.ok then
        self.mounted_machinegun_direct_shot_consecutive_failures = 0
        self.root.helicopter.mounted_machinegun_direct_shots =
            self.root.helicopter.mounted_machinegun_direct_shots + 1
        return true
    end

    self.mounted_machinegun_direct_shot_consecutive_failures =
        self.mounted_machinegun_direct_shot_consecutive_failures + 1
    self.root.helicopter.mounted_machinegun_direct_shot_failures =
        self.root.helicopter.mounted_machinegun_direct_shot_failures + 1
    local consecutive =
        self.mounted_machinegun_direct_shot_consecutive_failures
    if consecutive == 1 or consecutive >= MACHINEGUN_DISPATCH_FAILURE_LIMIT then
        self.logger:emit("WARN", "helicopter_machinegun_shootbullet_failed", {
            code = fired.code or "shootbullet_dispatch_failed",
            component_address = component_address,
            consecutive_failures = consecutive,
            failure_limit = MACHINEGUN_DISPATCH_FAILURE_LIMIT,
        })
    end
    if consecutive >= MACHINEGUN_DISPATCH_FAILURE_LIMIT then
        self:latch_mounted_machinegun_fire_fault(
            "shootbullet_dispatch_failed"
        )
        self:stop_mounted_machinegun_fire(
            "shootbullet_dispatch_failed"
        )
    end
    return false
end

function HelicopterService:run_mounted_machinegun_due_steps(
    component,
    component_address,
    session_token,
    mount_serial
)
    if not self:is_mounted_machinegun_fire_context_current(
        component,
        component_address,
        session_token,
        mount_serial
    ) or not self:mounted_machinegun_fire_input_down() then
        self:run_mounted_machinegun_fire_step(
            component,
            component_address,
            session_token,
            mount_serial
        )
        return false
    end

    local now = self:clock_now()
    local interval = CONFIG.machinegun_shoot_interval
    local next_shot_at = tonumber(
        self.mounted_machinegun_fire_next_shot_at
    ) or (now + interval)
    local dispatched = 0
    -- The 100 ms helicopter watchdog is too slow for camera tracking. Refresh
    -- the camera-manager ray immediately before every due shot batch so the
    -- component transform read by GetMuzzleTransform cannot lag the reticle.
    if now + 0.002 >= next_shot_at then
        local aim_ready = self:update_mounted_machinegun_aim()
        if not aim_ready then
            self:stop_mounted_machinegun_fire("aim_unavailable")
            return false
        end
    end
    while now + 0.002 >= next_shot_at
        and dispatched < MACHINEGUN_FIRE_CATCHUP_LIMIT
    do
        if not self:run_mounted_machinegun_fire_step(
            component,
            component_address,
            session_token,
            mount_serial
        ) then
            return false
        end
        dispatched = dispatched + 1
        next_shot_at = next_shot_at + interval
    end
    -- Frame-bound callbacks can arrive later than 50 ms. Keep an absolute
    -- deadline and compensate with at most two shots, but never replay an
    -- unbounded backlog after a hitch or pause.
    if now + 0.002 >= next_shot_at then
        next_shot_at = now + interval
    end
    self.mounted_machinegun_fire_next_shot_at = next_shot_at
    return true
end

function HelicopterService:start_mounted_machinegun_fire_loop()
    local component = self.mounted_machinegun_component
    local component_address = self.mounted_machinegun_component_address
    local session = self.mounted_session
    if self.mounted_machinegun_fire_fault_latched == true then
        return Result.err(
            "machinegun_fire_fault_latched",
            "release the mapped WeaponUse input before retrying",
            "helicopter_machinegun_fire"
        )
    end
    if self.state ~= HelicopterService.STATES.MOUNTED
        or type(session) ~= "table"
        or session.phase ~= HelicopterService.STATES.MOUNTED
        or session.machinegun_component_address ~= component_address
        or not self:is_valid(component)
    then
        return Result.err(
            "machinegun_fire_context_unavailable",
            component_address or "unavailable",
            "helicopter_machinegun_fire"
        )
    end
    local previous_context = self.mounted_machinegun_fire_callback_context
    if type(previous_context) == "table" then
        previous_context.retired = true
        previous_context.component = nil
    end
    self.mounted_machinegun_fire_callback_context = nil
    self.actions:cancel(MACHINEGUN_FIRE_KEY, "machinegun_fire_restart")
    local session_token = session.token
    local mount_serial = self.root.helicopter.mount_count
    self.mounted_machinegun_trigger_down = true
    self.mounted_machinegun_fire_loop_active = true
    self.mounted_machinegun_fire_loop_component_address = component_address
    self.mounted_machinegun_fire_loop_session_token = session_token
    self.mounted_machinegun_fire_loop_mount_serial = mount_serial
    self.mounted_machinegun_fire_next_shot_at =
        self:clock_now() + CONFIG.machinegun_shoot_interval
    self.mounted_machinegun_direct_shot_consecutive_failures = 0
    local callback_context = {
        component = component,
        component_address = component_address,
        session_token = session_token,
        mount_serial = mount_serial,
        retirement_serial = self.recall_retirement_serial or 0,
        retired = false,
    }
    self.mounted_machinegun_fire_callback_context = callback_context
    local token = self.root:make_actor_token(self.root:next_action_id())
    local loop = self.actions:schedule_loop(
        MACHINEGUN_FIRE_KEY,
        MACHINEGUN_FIRE_POLL_MS,
        token,
        function()
            if callback_context.retired == true
                or self.recall_retirement_serial
                    ~= callback_context.retirement_serial
            then
                return nil
            end
            self:run_mounted_machinegun_due_steps(
                callback_context.component,
                callback_context.component_address,
                callback_context.session_token,
                callback_context.mount_serial
            )
            return nil
        end
    )
    if not loop.ok or loop.value == false then
        callback_context.retired = true
        callback_context.component = nil
        if self.mounted_machinegun_fire_callback_context
            == callback_context
        then
            self.mounted_machinegun_fire_callback_context = nil
        end
        self.mounted_machinegun_trigger_down = false
        self.mounted_machinegun_fire_loop_active = false
        self.mounted_machinegun_fire_loop_component_address = nil
        self.mounted_machinegun_fire_loop_session_token = nil
        self.mounted_machinegun_fire_loop_mount_serial = nil
        self.mounted_machinegun_fire_next_shot_at = nil
        self.actions:cancel(
            MACHINEGUN_FIRE_KEY,
            "machinegun_fire_schedule_failed"
        )
        self.root.helicopter.mounted_machinegun_fire_loop_schedule_failures =
            self.root.helicopter.mounted_machinegun_fire_loop_schedule_failures
                + 1
        self:latch_mounted_machinegun_fire_fault(
            "machinegun_fire_loop_schedule_failed"
        )
        return Result.err(
            "machinegun_fire_loop_schedule_failed",
            loop.code or "loop_not_started",
            "helicopter_machinegun_fire"
        )
    end
    self.root.helicopter.mounted_machinegun_fire_loop_starts =
        self.root.helicopter.mounted_machinegun_fire_loop_starts + 1
    return Result.ok(
        true,
        "machinegun_fire_loop_started",
        "helicopter_machinegun_fire",
        { interval_ms = MACHINEGUN_FIRE_POLL_MS }
    )
end

function HelicopterService:stop_mounted_machinegun_fire(reason)
    local was_down = self.mounted_machinegun_trigger_down == true
    local loop_was_active =
        self.mounted_machinegun_fire_loop_active == true
    local component = self.mounted_machinegun_component
    local released = Result.ok(
        false,
        "machinegun_trigger_already_released",
        "helicopter_machinegun_trigger"
    )
    self.mounted_machinegun_trigger_down = false
    self.mounted_machinegun_fire_loop_active = false
    self.mounted_machinegun_fire_loop_component_address = nil
    self.mounted_machinegun_fire_loop_session_token = nil
    self.mounted_machinegun_fire_loop_mount_serial = nil
    self.mounted_machinegun_fire_next_shot_at = nil
    local callback_context = self.mounted_machinegun_fire_callback_context
    if type(callback_context) == "table" then
        callback_context.retired = true
        callback_context.component = nil
    end
    self.mounted_machinegun_fire_callback_context = nil
    local loop_cancelled = self.actions:cancel(
        MACHINEGUN_FIRE_KEY,
        reason or "machinegun_fire_stopped"
    )
    if loop_was_active then
        self.root.helicopter.mounted_machinegun_fire_loop_stops =
            self.root.helicopter.mounted_machinegun_fire_loop_stops + 1
    end
    if not loop_cancelled.ok then
        self.logger:result(
            "WARN",
            "helicopter_machinegun_fire_loop_cancel_failed",
            loop_cancelled,
            { reason = reason or "unspecified" }
        )
    end
    if was_down then
        self:observe_mounted_machinegun_cadence(self:clock_now(), true)
    end
    if self:is_valid(component) then
        if type(self.ue.method) == "function" then
            released = self.ue:method(component, "ReleaseTrigger", nil)
        else
            local ok, value = pcall(function()
                return component:ReleaseTrigger()
            end)
            released = ok
                and Result.ok(value, "machinegun_trigger_released",
                    "helicopter_machinegun_trigger")
                or Result.err("machinegun_trigger_release_failed",
                    value, "helicopter_machinegun_trigger")
        end
    end
    self.mounted_machinegun_direct_shot_consecutive_failures = 0
    self.mounted_machinegun_next_trial_at = 0.0
    self:stop_machinegun_sound(reason or "trigger_released")
    if was_down then
        self.root.helicopter.mounted_machinegun_trigger_releases =
            self.root.helicopter.mounted_machinegun_trigger_releases + 1
        self.logger:emit("INFO", "helicopter_machinegun_trigger_released", {
            fire_loop_cancelled = loop_cancelled.ok,
            reason = reason or "input_released",
            release_ok = released.ok,
        })
    end
    return released
end

function HelicopterService:update_mounted_machinegun_input(now)
    now = tonumber(now) or self:clock_now()
    if now >= self.next_mounted_machinegun_fire_mapping_refresh_at then
        self:refresh_mounted_machinegun_fire_mapping(now, false)
    end
    local input_held = self:mounted_machinegun_fire_input_down()
    if not input_held then
        self.mounted_machinegun_fire_fault_latched = false
        -- The normal idle path has no active trigger to release, so component
        -- and aim-mesh validity can wait until an actual fire input arrives.
        if self.mounted_machinegun_trigger_down ~= true then
            return false
        end
    end
    local ready = type(self.mounted_session) == "table"
        and self.mounted_session.combat_context_ready == true
        and self:is_valid(self.mounted_machinegun_component)
        and self:is_valid(self.mounted_machinegun_aim_mesh)
    local held = ready and input_held
    if not held then
        if self.mounted_machinegun_trigger_down == true then
            self:stop_mounted_machinegun_fire(
                ready and "input_released" or "combat_context_unavailable"
            )
        end
        return false
    end
    if self.mounted_machinegun_fire_fault_latched == true then
        return false
    end
    local aim_ready = self:update_mounted_machinegun_aim()
    if not aim_ready then
        self:stop_mounted_machinegun_fire("aim_unavailable")
        return false
    end
    if self.mounted_machinegun_trigger_down ~= true then
        local started = self:start_mounted_machinegun_fire_loop()
        if not started.ok then
            self.root.helicopter.mounted_machinegun_component_failures =
                self.root.helicopter.mounted_machinegun_component_failures + 1
            self.logger:result(
                "WARN",
                "helicopter_machinegun_fire_loop_start_failed",
                started
            )
            return false
        end
        self:start_mounted_machinegun_cadence(now)
        self.mounted_machinegun_next_trial_at = now
            + CONFIG.bonus_rocket_trial_interval
        self.root.helicopter.mounted_machinegun_trigger_pulls =
            self.root.helicopter.mounted_machinegun_trigger_pulls + 1
        local sound = self:start_machinegun_sound()
        self.logger:emit("INFO", "helicopter_machinegun_trigger_pulled", {
            component_address = self.mounted_machinegun_component_address
                or "unavailable",
            current_shoot_count_authoritative = false,
            damage = self.root.helicopter.mounted_machinegun_damage_readback
                or MACHINEGUN_FIXED_DAMAGE,
            firing_route = "mod_local_blueprint_shootbullet_loop",
            game_thread_loop = true,
            poll_interval_ms = MACHINEGUN_FIRE_POLL_MS,
            native_timer = false,
            rocket_trial_interval = CONFIG.bonus_rocket_trial_interval,
            shoot_interval = CONFIG.machinegun_shoot_interval,
            sound_started = sound.ok,
            aim_point_source =
                self.root.helicopter.mounted_machinegun_aim_point_source,
            aim_rotation_source =
                self.root.helicopter.mounted_machinegun_aim_rotation_source,
            component_class = self.mounted_machinegun_class
                or "unavailable",
            stats_source = "blueprint_cdo_fixed",
        })
        return true
    end
    if now + 0.002 >= (self.mounted_machinegun_next_trial_at or now) then
        self:queue_mounted_machinegun_shot()
        self.mounted_machinegun_next_trial_at = now
            + CONFIG.bonus_rocket_trial_interval
    end
    self:observe_mounted_machinegun_cadence(now, false)
    return true
end

function HelicopterService:release_mounted_machinegun_context(
    reason,
    restore_zoe_snapshot
)
    local context = self:capture_shooter_operation_context()
    self:clear_pending_machinegun_shots(reason or "mounted_context_released")
    self:stop_mounted_machinegun_fire(
        reason or "mounted_context_released"
    )
    if not self:is_shooter_operation_context_current(context) then return false end
    self.mounted_machinegun_fire_fault_latched = false
    self.mounted_machinegun_fire_key_names = {}
    self.mounted_machinegun_fire_mapping_player_input_address = nil
    self.mounted_machinegun_fire_mapping_signature = nil
    self.next_mounted_machinegun_fire_mapping_refresh_at = 0.0
    self.root.helicopter.mounted_machinegun_fire_mapping_keys = "unresolved"
    local component = self.mounted_machinegun_component
    local component_created =
        self.mounted_machinegun_component_created == true
    local aim_mesh = self.mounted_machinegun_aim_mesh
    local aim_created = self.mounted_machinegun_aim_mesh_created == true
    self.mounted_machinegun_component = nil
    self.mounted_machinegun_component_address = nil
    self.mounted_machinegun_component_created = false
    self.mounted_machinegun_fixed_damage = nil
    self.mounted_machinegun_class = nil
    self.mounted_machinegun_aim_mesh = nil
    self.mounted_machinegun_aim_mesh_address = nil
    self.mounted_machinegun_aim_mesh_created = false
    self.mounted_machinegun_muzzle_socket_verified = false
    self.mounted_machinegun_muzzle_local_offset = nil
    self.root.helicopter.machinegun_muzzle_socket_verified = false
    if component_created and self:is_valid(component) then
        pcall(function() component:K2_DestroyComponent(component) end)
        if not self:is_shooter_operation_context_current(context) then return false end
        self.root.helicopter.mounted_machinegun_component_destroys =
            self.root.helicopter.mounted_machinegun_component_destroys + 1
    end
    if aim_created and self:is_valid(aim_mesh) then
        pcall(function() aim_mesh:K2_DestroyComponent(aim_mesh) end)
        if not self:is_shooter_operation_context_current(context) then return false end
    end
    local session = self.mounted_session
    if type(session) == "table" then
        session.machinegun_component_address = nil
        session.combat_context_ready = false
        session.combat_context_exhausted = false
    end
    self.root.helicopter.mounted_combat_context_ready = false
    if restore_zoe_snapshot == true then
        self:restore_zoe_shooter()
    end
end

function HelicopterService:clear_mounted_combat_context()
    local context = self:capture_shooter_operation_context()
    self:release_mounted_machinegun_context(
        "mounted_context_cleared",
        false
    )
    if not self:is_shooter_operation_context_current(context) then return false end
    self:release_mounted_zoe_shoot_blocks("mounted_context_cleared")
    if not self:is_shooter_operation_context_current(context) then return false end
    self:release_mounted_player_shoot_blocks("mounted_context_cleared")
    if not self:is_shooter_operation_context_current(context) then return false end
    self.mounted_active_skill_slot = nil
    self.mounted_active_skill_slot_address = nil
    self.next_mounted_combat_context_refresh_at = 0.0
    self.next_mounted_player_shoot_guard_at = 0.0
    self.root.helicopter.active_skill_slot_address = nil
    self.root.helicopter.mounted_combat_context_ready = false
end

function HelicopterService:cache_mounted_combat_context(
    marker,
    _now,
    player_weapon_blocked
)
    local session = self.mounted_session
    local previous_component_address = type(session) == "table"
        and session.machinegun_component_address or nil
    local was_context_ready = type(session) == "table"
        and session.combat_context_ready == true
    if type(player_weapon_blocked) ~= "boolean" then
        player_weapon_blocked = self:refresh_mounted_player_shoot_blocks(
            "mounted_input_guard"
        )
    end
    local zoe_base_weapon_blocked =
        self:refresh_mounted_zoe_shoot_block("mounted_input_guard")
    local ready, route = self:ensure_mounted_machinegun_component()
    if not ready then
        return false
    end
    local component_changed = previous_component_address
            ~= self.mounted_machinegun_component_address
        or route ~= "machinegun_component_reused"
    local aim_ready = true
    if not was_context_ready or component_changed then
        aim_ready = self:update_mounted_machinegun_aim()
    end
    if type(session) == "table" then
        session.machinegun_component_address =
            self.mounted_machinegun_component_address
    end
    if type(session) == "table"
        and session.machinegun_context_logged ~= true
    then
        session.machinegun_context_logged = true
        -- ActiveSkillSlot is telemetry only. Sample it with the initial
        -- context log instead of repeating the reflected call every refresh.
        if self:is_valid(marker) then
            local slot = self.ue:method_object(marker, "GetActiveSkillSlot")
            if slot.ok then
                self.mounted_active_skill_slot = slot.value
                self.mounted_active_skill_slot_address = self:address(slot.value)
                self.root.helicopter.active_skill_slot_address =
                    self.mounted_active_skill_slot_address
            end
        end
        self.logger:emit("INFO", "helicopter_mounted_combat_context_cached", {
            active_skill_slot_address =
                self.mounted_active_skill_slot_address or "unavailable",
            ammo_model = "component_unlimited_no_magazine",
            aim_ready = aim_ready,
            component_address = self.mounted_machinegun_component_address
                or "unavailable",
            component_route = route,
            damage = MACHINEGUN_FIXED_DAMAGE,
            player_weapon_blocked = player_weapon_blocked,
            zoe_base_weapon_blocked = zoe_base_weapon_blocked,
            shoot_interval = CONFIG.machinegun_shoot_interval,
        })
    end
    return ready and aim_ready and player_weapon_blocked
        and zoe_base_weapon_blocked
end

-- Provide GrassBoss text only when the native UI asks for it. Override that result;
-- every other character continues through the stock UI path unchanged.
function HelicopterService:on_partner_skill_name(
    _context_parameter,
    _return_value_parameter,
    character_id_parameter,
    out_text_parameter
)
    if not self.active or self.user_enabled ~= true then
        return nil
    end
    local character_id = reflected_value_text(character_id_parameter)
    if character_id ~= "GrassBoss" then
        return nil
    end

    local changed, error_message = pcall(function()
        if out_text_parameter == nil then
            error("partner skill name output parameter is unavailable")
        end
        local ftext = rawget(_G, "FText")
        if ftext == nil then
            error("FText is unavailable")
        end
        out_text_parameter:set(ftext(self:partner_skill_texts().name))
    end)
    if changed then
        self.root.helicopter.partner_ui_name_overrides =
            self.root.helicopter.partner_ui_name_overrides + 1
        if not self.partner_ui_name_override_logged then
            self.partner_ui_name_override_logged = true
            self.logger:emit("INFO", "helicopter_partner_ui_name_overridden", {
                character_id = character_id,
                display_name = self:partner_skill_texts().name,
            })
        end
    else
        self.root.helicopter.partner_ui_name_failures =
            self.root.helicopter.partner_ui_name_failures + 1
        if not self.partner_ui_name_failure_logged then
            self.partner_ui_name_failure_logged = true
            self.logger:emit("WARN", "helicopter_partner_ui_name_override_failed", {
                error = reflected_value_text(error_message),
            })
        end
    end
    return nil
end

-- The partner detail panels resolve their body text through a separate native
-- helper from the skill name. Supply only GrassBoss's output without adding
-- text rows or replacing its public HumanParameter text IDs.
function HelicopterService:on_partner_skill_description(
    _context_parameter,
    _world_context_parameter,
    character_id_parameter,
    out_text_parameter
)
    if not self.active or self.user_enabled ~= true then
        return nil
    end
    local character_id = reflected_value_text(character_id_parameter)
    if character_id ~= "GrassBoss" then
        return nil
    end

    local changed, error_message = pcall(function()
        if out_text_parameter == nil then
            error("partner skill description output parameter is unavailable")
        end
        local ftext = rawget(_G, "FText")
        if ftext == nil then
            error("FText is unavailable")
        end
        out_text_parameter:set(ftext(self:partner_skill_texts().description))
    end)
    if changed then
        self.root.helicopter.partner_ui_description_overrides =
            self.root.helicopter.partner_ui_description_overrides + 1
        if not self.partner_ui_description_override_logged then
            self.partner_ui_description_override_logged = true
            self.logger:emit(
                "INFO",
                "helicopter_partner_ui_description_overridden",
                {
                    character_id = character_id,
                    description = self:partner_skill_texts().description,
                }
            )
        end
    else
        self.root.helicopter.partner_ui_description_failures =
            self.root.helicopter.partner_ui_description_failures + 1
        if not self.partner_ui_description_failure_logged then
            self.partner_ui_description_failure_logged = true
            self.logger:emit(
                "WARN",
                "helicopter_partner_ui_description_override_failed",
                { error = reflected_value_text(error_message) }
            )
        end
    end
    return nil
end

function HelicopterService:partner_description_lookup_failed(reason)
    self.root.helicopter.partner_ui_description_failures =
        self.root.helicopter.partner_ui_description_failures + 1
    if not self.partner_description_lookup_warning_logged then
        self.partner_description_lookup_warning_logged = true
        self.logger:emit("WARN", "helicopter_partner_description_lookup_failed", {
            reason = reason,
        })
    end
    return nil
end

-- Current stock menu/Palbox graphs request the formatted body. These native
-- void functions pass Context followed by their declared parameters, with no
-- extra return-value argument. Only this synchronous call owns the wrappers.
function HelicopterService:on_partner_formatted_description(
    _context_parameter, world_context_parameter, instance_id_parameter, out_text_parameter
)
    if not self.active or self.user_enabled ~= true then return nil end
    local world = unwrap(world_context_parameter)
    local instance_id = unwrap(instance_id_parameter)
    if not self:is_valid(world) or instance_id == nil then
        return self:partner_description_lookup_failed("invalid_world_or_instance")
    end
    local utility = self:pal_utility_default()
    if not self:is_valid(utility) then
        return self:partner_description_lookup_failed("pal_utility_unavailable")
    end
    -- Istance is the spelling of the actual game function, not a typo here.
    local parameter = self.ue:method_object(utility,
        "GetIndividualCharacterParameterByIstanceID", world, instance_id)
    if not parameter.ok then
        return self:partner_description_lookup_failed(parameter.code)
    end
    local character_id = self.ue:method(parameter.value, "GetCharacterID", nil)
    if not character_id.ok or character_id.value == nil then
        return self:partner_description_lookup_failed(character_id.code)
    end
    return self:on_partner_skill_description(nil, world_context_parameter,
        character_id.value, out_text_parameter)
end

function HelicopterService:on_partner_fixed_rank_description(
    _context_parameter, world_context_parameter, character_id_parameter, _rank_parameter, out_text_parameter
)
    return self:on_partner_skill_description(nil, world_context_parameter,
        character_id_parameter, out_text_parameter)
end

function HelicopterService:mounted_damage_reaction_pawn(component)
    if not self:is_valid(component) then
        return nil
    end
    local pawn = self.ue:method_object(component, "GetSelfPawn")
    if pawn.ok and self:is_valid(pawn.value) then
        return pawn.value
    end
    local owner = self.ue:method_object(component, "GetOwner")
    if not owner.ok or not self:is_valid(owner.value) then
        return nil
    end
    local controlled = self.ue:method_object(owner.value, "K2_GetPawn")
    return controlled.ok and self:is_valid(controlled.value)
        and controlled.value or nil
end

-- The stock AI damage component receives a by-value reaction description
-- after HP processing. Even with BlowVelocity/LeanBack disabled, its Blueprint
-- can still push BP_AIAction_BlowAway_C directly from this delegate and stall
-- native Ride. Clear only that exact mounted Zoe reaction description before
-- the Blueprint chooses an AI action; no combat action is cancelled and all
-- ordinary damage, HP and non-mounted reactions remain stock.
-- 세션 스코프 훅 수명. 피격마다 발화하는 훅을 지상에서 상시 유지하면
-- UE4SS 훅 디스패처의 상류 경합(#1372) 표면이 된다. 세션 시작에 설치,
-- ABSENT 복귀에 해제한다.
function HelicopterService:ensure_mounted_damage_reaction_hook()
    if self.mounted_damage_reaction_hook_installed == true then
        return true
    end
    -- This stock Blueprint is normally already loaded with Zoe's AI
    -- controller. Loading it here is read-only and makes the optional hook
    -- deterministic on worlds where no other Pal has taken damage yet.
    if type(self.ue.load_asset) == "function" then
        self.ue:load_asset(
            AI_DAMAGE_REACTION_PACKAGE .. ".BP_AIADamageReaction"
        )
    end
    local reaction_hook = self.hooks:register_hook(
        AI_DAMAGE_REACTION_HOOK.key,
        AI_DAMAGE_REACTION_HOOK.path,
        function(...)
            return self:on_mounted_damage_reaction(...)
        end,
        nil
    )
    self.mounted_damage_reaction_hook_installed = reaction_hook.ok == true
    if not reaction_hook.ok then
        self.root.helicopter.mounted_damage_reaction_hook_failures =
            self.root.helicopter.mounted_damage_reaction_hook_failures + 1
        self.logger:result(
            "WARN",
            "helicopter_damage_reaction_hook_unavailable",
            reaction_hook,
            { gameplay_continues = true }
        )
    end
    return self.mounted_damage_reaction_hook_installed
end

function HelicopterService:release_mounted_damage_reaction_hook(reason)
    if self.mounted_damage_reaction_hook_installed ~= true then
        return
    end
    self.mounted_damage_reaction_hook_installed = false
    self.hooks:unregister(
        AI_DAMAGE_REACTION_HOOK.key,
        reason or "helicopter_session_ended"
    )
end

function HelicopterService:on_mounted_damage_reaction(
    context_parameter,
    reaction_info_parameter
)
    if not self.active or self.user_enabled ~= true
        or self.state ~= HelicopterService.STATES.MOUNTED
    then
        return nil
    end
    local component = unwrap(context_parameter)
    local pawn = self:mounted_damage_reaction_pawn(component)
    if not self:is_same(pawn, self.zoe) then
        return nil
    end

    self.root.helicopter.mounted_damage_reaction_hook_events =
        self.root.helicopter.mounted_damage_reaction_hook_events + 1
    local reaction_info = unwrap(reaction_info_parameter)
    if reaction_info == nil then
        self.root.helicopter.mounted_damage_reaction_hook_failures =
            self.root.helicopter.mounted_damage_reaction_hook_failures + 1
        return nil
    end

    local original = {}
    local written, write_error = pcall(function()
        original.is_blow = unwrap(reaction_info.IsBlow)
        original.is_large_down = unwrap(reaction_info.IsLargeDown)
        original.is_lean_back = unwrap(reaction_info.IsLeanBackAnime)
        original.is_stun = unwrap(reaction_info.IsStan)
        reaction_info.IsBlow = false
        reaction_info.IsLargeDown = false
        reaction_info.IsLeanBackAnime = false
        reaction_info.IsStan = false
        local velocity = unwrap(reaction_info.BlowVelocity)
        if velocity ~= nil then
            velocity.X = 0.0
            velocity.Y = 0.0
            velocity.Z = 0.0
        end

        -- Hook parameters expose set() on current UE4SS builds. Struct field
        -- writes already target the parameter storage; the explicit set keeps
        -- compatibility with builds that return a temporary struct wrapper.
        local setter = reaction_info_parameter
            and reaction_info_parameter.set or nil
        if type(setter) == "function" then
            reaction_info_parameter:set(reaction_info)
        end
    end)
    local verified_ok, verified = pcall(function()
        return unwrap(reaction_info.IsBlow) == false
            and unwrap(reaction_info.IsLargeDown) == false
            and unwrap(reaction_info.IsLeanBackAnime) == false
            and unwrap(reaction_info.IsStan) == false
    end)
    if not written or not verified_ok or verified ~= true then
        self.root.helicopter.mounted_damage_reaction_hook_failures =
            self.root.helicopter.mounted_damage_reaction_hook_failures + 1
        self.logger:emit("WARN",
            "helicopter_mounted_damage_reaction_hook_failed", {
                error = reflected_value_text(write_error),
                reaction_component = self:address(component)
                    or "unavailable",
            })
        return nil
    end

    self.root.helicopter.mounted_damage_reaction_hook_suppressions =
        self.root.helicopter.mounted_damage_reaction_hook_suppressions + 1
    self.logger:emit("INFO",
        "helicopter_mounted_damage_reaction_suppressed", {
            original_is_blow = original.is_blow,
            original_is_large_down = original.is_large_down,
            original_is_lean_back = original.is_lean_back,
            original_is_stun = original.is_stun,
            reaction_component = self:address(component) or "unavailable",
        })
    -- 플래그 억제만으로는 OnEachDamage 의 확률 플린치·스텝 푸시를 막지
    -- 못한다 (2026-08-18 16회 피격 전부 플래그 false 인데 조작 불능 재현).
    -- 훅 밖 0ms 청소가 침입 반응 액션을 읽고 필요 시 끊는다.
    self:schedule_mounted_hit_reaction_cancel()
    return nil
end

-- 스톡 지도 아이콘 갱신 직후, 탑승 중이면 로컬 화살표 각도만 기체의
-- 시각적 방향(VisualProxy yaw)으로 덮는다. 스톡 위젯 패키지·다른 플레이어
-- 아이콘·비탑승 동작은 그대로다. 이 훅은 지도 UI 가 아이콘을 갱신할 때만
-- 발화하므로 평시 비용이 없다. 금지 경로 준수: 플레이어/조이의 실제
-- ActorRotation 은 읽지도 쓰지도 않는다 — 프록시는 모드 소유 시각
-- 액터이며 그 방향이 곧 화면의 기체 방향이다.
-- 프로브: 훅이 발화하는지, 어느 지점에서 빠지는지, 쓰기가 실패하는지를
-- 세대당 결과별 1회 로그로 남긴다. 2026-08-18 실게임에서 정렬 성공 로그가
-- 0회였는데 실패가 전혀 보이지 않아 원인(미발화 vs 조용한 실패)을 구분할
-- 수 없었다.
function HelicopterService:record_map_icon_probe(outcome, detail)
    if type(self.map_icon_probe_logged) ~= "table"
        or self.map_icon_probe_generation ~= self.root.actor_generation
    then
        self.map_icon_probe_logged = {}
        self.map_icon_probe_counts = {}
        self.map_icon_probe_generation = self.root.actor_generation
    end
    if type(self.map_icon_probe_counts) ~= "table" then
        self.map_icon_probe_counts = {}
    end
    self.map_icon_probe_counts[outcome] =
        (self.map_icon_probe_counts[outcome] or 0) + 1
    if self.map_icon_probe_logged[outcome] == true then
        return
    end
    self.map_icon_probe_logged[outcome] = true
    self.logger:emit("INFO", "helicopter_map_icon_probe", {
        detail = detail or "none",
        outcome = outcome,
        state = tostring(self.state),
    })
end

-- 결과별 누적 수를 "이름=수,..." 로 요약한다. 어떤 갱신 경로가 몇 번
-- 스킵·교정됐는지가 지도 간헐 결함 판정의 핵심 수치다.
function HelicopterService:map_icon_probe_counts_text()
    local counts = self.map_icon_probe_counts
    if type(counts) ~= "table" then
        return "none"
    end
    local parts = {}
    for outcome, count in pairs(counts) do
        parts[#parts + 1] = tostring(outcome) .. "=" .. tostring(count)
    end
    if #parts == 0 then
        return "none"
    end
    table.sort(parts)
    return table.concat(parts, ",")
end

-- UpdateMapInfo pre 훅. 탑승 중 로컬 아이콘에 두 가지를 함께 한다.
-- (1) MapInfo 파라미터의 Transform 회전을 기체 방향으로 직접 편집 —
-- 본문이 읽는 바로 그 프레임 메모리라, 전파가 실증되지 않은 네이티브
-- 반환 편집(run13: overridden 발화에도 화살표 불변)과 달리 소비가
-- 구조적으로 보장된다. (2) Is Local 을 본문 실행 동안만 꺼서
-- SelectRotator 가 그 (교정된) 파라미터 회전 분기를 타게 한다. 두 쓰기
-- 모두 직후 재독으로 실제 반영을 검증해 결과별 프로브로 남긴다 —
-- run13 은 "적용 로그는 찍히는데 화면 불변"이었으므로, 쓰기 유효성
-- 자체를 로그가 증명해야 한다. 0ms 예약이 플래그를 복원하고, 비-PvP
-- 에서 Is Local 의 다른 소비자는 없다(바이트코드 전수 확인). 위젯
-- 각도·인스턴스 캐시는 일절 만지지 않는다.
function HelicopterService:on_map_icon_update_begin(
    widget_parameter,
    map_info_parameter
)
    if not self.active
        or self.user_enabled ~= true
        or self.state ~= HelicopterService.STATES.MOUNTED
    then
        self:record_map_icon_probe("not_mounted")
        return nil
    end
    -- 생존 신고: 네이티브 쪽 1 Hz 프로브가 이 시각의 정체(>3초)를
    -- "위젯 훅 조용히 사망" 서명으로 승격한다.
    self.map_icon_widget_hook_last_fired_at = self:clock_now()
    local widget = unwrap(widget_parameter)
    if widget == nil or not self:is_valid(widget) then
        self:record_map_icon_probe("widget_missing")
        return nil
    end
    -- 아이콘 신원은 Is Local 이 아니라 MapInfo 의 PlayerName 으로
    -- 판별한다. 2026-08-20 실게임("한참 기다리면 한 번 정도 수정")의
    -- 원인: 로컬 아이콘이 Is Local=false 상태로 갱신되는 호출(생성 직후
    -- 등)을 종전 코드가 원격으로 오인해 스킵했고, 그 스킵된 본문은
    -- 보정 없는 스톡 MapInfo 회전을 그대로 그렸다. 이름이 로컬
    -- 플레이어와 다를 때만 진짜 원격이다(이름을 못 읽으면 단일
    -- 플레이어로 간주하고 진행).
    local info_name = nil
    pcall(function()
        local info = unwrap(map_info_parameter)
        if info ~= nil then
            info_name = comparable_text(info.PlayerName)
        end
    end)
    -- 깨끗한 문자열 불일치만 원격이다. 어느 쪽이든 래퍼 문자열로만
    -- 읽히면 판별 불가 = 로컬로 진행한다(0.7.4 실게임: 이 판독이
    -- 래퍼로 나와 로컬 아이콘을 원격으로 오판, 보정 전면 스킵). 협동
    -- 원격 보호는 네이티브 훅의 로컬 확정 게이트가 담당한다.
    local local_name = comparable_text(self.mounted_player_name)
    if type(local_name) == "string" and local_name ~= ""
        and type(info_name) == "string" and info_name ~= ""
        and info_name ~= local_name
    then
        self:record_map_icon_probe("remote_icon")
        return nil
    end
    local heading_probe = {}
    local heading_yaw = self:mounted_map_heading(heading_probe)
    if heading_yaw == nil then
        self:record_map_icon_probe("heading_unavailable")
        return nil
    end
    -- 보정 프로브: UpdateMapInfo(~0.5 Hz)와 SetPlayerStateMapInfo(~2 Hz)
    -- 가 함께 이 훅을 지나므로 1초 스로틀로 기록한다. 화살표가 상수만큼
    -- 어긋나면 이 줄과 사용자 관찰의 대조가 그 상수와 소스를 즉시
    -- 특정한다. player_actor_yaw 는 스톡 Is Local 분기가 그렸을 값
    -- (폰 ActorRotation)이다.
    local helicopter = self.root.helicopter
    local flips = (helicopter.map_icon_local_flips or 0) + 1
    local probe_now = self:clock_now()
    if probe_now >= (self.next_map_heading_probe_log_at or 0.0) then
        self.next_map_heading_probe_log_at = probe_now + 1.0
        self.logger:emit("INFO", "helicopter_map_heading_probe", {
            control_yaw = heading_probe.control_yaw or "unavailable",
            visual_component_yaw =
                heading_probe.visual_component_yaw or "unavailable",
            player_actor_yaw = heading_probe.player_actor_yaw or "unavailable",
            proxy_actor_yaw = heading_probe.proxy_actor_yaw or "unavailable",
            source = heading_probe.source or "unavailable",
            outcomes = self:map_icon_probe_counts_text(),
            written_yaw = math.floor(heading_yaw + 0.5),
        })
    end
    local half = math.rad(heading_yaw) * 0.5
    local sin_half = math.sin(half)
    local cos_half = math.cos(half)
    local param_verified = false
    pcall(function()
        local info = unwrap(map_info_parameter)
        if info == nil then
            return
        end
        local transform = unwrap(info.Transform)
        local rotation = transform ~= nil and unwrap(transform.Rotation)
            or nil
        if rotation == nil then
            return
        end
        rotation.X = 0.0
        rotation.Y = 0.0
        rotation.Z = sin_half
        rotation.W = cos_half
        -- 새 래퍼 체인으로 재독해 캐시가 아닌 실제 메모리를 확인한다.
        local reread = unwrap(unwrap(info.Transform).Rotation)
        local observed = reread ~= nil and tonumber(reread.Z) or nil
        param_verified = observed ~= nil
            and math.abs(observed - sin_half) < 0.01
    end)
    self:record_map_icon_probe(
        param_verified
            and "param_rotation_verified"
            or "param_rotation_ineffective"
    )
    -- Is Local 이 이미 꺼져 있는 호출은 본문이 그대로 (교정된) MapInfo
    -- 분기를 타므로 플립이 필요 없다. 켜져 있을 때만 본문 실행 동안
    -- 잠깐 끄고 0ms 예약이 복원한다.
    local is_local = nil
    pcall(function()
        is_local = unwrap(widget["Is Local"])
    end)
    if is_local ~= true then
        self:record_map_icon_probe("param_only_local_off")
        return nil
    end
    local flip_verified = false
    pcall(function()
        widget["Is Local"] = false
        flip_verified = unwrap(widget["Is Local"]) == false
    end)
    if not flip_verified then
        self:record_map_icon_probe("local_flip_write_ineffective")
        return nil
    end
    helicopter.map_icon_local_flips = flips
    self:record_map_icon_probe("local_flip_applied")
    local service = self
    local previous_context = self.map_icon_local_restore_context
    if type(previous_context) == "table" then
        previous_context.retired = true
        previous_context.widget = nil
    end
    local restore_context = {
        retirement_serial = self.recall_retirement_serial or 0,
        retired = false,
        widget = widget,
    }
    self.map_icon_local_restore_context = restore_context
    local restore_scheduled = self.root.actions:schedule_unique(
        "zsf_map_icon_local_restore",
        0,
        self.root:make_actor_token(self.root:next_action_id()),
        function()
            if restore_context.retired == true
                or service.recall_retirement_serial
                    ~= restore_context.retirement_serial
            then
                return Result.ok(
                    false,
                    "map_icon_local_restore_deployment_retired",
                    "map_icon_local_flip"
                )
            end
            local restored = pcall(function()
                local restore_widget = restore_context.widget
                if service:is_valid(restore_widget) then
                    restore_widget["Is Local"] = true
                end
            end)
            restore_context.retired = true
            restore_context.widget = nil
            if service.map_icon_local_restore_context == restore_context then
                service.map_icon_local_restore_context = nil
            end
            if not restored then
                service:record_map_icon_probe("local_restore_failed")
            end
            return Result.ok(
                restored,
                "map_icon_local_restored",
                "map_icon_local_flip"
            )
        end
    )
    if not restore_scheduled.ok or restore_scheduled.value == false then
        pcall(function()
            if self:is_valid(restore_context.widget) then
                restore_context.widget["Is Local"] = true
            end
        end)
        restore_context.retired = true
        restore_context.widget = nil
        if self.map_icon_local_restore_context == restore_context then
            self.map_icon_local_restore_context = nil
        end
    end
    return nil
end

-- 탑승 중 지도 화살표가 가리켜야 할 yaw. 1순위 소스는 카메라
-- ControlRotation 이다 — 바닐라 날탈은 정지 중에도 탈것이 카메라
-- 방향으로 돌아서 화살표가 항상 카메라를 따르는데, 우리 기체 시각은
-- 수평속도 25 초과에서만 2.0/3.2 이중 interp 로 카메라를 뒤늦게 쫓고
-- 호버링에서는 마지막 이동 방향에 동결된다. 2026-08-20 실게임 판정
-- ("맞을 때도 있고 아닐 때도 있다")의 정체가 바로 이 시각 소스의
-- 지연·동결이었다. run14 의 ControlRotation 기각은 당시 미훅
-- SetPlayerStateMapInfo 가 폰 회전으로 화살표를 덮어쓰던 시기의 오염된
-- 판정이라 무효다(둘 다 훅된 지금은 기록값이 그대로 그려짐을 프로브로
-- 확인). 컨트롤러가 없으면 기체 시각, 그다음 프록시 액터 yaw 로
-- 폴백한다. probe 테이블이 오면 후보 각도들을 채워 진단에 쓴다.
-- 이동 판정 히스테리시스. 시각 기체는 수평 속도 25 이상에서만 카메라를
-- 쫓으므로 그 경계를 감싸는 진입 30 / 이탈 20 으로 화살표 소스가
-- 경계에서 깜빡이지 않게 한다.
local MAP_HEADING_VELOCITY_ENTER = 30.0
local MAP_HEADING_VELOCITY_EXIT = 20.0

local function shortest_arc_delta(from_yaw, to_yaw)
    local delta = (to_yaw - from_yaw) % 360.0
    if delta > 180.0 then
        delta = delta - 360.0
    end
    return delta
end

function HelicopterService:mounted_map_heading(probe)
    local heading_yaw = nil
    local heading_source = nil
    -- 이동 중에는 화살표가 실제 비행 방향(속도 벡터)이어야 한다. 이
    -- 기체는 바닐라 비행 탈것과 달리 정지 중 카메라로 기수를 돌리지
    -- 않고(속도 25 미만 무추적 + 이중 보간 지연) 카메라는 자유 궤도라,
    -- 카메라 요를 쓰면 "보는 방향"이지 "가는 방향"이 아니다(0.6.3 의
    -- 미판정 결함). 정지 중에만 바닐라 의미론대로 카메라 요를 쓴다.
    pcall(function()
        local velocity_pawn = nil
        if self:is_valid(self.player) then
            velocity_pawn = self.player
        elseif self:is_valid(self.zoe) then
            velocity_pawn = self.zoe
        end
        if velocity_pawn == nil then
            return
        end
        local called, velocity = reflected_call(velocity_pawn, "GetVelocity")
        velocity = unwrap(velocity)
        if not called or velocity == nil then
            return
        end
        local vx = tonumber(unwrap(velocity.X))
        local vy = tonumber(unwrap(velocity.Y))
        if vx == nil or vy == nil then
            return
        end
        local horizontal_speed = math.sqrt(vx * vx + vy * vy)
        if probe ~= nil then
            probe.horizontal_speed = math.floor(horizontal_speed + 0.5)
        end
        local moving = self.map_heading_regime == "velocity"
        if moving then
            moving = horizontal_speed >= MAP_HEADING_VELOCITY_EXIT
        else
            moving = horizontal_speed >= MAP_HEADING_VELOCITY_ENTER
        end
        self.map_heading_regime = moving and "velocity" or "stationary"
        if moving then
            local velocity_yaw = math.deg(math.atan(vy, vx))
            if probe ~= nil then
                probe.velocity_yaw = math.floor(velocity_yaw + 0.5)
            end
            heading_yaw = velocity_yaw
            heading_source = "velocity"
        end
    end)
    if heading_yaw == nil or probe ~= nil then
        pcall(function()
            if self:is_valid(self.player_controller) then
                local called, control = reflected_call(
                    self.player_controller,
                    "GetControlRotation"
                )
                control = unwrap(control)
                if called and control ~= nil then
                    local control_yaw = tonumber(control.Yaw)
                    if probe ~= nil and control_yaw ~= nil then
                        probe.control_yaw = math.floor(control_yaw + 0.5)
                    end
                    if control_yaw ~= nil and heading_yaw == nil then
                        heading_yaw = control_yaw
                        heading_source = "control_rotation"
                    end
                end
            end
        end)
    end
    if heading_yaw == nil or probe ~= nil then
        pcall(function()
            if self:is_valid(self.helicopter_visual) then
                local rotation = self.helicopter_visual:K2_GetComponentRotation()
                local yaw = tonumber(rotation.Yaw)
                if yaw ~= nil then
                    if probe ~= nil then
                        probe.visual_component_yaw = math.floor(yaw + 0.5)
                    end
                    if heading_yaw == nil then
                        heading_yaw = yaw
                        heading_source = "visual_component"
                    end
                end
            end
        end)
    end
    -- The proxy actor's yaw is a real fallback, not a probe-only value. The
    -- probe==nil data path (GetPlayerInfoForMap) must reach the same answer
    -- as the icon hook when the visual component and controller reads fail.
    if heading_yaw == nil then
        pcall(function()
            local proxy = self.controller_actor
            if self:is_valid(proxy) then
                local rotation = proxy:K2_GetActorRotation()
                local yaw = tonumber(rotation.Yaw)
                if yaw ~= nil then
                    heading_yaw = yaw
                    heading_source = "proxy_actor"
                end
            end
        end)
    end
    if probe ~= nil then
        probe.source = heading_source or "unavailable"
        pcall(function()
            local proxy = self.controller_actor
            if self:is_valid(proxy) then
                local rotation = proxy:K2_GetActorRotation()
                probe.proxy_actor_yaw =
                    math.floor((tonumber(rotation.Yaw) or 0) + 0.5)
            end
        end)
        pcall(function()
            if self:is_valid(self.player) then
                local rotation = self.player:K2_GetActorRotation()
                probe.player_actor_yaw =
                    math.floor((tonumber(rotation.Yaw) or 0) + 0.5)
            end
        end)
        -- 소유자 판별(0.8.0): 폰 요가 조이 루트를 상수 오프셋으로
        -- 따르면 부착 합성(쓰기 소유 안전), 카메라를 표본마다 따르면
        -- 살아있는 기록자(억제 필요), 무상관이면 자유(최안전).
        pcall(function()
            if self:is_valid(self.zoe) then
                local rotation = self.zoe:K2_GetActorRotation()
                probe.zoe_root_yaw =
                    math.floor((tonumber(rotation.Yaw) or 0) + 0.5)
            end
        end)
        pcall(function()
            if self:is_valid(self.ride_marker) then
                local rotation = self.ride_marker:K2_GetComponentRotation()
                probe.marker_component_yaw =
                    math.floor((tonumber(rotation.Yaw) or 0) + 0.5)
            end
        end)
        if type(probe.player_actor_yaw) == "number"
            and type(probe.zoe_root_yaw) == "number"
        then
            probe.pawn_vs_zoe_delta = math.floor(
                shortest_arc_delta(
                    probe.zoe_root_yaw,
                    probe.player_actor_yaw
                ) + 0.5
            )
        end
    end
    return heading_yaw
end

-- 소스 수준 방향 수리(0.8.0, 사용자 지시 "덮어씌우는 방식 말고 현재
-- 방향을 읽을 수 있게"): 탑승 중 로컬 폰의 ActorRotation 요 자체가
-- 체제 게이트 방향(이동=속도/정지=카메라)을 실도록 매 틱 쓴다. 스톡
-- 지도 위젯의 로컬 분기(SelectRotator 의 폰 ActorRotation)가 훅 없이
-- 진실을 그리게 하는 유일한 길이다. 과거의 "폰 회전 쓰기 금지"는
-- 두 겹이었다: 읽기 금지는 "폰 요가 틀린 값"이라는 측정(이 수리가
-- 그 전제 자체를 바꾼다), 쓰기 금지는 비지도 계보(0.4.1 100ms 덮어
-- 쓰기·P2 조준 스냅)의 상속 예방이며 2d5df8a 선례가 범위 한정
-- 해제의 적법 절차를 확립했다. 안전 계약: 요만(피치·롤 보존), MOUNTED
-- 동안만(이탈 즉시 구조적 정지), 검증 재판독, 그리고 네이티브 기록자
-- 와의 싸움 금지 - 되돌림·검증실패가 누적되면 세션 내 자가비활성
-- 하고 기존 훅 벨트(이번 릴리스 유지)가 화살표를 계속 담당한다.
-- 컨트롤 회전 쓰기는 여전히 영구 금지(카메라 입력이자 정지 체제의
-- 판독 소스 - 원장이 토큰으로 봉인).
local PAWN_HEADING_CONVERGED_DEGREES = 1.5
local PAWN_HEADING_VERIFY_DEGREES = 2.0
local PAWN_HEADING_REVERT_DEGREES = 15.0
local PAWN_HEADING_MAX_VERIFY_FAILURES = 5
local PAWN_HEADING_MAX_REVERTS = 10
-- 틱당 최대 회전(도). 체제 전환(속도<->카메라)의 급반전을 완만하게
-- 만든다(2026-08-22 사용자: "방향이 확확 바뀌네" - 10Hz x30도 =
-- 300도/초, 180도 반전에 0.6초).
local PAWN_HEADING_SLEW_DEGREES = 30.0

function HelicopterService:sync_mounted_pawn_heading(now)
    if not self.active
        or self.state ~= HelicopterService.STATES.MOUNTED
    then
        return
    end
    local sync = self.pawn_heading_sync
    if sync ~= nil and sync.session_token ~= self.session_token then
        -- Revert/verification failures belong to one summoned helicopter.
        -- A later summon must probe its own player and native rotation owner.
        self.pawn_heading_sync = nil
        sync = nil
    end
    if sync ~= nil and sync.disabled then
        return
    end
    if not self:is_valid(self.player) then
        return
    end
    if sync == nil then
        sync = {
            session_token = self.session_token,
            converged = 0,
            disabled = false,
            last_written_yaw = nil,
            next_probe_at = 0.0,
            reverts = 0,
            verify_failures = 0,
            writes = 0,
        }
        self.pawn_heading_sync = sync
    end
    local heading = self:mounted_map_heading(nil)
    if heading == nil then
        return
    end
    local read_ok, before = pcall(function()
        return self.player:K2_GetActorRotation()
    end)
    if not read_ok or before == nil then
        return
    end
    local before_yaw = tonumber(unwrap(before.Yaw))
    local before_pitch = tonumber(unwrap(before.Pitch)) or 0.0
    local before_roll = tonumber(unwrap(before.Roll)) or 0.0
    if before_yaw == nil then
        return
    end
    -- 되돌림 감지: 직전 검증 쓰기와 현재 판독의 괴리가 크면 살아있는
    -- 네이티브 기록자가 사이에서 되돌린 것이다(싸움 금지 - 누적 시
    -- 자가비활성, 다음 수선은 억제 스위치 증거 기반으로).
    if sync.last_written_yaw ~= nil
        and math.abs(shortest_arc_delta(sync.last_written_yaw, before_yaw))
            > PAWN_HEADING_REVERT_DEGREES
    then
        sync.reverts = sync.reverts + 1
    end
    local emit_probe = false
    if log_enabled(self.logger, "INFO") then
        local probe_now = tonumber(now) or self:clock_now()
        emit_probe = probe_now >= (sync.next_probe_at or 0.0)
        if emit_probe then
            sync.next_probe_at = probe_now + 1.0
        end
    end
    local delta = shortest_arc_delta(before_yaw, heading)
    local after_yaw = before_yaw
    if math.abs(delta) <= PAWN_HEADING_CONVERGED_DEGREES then
        sync.converged = sync.converged + 1
    else
        -- 슬루 제한: 목표를 향해 틱당 최대 30도씩만 돈다.
        local step = delta
        if step > PAWN_HEADING_SLEW_DEGREES then
            step = PAWN_HEADING_SLEW_DEGREES
        elseif step < -PAWN_HEADING_SLEW_DEGREES then
            step = -PAWN_HEADING_SLEW_DEGREES
        end
        local target_step_yaw = before_yaw + step
        local wrote = pcall(function()
            self.player:K2_SetActorRotation({
                Pitch = before_pitch,
                Yaw = target_step_yaw,
                Roll = before_roll,
            }, false)
        end)
        -- 검증 재판독(반환값 불신 - 이 빌드의 래퍼 선례).
        local verify_ok, after = pcall(function()
            return self.player:K2_GetActorRotation()
        end)
        after_yaw = verify_ok and after ~= nil
            and tonumber(unwrap(after.Yaw)) or nil
        if wrote and after_yaw ~= nil
            and math.abs(shortest_arc_delta(after_yaw, target_step_yaw))
                <= PAWN_HEADING_VERIFY_DEGREES
        then
            sync.writes = sync.writes + 1
            sync.last_written_yaw = after_yaw
        else
            sync.verify_failures = sync.verify_failures + 1
            after_yaw = after_yaw or before_yaw
        end
    end
    if not sync.disabled
        and (sync.verify_failures >= PAWN_HEADING_MAX_VERIFY_FAILURES
            or sync.reverts >= PAWN_HEADING_MAX_REVERTS)
    then
        sync.disabled = true
        self.logger:emit("WARN", "helicopter_pawn_heading_sync_disabled", {
            reverts = sync.reverts,
            verify_failures = sync.verify_failures,
        })
    end
    if emit_probe then
        self.logger:emit("INFO", "helicopter_pawn_heading_sync", {
            converged = sync.converged,
            delta_after = after_yaw ~= nil
                and math.floor(
                    shortest_arc_delta(after_yaw, heading) + 0.5)
                or "unreadable",
            pawn_yaw_before = math.floor(before_yaw + 0.5),
            reverts = sync.reverts,
            target_yaw = math.floor(heading + 0.5),
            verify_failures = sync.verify_failures,
            writes = sync.writes,
        })
    end
end

-- 지도 데이터 소스 교정. 탑승 중 GetPlayerInfoForMap 의 반환 Transform
-- 회전을 기체 방향(ControlRotation yaw)으로 바꾼다. 로컬 플레이어의
-- 상태가 아니면 손대지 않는다(읽기 실패는 단일 플레이어로 간주하고
-- 진행). 위치·스케일·다른 필드는 무접촉.
function HelicopterService:on_player_map_info(
    state_parameter,
    return_parameter
)
    if not self.active
        or self.user_enabled ~= true
        or self.state ~= HelicopterService.STATES.MOUNTED
        or return_parameter == nil
    then
        return nil
    end
    -- 로컬 확정일 때만 덮어쓴다. 원격 PlayerState 는 컨트롤러가 무효로
    -- 읽히므로 과거의 "유효하고 다르면 원격" 검사는 협동에서 원격
    -- 아이콘까지 로컬 기수로 덮었다. 판별 불가는 건드리지 않는다 -
    -- 로컬 아이콘은 위젯 경로의 PlayerName 판별이 이중으로 잡는다.
    local local_confirmed = false
    pcall(function()
        local state = unwrap(state_parameter)
        if not self:is_valid(state) or not self:is_valid(self.player_controller) then
            return
        end
        local called, owner = pcall(function()
            return unwrap(state:GetPlayerController())
        end)
        if called and self:is_valid(owner)
            and self:is_same(owner, self.player_controller)
        then
            local_confirmed = true
        end
    end)
    if not local_confirmed then
        self:record_map_icon_probe("info_not_local_confirmed")
        return nil
    end
    -- 1 Hz 프로브 미러 + 위젯 훅 생존 감시: 위젯 훅이 클래스 재인스턴스
    -- 등으로 조용히 죽으면(R2) 네이티브 프로브만 남는다 - 그 서명을
    -- WARN 으로 승격해 다음 수선의 결정 근거로 만든다.
    local now_clock = self:clock_now()
    local probe = nil
    if now_clock ~= nil
        and now_clock >= (self.next_map_info_probe_at or 0)
    then
        self.next_map_info_probe_at = now_clock + 1.0
        probe = {}
    end
    local heading_yaw = self:mounted_map_heading(probe)
    if probe ~= nil then
        probe.written_yaw = heading_yaw ~= nil
            and math.floor(heading_yaw + 0.5) or "unavailable"
        self.logger:emit("INFO", "helicopter_map_info_heading_probe", probe)
        local widget_last = self.map_icon_widget_hook_last_fired_at
        local mount_serial = self.root.helicopter.mount_count
        if widget_last ~= nil
            and now_clock - widget_last > 3.0
            and self.map_icon_widget_silence_warned_at ~= mount_serial
        then
            self.map_icon_widget_silence_warned_at = mount_serial
            self.logger:emit("WARN", "helicopter_map_icon_widget_hook_silent", {
                seconds_since_widget_hook = math.floor(
                    now_clock - widget_last + 0.5),
            })
        end
    end
    if heading_yaw == nil then
        return nil
    end
    local helicopter = self.root.helicopter
    local edited = pcall(function()
        local info = unwrap(return_parameter)
        if info == nil then
            error("map info unavailable")
        end
        local transform = unwrap(info.Transform)
        if transform == nil then
            error("map transform unavailable")
        end
        local rotation = unwrap(transform.Rotation)
        if rotation == nil then
            error("map rotation unavailable")
        end
        local half = math.rad(heading_yaw) * 0.5
        rotation.X = 0.0
        rotation.Y = 0.0
        rotation.Z = math.sin(half)
        rotation.W = math.cos(half)
        local setter = return_parameter
            and return_parameter.set or nil
        if type(setter) == "function" then
            return_parameter:set(info)
        end
    end)
    if edited then
        helicopter.map_info_rotation_overrides =
            (helicopter.map_info_rotation_overrides or 0) + 1
        if helicopter.map_info_logged_generation
            ~= self.root.actor_generation
        then
            helicopter.map_info_logged_generation =
                self.root.actor_generation
            self.logger:emit("INFO",
                "helicopter_map_info_rotation_overridden", {
                    applied_yaw = math.floor(heading_yaw + 0.5),
                    source = "mounted_map_heading_regime",
                })
        end
    else
        helicopter.map_info_rotation_failures =
            (helicopter.map_info_rotation_failures or 0) + 1
        self:record_map_icon_probe("map_info_edit_failed")
    end
    return nil
end

function HelicopterService:ensure_map_icon_hook()
    if self.map_icon_hook_installed == true then
        return Result.ok(false, "map_icon_hook_current", "helicopter_hooks")
    end
    local function register()
        -- pre 훅이다. BP 스크립트 훅의 post 콜백은 이 UE4SS 빌드에서
        -- 발화하지 않는다 (2026-08-19 run11 계측).
        return self.hooks:register_hook(
            MAP_ICON_PLAYER_HOOK.key,
            MAP_ICON_PLAYER_HOOK.path,
            function(...)
                return self:on_map_icon_update_begin(...)
            end
        )
    end
    -- 지도 위젯 BP 는 지연 로드된다. 등록 전에 클래스를 읽어 들여 첫
    -- 시도가 ERROR 소음 없이 성공하게 하고, 그래도 실패하면 다음 탑승
    -- 확정이 재시도한다.
    if type(self.ue.load_asset) == "function" then
        self.ue:load_asset(
            MAP_ICON_PLAYER_PACKAGE .. ".WBP_Map_IconPlayer"
        )
    end
    -- 소스 교정 훅. 지도 데이터의 회전 자체를 바꿔 스톡이 우리 값을
    -- 그리게 한다 — 이게 핵심 승부처다.
    local info_hook = self.hooks:register_hook(
        PLAYER_MAP_INFO_HOOK.key,
        PLAYER_MAP_INFO_HOOK.path,
        nil,
        function(...)
            return self:on_player_map_info(...)
        end
    )
    if not info_hook.ok then
        self.logger:result(
            "WARN",
            "helicopter_player_map_info_hook_unavailable",
            info_hook,
            { gameplay_continues = true }
        )
    end
    local function accepted(result)
        -- A partial failure retries both hooks on the next boarding, so the
        -- half that already succeeded reports duplicate_registration; that
        -- duplicate means the live hook is already in place.
        return result.ok == true or result.code == "duplicate_registration"
    end
    local registered = register()
    -- 두 번째 화살표 기록자. 고빈도(~2 Hz) 쪽이라 이 훅이 빠지면 저빈도
    -- UpdateMapInfo 편집은 다음 SetPlayerStateMapInfo 호출이 폰 회전으로
    -- 즉시 덮어쓴다 (2026-08-20 실게임 판정의 직접 원인).
    local state_registered = self.hooks:register_hook(
        MAP_ICON_STATE_HOOK.key,
        MAP_ICON_STATE_HOOK.path,
        function(...)
            return self:on_map_icon_update_begin(...)
        end
    )
    if not accepted(state_registered) then
        self.logger:result(
            "WARN",
            "helicopter_map_icon_state_hook_unavailable",
            state_registered,
            { gameplay_continues = true }
        )
    end
    -- 네이티브 소스 훅도 설치 플래그에 포함한다. 빠지면 한 번의 등록
    -- 실패가 WARN 한 줄로 끝나고 재시도가 영원히 오지 않았다.
    self.map_icon_hook_installed = accepted(registered)
        and accepted(state_registered)
        and accepted(info_hook)
    if not accepted(registered) then
        self.logger:result(
            "WARN",
            "helicopter_map_icon_hook_unavailable",
            registered,
            { gameplay_continues = true }
        )
    end
    return registered
end

function HelicopterService:ensure_partner_coop_request_hook()
    if self.partner_coop_request_hook_installed == true then
        return Result.ok(
            false,
            "partner_coop_request_hook_current",
            "helicopter_hooks"
        )
    end
    if not self.active or not self:is_valid(self.player_controller) then
        return Result.ok(
            false,
            "partner_coop_request_controller_unavailable",
            "helicopter_hooks"
        )
    end

    local controller_address = self:address(self.player_controller)
    local now = self:clock_now()
    if controller_address == nil then
        return Result.ok(
            false,
            "partner_coop_request_controller_unaddressable",
            "helicopter_hooks"
        )
    end
    if self.partner_coop_request_hook_attempt_address == controller_address
        and now < (self.partner_coop_request_hook_retry_at or 0.0)
    then
        return Result.ok(
            false,
            "partner_coop_request_hook_retry_wait",
            "helicopter_hooks"
        )
    end

    self.partner_coop_request_hook_attempt_address = controller_address
    self.partner_coop_request_hook_retry_at = now + 3.0
    local registered = self.hooks:register_hook(
        PARTNER_COOP_REQUEST_HOOK.key,
        PARTNER_COOP_REQUEST_HOOK.path,
        function(...)
            return self:on_native_partner_coop_requested(...)
        end,
        nil
    )
    local accepted = registered.ok == true
        or registered.code == "duplicate_registration"
    self.partner_coop_request_hook_installed = accepted
    if accepted then
        self.root.helicopter.partner_coop_request_hook_installs =
            self.root.helicopter.partner_coop_request_hook_installs + 1
        self.logger:emit("INFO", "helicopter_partner_request_hook_ready", {
            controller_address = controller_address,
            path = PARTNER_COOP_REQUEST_HOOK.path,
        })
    else
        self.root.helicopter.partner_coop_request_hook_failures =
            self.root.helicopter.partner_coop_request_hook_failures + 1
        self.logger:result(
            "WARN",
            "helicopter_partner_request_hook_unavailable",
            registered,
            {
                controller_address = controller_address,
                gameplay_continues = true,
            }
        )
    end
    return registered
end

function HelicopterService:install_hooks()
    if self.hooks_installed then
        return Result.ok(false, "hooks_already_installed", "helicopter_hooks")
    end
    local results = {
        self.hooks:register_hook(
            PLAYER_INTERACTION_HOOK.key,
            PLAYER_INTERACTION_HOOK.path,
            function(context)
                return self:on_player_interaction_started(context)
            end,
            nil
        ),
        self.hooks:register_hook(
            PARTNER_RESTRICTION_HOOK.key,
            PARTNER_RESTRICTION_HOOK.path,
            nil,
            function(...)
                return self:on_partner_restriction_query(...)
            end
        ),
        self.hooks:register_hook(
            PARTNER_SKILL_NAME_HOOK.key,
            PARTNER_SKILL_NAME_HOOK.path,
            nil,
            function(...)
                return self:on_partner_skill_name(...)
            end
        ),
        self.hooks:register_hook(
            PARTNER_SKILL_DESCRIPTION_HOOK.key,
            PARTNER_SKILL_DESCRIPTION_HOOK.path,
            nil,
            function(...)
                return self:on_partner_skill_description(...)
            end
        ),
        self.hooks:register_hook(
            PARTNER_FORMATTED_DESCRIPTION_HOOK.key,
            PARTNER_FORMATTED_DESCRIPTION_HOOK.path,
            nil,
            function(...) return self:on_partner_formatted_description(...) end
        ),
        self.hooks:register_hook(
            PARTNER_FIXED_RANK_DESCRIPTION_HOOK.key,
            PARTNER_FIXED_RANK_DESCRIPTION_HOOK.path,
            nil,
            function(...) return self:on_partner_fixed_rank_description(...) end
        ),
    }
    -- 탑승 피격 반응 훅(OnDamageReaction)은 지상 전투에서도 피격마다
    -- 발화하는 최다 빈도 UE4SS 훅이라, 상류 훅 디스패처 경합
    -- (UE4SS-RE#1372: 핫 함수 훅 + 초기화 중 오브젝트 = pcall 이 못 잡는
    -- 네이티브 AV)을 피해 헬기 세션 동안에만 설치한다.
    -- set_bp_state 의 ABSENT 전이가 수명을 소유한다.
    -- 지도 아이콘 방향 정렬 훅. 위젯 BP 동기 load_asset 이 서비스 시작
    -- (맵 진입 버스트) 틱에 얹히지 않게 월드 안정 후 지연 단발로 로드와
    -- 등록을 함께 마친다 - 첫 탑승 전에 훅까지 준비되므로 지도 화살표
    -- 연출은 동일하다. 실패해도 게임플레이에는 영향이 없고 다음 탑승
    -- 확정(map_icon_hook_installed ~= true 재시도)이 보험으로 남는다.
    local map_icon_deferred = false
    if self.root.actions ~= nil
        and type(self.root.actions.schedule) == "function"
        and type(self.root.make_token) == "function"
        and type(self.root.next_action_id) == "function"
    then
        local token = self.root:make_token(self.root:next_action_id())
        local scheduled = self.root.actions:schedule(
            "zsf_helicopter_map_icon_warmup",
            3000,
            token,
            function()
                self:ensure_map_icon_hook()
                return Result.ok(
                    true,
                    "map_icon_hook_warmup",
                    "helicopter_hooks"
                )
            end
        )
        map_icon_deferred = scheduled.ok == true
    end
    if not map_icon_deferred then
        self:ensure_map_icon_hook()
    end
    local combined = Result.combine("helicopter_hooks", results)
    self.hooks_installed = combined.ok == true
    return combined
end

function HelicopterService:random_sample()
    local ok, value = pcall(self.random)
    value = ok and tonumber(value) or nil
    if value == nil or value < 0 then
        return nil
    end
    if value >= 1.0 then
        return 0.999999
    end
    return value
end

function HelicopterService:clear_pending_machinegun_shots(_reason)
    local cleared = #self.pending_machinegun_shots
    self.pending_machinegun_shots = {}
    self.root.helicopter.rocket_pending_shots = 0
    return cleared
end

function HelicopterService:load_runtime_class(
    package_name,
    class_name,
    object_path
)
    local found = self.ue:static_find(object_path)
    if found.ok and self:is_valid(found.value) then
        return found.value
    end
    local loaded = self:load_class(package_name, class_name)
    return self:is_valid(loaded) and loaded or nil
end

function HelicopterService:load_rocket_projectile_class()
    if self:is_valid(self.rocket_projectile_class) then
        return self.rocket_projectile_class
    end
    -- The current cooked BP_RocketLauncher_NPC.GetBulletClass bytecode returns
    -- BP_RocketBullet_NPC_C. UE4SS does not return that Blueprint class output
    -- when invoking GetBulletClass on the CDO, so resolve the verified class
    -- directly. BP_Ammo_Rocket is only the launcher's decorative child Actor.
    self.rocket_projectile_class = self:load_runtime_class(
        ROCKET_PROJECTILE_PACKAGE,
        ROCKET_PROJECTILE_CLASS_NAME,
        ROCKET_PROJECTILE_CLASS
    )
    return self.rocket_projectile_class
end

function HelicopterService:load_rocket_weapon_cdo()
    if self:is_valid(self.rocket_weapon) then
        return self.rocket_weapon
    end
    local class = self:load_runtime_class(
        ROCKET_WEAPON_PACKAGE,
        ROCKET_WEAPON_CLASS_NAME,
        ROCKET_WEAPON_CLASS
    )
    if not self:is_valid(class) then
        return nil
    end
    local weapon = self.ue:method_object(class, "GetCDO")
    self.rocket_weapon = weapon.ok and weapon.value or nil
    return self.rocket_weapon
end

function HelicopterService:get_bullet_creator()
    if self:is_valid(self.bullet_creator) then
        return self.bullet_creator
    end
    local class = self:load_runtime_class(
        BULLET_CREATOR_PACKAGE,
        BULLET_CREATOR_CLASS_NAME,
        BULLET_CREATOR_CLASS
    )
    if not self:is_valid(class) then
        return nil
    end
    local creator = self.ue:method_object(class, "GetCDO")
    self.bullet_creator = creator.ok and creator.value or nil
    return self.bullet_creator
end

function HelicopterService:helicopter_socket_location(socket_name_text)
    if not self:is_valid(self.helicopter_visual) then
        return nil
    end
    local socket_name = self.ue:fname(socket_name_text)
    if not socket_name.ok then
        return nil
    end
    local socket = self.ue:method(
        self.helicopter_visual,
        "GetSocketTransform",
        non_nil,
        socket_name.value,
        0
    )
    if not socket.ok or socket.value == nil then
        return nil
    end
    local ok, translation = pcall(function()
        return copy_vector(socket.value.Translation)
    end)
    return ok and translation or nil
end

function HelicopterService:machinegun_guide_location()
    return self:component_local_location(
        self.helicopter_visual,
        MACHINE_GUN_GUIDE_LOCAL_LOCATION
    )
end

function HelicopterService:rocket_muzzle_location(socket_name_text)
    local index = math.floor(tonumber(self.next_rocket_muzzle_index) or 1)
    if index < 1 or index > #ROCKET_MUZZLE_SOCKETS then
        index = 1
    end
    return self:helicopter_socket_location(
        socket_name_text or ROCKET_MUZZLE_SOCKETS[index]
    )
end

function HelicopterService:current_rocket_muzzle()
    local count = #ROCKET_MUZZLE_SOCKETS
    local first = math.floor(tonumber(self.next_rocket_muzzle_index) or 1)
    if first < 1 or first > count then
        first = 1
    end
    for offset = 0, count - 1 do
        local index = ((first - 1 + offset) % count) + 1
        local socket_name = ROCKET_MUZZLE_SOCKETS[index]
        local location = self:rocket_muzzle_location(socket_name)
        if location ~= nil then
            return location, socket_name, index
        end
    end
    return nil, nil, nil
end

function HelicopterService:advance_rocket_muzzle(index)
    local count = #ROCKET_MUZZLE_SOCKETS
    local used = math.floor(tonumber(index) or 1)
    if used < 1 or used > count then
        used = 1
    end
    self.next_rocket_muzzle_index = (used % count) + 1
end

function HelicopterService:apply_stock_rocket_defaults(bullet, weapon)
    if not self:is_valid(bullet) or not self:is_valid(weapon) then
        return Result.err(
            "bonus_rocket_stock_defaults_invalid",
            "the ordinary rocket or stock rocket launcher default is invalid",
            "helicopter_bonus_rocket_stock_defaults"
        )
    end

    -- BP_PalBulletCreator.CreateBullet normally copies these values after its
    -- position-correcting trace. We intentionally use the native SpawnBullet
    -- primitive below, so mirror the stock launcher's scalar combat defaults
    -- without reintroducing that trace from a class-default weapon at world
    -- origin. Explosion type and lifetime remain native to BP_RocketBullet_NPC.
    -- 피해 기저(0.8.16 사용자 지정): 조이 살보 미사일의 아이템 기저
    -- 계수와 동일값(PalSchema json AttackValue 1600 과 쌍 유지).
    local damage = CONFIG.bonus_rocket_damage
    local damage_set = self.ue:method(
        bullet,
        "SetWeaponDamage",
        nil,
        rounded_integer(damage)
    )
    if not damage_set.ok then
        return Result.err(
            "bonus_rocket_stock_damage_apply_failed",
            damage_set.message or damage_set.code,
            "helicopter_bonus_rocket_stock_defaults",
            { damage_set = damage_set }
        )
    end

    local applied = { damage = true }
    local function copy_numeric_method(getter, setter, key)
        local read = self.ue:method(weapon, getter, nil)
        local value = read.ok and tonumber(unwrap(read.value)) or nil
        if value == nil then
            applied[key] = false
            return
        end
        applied[key] = self.ue:method(bullet, setter, nil, value).ok
    end
    local pvp_damage = self.ue:member(weapon, "PvPDamageRate", non_nil)
    local pvp_damage_value = pvp_damage.ok
        and tonumber(unwrap(pvp_damage.value)) or nil
    if pvp_damage_value ~= nil then
        applied.pvp_weapon = self.ue:method(
            bullet,
            "SetPvPWeaponDamageRate",
            nil,
            pvp_damage_value
        ).ok
    else
        applied.pvp_weapon = false
    end
    copy_numeric_method(
        "GetPvPBuildingDamageRate",
        "SetPvPBuildingDamageRate",
        "pvp_building"
    )
    copy_numeric_method(
        "GetPvPPlayerToGuildPalDamageRate",
        "SetPvPPlayerToGuildPalDamageRate",
        "pvp_guild_pal"
    )
    copy_numeric_method(
        "GetSneakAttackRate",
        "SetSneakAttackRate",
        "sneak_attack"
    )

    local reaction = self.ue:member(
        weapon,
        "weaponBulletDamageReactionType",
        non_nil
    )
    if reaction.ok then
        applied.damage_reaction = Result.call(
            "helicopter_bonus_rocket_damage_reaction",
            function()
                bullet.weaponBulletDamageReactionType = unwrap(reaction.value)
                return true
            end,
            function(value)
                return value == true, "damage reaction was not copied"
            end
        ).ok
    else
        applied.damage_reaction = false
    end

    -- Preserve the stock item attribution when its reflected struct is
    -- available. This is supplementary metadata; failure here must not turn a
    -- correctly spawned ordinary rocket into another retry/explosion path.
    local item_id = self.ue:method(weapon, "GetItemId", nil)
    local static_id = nil
    if item_id.ok and item_id.value ~= nil then
        local static_id_ok, value = pcall(function()
            return unwrap(item_id.value.StaticId)
        end)
        static_id = static_id_ok and value or nil
    end
    applied.owner_item = static_id ~= nil and self.ue:method(
        bullet,
        "SetOwnerStaticItemId",
        nil,
        static_id
    ).ok or false

    return Result.ok(
        bullet,
        "bonus_rocket_stock_defaults_applied",
        "helicopter_bonus_rocket_stock_defaults",
        {
            applied = applied,
            damage = rounded_integer(damage),
        }
    )
end

function HelicopterService:bonus_rocket_component(
    bullet,
    candidates,
    operation
)
    local failures = {}
    for _, member_name in ipairs(candidates) do
        local member = self.ue:member(bullet, member_name, non_nil)
        if member.ok and self:is_valid(member.value) then
            return Result.ok(
                member.value,
                "bonus_rocket_component_found",
                operation,
                { member = member_name }
            ), member_name
        end
        failures[#failures + 1] = member
    end
    return Result.err(
        "bonus_rocket_component_unavailable",
        table.concat(candidates, ",") .. " is not a valid component",
        operation,
        { failures = failures }
    ), "none"
end

function HelicopterService:initialize_bonus_rocket(
    bullet,
    launch_location,
    direction
)
    if not self:is_valid(bullet) then
        return Result.err(
            "bonus_rocket_projectile_invalid",
            "SpawnBullet returned an invalid projectile",
            "helicopter_bonus_rocket_initialize"
        )
    end
    direction = normalized_direction(direction)
    if launch_location == nil or direction == nil then
        return Result.err(
            "bonus_rocket_launch_transform_invalid",
            "the launch position or direction is unavailable",
            "helicopter_bonus_rocket_initialize"
        )
    end

    -- BP_AttackBulletBase assigns these public pointers to the generated SCS
    -- components.  Prefer the concrete Blueprint member first because a
    -- pooled rocket can retain a cleared inherited pointer after impact.
    local movement, movement_member = self:bonus_rocket_component(
        bullet,
        { "ProjectileComp", "ProjectileMovement" },
        "helicopter_bonus_rocket_movement"
    )
    local collision, collision_member = self:bonus_rocket_component(
        bullet,
        { "SphereComp", "CollisionComp" },
        "helicopter_bonus_rocket_collision"
    )
    local mesh, mesh_member = self:bonus_rocket_component(
        bullet,
        { "StaticMesh", "StaticMesh_GEN_VARIABLE" },
        "helicopter_bonus_rocket_mesh"
    )
    local effect, effect_member = self:bonus_rocket_component(
        bullet,
        { "Niagara", "Niagara_GEN_VARIABLE" },
        "helicopter_bonus_rocket_effect"
    )
    local components = Result.combine(
        "helicopter_bonus_rocket_components",
        { movement, collision, mesh, effect }
    )
    if not components.ok then
        return Result.err(
            "bonus_rocket_components_unavailable",
            "the ordinary rocket's movement, collision, mesh, or trail is unavailable",
            "helicopter_bonus_rocket_initialize",
            { components = components }
        )
    end

    local collision_pointer = Result.call(
        "helicopter_bonus_rocket_collision_pointer",
        function()
            bullet.CollisionComp = collision.value
            return bullet.CollisionComp
        end,
        function(value)
            return self:is_valid(value),
                "CollisionComp did not retain SphereComp"
        end
    )
    local movement_pointer = Result.call(
        "helicopter_bonus_rocket_movement_pointer",
        function()
            bullet.ProjectileMovement = movement.value
            return bullet.ProjectileMovement
        end,
        function(value)
            return self:is_valid(value),
                "ProjectileMovement did not retain ProjectileComp"
        end
    )
    local base_pointers = Result.combine(
        "helicopter_bonus_rocket_base_pointers",
        { collision_pointer, movement_pointer }
    )
    if not base_pointers.ok then
        return Result.err(
            "bonus_rocket_base_pointer_restore_failed",
            "the ordinary rocket's native collision or movement pointer was not restored",
            "helicopter_bonus_rocket_initialize",
            { base_pointers = base_pointers }
        )
    end

    -- SpawnBullet can hand back a previously exploded pooled object.  Keep
    -- it hidden and collisionless while its stock state is restored, then
    -- expose it only after placement and ownership exclusions are complete.
    local hidden_for_setup = self.ue:method(
        bullet,
        "SetActorHiddenInGame",
        nil,
        true
    )
    local collision_disabled_for_setup = self.ue:method(
        bullet,
        "SetActorEnableCollision",
        nil,
        false
    )
    local tick_enabled = self.ue:method(
        bullet,
        "SetActorTickEnabled",
        nil,
        true
    )
    local exploded_reset = Result.call(
        "helicopter_bonus_rocket_reset_exploded",
        function()
            bullet.IsExploded = false
            return bullet.IsExploded
        end,
        function(value)
            return value == false, "rocket remained exploded"
        end
    )
    local life_reset = self.ue:method(
        bullet,
        "ResetLifeTimer",
        nil
    )
    local setup_state = Result.combine(
        "helicopter_bonus_rocket_setup_state",
        {
            hidden_for_setup,
            collision_disabled_for_setup,
            tick_enabled,
            exploded_reset,
            life_reset,
        }
    )
    if not setup_state.ok then
        return Result.err(
            "bonus_rocket_pool_state_reset_failed",
            "the pooled ordinary rocket could not be reset",
            "helicopter_bonus_rocket_initialize",
            { setup_state = setup_state }
        )
    end

    local rotation = direction_rotation(direction)
    local positioned = Result.call(
        "helicopter_bonus_rocket_position",
        function()
            return self:teleport(bullet, launch_location, rotation)
        end,
        function(value)
            return value == true, "rocket teleport was not confirmed"
        end
    )
    local actual_location = self:get_location(bullet)
    local position_error = actual_location ~= nil
        and distance(actual_location, launch_location) or math.huge
    if not positioned.ok or position_error > ROCKET_MAX_POSITION_ERROR then
        return Result.err(
            "bonus_rocket_positioning_failed",
            "the ordinary rocket was not placed at its helicopter muzzle",
            "helicopter_bonus_rocket_initialize",
            {
                position_error = position_error,
                positioned = positioned,
            }
        )
    end

    local collision_mode = self.ue:method(
        collision.value,
        "SetCollisionEnabled",
        nil,
        1
    )
    local overlaps_enabled = self.ue:method(
        collision.value,
        "SetGenerateOverlapEvents",
        nil,
        true
    )
    local collision_activated = self.ue:method(
        collision.value,
        "Activate",
        nil,
        true
    )
    local updated_component = self.ue:method(
        movement.value,
        "SetUpdatedComponent",
        nil,
        collision.value
    )
    local movement_tick = self.ue:method(
        movement.value,
        "SetComponentTickEnabled",
        nil,
        true
    )
    local world_velocity = scaled(direction, ROCKET_INITIAL_SPEED)
    local velocity_set = Result.call(
        "helicopter_bonus_rocket_velocity",
        function()
            movement.value.InitialSpeed = ROCKET_INITIAL_SPEED
            movement.value.MaxSpeed = math.max(
                tonumber(movement.value.MaxSpeed) or 0.0,
                ROCKET_INITIAL_SPEED
            )
            movement.value.ProjectileGravityScale = ROCKET_GRAVITY_SCALE
            movement.value.bSimulationEnabled = true
            movement.value.bSweepCollision = true
            movement.value.bIsHomingProjectile = false
            movement.value.bInitialVelocityInLocalSpace = false
            movement.value.Velocity = world_velocity
            return movement.value.Velocity
        end,
        non_nil
    )
    local movement_activated = self.ue:method(
        movement.value,
        "Activate",
        nil,
        true
    )
    local observed_velocity = self.ue:member(
        movement.value,
        "Velocity",
        non_nil
    )
    local observed_speed = 0.0
    if observed_velocity.ok then
        local read_ok, value = pcall(function()
            return length(observed_velocity.value)
        end)
        observed_speed = read_ok and value or 0.0
    end
    local movement_ready = Result.combine(
        "helicopter_bonus_rocket_movement_ready",
        {
            collision_mode,
            overlaps_enabled,
            collision_activated,
            updated_component,
            movement_tick,
            velocity_set,
            movement_activated,
            observed_velocity,
        }
    )
    if not movement_ready.ok or observed_speed <= 1.0 then
        return Result.err(
            "bonus_rocket_movement_initialization_failed",
            "the ordinary rocket did not retain a non-zero stock velocity",
            "helicopter_bonus_rocket_initialize",
            {
                movement_ready = movement_ready,
                observed_speed = observed_speed,
            }
        )
    end

    local mesh_visible = self.ue:method(
        mesh.value,
        "SetVisibility",
        nil,
        true,
        true
    )
    local mesh_unhidden = self.ue:method(
        mesh.value,
        "SetHiddenInGame",
        nil,
        false,
        true
    )
    local effect_visible = self.ue:method(
        effect.value,
        "SetVisibility",
        nil,
        true,
        true
    )
    local effect_unhidden = self.ue:method(
        effect.value,
        "SetHiddenInGame",
        nil,
        false,
        true
    )
    -- ResetSystem is useful for a reused Niagara component but not required on
    -- first allocation. Activate(true) is the authoritative trail start.
    local effect_reset = self.ue:method(
        effect.value,
        "ResetSystem",
        nil
    )
    local effect_activated = self.ue:method(
        effect.value,
        "Activate",
        nil,
        true
    )
    local actor_visible = self.ue:method(
        bullet,
        "SetActorHiddenInGame",
        nil,
        false
    )
    local actor_collision = self.ue:method(
        bullet,
        "SetActorEnableCollision",
        nil,
        true
    )
    local visuals_ready = Result.combine(
        "helicopter_bonus_rocket_visuals_ready",
        {
            mesh_visible,
            mesh_unhidden,
            effect_visible,
            effect_unhidden,
            effect_activated,
            actor_visible,
            actor_collision,
        }
    )
    if not visuals_ready.ok then
        return Result.err(
            "bonus_rocket_visual_initialization_failed",
            "the ordinary rocket mesh, trail, or collision did not activate",
            "helicopter_bonus_rocket_initialize",
            {
                effect_reset = effect_reset,
                visuals_ready = visuals_ready,
            }
        )
    end

    self.root.helicopter.rocket_projectiles_initialized =
        self.root.helicopter.rocket_projectiles_initialized + 1
    if log_enabled(self.logger, "DEBUG") then
        local description = self.ue:describe_object(bullet)
        self.logger:emit("DEBUG", "helicopter_bonus_rocket_initialized", {
            collision_component = collision_member,
            effect_component = effect_member,
            effect_reset = effect_reset.ok,
            mesh_component = mesh_member,
            movement_component = movement_member,
            position_error = position_error,
            projectile_address = description.address,
            projectile_class = description.class,
            projectile_full_name = description.full_name,
            speed = observed_speed,
        })
    end
    return Result.ok(
        bullet,
        "bonus_rocket_initialized",
        "helicopter_bonus_rocket_initialize",
        {
            launch_location = actual_location,
            speed = observed_speed,
        }
    )
end

function HelicopterService:spawn_bonus_rocket(context)
    local weapon = self:load_rocket_weapon_cdo()
    local projectile = self:load_rocket_projectile_class()
    local creator = self:get_bullet_creator()
    local muzzle, muzzle_socket, muzzle_index = self:current_rocket_muzzle()
    local aim_point = type(context) == "table" and context.aim_point or nil
    local direction = aim_point ~= nil and muzzle ~= nil
        and normalized_direction(subtract(aim_point, muzzle))
        or (type(context) == "table" and context.direction or nil)
    local controller_location = self:get_location(self.controller_actor)
    local muzzle_distance = muzzle ~= nil and controller_location ~= nil
        and distance(muzzle, controller_location) or math.huge
    local dependency_state = {
        projectile = self:is_valid(projectile),
        weapon = self:is_valid(weapon),
        creator = self:is_valid(creator),
        muzzle = muzzle ~= nil,
        direction = direction ~= nil,
        controller_location = controller_location ~= nil,
        muzzle_distance = muzzle_distance,
        muzzle_near_controller = muzzle_distance
            <= ROCKET_MAX_MUZZLE_DISTANCE_FROM_CONTROLLER,
        zoe = self:is_valid(self.zoe),
    }
    if not dependency_state.projectile
        or not dependency_state.weapon
        or not dependency_state.creator
        or not dependency_state.muzzle
        or not dependency_state.direction
        or not dependency_state.controller_location
        or not dependency_state.muzzle_near_controller
        or not dependency_state.zoe
    then
        self.logger:emit(
            "WARN",
            "helicopter_bonus_rocket_dependency_unavailable",
            dependency_state
        )
        return Result.err(
            "bonus_rocket_dependency_unavailable",
            "stock rocket projectile, launcher defaults, creator, helicopter-local muzzle, or Zoe is unavailable",
            "helicopter_bonus_rocket",
            dependency_state
        )
    end
    -- BP_Ammo_Rocket is only the visible ChildActor mounted on the launcher; it
    -- derives directly from Actor and is not a PalBullet. The cooked stock
    -- launcher fires BP_RocketBullet_NPC, the ordinary non-guided projectile.
    -- Its Blueprint CreateBullet wrapper traces from the weapon shoot root to
    -- the requested transform before spawning. A CDO has no helicopter-local
    -- shoot root, so that wrapper can relocate and explode the projectile near
    -- world geometry before Lua receives it. Call the same creator's native
    -- SpawnBullet primitive at the verified helicopter socket instead.
    local launch_location = add(
        muzzle,
        scaled(direction, ROCKET_MUZZLE_CLEARANCE)
    )
    self.logger:emit("DEBUG", "helicopter_bonus_rocket_create_started", {
        attacker = "Zoe",
        direction_x = direction.X,
        direction_y = direction.Y,
        direction_z = direction.Z,
        launch_x = launch_location.X,
        launch_y = launch_location.Y,
        launch_z = launch_location.Z,
        muzzle_distance = muzzle_distance,
        muzzle_x = muzzle.X,
        muzzle_y = muzzle.Y,
        muzzle_z = muzzle.Z,
        muzzle = muzzle_socket,
        projectile_class = ROCKET_PROJECTILE_CLASS,
        route = "PalBulletCreator.SpawnBullet",
        weapon_class = ROCKET_WEAPON_CLASS,
    })
    local bullet = self.ue:method_object(
        creator,
        "SpawnBullet",
        self.zoe,
        projectile,
        direction_transform(launch_location, direction),
        1,
        self.zoe,
        self.zoe
    )
    if not bullet.ok then
        return bullet
    end
    local stock_defaults = self:apply_stock_rocket_defaults(
        bullet.value,
        weapon
    )
    if not stock_defaults.ok then
        self.ue:method(bullet.value, "K2_DestroyActor", nil)
        return stock_defaults
    end
    local ignore_results = {}
    for _, actor in ipairs({ self.zoe, self.player, self.controller_actor }) do
        if self:is_valid(actor) then
            ignore_results[#ignore_results + 1] = self.ue:method(
                bullet.value,
                "RegisterIgnoreActor",
                nil,
                actor
            )
        end
    end
    for _, ignored in ipairs(ignore_results) do
        if not ignored.ok then
            self.ue:method(bullet.value, "K2_DestroyActor", nil)
            return Result.err(
                "bonus_rocket_self_collision_exclusion_failed",
                ignored.message or ignored.code,
                "helicopter_bonus_rocket",
                { ignore = ignored }
            )
        end
    end
    local initialized = self:initialize_bonus_rocket(
        bullet.value,
        launch_location,
        direction
    )
    if not initialized.ok then
        self.ue:method(bullet.value, "K2_DestroyActor", nil)
        return initialized
    end
    self.root.helicopter.rockets_fired =
        self.root.helicopter.rockets_fired + 1
    self:advance_rocket_muzzle(muzzle_index)
    if muzzle_socket == ROCKET_MUZZLE_SOCKETS[1] then
        self.root.helicopter.rocket_muzzle_left_fires =
            self.root.helicopter.rocket_muzzle_left_fires + 1
    elseif muzzle_socket == ROCKET_MUZZLE_SOCKETS[2] then
        self.root.helicopter.rocket_muzzle_right_fires =
            self.root.helicopter.rocket_muzzle_right_fires + 1
    end
    self.logger:emit("DEBUG", "helicopter_bonus_rocket_fired", {
        attacker = "Zoe",
        chance = CONFIG.bonus_rocket_chance,
        direction_x = direction.X,
        direction_y = direction.Y,
        direction_z = direction.Z,
        initialization = "stock_pooled_projectile_restored",
        launch_x = initialized.meta.launch_location.X,
        launch_y = initialized.meta.launch_location.Y,
        launch_z = initialized.meta.launch_location.Z,
        muzzle = muzzle_socket,
        muzzle_distance = muzzle_distance,
        projectile_class = ROCKET_PROJECTILE_CLASS,
        route = "PalBulletCreator.SpawnBullet",
        speed = initialized.meta.speed,
        stock_damage = stock_defaults.meta.damage,
        weapon_class = ROCKET_WEAPON_CLASS,
    })
    return Result.ok(
        bullet.value,
        "bonus_rocket_fired",
        "helicopter_bonus_rocket"
    )
end

function HelicopterService:mounted_machinegun_context()
    if self.state ~= HelicopterService.STATES.MOUNTED then
        self.root.helicopter.rocket_filtered_unmounted =
            self.root.helicopter.rocket_filtered_unmounted + 1
        return nil, "unmounted"
    end
    local session = self.mounted_session
    if type(session) ~= "table"
        or session.combat_context_ready ~= true
        or not self:is_valid(self.mounted_machinegun_component)
        or session.machinegun_component_address
            ~= self.mounted_machinegun_component_address
    then
        self.root.helicopter.rocket_filtered_wrong_weapon =
            self.root.helicopter.rocket_filtered_wrong_weapon + 1
        return nil, "component_unavailable"
    end
    local snapshot = self.view_snapshot or self:capture_view_snapshot()
    local aim_point = type(snapshot) == "table" and snapshot.aim_point or nil
    if aim_point == nil then
        return nil, "direction_unavailable"
    end
    return {
        aim_point = copy_vector(aim_point),
        shooter = self.zoe,
        weapon = self.mounted_machinegun_component,
    }, nil
end

function HelicopterService:process_pending_machinegun_shots()
    if #self.pending_machinegun_shots == 0 then
        return Result.ok(
            false,
            "bonus_rocket_queue_empty",
            "helicopter_bonus_rocket"
        )
    end
    local pending = self.pending_machinegun_shots
    self.pending_machinegun_shots = {}
    self.root.helicopter.rocket_pending_shots = 0
    local processed = 0
    local fired_count = 0
    for _, shot in ipairs(pending) do
        local current = self.state == HelicopterService.STATES.MOUNTED
            and type(self.mounted_session) == "table"
            and shot.session_token == self.mounted_session.token
            and shot.runtime_generation == self.root.runtime_generation
            and shot.actor_generation == self.root.actor_generation
            and shot.deployment_serial == self.root.deployment_serial
            and shot.mount_serial == self.root.helicopter.mount_count
            and shot.component_address
                == self.mounted_machinegun_component_address
        if not current then
            self.root.helicopter.rocket_queue_drops =
                self.root.helicopter.rocket_queue_drops + 1
        else
            local context = self:mounted_machinegun_context()
            if context ~= nil then
                processed = processed + 1
                self.root.helicopter.rocket_trials =
                    self.root.helicopter.rocket_trials + 1
                local sample = self:random_sample()
                if sample ~= nil and sample < CONFIG.bonus_rocket_chance then
                    local fired = self:spawn_bonus_rocket(context)
                    if fired.ok then
                        fired_count = fired_count + 1
                    else
                        self.root.helicopter.rocket_failures =
                            self.root.helicopter.rocket_failures + 1
                        self.logger:result(
                            "WARN",
                            "helicopter_bonus_rocket_failed",
                            fired,
                            {}
                        )
                    end
                end
            end
        end
    end
    return Result.ok(
        true,
        "bonus_rocket_queue_processed",
        "helicopter_bonus_rocket",
        { fired = fired_count, processed = processed }
    )
end

function HelicopterService:parameter(actor)
    return self:get_component(actor, PARAMETER_COMPONENT_CLASS)
end

function HelicopterService:cached_parameter(actor, field)
    local cached = self[field]
    if self:is_valid(cached) then
        return cached
    end
    cached = self:parameter(actor)
    if self:is_valid(cached) then
        self[field] = cached
        return cached
    end
    self[field] = nil
    return nil
end

function HelicopterService:is_mounted_sp_session_current(session, snapshot)
    -- Reject retirement by scalar identity before touching a retained UObject.
    if type(session) ~= "table" or self.mounted_session ~= session
        or self.active ~= true or self.root.active ~= true
        or self.root.map_loading == true or self.finish_session_in_progress == true
        or self.state ~= HelicopterService.STATES.MOUNTED
        or session.phase ~= HelicopterService.STATES.MOUNTED
        or session.runtime_generation ~= self.root.runtime_generation
        or session.actor_generation ~= self.root.actor_generation
        or session.deployment_serial ~= self.root.deployment_serial
        or session.owner_session_token ~= tostring(self.session_token)
    then
        return false
    end
    if snapshot ~= nil then
        -- These retained aliases were checked against the native session on
        -- acquisition. Compare Lua identities during the repeated reads so a
        -- healthy refresh does not resolve every rider/marker address again.
        return session.sp_snapshot == snapshot
            and snapshot.owner_root == self.root
            and snapshot.mount_token == session.token
            and snapshot.map_transition_serial == self.root.map_transition_serial
            and rawequal(snapshot.parameter, self.zoe_parameter)
            and rawequal(snapshot.zoe, self.zoe) and rawequal(snapshot.player, self.player)
            and rawequal(snapshot.rider, self.rider_component)
            and rawequal(snapshot.marker, self.ride_marker)
    end
    if session.zoe_address == nil
        or session.zoe_address ~= self:address(self.zoe)
        or session.player_address == nil
        or session.player_address ~= self:address(self.player)
        or session.rider_address == nil
        or session.rider_address ~= self:address(self.rider_component)
        or session.marker_address == nil
        or session.marker_address ~= self:address(self.ride_marker)
    then
        return false
    end
    return true
end

function HelicopterService:validate_mounted_sp_lease(parameter_address, lease_id)
    -- Called only for a native decrease on the cached exact parameter. No
    -- UObject access, address lookup, SP read, or periodic refresh is needed.
    local session = self.mounted_session
    local snapshot = type(session) == "table" and session.sp_snapshot or nil
    return type(parameter_address) == "number" and type(lease_id) == "number"
        and snapshot ~= nil and session.sp_ready == true
        and session.sp_native_enabled == true
        and session.sp_native_lease == lease_id and lease_id > 0
        and snapshot.parameter_numeric_address == parameter_address
        and self:is_mounted_sp_session_current(session, snapshot)
end

function HelicopterService:release_mounted_sp_lease(session)
    if type(session) ~= "table" then return true end
    local lease_id, release = session.sp_native_lease, session.sp_native_release
    -- Invalidate Lua permission before crossing the native boundary. Even a
    -- failed release leaves a cached native pointer unable to suppress costs.
    session.sp_native_enabled = false
    session.sp_native_retired = true
    session.sp_ready = false
    session.sp_native_lease = nil
    session.sp_native_release = nil
    if type(lease_id) ~= "number" or lease_id <= 0 then return true end
    local ok, released = false, false
    if type(release) == "function" then ok, released = pcall(release, lease_id) end
    local counter = ok and released == true and "sp_native_releases"
        or "sp_native_release_failures"
    self.root.helicopter[counter] = (self.root.helicopter[counter] or 0) + 1
    -- Recall and LoadMapPre require scalar-only cleanup: do not inspect a
    -- parameter, retry a native call, or emit a logger callback here.
    return ok and released == true
end

function HelicopterService:begin_mounted_sp_session(session)
    local snapshot = type(session) == "table" and session.sp_snapshot or nil
    if not self:is_mounted_sp_session_current(session, snapshot) then return false end
    local acquire = rawget(_G, "ZSF_NativeMountedSPAcquireV1")
    local release = rawget(_G, "ZSF_NativeMountedSPReleaseV1")
    if type(acquire) ~= "function" or type(release) ~= "function"
        or type(rawget(_G, "ZSF_NativeMountedSPValidateV1")) ~= "function"
    then
        return false
    end
    if snapshot == nil then
        local parameter = self:cached_parameter(self.zoe, "zoe_parameter")
        if not self:is_valid(parameter)
            or not self:is_mounted_sp_session_current(session)
        then
            return false
        end
        local sp = self.ue:method(parameter, "GetSP", non_nil)
        if not self:is_mounted_sp_session_current(session)
            or parameter ~= self.zoe_parameter
        then
            return false
        end
        local address = self:address(parameter)
        local numeric_address = tonumber(address)
        snapshot = {
            parameter = parameter, parameter_address = address,
            parameter_numeric_address = numeric_address,
            owner_root = self.root, zoe = self.zoe, player = self.player,
            rider = self.rider_component, marker = self.ride_marker,
            mount_token = session.token,
            map_transition_serial = self.root.map_transition_serial,
            sp = sp.ok and copy_fixed_point(sp.value) or nil,
        }
        local flags = pcall(function()
            snapshot.infinity = unwrap(parameter.bIsInfinitySP)
            snapshot.overheat = unwrap(parameter.IsSPOverheat)
        end)
        if snapshot.sp == nil or not flags
            or numeric_address == nil or numeric_address <= 0
            or numeric_address % 1 ~= 0
            or type(snapshot.infinity) ~= "boolean"
            or type(snapshot.overheat) ~= "boolean"
            or not self:is_mounted_sp_session_current(session)
        then
            return false
        end
        session.sp_snapshot = snapshot
    end
    if not self:is_valid(snapshot.parameter)
        or self:address(snapshot.parameter) ~= snapshot.parameter_address
        or not self:is_mounted_sp_session_current(session, snapshot)
    then
        return false
    end
    if not session.sp_prepared then
        local parameter = snapshot.parameter
        local reset = self.ue:method(parameter, "ResetSP", nil)
        if not self:is_mounted_sp_session_current(session, snapshot) then return false end
        if not reset.ok then return false end
        local flags = pcall(function()
            parameter.bIsInfinitySP = true
            parameter.IsSPOverheat = false
        end)
        if not self:is_mounted_sp_session_current(session, snapshot) then return false end
        if not flags then return false end
        session.sp_prepared = true
    end
    local acquired, lease_id = pcall(acquire, snapshot.parameter_numeric_address)
    if not acquired or type(lease_id) ~= "number" or lease_id <= 0
        or lease_id % 1 ~= 0
    then
        return false
    end
    if not self:is_mounted_sp_session_current(session, snapshot) then
        -- Acquisition can reenter a retirement callback. The returned token
        -- must be closed without publishing it into a replacement session.
        pcall(release, lease_id)
        return false
    end
    session.sp_native_lease = lease_id
    session.sp_native_release = release
    session.sp_native_enabled = true
    session.sp_ready = true
    self.root.helicopter.sp_sessions = self.root.helicopter.sp_sessions + 1
    return true
end

function HelicopterService:restore_mounted_sp_session(session)
    self:release_mounted_sp_lease(session)
    local snapshot = type(session) == "table" and session.sp_snapshot or nil
    if type(snapshot) ~= "table" then
        return true
    end
    session.sp_snapshot = nil
    session.sp_prepared = nil
    local function current()
        return snapshot.owner_root == self.root
            and self.mounted_session == session
            and self.root.map_loading ~= true
            and session.runtime_generation == self.root.runtime_generation
            and session.actor_generation == self.root.actor_generation
            and session.owner_session_token == tostring(self.session_token)
            and snapshot.map_transition_serial == self.root.map_transition_serial
            and rawequal(snapshot.zoe, self.zoe)
            and rawequal(snapshot.parameter, self.zoe_parameter)
    end
    if not current() then return false end
    if not self:is_valid(snapshot.parameter)
        or snapshot.parameter_address ~= self:address(snapshot.parameter)
    then
        self.root.helicopter.sp_failures =
            self.root.helicopter.sp_failures + 1
        return false
    end
    local restored_sp = self.ue:method(
        snapshot.parameter,
        "SetSP",
        nil,
        snapshot.sp
    )
    if not current() then return false end
    local restored_flags = pcall(function()
        snapshot.parameter.bIsInfinitySP = snapshot.infinity
        snapshot.parameter.IsSPOverheat = snapshot.overheat
    end)
    if not restored_sp.ok or not restored_flags then
        self.root.helicopter.sp_failures =
            self.root.helicopter.sp_failures + 1
        return false
    end
    self.root.helicopter.sp_restores =
        self.root.helicopter.sp_restores + 1
    return true
end

function HelicopterService:try_begin_mounted_sp_session(session, now)
    local snapshot = type(session) == "table" and session.sp_snapshot or nil
    if not self:is_mounted_sp_session_current(session, snapshot) then
        self:release_mounted_sp_lease(session)
        return false
    end
    if session.sp_native_retired == true then return false end
    if session.sp_ready == true then
        -- This existing 0.5-second caller is now a scalar lifetime guard only.
        return snapshot ~= nil and self:validate_mounted_sp_lease(
            snapshot.parameter_numeric_address, session.sp_native_lease)
    end
    if session.sp_exhausted == true then
        return false
    end

    now = tonumber(now) or self:clock_now()
    session.sp_attempts = (session.sp_attempts or 0) + 1
    if self:begin_mounted_sp_session(session) then
        session.sp_ready = true
        self.logger:emit("INFO", "helicopter_mounted_sp_ready", {
            attempts = session.sp_attempts,
            gameplay_continues = true,
            native_lease = session.sp_native_lease,
            parameter_address = session.sp_snapshot.parameter_numeric_address,
        })
        return true
    end

    local deadline = tonumber(session.sp_deadline) or now
    local retry_allowed = session.sp_attempts
            < CONFIG.mounted_combat_context_attempt_limit
        and now < deadline
    if retry_allowed then
        self.root.helicopter.sp_retries =
            self.root.helicopter.sp_retries + 1
        return false
    end

    session.sp_exhausted = true
    self:restore_mounted_sp_session(session)
    self.logger:emit("WARN", "helicopter_mounted_sp_unavailable", {
        attempts = session.sp_attempts,
        gameplay_continues = true,
    })
    return false
end

function HelicopterService:try_prepare_mounted_combat_context(now, marker)
    local session = self.mounted_session
    if self.state ~= HelicopterService.STATES.MOUNTED
        or type(session) ~= "table"
        or session.phase ~= HelicopterService.STATES.MOUNTED
    then
        return false
    end
    now = tonumber(now) or self:clock_now()
    local player_weapon_blocked = self:refresh_mounted_player_shoot_blocks(
        "mounted_input_guard"
    )
    self.next_mounted_player_shoot_guard_at = now
        + CONFIG.mounted_player_shoot_guard_seconds
    self:try_begin_mounted_sp_session(session, now)
    marker = marker or self.ride_marker
    local exact_session = session.runtime_generation
            == self.root.runtime_generation
        and session.actor_generation == self.root.actor_generation
        and session.deployment_serial == self.root.deployment_serial
        and session.player_address == self:address(self.player)
        and session.zoe_address == self:address(self.zoe)
        and session.rider_address == self:address(self.rider_component)
        and session.marker_address == self:address(marker)
    local was_ready = session.combat_context_ready == true
    local previous_component_address = session.machinegun_component_address
    local context_ready = exact_session
        and self:cache_mounted_combat_context(
            marker,
            now,
            player_weapon_blocked
        ) or false
    if context_ready then
        session.machinegun_component_address =
            self.mounted_machinegun_component_address
        session.combat_context_ready = true
        session.combat_context_exhausted = false
        session.combat_context_failure_started_at = nil
        local recovered = session.combat_context_failure_reported == true
        session.combat_context_failure_reported = false
        session.combat_context_attempts = 0
        session.combat_context_deadline = now
            + CONFIG.mounted_combat_context_timeout_seconds
        self.next_mounted_combat_context_refresh_at = now
            + CONFIG.mounted_combat_context_refresh_seconds
        self.root.helicopter.mounted_combat_context_ready = true
        -- Direct camera-to-aim-mesh rotation has no PalShooter movement-speed
        -- gate. Keep the existing confirmation field true for the Ride log.
        session.shooter_aim_speed_ready = true
        local context_changed = previous_component_address
            ~= session.machinegun_component_address
        if not was_ready or context_changed then
            self.root.helicopter.mounted_combat_context_successes =
                self.root.helicopter.mounted_combat_context_successes + 1
            if recovered then
                self.root.helicopter.mounted_combat_context_recoveries =
                    self.root.helicopter.mounted_combat_context_recoveries + 1
            end
            self.logger:emit("INFO", "helicopter_mounted_combat_ready", {
                ammo_model = "component_unlimited_no_magazine",
                component_address = session.machinegun_component_address,
                context_changed = context_changed,
                ground_weapon_equipment_preserved = true,
                native_zoe_shooter_blocked =
                    self.mounted_zoe_shoot_blocked == true,
                recovered = recovered,
            })
        end
        return true
    end

    if session.combat_context_failure_started_at == nil then
        session.combat_context_failure_started_at = now
        session.combat_context_attempts = 0
        session.combat_context_deadline = now
            + CONFIG.mounted_combat_context_timeout_seconds
        session.combat_context_failure_reported = false
    end
    session.combat_context_attempts =
        (session.combat_context_attempts or 0) + 1
    session.combat_context_ready = false
    session.combat_context_exhausted = false
    self.root.helicopter.mounted_combat_context_ready = false
    self.root.helicopter.mounted_combat_context_retries =
        self.root.helicopter.mounted_combat_context_retries + 1
    self.next_mounted_combat_context_refresh_at = now
        + CONFIG.mounted_combat_context_refresh_seconds
    local deadline = tonumber(session.combat_context_deadline) or now
    local prolonged = session.combat_context_attempts
            >= CONFIG.mounted_combat_context_attempt_limit
        or now >= deadline
    if prolonged and session.combat_context_failure_reported ~= true then
        session.combat_context_failure_reported = true
        self.root.helicopter.mounted_combat_context_failures =
            self.root.helicopter.mounted_combat_context_failures + 1
        self.logger:emit("WARN", "helicopter_mounted_combat_unavailable", {
            attempts = session.combat_context_attempts,
            exact_session = exact_session,
            gameplay_continues = true,
            native_ride_preserved = true,
            retrying = true,
        })
    end
    return false
end

function HelicopterService:read_hp_raw(parameter)
    if not self:is_valid(parameter) then
        return nil
    end
    local ok, hp = pcall(function()
        return parameter:GetHP()
    end)
    if not ok or hp == nil then
        return nil
    end
    local numeric = tonumber(hp)
    if numeric ~= nil then
        return numeric
    end
    local member_ok, member = pcall(function()
        return hp.Value
    end)
    return member_ok and tonumber(member) or nil
end

function HelicopterService:is_mounted()
    return self.state == HelicopterService.STATES.MOUNTED
end

function HelicopterService:is_session_active()
    return self.state ~= HelicopterService.STATES.ABSENT
        and self.state ~= HelicopterService.STATES.DESTROYED
end

function HelicopterService:is_mounted_damage_target(actor)
    return self:is_mounted() and self:is_same(actor, self.zoe)
end

function HelicopterService:before_native_damage(
    defender,
    _,
    native_damage,
    base_power
)
    if not self.active or not self:is_mounted() then
        return false
    end
    local defender_is_zoe = self:is_same(defender, self.zoe)
    local defender_is_player = self:is_same(defender, self.player)
    if defender_is_player then
        self.root.helicopter.mounted_player_damage_observations =
            self.root.helicopter.mounted_player_damage_observations + 1
        if log_enabled(self.logger, "INFO") then
            self.logger:emit("INFO", "helicopter_mounted_player_damage_observed", {
                base_power = tonumber(base_power) or 0,
                defender_address = self:address(defender) or "unavailable",
                native_damage = tonumber(native_damage) or 0,
                reaction_suppressed = false,
            })
        end
        return false
    end
    if not defender_is_zoe then
        return false
    end
    self.root.helicopter.mounted_zoe_damage_observations =
        self.root.helicopter.mounted_zoe_damage_observations + 1
    -- Exactly one path owns the 50% multiplier. When the native bridge is
    -- ready it scales the incoming DamageInfo before stock HP processing. If
    -- the bridge was unavailable at mount time, the reflected character rate
    -- is the fallback and this callback must return false to avoid 50% x 50%.
    if self.mounted_damage_mode ~= "native_bridge" then
        return false
    end
    self.root.helicopter.reduced_damage_hits =
        self.root.helicopter.reduced_damage_hits + 1
    if log_enabled(self.logger, "INFO") then
        self.logger:emit("INFO", "helicopter_zoe_damage_reduced", {
            defender_address = self:address(defender) or "unavailable",
            multiplier = 0.50,
            native_damage = tonumber(native_damage) or 0,
            base_power = tonumber(base_power) or 0,
        })
    end
    return true
end

function HelicopterService:ride_components()
    self.rider_component = self:is_valid(self.rider_component)
        and self.rider_component
        or self:get_component(self.player, RIDER_COMPONENT_CLASS)
    self.ride_marker = self:is_valid(self.ride_marker)
        and self.ride_marker
        or self:create_session_ride_marker()
    self.static_parameter = self:is_valid(self.static_parameter)
        and self.static_parameter
        or self:get_component(self.zoe, STATIC_PARAMETER_COMPONENT_CLASS)
    self:create_session_ride_interact_component()
    self:create_session_player_interact_sphere()
    return self.rider_component, self.ride_marker, self.static_parameter
end

-- 탑승 상호작용의 바닐라 의미론 복원(0.7.5). 탑승이 시작되면 스톡
-- 인디케이터 캔버스 OnRide 가 "탈것 액터"의 PalInteractComponent 에
-- 델리게이트를 바인딩한다(위젯 해독 L379002-05: GetComponentByClass
-- pc=PalInteractComponent on RideActor). 조이는 NPC 라 그 컴포넌트가
-- 없어 바인딩이 비었고, 탑승 중 상호작용 후보 수집이 구조적으로 0
-- 이었다(0.7.4 인구조사: 플레이어 쪽 enabled=true 인데 candidates=0
-- 지속). 탈것에 컴포넌트를 달아 스톡 경로가 스스로 바인딩하게 한다.
function HelicopterService:create_session_ride_interact_component()
    if not self:is_valid(self.zoe) then
        return nil
    end
    if self:is_valid(self.zoe_interact_component) then
        return self.zoe_interact_component
    end
    local existing = self:get_component(self.zoe, INTERACT_COMPONENT_CLASS)
    if self:is_valid(existing) then
        self.zoe_interact_component = existing
        self.zoe_interact_component_created = false
        self.logger:emit("INFO", "helicopter_ride_interact_component_ready", {
            created = false,
        })
        return existing
    end
    local component_class = self:get_component_class(INTERACT_COMPONENT_CLASS)
    if component_class == nil then
        self.logger:emit(
            "ERROR",
            "helicopter_ride_interact_class_unavailable",
            {}
        )
        return nil
    end
    local created = self.ue:method_object(
        self.zoe,
        "AddComponentByClass",
        component_class,
        false,
        spawn_transform(
            { X = 0.0, Y = 0.0, Z = 0.0 },
            { Pitch = 0.0, Yaw = 0.0, Roll = 0.0 }
        ),
        false
    )
    if not created.ok or not self:is_valid(created.value) then
        self.logger:result(
            "ERROR",
            "helicopter_ride_interact_create_failed",
            created
        )
        return nil
    end
    self.zoe_interact_component = created.value
    self.zoe_interact_component_created = true
    self.logger:emit("INFO", "helicopter_ride_interact_component_ready", {
        created = true,
    })
    return created.value
end

-- 탑승 F 상호작용 범위 실험(0.8.12): CONFIG.mounted_interact_sphere_radius
-- 주석의 근거 참조. LiftedupPawn(GTC8=21) 타입, SystemVolume(GTC5=18)
-- 만 Overlap(1), 나머지 전 채널 Ignore(0), QueryOnly(1).
function HelicopterService:create_session_player_interact_sphere()
    if not self:is_valid(self.player) then
        return nil
    end
    if self:is_valid(self.player_interact_sphere) then
        return self.player_interact_sphere
    end
    local sphere_class = self:get_component_class(
        SPHERE_COMPONENT_CLASS
    )
    if sphere_class == nil then
        return nil
    end
    local created = self.ue:method_object(
        self.player,
        "AddComponentByClass",
        sphere_class,
        false,
        spawn_transform(
            { X = 0.0, Y = 0.0, Z = 0.0 },
            { Pitch = 0.0, Yaw = 0.0, Roll = 0.0 }
        ),
        false
    )
    if not created.ok or not self:is_valid(created.value) then
        self.logger:result(
            "WARN",
            "helicopter_player_interact_sphere_create_failed",
            created
        )
        return nil
    end
    local sphere = created.value
    local tag_text = session_owned_tag(
        PLAYER_INTERACT_SPHERE_TAG_PREFIX,
        self.session_token
    )
    if tag_text == nil or not self:add_verified_owned_tag(
        sphere,
        "ComponentTags",
        "ComponentHasTag",
        tag_text
    ) then
        pcall(function() sphere:K2_DestroyComponent(sphere) end)
        self.logger:emit(
            "WARN",
            "helicopter_player_interact_sphere_tag_failed",
            {}
        )
        return nil
    end
    local sphere_address = self:address(sphere)
    local owner_address = self:address(self.player)
    if sphere_address == nil or owner_address == nil then
        pcall(function() sphere:K2_DestroyComponent(sphere) end)
        self.logger:emit(
            "WARN",
            "helicopter_player_interact_sphere_identity_failed",
            {}
        )
        return nil
    end
    local radius = CONFIG.mounted_interact_sphere_radius
    -- 채널 협소화가 반지름 확장보다 먼저다. 부분 구성은 기본
    -- 프로파일(OverlapAllDynamic)의 광역 구체를 남기므로 실패 시
    -- 전부-아니면-전무로 파괴한다(라이드 마커 전례).
    local configured = pcall(function()
        sphere:SetCollisionEnabled(1)
        sphere:SetCollisionObjectType(21)
        sphere:SetCollisionResponseToAllChannels(0)
        sphere:SetCollisionResponseToChannel(18, 1)
        sphere:SetGenerateOverlapEvents(true)
        sphere:SetSphereRadius(radius, true)
    end)
    if not configured then
        pcall(function() sphere:K2_DestroyComponent(sphere) end)
        self.logger:emit(
            "WARN",
            "helicopter_player_interact_sphere_config_failed",
            { radius = radius }
        )
        return nil
    end
    self.player_interact_sphere = sphere
    self.player_interact_sphere_address = sphere_address
    self.player_interact_sphere_tag = tag_text
    self.player_interact_sphere_owner_address = owner_address
    self.logger:emit("INFO", "helicopter_player_interact_sphere_ready", {
        configured = configured,
        radius = radius,
        recovery_tag = tag_text,
    })
    return sphere
end

function HelicopterService:destroy_session_player_interact_sphere()
    local sphere = self.player_interact_sphere
    self.player_interact_sphere = nil
    self.player_interact_sphere_address = nil
    self.player_interact_sphere_tag = nil
    self.player_interact_sphere_owner_address = nil
    if self:is_valid(sphere) then
        pcall(function()
            sphere:K2_DetachFromComponent(1, 1, 1, false)
        end)
        pcall(function() sphere:K2_DestroyComponent(sphere) end)
    end
end

-- 탈것 쪽 컴포넌트 활성 유지(0.5초 감시견 경로). 스톡 재잠금은 침묵
-- 없이 인구조사가 잡는다.
function HelicopterService:ensure_ride_interact_enabled()
    local component = self.zoe_interact_component
    if not self:is_valid(component) then
        return
    end
    local ok, enabled = reflected_call(component, "IsEnableInteract")
    if ok and unwrap(enabled) == true then
        return
    end
    pcall(function()
        component:SetEnableInteract(true, false)
    end)
end

function HelicopterService:snapshot_zoe_flight(movement, static_parameter)
    -- 이전 복원이 아직 소비하지 못한 스냅샷이 있으면 덮어쓰지 않는다.
    -- 재탑승 시점의 관찰값은 이미 비행 상태(MovementType=Fly, mode=5)일 수
    -- 있고, 그걸 원본으로 저장하면 복원이 '비행'을 충실히 복원해 조이가
    -- 영구 체공한다 (2026-08-17 보고: 공중 고착 + 마지막 조준점 사격).
    if type(self.zoe_movement_snapshot) == "table" then
        self.logger:emit("WARN", "helicopter_zoe_flight_snapshot_preserved", {
            reason = "previous_restore_not_consumed",
        })
        return
    end
    local snapshot = {}
    pcall(function() snapshot.movement_type = static_parameter.MovementType end)
    pcall(function() snapshot.override_fly_speed = movement.OverrideFlySpeed end)
    pcall(function()
        snapshot.override_fly_sprint_speed = movement.OverrideFlySprintSpeed
    end)
    -- PalCharacterMovementComponent::SetupDatabaseSpeed copies the Pal data
    -- table values into these two fields during Ride(). GetMaxSpeed reads the
    -- copied values on the current game build, not OverrideFlySpeed directly.
    pcall(function() snapshot.fly_speed_default = movement.FlySpeed_Default end)
    pcall(function()
        snapshot.fly_sprint_speed_default = movement.FlySprintSpeed_Default
    end)
    pcall(function()
        snapshot.descent_multiplier = movement.FlyingRideDescentSpeedMultiplier
    end)
    pcall(function()
        snapshot.orient_to_movement = movement.bOrientRotationToMovement
    end)
    pcall(function() snapshot.max_fly_speed = movement.MaxFlySpeed end)
    pcall(function() snapshot.sprint_max_speed = movement.SprintMaxSpeed end)
    pcall(function() snapshot.max_acceleration = movement.MaxAcceleration end)
    pcall(function()
        snapshot.sprint_max_acceleration = movement.SprintMaxAcceleration
    end)
    pcall(function()
        snapshot.braking_deceleration_flying =
            movement.BrakingDecelerationFlying
    end)
    pcall(function() snapshot.movement_mode = movement.MovementMode end)
    pcall(function()
        snapshot.custom_movement_mode = movement.CustomMovementMode
    end)
    -- 이 스냅샷을 만든 세션의 표식. finish_session 의 하차 복원 게이트가
    -- "이번 세션이 실제로 만든" 스냅샷과 이전 세션에서 보존된 스냅샷을
    -- 구분하는 데 쓴다.
    snapshot.owner_session_token = tostring(self.session_token)
    self.zoe_movement_snapshot = snapshot
end

function HelicopterService:configure_zoe_as_flying_mount(
    movement,
    static_parameter
)
    if not self:is_valid(movement) or not self:is_valid(static_parameter) then
        return false
    end
    self:snapshot_zoe_flight(movement, static_parameter)
    -- EPalMonsterMovementType::Fly. From this point PalPlayerController and
    -- BP_ActionRideBase own every movement axis, landing/takeoff transition,
    -- and the normal ride camera. We never force Flying again from a timer.
    local movement_type_ok = pcall(function()
        static_parameter.MovementType = 1
    end)
    if not movement_type_ok then
        -- 스냅샷이 방금 만든 것이면 아무것도 안 바뀐 상태의 되쓰기라
        -- 무해하고, 이전 세션에서 보존된 것이면 미해결 오염을 여기서
        -- 되돌린다. 폐기하면 원본이 영구 소실된다.
        self:restore_zoe_flight()
        return false
    end
    local mode_ok = pcall(function()
        movement:StopMovementImmediately()
        movement:SetMovementMode(5, 0)
    end)
    if not mode_ok then
        self:restore_zoe_flight()
        return false
    end
    return true
end

function HelicopterService:read_condensation_level()
    local parameter = self:cached_parameter(self.zoe, "zoe_parameter")
    if not self:is_valid(parameter) then
        return 0
    end
    local individual = nil
    for _, method_name in ipairs({
        "GetIndividualParameter",
        "TryGetIndividualParameter",
    }) do
        local ok, value = reflected_call(parameter, method_name)
        value = unwrap(value)
        if ok and self:is_valid(value) then
            individual = value
            break
        end
    end
    if not self:is_valid(individual) then
        return 0
    end
    local ok, rank = reflected_call(individual, "GetRank")
    if not ok then
        return 0
    end
    rank = tonumber(unwrap(rank))
    if rank == nil then
        return 0
    end
    return math.max(
        0,
        math.min(
            CONFIG.condensation_max_level,
            math.floor(rank) - 1
        )
    )
end

function HelicopterService:mounted_flight_speeds()
    local level = self:read_condensation_level()
    local multiplier = 1.0 + CONFIG.condensation_speed_rate * level
    return math.floor(CONFIG.flight_speed * multiplier + 0.5),
        math.floor(CONFIG.flight_sprint_speed * multiplier + 0.5),
        level
end

function HelicopterService:clear_user_toggle_requests(reason)
    local cleared = type(self.resummon_request) == "table"
        or type(self.pending_native_partner_request) == "table"
    self.resummon_request = nil
    self.pending_native_partner_request = nil
    self.root.helicopter.native_partner_request_pending = false
    self.partner_interaction_latched = false
    self.partner_hold_armed = false
    self.partner_hold_consumed = false
    self.partner_hold_cycle_active = false
    self.mounted_native_interact_seen = false
    self:clear_post_dismount_reboard_lease(
        reason or "helicopter_user_disabled"
    )
    return cleared
end

-- The option is a live gameplay gate, not a service-lifetime switch. Keeping
-- hooks and the state-machine tick alive lets an in-flight OFF transition use
-- the same bounded GetOff/return retries as an ordinary player dismount.
function HelicopterService:finalize_user_disabled(reason)
    if self.user_enabled == true
        or self.state ~= HelicopterService.STATES.ABSENT
    then
        return false
    end
    self:clear_user_toggle_requests(reason)
    self:set_partner_toggle_ui_state(
        false,
        reason or "helicopter_user_disabled"
    )
    self:destroy_session_partner_component()
    self.user_transition_pending = false
    self.root.helicopter.user_transition_pending = false
    self.root.helicopter.partner_skill_ready = false
    self.root.helicopter.last_reason = reason or "helicopter_user_disabled"
    return true
end

function HelicopterService:set_user_enabled(enabled, reason)
    local desired = enabled == true
    local changed = self.user_enabled ~= desired
    local transition_reason = reason or (desired
        and "helicopter_user_enabled" or "helicopter_user_disabled")
    self.user_enabled = desired
    self.root.helicopter.user_enabled = desired

    if desired then
        self.user_transition_pending = false
        self.root.helicopter.user_transition_pending = false
        self.root.helicopter.last_reason = transition_reason
        local observed = nil
        local recovery = nil
        local context = self.root.observation_context
        if self.active and type(context) == "table"
            and type(self.root.zoe) == "table"
            and self.root.zoe.deployment_active == true
        then
            -- Rebuild only the partner-skill surface. Enabling never summons a
            -- helicopter by itself and never performs component reflection in
            -- the option callback; it uses the same settled lifecycle fence.
            self:record_partner_lifecycle_intent(true)
            observed = self:schedule_partner_preparation(
                "helicopter_user_enabled"
            )
        end
        if self.active and (type(observed) ~= "table"
            or observed.ok ~= true or observed.value == false)
            and type(self.root.wake_party_recovery) == "function"
        then
            -- The cached party context may have gone stale while the feature
            -- was disabled. One bounded scan rediscovers an already deployed
            -- Zoe without turning the helicopter on automatically.
            recovery = self.root:wake_party_recovery(
                "helicopter_user_enabled",
                1
            )
        end
        self.logger:emit("INFO", "helicopter_user_enabled_changed", {
            changed = changed,
            enabled = true,
            observe_code = type(observed) == "table"
                and observed.code or "not_observed",
            recovery_code = type(recovery) == "table"
                and recovery.code or "not_required",
            reason = transition_reason,
            state = self.state,
        })
        return Result.ok(
            changed,
            changed and "helicopter_user_enabled"
                or "helicopter_user_enabled_unchanged",
            "helicopter_user_option"
        )
    end

    self.user_transition_pending = true
    self.root.helicopter.user_transition_pending = true
    self:clear_user_toggle_requests(transition_reason)
    self:set_partner_toggle_ui_state(false, transition_reason)
    self.partner_lifecycle_serial = (self.partner_lifecycle_serial or 0) + 1
    self.partner_prepare_pending = false
    self.partner_prepare_scheduled_serial = nil
    self.root.helicopter.partner_component_prepare_pending = false
    self.actions:cancel(PARTNER_PREPARE_KEY, transition_reason)
    self:release_partner_component_references(transition_reason)

    local transition = nil
    if self.state == HelicopterService.STATES.ABSENT then
        self:finalize_user_disabled(transition_reason)
    elseif self.state == HelicopterService.STATES.APPROACHING
        or self.state == HelicopterService.STATES.BOARDING
        or self.state == HelicopterService.STATES.MOUNTED
    then
        transition = self:begin_return(transition_reason)
    end
    if self.active and self:needs_tick_driver() then
        self:wake_tick_driver("helicopter_user_disabled")
    end
    self.root.helicopter.last_reason = transition_reason
    self.logger:emit("INFO", "helicopter_user_enabled_changed", {
        changed = changed,
        enabled = false,
        reason = transition_reason,
        state = self.state,
        transition_code = type(transition) == "table"
            and transition.code or "not_required",
    })
    if type(transition) == "table" and transition.ok ~= true then
        return transition
    end
    return Result.ok(
        changed,
        changed and "helicopter_user_disabled"
            or "helicopter_user_disabled_unchanged",
        "helicopter_user_option"
    )
end

-- 사용자 설정 반영(0.9.0): CONFIG 필드를 갱신한다. 확률·피해는 매
-- 사용 시 재판독이라 즉시, 수집 반경은 다음 탑승부터, 속도는 탑승
-- 중이면 여기서 즉시 재기입한다(응결 배수 유지; 이동 모드·정지류
-- 꼬리는 건드리지 않아 비행 중 히치가 없다).
function HelicopterService:apply_user_tuning(values)
    if type(values) ~= "table" then
        return false
    end
    if tonumber(values.flight_speed) ~= nil then
        CONFIG.flight_speed = tonumber(values.flight_speed)
    end
    if tonumber(values.sprint_speed) ~= nil then
        CONFIG.flight_sprint_speed = tonumber(values.sprint_speed)
    end
    if tonumber(values.rocket_chance) ~= nil then
        CONFIG.bonus_rocket_chance = tonumber(values.rocket_chance)
    end
    if tonumber(values.rocket_damage) ~= nil then
        CONFIG.bonus_rocket_damage = tonumber(values.rocket_damage)
    end
    self.root.helicopter.mounted_machinegun_damage =
        MACHINEGUN_FIXED_DAMAGE
    local live_speeds = false
    if self.state == HelicopterService.STATES.MOUNTED
        and self:is_valid(self.zoe)
    then
        local movement = self:movement_component(self.zoe)
        if self:is_valid(movement) then
            local flight_speed, sprint_speed = self:mounted_flight_speeds()
            live_speeds = pcall(function()
                movement.OverrideFlySpeed = flight_speed
                movement.OverrideFlySprintSpeed = sprint_speed
                movement.FlySpeed_Default = flight_speed
                movement.FlySprintSpeed_Default = sprint_speed
            end)
            pcall(function() movement.MaxFlySpeed = flight_speed end)
            pcall(function() movement.SprintMaxSpeed = sprint_speed end)
            self.root.helicopter.mounted_flight_speed = flight_speed
            self.root.helicopter.mounted_sprint_speed = sprint_speed
        end
    end
    self.logger:emit("INFO", "helicopter_user_tuning_applied", {
        flight_speed = CONFIG.flight_speed,
        live_speeds = live_speeds,
        machinegun_damage = MACHINEGUN_FIXED_DAMAGE,
        machinegun_damage_option = "removed",
        machinegun_stats_source = "blueprint_cdo_fixed",
        rocket_chance = CONFIG.bonus_rocket_chance,
        rocket_damage = CONFIG.bonus_rocket_damage,
        sprint_speed = CONFIG.flight_sprint_speed,
    })
    return true
end

function HelicopterService:apply_zoe_flight_tuning(movement)
    if not self:is_valid(movement) then
        return false
    end
    local flight_speed, sprint_speed, condensation_level =
        self:mounted_flight_speeds()
    self.root.helicopter.condensation_level = condensation_level
    self.root.helicopter.mounted_flight_speed = flight_speed
    self.root.helicopter.mounted_sprint_speed = sprint_speed
    -- Ride() initializes the Pal movement action and may refresh its cached
    -- database speeds. Apply the helicopter caps exactly once *after* native
    -- Ride has been confirmed, so they cannot be overwritten during boarding.
    local required_ok = pcall(function()
        movement.OverrideFlySpeed = flight_speed
        movement.OverrideFlySprintSpeed = sprint_speed
        -- Ride() just refreshed these database-backed runtime caches (420/500
        -- for GrassBoss in the current build). Update them once here so native
        -- GetMaxSpeed resolves the rank-scaled values without a timer.
        movement.FlySpeed_Default = flight_speed
        movement.FlySprintSpeed_Default = sprint_speed
        movement.FlyingRideDescentSpeedMultiplier =
            CONFIG.flight_descent_multiplier
        -- The proxy root ignores Zoe rotation, so stock landing/ride code may
        -- freely change the Pal root without snapping the helicopter visual.
        movement.bOrientRotationToMovement = false
    end)
    if not required_ok then
        return false
    end
    -- Keep CharacterMovement acceleration and braking instead of driving
    -- velocity from Lua. MaxFlySpeed/SprintMaxSpeed are engine-level fallbacks
    -- for paths that do not consult Pal's OverrideFly* values.
    pcall(function() movement.MaxFlySpeed = flight_speed end)
    pcall(function() movement.SprintMaxSpeed = sprint_speed end)
    pcall(function() movement.MaxAcceleration = CONFIG.flight_acceleration end)
    pcall(function()
        movement.SprintMaxAcceleration = CONFIG.flight_sprint_acceleration
    end)
    pcall(function()
        movement.BrakingDecelerationFlying =
            CONFIG.flight_braking_deceleration
    end)

    -- Ride() can put the Pal back into MOVE_Walking after the pre-Ride setup.
    -- Confirm MOVE_Flying once, here, after Ride has succeeded. Landing later
    -- remains entirely vanilla; no tick or watchdog ever forces this again.
    local mode_ok = pcall(function()
        movement:StopMovementImmediately()
        movement:SetMovementMode(5, 0)
    end)
    if not mode_ok then
        return false
    end

    local observed = {
        braking = "<unavailable>",
        max_acceleration = "<unavailable>",
        max_speed = "<unavailable>",
        fly_speed_default = "<unavailable>",
        fly_sprint_speed_default = "<unavailable>",
        override_speed = "<unavailable>",
        override_sprint_speed = "<unavailable>",
        sprint_acceleration = "<unavailable>",
        movement_mode = "<unavailable>",
    }
    pcall(function() observed.max_speed = movement:GetMaxSpeed() end)
    pcall(function()
        observed.max_acceleration = movement:GetMaxAcceleration()
    end)
    pcall(function()
        observed.braking = movement:GetMaxBrakingDeceleration()
    end)
    pcall(function() observed.override_speed = movement.OverrideFlySpeed end)
    pcall(function()
        observed.override_sprint_speed = movement.OverrideFlySprintSpeed
    end)
    pcall(function() observed.fly_speed_default = movement.FlySpeed_Default end)
    pcall(function()
        observed.fly_sprint_speed_default = movement.FlySprintSpeed_Default
    end)
    pcall(function()
        observed.sprint_acceleration = movement.SprintMaxAcceleration
    end)
    pcall(function()
        observed.movement_mode = reflected_value_text(movement.MovementMode)
    end)
    observed.condensation_level = condensation_level
    observed.expected_normal_speed = flight_speed
    observed.expected_sprint_speed = sprint_speed
    self.logger:emit("INFO", "helicopter_flight_tuning_applied", observed)
    local observed_max_speed = tonumber(unwrap(observed.max_speed))
    if observed_max_speed == nil
        or observed_max_speed < flight_speed - 0.5
    then
        -- Keep this diagnostic non-fatal so a binding/readback problem never
        -- ejects an otherwise valid rider. The cache fields above are the
        -- authoritative fix; the motion sampler provides a second live proof.
        self.logger:emit("WARN", "helicopter_flight_tuning_readback_mismatch", {
            expected_normal_speed = flight_speed,
            observed_max_speed = observed.max_speed,
            observed_movement_mode = observed.movement_mode,
        })
    end
    return true
end

function HelicopterService:restore_zoe_flight()
    local movement = self:movement_component(self.zoe)
    local static_parameter = self.static_parameter
    -- 캐시된 컴포넌트가 무효면 조이에게서 다시 찾는다. 캐시 하나 때문에
    -- 복원이 유예되고, 유예를 재시도할 주체가 없어 MovementType=Fly 가
    -- 영구히 남는 것이 체공 고착의 한 경로다 (2026-08-17 보고).
    if not self:is_valid(static_parameter) and self:is_valid(self.zoe) then
        local reacquired, component = pcall(function()
            return self:get_component(self.zoe, STATIC_PARAMETER_COMPONENT_CLASS)
        end)
        if reacquired and self:is_valid(component) then
            static_parameter = component
            self.static_parameter = component
        end
    end
    local snapshot = self.zoe_movement_snapshot
    if type(snapshot) ~= "table" then
        return false
    end
    -- 가드를 통과하기 전에는 스냅샷을 소비하지 않는다. 먼저 지우면
    -- 일시적으로 무효한 컴포넌트 때문에 복원 기회가 영구히 사라져 조이가
    -- 비행 모드에 갇힌 채 체공·저속낙하한다 (2026-08-17 보고).
    if not self:is_valid(movement) or not self:is_valid(static_parameter) then
        self.logger:emit("WARN", "helicopter_zoe_flight_restore_deferred", {
            movement_valid = self:is_valid(movement) == true,
            static_parameter_valid = self:is_valid(static_parameter) == true,
        })
        return false
    end
    self.zoe_movement_snapshot = nil
    local restored = true
    local function restore(callback)
        if not pcall(callback) then
            restored = false
        end
    end
    -- 소독: 조이는 지상 인간 NPC 라 '비행'이 올바른 원본일 수 없다.
    -- 복원이 어긋난 세션의 관찰값이 스냅샷에 섞여 들어와도(비행 타입,
    -- 비행 모드) 여기서 지상값으로 바로잡는다.
    local restore_type = snapshot.movement_type
    if restore_type ~= nil then
        local type_text = tostring(restore_type)
        if restore_type == 1 or type_text == "1"
            or type_text:find("Fly") ~= nil
        then
            restore_type = 0
        end
    end
    local restore_mode = snapshot.movement_mode
    if restore_mode ~= nil then
        local mode_text = tostring(restore_mode)
        if restore_mode == 5 or mode_text == "5"
            or mode_text:find("Flying") ~= nil
        then
            restore_mode = 1
        end
    end
    if restore_type ~= nil then
        restore(function()
            static_parameter.MovementType = restore_type
        end)
    end
    if snapshot.override_fly_speed ~= nil then
        restore(function()
            movement.OverrideFlySpeed = snapshot.override_fly_speed
        end)
    end
    if snapshot.override_fly_sprint_speed ~= nil then
        restore(function()
            movement.OverrideFlySprintSpeed = snapshot.override_fly_sprint_speed
        end)
    end
    if snapshot.fly_speed_default ~= nil then
        restore(function()
            movement.FlySpeed_Default = snapshot.fly_speed_default
        end)
    end
    if snapshot.fly_sprint_speed_default ~= nil then
        restore(function()
            movement.FlySprintSpeed_Default = snapshot.fly_sprint_speed_default
        end)
    end
    if snapshot.descent_multiplier ~= nil then
        restore(function()
            movement.FlyingRideDescentSpeedMultiplier = snapshot.descent_multiplier
        end)
    end
    if snapshot.orient_to_movement ~= nil then
        restore(function()
            movement.bOrientRotationToMovement = snapshot.orient_to_movement
        end)
    end
    if snapshot.max_fly_speed ~= nil then
        restore(function() movement.MaxFlySpeed = snapshot.max_fly_speed end)
    end
    if snapshot.sprint_max_speed ~= nil then
        restore(function() movement.SprintMaxSpeed = snapshot.sprint_max_speed end)
    end
    if snapshot.max_acceleration ~= nil then
        restore(function() movement.MaxAcceleration = snapshot.max_acceleration end)
    end
    if snapshot.sprint_max_acceleration ~= nil then
        restore(function()
            movement.SprintMaxAcceleration = snapshot.sprint_max_acceleration
        end)
    end
    if snapshot.braking_deceleration_flying ~= nil then
        restore(function()
            movement.BrakingDecelerationFlying =
                snapshot.braking_deceleration_flying
        end)
    end
    restore(function()
        movement:SetMovementMode(
            restore_mode or 1,
            snapshot.custom_movement_mode or 0
        )
    end)
    self.logger:emit(restored and "INFO" or "WARN",
        "helicopter_zoe_flight_restored", {
            complete = restored,
            movement_mode = restore_mode or 1,
            movement_mode_sanitized = restore_mode ~= snapshot.movement_mode
                or restore_type ~= snapshot.movement_type,
        })
    return restored
end

function HelicopterService:rider_marker_state()
    local rider = self.rider_component
    if not self:is_valid(rider) then
        return nil, "rider_invalid"
    end
    -- RidingMarker is the replicated ownership field on PalRiderComponent.
    -- Prefer it over BP_PalPlayerController.IsRiding(), whose cached value can
    -- remain true for a later game-thread tick after GetOffFromPal succeeds.
    local called, marker = reflected_call(rider, "GetRideMarker")
    marker = unwrap(marker)
    if not called then
        return nil, "marker_dispatch_failed"
    end
    if marker == nil then
        return false, "marker_native_null"
    end
    if not self:is_valid(marker) then
        return nil, "marker_invalid"
    end
    -- Any live marker proves native Ride ownership. Treating a foreign marker
    -- as OFF would let a stale helicopter session destroy components still
    -- owned by another Ride transaction.
    return true, "marker_present"
end

function HelicopterService:mounted_rider_state()
    local marker_state = self:rider_marker_state()
    if marker_state == true then
        return true
    end
    local observed = false
    local has_observation = false
    for _, value in ipairs({
        self.rider_component,
        self.player_controller,
    }) do
        if self:is_valid(value) then
            local called, riding = reflected_call(value, "IsRiding")
            riding = unwrap(riding)
            if called and type(riding) == "boolean" then
                has_observation = true
                if riding then
                    return true
                end
                observed = false
            end
        end
    end
    if has_observation then
        return observed
    end
    return marker_state
end

function HelicopterService:dismount_rider_observation()
    local rider = self.rider_component
    if not self:is_valid(rider) then
        -- A cached rider can become invalid before native ownership has fully
        -- unwound during death, recall or pawn replacement. Controller false is
        -- not sufficient proof that the old marker has been released, while a
        -- cached controller true is not authority to mutate an unknown rider.
        return DISMOUNT_RIDER_OBSERVATION.UNKNOWN, "rider_invalid"
    end

    local marker_state, marker_reason = self:rider_marker_state()
    if marker_state == true then
        return DISMOUNT_RIDER_OBSERVATION.ACTIVE, marker_reason
    end

    local rider_called, rider_riding = reflected_call(rider, "IsRiding")
    rider_riding = unwrap(rider_riding)
    if rider_called and rider_riding == true then
        return DISMOUNT_RIDER_OBSERVATION.ACTIVE, "rider_active"
    end
    if marker_state == false then
        return DISMOUNT_RIDER_OBSERVATION.OFF, marker_reason
    end
    if rider_called and rider_riding == false then
        if self:is_valid(self.player_controller) then
            local controller_called, controller_riding = reflected_call(
                self.player_controller,
                "IsRiding"
            )
            controller_riding = unwrap(controller_riding)
            if controller_called and controller_riding == true then
                return DISMOUNT_RIDER_OBSERVATION.ACTIVE,
                    "controller_active"
            end
        end
        -- Compatibility only: when GetRideMarker is unavailable, require this
        -- explicit false on two different service ticks before accepting OFF.
        return DISMOUNT_RIDER_OBSERVATION.OFF_COMPAT,
            "rider_false_marker_unknown"
    end
    return DISMOUNT_RIDER_OBSERVATION.UNKNOWN,
        marker_reason or "ride_state_unavailable"
end

function HelicopterService:dismount_rider_state()
    local observation = self:dismount_rider_observation()
    if observation == DISMOUNT_RIDER_OBSERVATION.ACTIVE then
        return true
    end
    if observation == DISMOUNT_RIDER_OBSERVATION.OFF then
        return false
    end
    return nil
end

function HelicopterService:is_native_getoff_transaction_current(transaction)
    if type(transaction) ~= "table" then
        return false
    end
    local session_token = self.session_token ~= nil
        and tostring(self.session_token) or nil
    return transaction.runtime_generation == self.root.runtime_generation
        and transaction.actor_generation == self.root.actor_generation
        and transaction.deployment_serial == self.root.deployment_serial
        and transaction.session_token == session_token
end

function HelicopterService:is_native_getoff_retry_fenced()
    local transaction = self.native_getoff_transaction
    if type(transaction) ~= "table" then
        return false
    end
    if not self:is_native_getoff_transaction_current(transaction) then
        return true
    end
    local eligible_tick = math.max(
        tonumber(transaction.confirmation_eligible_tick) or 0,
        tonumber(transaction.cleanup_eligible_tick) or 0
    )
    return (self.tick_serial or 0) < eligible_tick
end

function HelicopterService:is_passenger_restore_retry_fenced()
    return (self.tick_serial or 0)
        < (tonumber(self.passenger_restore_eligible_tick) or 0)
end

function HelicopterService:has_passenger_restore_residuals()
    local flight_snapshot = self.zoe_movement_snapshot
    local current_flight_snapshot = type(flight_snapshot) == "table"
        and flight_snapshot.owner_session_token == tostring(self.session_token)
    return current_flight_snapshot
        or self.zoe_shooter_snapshot ~= nil
        or self.zoe_receive_damage_rate_snapshot ~= nil
        or self.ride_aim_speed_rate_snapshot ~= nil
        or self.zoe_state_snapshot ~= nil
        or self.player_visual_snapshot ~= nil
        or self.zoe_visual_snapshot ~= nil
        or self.ride_target_override_lease ~= nil
        or self.mounted_damage_reaction_lease ~= nil
        or self.mounted_zoe_mesh_tick_snapshot ~= nil
        or self.mounted_partner_component_tick_snapshot ~= nil
        or self.mounted_ai_action_component_tick_snapshot ~= nil
end

function HelicopterService:has_stale_native_getoff_transaction()
    local transaction = self.native_getoff_transaction
    return type(transaction) == "table"
        and not self:is_native_getoff_transaction_current(transaction)
end

function HelicopterService:retain_stale_native_getoff_lifetime(reason)
    if not self:has_stale_native_getoff_transaction() then
        return false
    end
    if self.dismount_stale_retained ~= true then
        self.root.helicopter.dismount_failures =
            self.root.helicopter.dismount_failures + 1
        self.logger:emit(
            "ERROR",
            "helicopter_dismount_stale_lifetime_retained",
            { reason = reason or self.dismount_reason or "dismount_unconfirmed" }
        )
    end
    self.dismount_blocked = true
    self.dismount_stale_retained = true
    return true
end

function HelicopterService:native_getoff_transaction_for(reason)
    local transaction = self.native_getoff_transaction
    if transaction ~= nil then
        if self:is_native_getoff_transaction_current(transaction) then
            return transaction
        end
        self.logger:emit("ERROR", "helicopter_native_getoff_transaction_stale", {
            reason = reason or "unspecified",
        })
        return nil
    end
    transaction = {
        actor_generation = self.root.actor_generation,
        compatibility_off_samples = 0,
        created_tick = self.tick_serial or 0,
        deployment_serial = self.root.deployment_serial,
        fallback_attempted = false,
        runtime_generation = self.root.runtime_generation,
        session_token = self.session_token ~= nil
            and tostring(self.session_token) or nil,
        stock_attempted = false,
        homeward_action_address = reason == "native_homeward_action"
            and self:homeward_action_address() or nil,
    }
    self.native_getoff_transaction = transaction
    return transaction
end

function HelicopterService:observe_confirmed_native_getoff(
    transaction,
    observation
)
    if observation == DISMOUNT_RIDER_OBSERVATION.OFF then
        transaction.compatibility_off_samples = 0
        transaction.compatibility_off_tick = nil
        return true
    end
    if observation ~= DISMOUNT_RIDER_OBSERVATION.OFF_COMPAT then
        transaction.compatibility_off_samples = 0
        transaction.compatibility_off_tick = nil
        return false
    end
    local tick = self.tick_serial or 0
    if transaction.compatibility_off_tick ~= tick then
        transaction.compatibility_off_tick = tick
        transaction.compatibility_off_samples =
            (transaction.compatibility_off_samples or 0) + 1
    end
    return transaction.compatibility_off_samples >= 2
end

function HelicopterService:finish_confirmed_native_getoff(transaction, reason)
    local tick = self.tick_serial or 0
    if transaction.cleanup_eligible_tick ~= nil
        and tick < transaction.cleanup_eligible_tick
    then
        return false
    end
    if not self:clear_native_ride_target_override() then
        -- A failed conditional restore can be transient, but retrying the same
        -- reflected wrapper in the same service tick recreates the pending-kill
        -- double-dispatch hazard this transaction is meant to remove.
        transaction.cleanup_eligible_tick = tick + 1
        self.logger:emit(
            "WARN",
            "helicopter_ride_target_override_cleanup_pending",
            { reason = reason or "unspecified" }
        )
        return false
    end
    transaction.cleanup_eligible_tick = nil
    if transaction.completion_recorded ~= true then
        transaction.completion_recorded = true
        if transaction.fallback_state == "DISPATCHED" then
            self.root.helicopter.fallback_getoff_calls =
                self.root.helicopter.fallback_getoff_calls + 1
            self.logger:emit("WARN", "helicopter_getoff_fallback_completed", {
                path = "rider_component",
                reason = reason or "unspecified",
            })
        elseif transaction.stock_state == "DISPATCHED" then
            self.root.helicopter.native_getoff_calls =
                self.root.helicopter.native_getoff_calls + 1
            self.logger:emit("INFO", "helicopter_native_getoff_completed", {
                path = "pal_utility",
                reason = reason or "unspecified",
            })
        end
    end
    transaction.cleanup_completed = true
    if self.passenger_restore_native_getoff_active ~= true then
        self.native_getoff_transaction = nil
    end
    return true
end

function HelicopterService:native_get_off(reason)
    local transaction = self:native_getoff_transaction_for(reason)
    if transaction == nil then
        return false
    end
    if transaction.confirmed_off == true
        and transaction.cleanup_completed == true
    then
        -- restore_passengers can retain this scalar completion while a
        -- separate damage/flight lease needs another tick.  OFF was already
        -- authoritative for this exact session; never reread Rider or create
        -- a second stock GetOff during that residual cleanup.
        return true
    end
    if transaction.confirmed_off == true then
        return self:finish_confirmed_native_getoff(transaction, reason)
    end

    local tick = self.tick_serial or 0
    if transaction.confirmation_eligible_tick ~= nil
        and tick < transaction.confirmation_eligible_tick
    then
        -- After a native ownership mutation, do not even validate the cached
        -- Rider/Marker wrapper again until a later service tick.
        return false
    end
    local observation, observation_reason =
        self:dismount_rider_observation()
    if self:observe_confirmed_native_getoff(transaction, observation) then
        transaction.confirmed_off = true
        return self:finish_confirmed_native_getoff(transaction, reason)
    end
    if observation ~= DISMOUNT_RIDER_OBSERVATION.ACTIVE then
        -- UNKNOWN and the first compatibility OFF sample are observations of
        -- retained Ride wrappers too.  Fence them just like a native
        -- ownership dispatch: a synchronous second clear in this same tick
        -- must not re-enter restore_passengers and touch its damage/AI/mesh/
        -- partner leases again.
        transaction.confirmation_eligible_tick = math.max(
            tonumber(transaction.confirmation_eligible_tick) or 0,
            tick + 1
        )
        self.logger:emit("DEBUG", "helicopter_native_getoff_confirmation_pending", {
            observation = observation,
            observation_reason = observation_reason,
            reason = reason or "unspecified",
        })
        return false
    end

    if transaction.stock_attempted == true then
        -- An eligible confirmation tick may still observe ACTIVE after the
        -- one-way stock call (or while deciding whether an unavailable stock
        -- path may use its fallback).  That observation also consumed the
        -- retained Rider/Marker wrappers, so a second clear in this exact tick
        -- must stop before restore_passengers re-enters any retained lease.
        transaction.confirmation_eligible_tick = math.max(
            tonumber(transaction.confirmation_eligible_tick) or 0,
            tick + 1
        )
    end

    if transaction.stock_attempted ~= true then
        transaction.stock_attempted = true
        transaction.stock_attempt_tick = tick
        transaction.confirmation_eligible_tick = tick + 1
        -- Refresh the last value owned by this exact native Ride before GetOff.
        if not self:observe_native_ride_target_override(nil, true) then
            self.logger:emit(
                "WARN",
                "helicopter_ride_target_override_observe_failed",
                { reason = reason or "unspecified" }
            )
        end

        -- BP_PalPlayerController.GetOffSupportPal obtains the rider character
        -- and calls PalUtility.GetOffFromPal(rider, true, false). Dispatch it at
        -- most once, then inspect no Ride UObject again until a later tick.
        local rider_actor = self.player
        if self:is_valid(self.player_controller) then
            local rider_called, candidate = reflected_call(
                self.player_controller,
                "GetRiderCharacter"
            )
            candidate = unwrap(candidate)
            if rider_called and self:is_valid(candidate) then
                rider_actor = candidate
            end
        end
        local utility = self:pal_utility_default()
        if not self:is_valid(utility) or not self:is_valid(rider_actor) then
            transaction.stock_state = "UNAVAILABLE"
            self.logger:emit("WARN", "helicopter_native_getoff_unavailable", {
                reason = reason or "unspecified",
            })
            return false
        end
        local transition_ok, called, returned, dispatch_error =
            self:call_with_native_ride_lifecycle_transition(function()
                -- Keep the original cloud action/montage alive. Ordinary
                -- dismounts retain the stock false (cancel animation) flag.
                local preserve_animation = transaction.homeward_action_address ~= nil
                    and transaction.homeward_action_address == self:homeward_action_address()
                return reflected_call(
                    utility,
                    "GetOffFromPal",
                    rider_actor,
                    true,
                    preserve_animation
                )
            end)
        if not transition_ok then
            dispatch_error = reflected_value_text(called)
            called = false
            returned = nil
        end
        transaction.stock_returned = reflected_value_text(unwrap(returned))
        transaction.stock_dispatch_error = dispatch_error
        if called then
            transaction.stock_state = "DISPATCHED"
            transaction.deployment_serial = self.root.deployment_serial
            if type(self.ride_target_override_lease) == "table" then
                self.ride_target_override_lease.deployment_serial =
                    self.root.deployment_serial
            end
        else
            -- reflected_call cannot distinguish a pre-dispatch binding failure
            -- from an exception after the native call began. Never issue a
            -- second ownership mutation for this ambiguous result.
            transaction.stock_state = "AMBIGUOUS"
            self.logger:emit("WARN", "helicopter_native_getoff_unconfirmed", {
                dispatch_error = dispatch_error or "<none>",
                reason = reason or "unspecified",
                returned = transaction.stock_returned,
                riding_after = "deferred",
            })
        end
        return false
    end

    -- The low-level compatibility path is permitted only when the stock
    -- utility was proven unavailable before any native dispatch, and never in
    -- the same service tick. An ambiguous or successful stock dispatch waits
    -- for bounded confirmation instead of mutating Ride ownership twice.
    if transaction.stock_state == "UNAVAILABLE"
        and transaction.fallback_attempted ~= true
        and tick > (transaction.stock_attempt_tick or tick)
    then
        local rider = self.rider_component
        if not self:is_valid(rider) then
            return false
        end
        transaction.fallback_attempted = true
        transaction.fallback_attempt_tick = tick
        transaction.confirmation_eligible_tick = tick + 1
        local transition_ok, called, returned, dispatch_error =
            self:call_with_native_ride_lifecycle_transition(function()
                local preserve_animation = transaction.homeward_action_address ~= nil
                    and transaction.homeward_action_address == self:homeward_action_address()
                return reflected_call(rider, "GetOff", true, preserve_animation)
            end)
        if not transition_ok then
            dispatch_error = reflected_value_text(called)
            called = false
            returned = nil
        end
        transaction.fallback_returned = reflected_value_text(unwrap(returned))
        transaction.fallback_dispatch_error = dispatch_error
        if called then
            transaction.fallback_state = "DISPATCHED"
            transaction.deployment_serial = self.root.deployment_serial
            if type(self.ride_target_override_lease) == "table" then
                self.ride_target_override_lease.deployment_serial =
                    self.root.deployment_serial
            end
        else
            transaction.fallback_state = "AMBIGUOUS"
            self.logger:emit("ERROR", "helicopter_getoff_failed", {
                dispatch_error = dispatch_error or "<none>",
                reason = reason or "unspecified",
                returned = transaction.fallback_returned,
                riding_after = "deferred",
            })
        end
        return false
    end
    return false
end

function HelicopterService:request_boarding_voice(mount_serial)
    self.root.helicopter.boarding_voice_requests =
        self.root.helicopter.boarding_voice_requests + 1
    if type(self.root.is_external_voice_active) == "function"
        and self.root:is_external_voice_active()
        and type(self.root.queue_voice_event) == "function"
    then
        return self.root:queue_voice_event(
            "helicopter_boarding",
            { mount_serial = mount_serial },
            "helicopter_boarding"
        )
    end
    local voice = self.root.voice_director_service
    if voice == nil
        or type(voice.request_helicopter_boarding) ~= "function"
    then
        self.root.helicopter.boarding_voice_deferred_missing_asset =
            self.root.helicopter.boarding_voice_deferred_missing_asset + 1
        return Result.ok(
            false,
            "boarding_voice_director_unavailable",
            "helicopter_boarding_voice"
        )
    end
    local requested = voice:request_helicopter_boarding(
        self.zoe,
        mount_serial
    )
    if requested.code == "voice_boarding_asset_pending" then
        self.root.helicopter.boarding_voice_deferred_missing_asset =
            self.root.helicopter.boarding_voice_deferred_missing_asset + 1
        self.logger:emit("INFO", "helicopter_boarding_voice_deferred", {
            mount_serial = mount_serial,
            reason = "user_audio_pending",
        })
    elseif not requested.ok then
        self.logger:result(
            "WARN",
            "helicopter_boarding_voice_request_failed",
            requested,
            { gameplay_continues = true, mount_serial = mount_serial }
        )
    end
    return requested
end

function HelicopterService:rollback_boarding_visuals(reason)
    local zoe_snapshot = self.zoe_visual_snapshot
    local player_snapshot = self.player_visual_snapshot
    if type(player_snapshot) ~= "table" and self.player_visual_owned then
        player_snapshot = self:visible_character_snapshot(self.player)
    end
    if type(zoe_snapshot) ~= "table" and self.zoe_visual_owned then
        zoe_snapshot = self:visible_character_snapshot(self.zoe)
    end
    self.zoe_visual_snapshot = nil
    self.player_visual_snapshot = nil
    self:restore_expected_character_visual(zoe_snapshot)
    self:restore_expected_character_visual(player_snapshot)
    local player_scheduled = self:schedule_player_visual_restore(player_snapshot)
    local zoe_scheduled = self:schedule_zoe_visual_restore(zoe_snapshot)
    if not player_scheduled.ok or not zoe_scheduled.ok then
        self.visual_restore_blocked = true
    end
    self.player_visual_owned = false
    self.zoe_visual_owned = false
end

function HelicopterService:retain_failed_boarding_dismount(reason)
    local now = self:clock_now()
    self:set_bp_state(
        HelicopterService.STATES.DISMOUNTING,
        reason or "boarding_dismount_unconfirmed"
    )
    self.dismount_next_state = HelicopterService.STATES.ABSENT
    self.dismount_reason = reason or "boarding_dismount_unconfirmed"
    self.dismount_attempts = math.max(self.dismount_attempts or 0, 1)
    self.dismount_deadline = now + CONFIG.dismount_retry_timeout_seconds
    self.next_dismount_retry_at = now + CONFIG.dismount_retry_seconds
end

function HelicopterService:seat_passengers()
    if not self:is_valid(self.player)
        or not self:is_valid(self.zoe)
        or not self:is_valid(self.controller_actor)
    then
        return false
    end
    local rider, marker, static_parameter = self:ride_components()
    local zoe_movement = self:movement_component(self.zoe)
    if not self:is_valid(rider)
        or not self:is_valid(marker)
        or not self:is_valid(static_parameter)
        or not self:is_valid(zoe_movement)
    then
        return false
    end
    local mount_location = self:get_location(self.controller_actor)
    local mount_rotation = self:get_rotation(self.controller_actor)
        or { Pitch = 0.0, Yaw = self:view_yaw(), Roll = 0.0 }
    local pending_player_visual = self.player_visual_restore_snapshot
    local pending_zoe_visual = self.zoe_visual_restore_snapshot
    if type(pending_player_visual) == "table" then
        self:restore_expected_character_visual(pending_player_visual)
        if not self:character_visual_matches(pending_player_visual) then
            self.visual_restore_blocked = true
            return false
        end
    end
    if type(pending_zoe_visual) == "table" then
        self:restore_expected_character_visual(pending_zoe_visual)
        if not self:character_visual_matches(pending_zoe_visual) then
            self.visual_restore_blocked = true
            return false
        end
    end
    self.actions:cancel(PLAYER_VISUAL_RESTORE_KEY, "new_boarding_started")
    self.actions:cancel(ZOE_VISUAL_RESTORE_KEY, "new_boarding_started")
    self.player_visual_restore_snapshot = nil
    self.zoe_visual_restore_snapshot = nil
    self.visual_restore_blocked = false
    self:snapshot_zoe_state()
    -- Freeze Zoe's combat trigger before Ride changes action ownership. This
    -- prevents a pre-existing AI fire hold from continuing invisibly in air.
    self:quiesce_zoe_shooter()
    if not self:preempt_zoe_character_action("pre_ride") then
        self:restore_zoe_state()
        self:restore_zoe_shooter()
        return false
    end
    -- Capture both actors before teleport or native Ride can alter render
    -- flags. The stock Pal return effect is deliberately not used for the
    -- human rider because it accepts Pal characters, not player characters.
    self.zoe_visual_snapshot = self:snapshot_character_visual(self.zoe)
    self.player_visual_snapshot = self:snapshot_character_visual(self.player)
    self.player_visual_owned = type(self.player_visual_snapshot) == "table"
        and self.player_visual_snapshot.actor_hidden ~= true
        and self.player_visual_snapshot.mesh_visible ~= false
    self.zoe_visual_owned = type(self.zoe_visual_snapshot) == "table"
        and self.zoe_visual_snapshot.actor_hidden ~= true
        and self.zoe_visual_snapshot.mesh_visible ~= false
    if mount_location == nil
        or not self:teleport(self.zoe, mount_location, mount_rotation)
        or not self:configure_zoe_as_flying_mount(zoe_movement, static_parameter)
    then
        self:restore_zoe_flight()
        self:restore_zoe_state()
        self:restore_zoe_shooter()
        self:rollback_boarding_visuals("mount_setup_failed")
        return false
    end
    self:ignore_zoe_camera_collision()
    pcall(function()
        self.zoe:SetActorEnableCollision(true)
        self.zoe:SetActiveCollisionMovement(true)
        self.zoe:SetOtomoCollisionProfile(true)
        self.controller_actor:SetActorEnableCollision(false)
    end)
    if not self:attach_to_component(
        self.controller_actor,
        self:root_component(self.zoe)
    ) then
        self:restore_zoe_flight()
        self:restore_zoe_camera_collision()
        self:restore_zoe_state()
        self:restore_zoe_shooter()
        self:rollback_boarding_visuals("proxy_attach_failed")
        return false
    end
    -- Follow Zoe's location, but never inherit the Pal root's instantaneous
    -- native yaw. The proxy Blueprint is the only owner of helicopter yaw.
    pcall(function()
        local proxy_root = self:root_component(self.controller_actor)
        if self:is_valid(proxy_root) then
            proxy_root:SetAbsolute(false, true, false)
        end
    end)
    self:teleport(self.controller_actor, mount_location, mount_rotation)
    -- BP_AssaultRifleBase reads GetOverrideTargetLocation_ConsiderRide. Capture
    -- Zoe's pre-Ride state before the native call can replace that ballistic
    -- point; this is an ownership lease, not a blind dismount snapshot.
    if not self:capture_native_ride_target_override() then
        self.logger:emit("WARN", "helicopter_ride_target_override_capture_failed", {
            gameplay_continues = true,
            phase = "pre_ride",
        })
    end
    local ride_ok, mounted =
        self:call_with_native_ride_lifecycle_transition(function()
            return rider:Ride(marker, true)
        end)
    mounted = unwrap(mounted)
    self:observe_native_ride_target_override(ride_ok, false)
    local rider_check_ok, rider_riding = pcall(function()
        return unwrap(rider:IsRiding())
    end)
    local controller_check_ok, controller_riding = pcall(function()
        return unwrap(self.player_controller:IsRiding())
    end)
    local rider_observed = ride_ok
        and rider_check_ok and rider_riding == true
    local controller_observed = ride_ok
        and controller_check_ok and controller_riding == true
    -- Rider and controller replication can settle on different game-thread
    -- ticks, especially when combat owns a partner action. Only a failed Ride
    -- dispatch or an explicit false result with no observed rider rolls back
    -- here; all positive confirmation is bounded in confirm_boarding().
    local ride_rejected = not ride_ok
        or (mounted == false and not rider_observed and not controller_observed)
    if ride_rejected then
        if rider_observed or controller_observed then
            if not self:native_get_off("ride_rejected") then
                self:retain_failed_boarding_dismount("ride_rejected")
                return false
            end
        else
            -- Even a rejected Ride dispatch can synchronously change the
            -- parameter target. Release only that observed transition.
            self:clear_native_ride_target_override()
        end
        self:detach(self.controller_actor)
        self:restore_zoe_flight()
        self:restore_zoe_camera_collision()
        self:restore_zoe_state()
        self:restore_zoe_shooter()
        self:rollback_boarding_visuals("ride_rejected")
        self.logger:emit("ERROR", "helicopter_native_ride_rejected", {
            controller_observed = controller_observed,
            ride_call_ok = ride_ok,
            ride_return = reflected_value_text(mounted),
            rider_observed = rider_observed,
        })
        return false
    end
    local damage_reaction_suppressed =
        self:acquire_mounted_damage_reaction_lease(zoe_movement)
    if not damage_reaction_suppressed then
        self.logger:emit("WARN", "helicopter_mounted_reaction_guard_partial", {
            gameplay_continues = true,
        })
    end
    -- Ride has now accepted the player, but the old Otomo combat action can
    -- still Tick before the next confirmation sample and write movement back
    -- onto Zoe. Acquire the exact ActionsComp Tick lease in this same
    -- game-thread callback so native Ride is the only mounted movement owner.
    local ai_action_component_tick_suppressed =
        self:suppress_mounted_ai_action_component_tick("ride_accepted")
    if not self:apply_zoe_flight_tuning(zoe_movement) then
        self:restore_mounted_damage_reaction_lease(
            "flight_tuning_failed"
        )
        self:restore_mounted_ai_action_component_tick(
            "flight_tuning_failed"
        )
        if not self:native_get_off("flight_tuning_failed") then
            self:retain_failed_boarding_dismount("flight_tuning_failed")
            return false
        end
        self:detach(self.controller_actor)
        self:restore_zoe_flight()
        self:restore_zoe_camera_collision()
        self:restore_zoe_state()
        self:restore_zoe_shooter()
        self:rollback_boarding_visuals("flight_tuning_failed")
        self.logger:emit("ERROR", "helicopter_flight_tuning_failed", {})
        return false
    end
    local proxy_mounted = pcall(function()
        self.controller_actor.TargetActor = nil
        self.controller_actor.MotionSourceActor = self.zoe
        self.controller_actor.FlightMode = FLIGHT_MODE.MOUNTED
        self.controller_actor.bArrived = false
        self.controller_actor.bFailed = false
        self.controller_actor:SetActorEnableCollision(false)
        -- The live Actor Tick and SkeletalMesh Tick A/Bs both left the hitch
        -- unchanged. Keep the whole proxy visual path stock from this point.
        self.controller_actor:SetActorTickEnabled(true)
        self.helicopter_visual:SetComponentTickEnabled(true)
    end)
    if not proxy_mounted then
        self:restore_mounted_damage_reaction_lease(
            "visual_proxy_mount_failed"
        )
        self:restore_mounted_ai_action_component_tick(
            "visual_proxy_mount_failed"
        )
        if not self:native_get_off("visual_proxy_mount_failed") then
            self:retain_failed_boarding_dismount(
                "visual_proxy_mount_failed"
            )
            return false
        end
        self:detach(self.controller_actor)
        self:restore_zoe_flight()
        self:restore_zoe_camera_collision()
        self:restore_zoe_state()
        self:restore_zoe_shooter()
        self:rollback_boarding_visuals("visual_proxy_mount_failed")
        return false
    end
    self.player_attached = true
    self.zoe_attached = false
    -- Keep the native player/rider actor for input and camera ownership, but
    -- render none of its body, equipment or hand attachments while mounted.
    self:character_hidden(self.player, true, true)
    self:character_hidden(self.zoe, true, false)
    local camera_framing_applied = self:apply_mounted_camera_framing()
    self.passengers_hidden_at = self:clock_now()
    local parameter = self:cached_parameter(self.zoe, "zoe_parameter")
    local bridge_ready = rawget(_G, NATIVE_BRIDGE_READY_LATCH) == true
    self.mounted_damage_mode = bridge_ready
        and "native_bridge" or "reflected_fallback"
    local mounted_receive_damage_rate = "<unchanged>"
    if self:is_valid(parameter) then
        pcall(function()
            self.zoe_receive_damage_rate_snapshot =
                parameter.AdditionalEnemyReceiveDamageRate
            if not bridge_ready then
                -- Fallback only. The native callback returns false for this
                -- session, so the two 50% paths can never stack.
                local values = self.root.user_config and self.root.user_config.values or {}
                parameter.AdditionalEnemyReceiveDamageRate =
                    1 - (tonumber(values.helicopter_zoe_damage_reduction) or 0.5)
            end
            mounted_receive_damage_rate =
                parameter.AdditionalEnemyReceiveDamageRate
        end)
    elseif not bridge_ready then
        self.mounted_damage_mode = "stock_unscaled"
        self.logger:emit("WARN", "helicopter_damage_fallback_unavailable", {})
    end
    local pending_serial = self.root.helicopter.mount_count + 1
    local session = {
        token = tostring(self.session_token) .. ":mount:" .. pending_serial,
        owner_session_token = tostring(self.session_token),
        phase = HelicopterService.STATES.BOARDING,
        runtime_generation = self.root.runtime_generation,
        actor_generation = self.root.actor_generation,
        deployment_serial = self.root.deployment_serial,
        player_address = self:address(self.player),
        zoe_address = self:address(self.zoe),
        rider_address = self:address(rider),
        marker_address = self:address(marker),
        ride_target_override_lease = self.ride_target_override_lease,
        serial = pending_serial,
        machinegun_component_address =
            self.mounted_machinegun_component_address,
        ground_weapon_untouched = true,
    }
    self.mounted_session = session
    if type(self.ride_target_override_lease) == "table" then
        self.ride_target_override_lease.mount_token = session.token
    end
    local confirmation_started_at = self:clock_now()
    self.pending_boarding = {
        marker = marker,
        static_parameter = static_parameter,
        controller_observed = controller_observed,
        rider_observed = rider_observed,
        camera_framing_applied = camera_framing_applied,
        ai_action_component_tick_suppressed =
            ai_action_component_tick_suppressed,
        mounted_receive_damage_rate = mounted_receive_damage_rate,
        damage_reaction_suppressed = damage_reaction_suppressed,
        confirmation_attempts = 0,
        confirmation_started_at = confirmation_started_at,
        confirmation_deadline = confirmation_started_at
            + CONFIG.boarding_confirmation_timeout_seconds,
    }
    self:set_bp_state(
        HelicopterService.STATES.BOARDING,
        "native_ride_pending_confirmation"
    )
    self:clear_post_dismount_reboard_lease("native_ride_confirmed")
    self.view_snapshot = nil
    return true
end

function HelicopterService:confirm_boarding(now)
    now = tonumber(now) or self:clock_now()
    local pending = self.pending_boarding
    local session = self.mounted_session
    if type(pending) == "table" then
        pending.confirmation_attempts =
            (pending.confirmation_attempts or 0) + 1
    end
    local rider_ready = self:mounted_rider_state() == true
    local exact_objects = type(session) == "table"
        and type(pending) == "table"
        and session.phase == HelicopterService.STATES.BOARDING
        and session.runtime_generation == self.root.runtime_generation
        and session.actor_generation == self.root.actor_generation
        and session.deployment_serial == self.root.deployment_serial
        and session.player_address == self:address(self.player)
        and session.zoe_address == self:address(self.zoe)
        and session.rider_address == self:address(self.rider_component)
        and session.marker_address == self:address(pending.marker)
    if not exact_objects or not rider_ready then
        local attempts = type(pending) == "table"
            and (pending.confirmation_attempts or 0) or 0
        local deadline = type(pending) == "table"
            and (pending.confirmation_deadline or now) or now
        local retry_allowed = exact_objects
            and attempts < CONFIG.boarding_confirmation_attempt_limit
            and now < deadline
        if retry_allowed then
            self.root.helicopter.boarding_confirmation_retries =
                self.root.helicopter.boarding_confirmation_retries + 1
            return false
        end
        self.root.helicopter.blocked_rejections =
            self.root.helicopter.blocked_rejections + 1
        self.root.helicopter.boarding_confirmation_failures =
            self.root.helicopter.boarding_confirmation_failures + 1
        self.dismount_next_state = HelicopterService.STATES.ABSENT
        self.dismount_reason = "boarding_confirmation_failed"
        if self:restore_passengers("boarding_confirmation_failed") then
            self:finish_session("boarding_confirmation_failed")
        end
        return false
    end

    self.root.helicopter.mount_count = session.serial
    session.phase = HelicopterService.STATES.MOUNTED
    if not self:observe_native_ride_target_override(nil, true) then
        self.logger:emit("WARN", "helicopter_ride_target_override_confirm_failed", {
            gameplay_continues = true,
            mount_serial = session.serial,
        })
    end
    self.next_ride_target_observe_at = now
        + CONFIG.ride_target_observe_seconds
    session.combat_context_ready = false
    session.combat_context_exhausted = false
    session.combat_context_attempts = 0
    session.combat_context_failure_started_at = nil
    session.combat_context_failure_reported = false
    session.combat_context_deadline = now
        + CONFIG.mounted_combat_context_timeout_seconds
    self.next_mounted_combat_context_refresh_at = now
    self.next_mounted_player_shoot_guard_at = now
        + CONFIG.mounted_player_shoot_guard_seconds
    self.next_mounted_ai_action_context_check_at = now
        + CONFIG.mounted_ai_action_context_check_seconds
    self.next_mounted_control_observe_at = now
        + CONFIG.mounted_control_observe_seconds
    self.mounted_control_signature = nil
    session.sp_ready = false
    session.sp_exhausted = false
    session.sp_attempts = 0
    session.sp_deadline = now
        + CONFIG.mounted_combat_context_timeout_seconds
    self.pending_boarding = nil
    self.native_ride_lost_since = nil
    -- A confirmed new Ride is a new ownership epoch. No GetOff transaction
    -- from a rejected/retired boarding attempt may cross into it.
    self.native_getoff_transaction = nil
    self:set_bp_state(HelicopterService.STATES.MOUNTED, "native_pal_ride")
    -- 첫 위젯 표본이 이미 참 방향을 읽도록 탑승 확정 즉시 1회 동기화.
    self:sync_mounted_pawn_heading(self:clock_now())
    local zoe_mesh_tick_suspended =
        self:suspend_mounted_zoe_mesh_tick()
    if not zoe_mesh_tick_suspended then
        self.logger:emit("WARN", "helicopter_mounted_zoe_mesh_tick_active", {
            gameplay_continues = true,
            mount_serial = session.serial,
        })
    end
    local ai_action_component_tick_initially_suppressed =
        pending.ai_action_component_tick_suppressed == true
    -- Ride and a combat action can re-enable ActionsComp after the immediate
    -- post-Ride write. Re-read the actual component state at confirmation;
    -- the renewable mounted guard continues validating it afterwards.
    local ai_action_component_tick_suppressed =
        self:suppress_mounted_ai_action_component_tick(
            "boarding_confirmation"
        )
    if not ai_action_component_tick_suppressed then
        self.logger:emit("WARN", "helicopter_zoe_ai_action_tick_active", {
            gameplay_continues = true,
            mount_serial = session.serial,
        })
    end
    local partner_component_tick_suppressed =
        self:suppress_mounted_partner_component_tick()
    if not partner_component_tick_suppressed then
        self.logger:emit("WARN", "helicopter_partner_component_tick_active", {
            gameplay_continues = true,
            mount_serial = session.serial,
        })
    end
    -- Native Ride ownership is the sole boarding authority. Shooter, weapon,
    -- player-input isolation and SP can settle later during combat; acquire
    -- those leases separately without ever converting readiness failure into
    -- a GetOff request.
    local combat_ready = self:try_prepare_mounted_combat_context(
        now,
        pending.marker
    )
    self:observe_mounted_control_ownership(
        "boarding_confirmation",
        true
    )
    local global_aim_speed_unrestricted =
        self:apply_mounted_aim_speed_override()
    local shooter_aim_speed_unrestricted =
        session.shooter_aim_speed_ready == true
    local aim_speed_unrestricted = global_aim_speed_unrestricted
        and shooter_aim_speed_unrestricted
    if not aim_speed_unrestricted then
        self.logger:emit("WARN", "helicopter_mounted_aim_speed_unavailable", {
            gameplay_continues = true,
            global_rate = global_aim_speed_unrestricted,
            shooter_multiplier = shooter_aim_speed_unrestricted,
        })
    end
    -- Keep the stock toggle running for the full ride. This is what makes the
    -- partner icon and F guide behave like every other riding Pal; the toggle
    -- is released only by begin_return after an actual dismount request.
    local machinegun_text = self:refresh_mounted_machinegun_text()
    if not machinegun_text.ok then
        self.logger:result(
            "WARN",
            "helicopter_machinegun_text_update_failed",
            machinegun_text,
            { gameplay_continues = true }
        )
    end
    self:request_boarding_voice(session.serial)
    -- A fresh mount owns a fresh interact-adapter cycle; a stale release edge
    -- from a previous session must never replay into this one.
    self.mounted_interact_cycle = nil
    self.mounted_native_interact_seen = false
    self.mounted_interact_cleared_flags = nil
    self.mounted_interact_key_names = {}
    self.mounted_interact_mapping_player_input_address = nil
    self.mounted_interact_mapping_signature = nil
    self.next_mounted_interact_mapping_refresh_at = 0.0
    self.root.helicopter.mounted_interact_mapping_keys = "unresolved"
    -- 지도 아이콘 신원 판별용 로컬 플레이어 이름. 읽기 실패는 단일
    -- 플레이어로 간주되어 모든 아이콘을 로컬로 취급한다.
    self.mounted_player_name = nil
    pcall(function()
        local read = self.ue:member(self.player_controller, "PlayerState")
        local state = read.ok and unwrap(read.value) or nil
        if self:is_valid(state) then
            -- 비교측과 같은 형태 관용 판독으로 정규화한다(래퍼 문자열
            -- 이 잡히면 nil - 비교가 판별 불가로 처리).
            self.mounted_player_name = comparable_text(state:GetPlayerName())
        end
    end)
    self:clear_mounted_interact_disable_flags("boarding_confirmed")
    local interact_probe = self:mounted_interact_probe(
        self.player_interact_component
    )
    self.logger:emit("INFO", "helicopter_mounted_interact_baseline", {
        candidates = interact_probe.candidates,
        interact_enabled = interact_probe.interact_enabled,
        disable_flags = interact_probe.disable_flags,
        interact_component_valid =
            self:is_valid(self.player_interact_component),
        player_capsule_profile = interact_probe.player_capsule_profile,
        zoe_capsule_profile = interact_probe.zoe_capsule_profile,
        rider_resolution = self:rider_resolution_probe(),
        mount_serial = session.serial,
    })
    local movement_type_value = "<unavailable>"
    pcall(function()
        movement_type_value = reflected_value_text(
            pending.static_parameter.MovementType
        )
    end)
    self.logger:emit("INFO", "helicopter_native_ride_confirmed", {
        movement_type = movement_type_value,
        controller_observed = pending.controller_observed,
        camera_framing_applied = pending.camera_framing_applied,
        aim_speed_unrestricted = aim_speed_unrestricted,
        proxy_tick_enabled = true,
        damage_mode = self.mounted_damage_mode,
        damage_reaction_suppressed =
            pending.damage_reaction_suppressed == true,
        receive_damage_rate = pending.mounted_receive_damage_rate,
        rider_observed = pending.rider_observed,
        combat_ready = combat_ready,
        native_ride_preserved = true,
        zoe_mesh_tick_suspended = zoe_mesh_tick_suspended,
        ai_action_component_tick_suppressed =
            ai_action_component_tick_suppressed,
        ai_action_component_tick_initially_suppressed =
            ai_action_component_tick_initially_suppressed,
        partner_component_tick_suppressed =
            partner_component_tick_suppressed,
    })
    return true
end

function HelicopterService:restore_passengers(reason)
    self:release_mounted_sp_lease(self.mounted_session)
    if self:is_native_getoff_retry_fenced() then
        -- This guard intentionally precedes every retained UObject lease. A
        -- synchronous second return/lifecycle request in the native dispatch
        -- tick must not repeat damage, AI, mesh or target cleanup.
        return false
    end
    if self:is_passenger_restore_retry_fenced() then
        -- native_get_off may already have consumed its transaction after an
        -- authoritative OFF while a retryable flight/damage lease remains.
        -- The whole passenger restore transaction is still one-way for this
        -- tick; never revisit any retained wrapper synchronously.
        return false
    end
    local restore_tick = self.tick_serial or 0
    self.passenger_restore_eligible_tick = restore_tick + 1
    if self.state ~= HelicopterService.STATES.DISMOUNTING then
        local now = self:clock_now()
        self:set_bp_state(
            HelicopterService.STATES.DISMOUNTING,
            reason or "passengers_restoring"
        )
        self.dismount_reason = reason or "passengers_restoring"
        self.dismount_attempts = 0
        self.dismount_contained = false
        self.dismount_deadline = now
            + CONFIG.dismount_retry_timeout_seconds
        self.next_dismount_retry_at = 0.0
        -- Stop any mounted fire before the native ownership transition. The
        -- shoot-disable flag is restored only when it still equals this mod's
        -- last successful write after GetOff.
        self:stop_mounted_machinegun_fire("dismount_started")
        self:quiesce_zoe_shooter()
        self.native_ride_lost_since = nil
    end
    self:clear_pending_machinegun_shots("dismount_started")
    -- The mounted gun is an independent transient component. Zoe's ordinary
    -- rifle and WeaponGenerator were never changed, so there is no weapon
    -- restoration transaction before or after native GetOff.
    -- Remove only the unique mounted reaction keys before stock GetOff needs
    -- the ordinary character movement/down behavior again.
    self:restore_mounted_damage_reaction_lease(
        reason or "passengers_restored"
    )
    -- The stock GetOff path expects a live Zoe pose. Restore the exact
    -- pre-mount component Tick state before transferring native ownership.
    self:restore_mounted_ai_action_component_tick(
        reason or "passengers_restored"
    )
    self:restore_mounted_zoe_mesh_tick(reason or "passengers_restored")
    self:restore_mounted_partner_component_tick(
        reason or "passengers_restored"
    )
    self.dismount_attempts = self.dismount_attempts + 1
    self.passenger_restore_native_getoff_active = true
    local native_getoff_completed = self:native_get_off(
        reason or "passengers_restored"
    )
    self.passenger_restore_native_getoff_active = false
    if not native_getoff_completed then
        self.root.helicopter.dismount_retries =
            self.root.helicopter.dismount_retries + 1
        self.next_dismount_retry_at = self:clock_now()
            + CONFIG.dismount_retry_seconds
        return false
    end
    -- GetOff has confirmed the new native ownership. From here every
    -- restoration belongs to this exact lifetime, including SetSP delegates.
    local passenger_context = self:capture_shooter_operation_context()
    local player_visual_snapshot = self.player_visual_snapshot
    local zoe_visual_snapshot = self.zoe_visual_snapshot
    if type(player_visual_snapshot) ~= "table"
        and self.player_visual_owned
    then
        player_visual_snapshot = self:visible_character_snapshot(self.player)
    end
    if type(zoe_visual_snapshot) ~= "table" and self.zoe_visual_owned then
        zoe_visual_snapshot = self:visible_character_snapshot(self.zoe)
    end
    self.player_visual_snapshot = nil
    self.zoe_visual_snapshot = nil
    local mounted_session = self.mounted_session
    self:restore_mounted_sp_session(mounted_session)
    if not self:is_shooter_operation_context_current(passenger_context) then return false end
    self:restore_mounted_aim_speed_override(reason or "passengers_restored")
    if not self:is_shooter_operation_context_current(passenger_context) then return false end
    -- Exact shooter/weapon references remain live until native GetOff has
    -- completed; only now may the mounted combat context be discarded.
    local combat_cleanup_context = self:capture_shooter_operation_context()
    self:clear_mounted_combat_context()
    if not self:is_shooter_operation_context_current(combat_cleanup_context) then return false end
    self:restore_mounted_camera_framing()
    if not self:is_shooter_operation_context_current(passenger_context) then return false end
    self:restore_zoe_camera_collision()
    if not self:is_shooter_operation_context_current(passenger_context) then return false end
    self.boarding_destination = nil
    self:restore_expected_character_visual(player_visual_snapshot)
    if not self:is_shooter_operation_context_current(passenger_context) then return false end
    -- GetOff may enqueue a vanilla visibility update after returning. Reapply
    -- the exact pre-Ride flags once after that callback has unwound, then
    -- explicitly unhide the ordinary visible-player case. Pal's GetOff path
    -- can otherwise leave a stale hidden actor or child mesh flag behind.
    local player_visual_scheduled =
        self:schedule_player_visual_restore(player_visual_snapshot)
    if not player_visual_scheduled.ok then
        self.visual_restore_blocked = true
    end
    self:destroy_session_ride_marker()
    if not self:is_shooter_operation_context_current(passenger_context) then return false end
    self:detach(self.controller_actor)
    if not self:is_shooter_operation_context_current(passenger_context) then return false end
    if self:is_valid(self.helicopter_visual) then
        pcall(function()
            self.helicopter_visual:SetComponentTickEnabled(true)
        end)
    end
    if self:is_valid(self.controller_actor) then
        pcall(function()
            self.controller_actor:SetActorTickEnabled(true)
        end)
    end
    if self:is_valid(self.zoe) then
        self:restore_zoe_flight()
        if not self:is_shooter_operation_context_current(passenger_context) then return false end
        if type(self.zoe_state_snapshot) == "table" then
            -- Preserve GetOffFromPal's authoritative collision result. The
            -- snapshot restores only non-visual state and never relocates Zoe.
            self:restore_zoe_state(true)
        end
        self:restore_native_zoe_dismount_collision()
        self:normalize_zoe_dismount_physics(reason or "passengers_restored")
        if not self:is_shooter_operation_context_current(passenger_context) then return false end
        if type(zoe_visual_snapshot) == "table" then
            self:restore_expected_character_visual(zoe_visual_snapshot)
            -- Native GetOff can enqueue one later render-state callback. This
            -- delayed pass is visibility-only: it never writes location,
            -- movement mode, active ownership or collision.
            local zoe_visual_scheduled =
                self:schedule_zoe_visual_restore(zoe_visual_snapshot)
            if not zoe_visual_scheduled.ok then
                self.visual_restore_blocked = true
            end
        else
            self:character_hidden(self.zoe, false, false)
        end
    else
        self.zoe_state_snapshot = nil
    end
    -- Keep Zoe's trigger disabled until the native rider has fully detached
    -- and her ordinary movement/visibility state has been restored. Releasing
    -- it before GetOff can let an AI-owned trigger resume during dismount.
    local shooter_cleanup_context = self:capture_shooter_operation_context()
    self:restore_zoe_shooter()
    if not self:is_shooter_operation_context_current(shooter_cleanup_context) then return false end
    self:quiesce_all_zoe_shooter_triggers(
        "dismount_raw_shooter_restored"
    )
    if not self:is_shooter_operation_context_current(shooter_cleanup_context) then return false end
    local parameter = self:cached_parameter(self.zoe, "zoe_parameter")
    if self:is_valid(parameter) then
        if self.zoe_receive_damage_rate_snapshot ~= nil then
            pcall(function()
                parameter.AdditionalEnemyReceiveDamageRate =
                    self.zoe_receive_damage_rate_snapshot
            end)
        end
    end
    self.zoe_receive_damage_rate_snapshot = nil
    self.mounted_damage_mode = nil
    self.player_visual_owned = false
    self.zoe_visual_owned = false
    self.player_attached = false
    self.zoe_attached = false
    self.passengers_hidden_at = nil
    self.view_snapshot = nil
    self.pending_boarding = nil
    self.native_ride_lost_since = nil
    if self:has_passenger_restore_residuals() then
        self.root.helicopter.dismount_retries =
            self.root.helicopter.dismount_retries + 1
        self.next_dismount_retry_at = self:clock_now()
            + CONFIG.dismount_retry_seconds
        self.logger:emit("WARN", "helicopter_passenger_restore_pending", {
            damage_reaction_lease =
                self.mounted_damage_reaction_lease ~= nil,
            flight_snapshot = type(self.zoe_movement_snapshot) == "table",
            reason = reason or "passengers_restored",
        })
        return false
    end
    local completed_getoff = self.native_getoff_transaction
    if type(completed_getoff) == "table"
        and completed_getoff.confirmed_off == true
        and completed_getoff.cleanup_completed == true
    then
        self.native_getoff_transaction = nil
    end
    if self.dismount_next_state == HelicopterService.STATES.RETURNING then
        self:grant_post_dismount_reboard_lease(mounted_session)
    end
    self.mounted_session = nil
    self.root.helicopter.dismount_count =
        self.root.helicopter.dismount_count + 1
    self.root.helicopter.last_reason = reason or "passengers_restored"
    return true
end

function HelicopterService:start_return_motion(reason)
    if self:is_valid(self.controller_actor) then
        if not self:detach(self.controller_actor) then
            local actor = self.controller_actor
            self:quiesce_proxy_actor(actor)
            self:finish_session(reason or "return_proxy_detach_failed")
            return Result.err(
                "return_proxy_detach_failed",
                "the helicopter proxy remained attached after GetOff",
                "helicopter_return"
            )
        end
        self.return_started_at = self:clock_now()
        local configured = pcall(function()
            self.controller_actor.TargetActor = nil
            self.controller_actor.MotionSourceActor = nil
            self.controller_actor.FlightMode = FLIGHT_MODE.RETURN
            self.controller_actor.ReturnSpeed = CONFIG.vertical_speed
            self.controller_actor.bArrived = false
            self.controller_actor.bFailed = false
            self.controller_actor:SetActorEnableCollision(false)
            self.controller_actor:SetActorTickEnabled(true)
        end)
        if not configured then
            local actor = self.controller_actor
            self:quiesce_proxy_actor(actor)
            self:finish_session(reason or "return_proxy_setup_failed")
            return Result.err(
                "return_proxy_setup_failed",
                "the detached helicopter proxy could not enter return mode",
                "helicopter_return"
            )
        end
        self:set_bp_state(
            HelicopterService.STATES.RETURNING,
            reason or "return"
        )
    else
        self:finish_session(reason or "return_without_controller")
    end
    return Result.ok(true, "helicopter_return_started", "helicopter_return")
end

function HelicopterService:continue_after_dismount()
    local next_state = self.dismount_next_state
    local reason = self.dismount_reason or "dismount_completed"
    self.dismount_next_state = nil
    self.dismount_reason = nil
    self.dismount_attempts = 0
    self.dismount_contained = false
    self.dismount_deadline = 0.0
    self.next_dismount_retry_at = 0.0
    if next_state == HelicopterService.STATES.RETURNING then
        return self:start_return_motion(reason)
    end
    if next_state == HelicopterService.STATES.DESTROYED then
        self:start_destroyed_visual(reason)
        return Result.ok(true, "helicopter_destroy_started", "helicopter_destroy")
    end
    self:finish_session(reason)
    return Result.ok(true, "helicopter_dismount_completed", "helicopter_dismount")
end

function HelicopterService:contain_unconfirmed_dismount(reason)
    if self.dismount_contained == true then
        return true
    end
    self.dismount_contained = true
    self.root.helicopter.dismount_containments =
        (self.root.helicopter.dismount_containments or 0) + 1
    self:restore_mounted_ai_action_component_tick(
        reason or "dismount_unconfirmed"
    )
    self:restore_mounted_zoe_mesh_tick(
        reason or "dismount_unconfirmed"
    )
    self:restore_mounted_partner_component_tick(
        reason or "dismount_unconfirmed"
    )

    -- The native ownership objects and ride marker remain retained for
    -- diagnostics and a later teardown attempt. Only user-facing state owned
    -- by this mod is released so a failed confirmation cannot leave an
    -- invisible player or an active visual proxy indefinitely.
    self:clear_pending_machinegun_shots("dismount_unconfirmed")
    local mounted_session = self.mounted_session
    self:restore_mounted_sp_session(mounted_session)
    self:restore_mounted_aim_speed_override(
        reason or "dismount_unconfirmed"
    )
    self:clear_mounted_combat_context()
    self:restore_mounted_camera_framing()
    self:restore_zoe_camera_collision()

    local player_visual_snapshot = self.player_visual_snapshot
    if type(player_visual_snapshot) ~= "table" and self.player_visual_owned then
        player_visual_snapshot = self:visible_character_snapshot(self.player)
    end
    if type(player_visual_snapshot) == "table" then
        self:restore_expected_character_visual(player_visual_snapshot)
        local scheduled = self:schedule_player_visual_restore(
            player_visual_snapshot
        )
        if not scheduled.ok then
            self.visual_restore_blocked = true
        end
    elseif self:is_valid(self.player) then
        self:character_hidden(self.player, false, false)
    end

    local zoe_visual_snapshot = self.zoe_visual_snapshot
    if type(zoe_visual_snapshot) ~= "table" and self.zoe_visual_owned then
        zoe_visual_snapshot = self:visible_character_snapshot(self.zoe)
    end
    if self:is_valid(self.zoe) then
        self:restore_zoe_flight()
        if type(self.zoe_state_snapshot) == "table" then
            self:restore_zoe_state(true)
        end
        self:restore_native_zoe_dismount_collision()
        if type(zoe_visual_snapshot) == "table" then
            self:restore_expected_character_visual(zoe_visual_snapshot)
            local scheduled = self:schedule_zoe_visual_restore(
                zoe_visual_snapshot
            )
            if not scheduled.ok then
                self.visual_restore_blocked = true
            end
        else
            self:character_hidden(self.zoe, false, false)
        end
    end
    if self:clear_native_ride_target_override() then
        self:restore_zoe_shooter()
    else
        -- The bounded dismount timeout deliberately leaves Zoe unable to fire
        -- rather than re-enable a weapon that still owns the mounted aim point.
        self.logger:emit(
            "ERROR",
            "helicopter_ride_target_override_cleanup_contained",
            { reason = reason or "dismount_unconfirmed" }
        )
    end

    self.player_attached = false
    self.zoe_attached = false
    self.view_snapshot = nil
    local proxy = self.controller_actor
    self:begin_proxy_cleanup(
        proxy,
        reason or "dismount_unconfirmed",
        self.session_token
    )
    self.logger:emit("ERROR", "helicopter_dismount_contained", {
        attempts = self.dismount_attempts,
        reason = reason or "dismount_unconfirmed",
    })
    return true
end

function HelicopterService:update_dismount(now)
    if self.state ~= HelicopterService.STATES.DISMOUNTING then
        return false
    end
    if self:retain_stale_native_getoff_lifetime(
        self.dismount_reason or "dismount_unconfirmed"
    ) then
        return false
    end
    local deadline_reached = (self.dismount_deadline or 0.0) > 0.0
        and now >= self.dismount_deadline
    if self.dismount_attempts >= CONFIG.dismount_retry_limit
        or deadline_reached
    then
        if self.dismount_blocked ~= true then
            self.dismount_blocked = true
            self.root.helicopter.dismount_failures =
                self.root.helicopter.dismount_failures + 1
            self.logger:emit("ERROR", "helicopter_dismount_blocked", {
                attempts = self.dismount_attempts,
                deadline_reached = deadline_reached,
                reason = self.dismount_reason or "unspecified",
            })
            self:contain_unconfirmed_dismount(
                self.dismount_reason or "dismount_unconfirmed"
            )
        end
        return false
    end
    if now < (self.next_dismount_retry_at or 0.0) then
        return false
    end
    if self:restore_passengers(self.dismount_reason) then
        self.dismount_blocked = false
        self:continue_after_dismount()
        return true
    end
    return false
end

function HelicopterService:begin_return(reason)
    if self.state == HelicopterService.STATES.DESTROYED then
        return Result.ok(
            false,
            "helicopter_destroy_already_started",
            "helicopter_return"
        )
    end
    if self.state == HelicopterService.STATES.DISMOUNTING
        and (self.dismount_next_state == HelicopterService.STATES.DESTROYED
            or self.dismount_next_state == HelicopterService.STATES.ABSENT)
    then
        return Result.ok(
            false,
            self.dismount_next_state == HelicopterService.STATES.DESTROYED
                and "helicopter_destroy_pending"
                or "helicopter_forced_teardown_pending",
            "helicopter_return"
        )
    end
    if self:is_native_getoff_retry_fenced() then
        return Result.ok(
            false,
            "helicopter_dismount_pending",
            "helicopter_return"
        )
    end
    if self.state == HelicopterService.STATES.ABSENT then
        return Result.ok(false, "already_absent", "helicopter_return")
    end
    if self.state == HelicopterService.STATES.RETURNING then
        return Result.ok(false, "return_already_started", "helicopter_return")
    end
    self:set_partner_toggle_ui_state(false, reason or "return")
    if self.state == HelicopterService.STATES.MOUNTED
        or self.state == HelicopterService.STATES.BOARDING
        or self.state == HelicopterService.STATES.DISMOUNTING
    then
        self.dismount_next_state = HelicopterService.STATES.RETURNING
        self.dismount_reason = reason or "return"
        if self:restore_passengers(reason) then
            return self:continue_after_dismount()
        end
        return Result.ok(
            false,
            "helicopter_dismount_pending",
            "helicopter_return"
        )
    end
    return self:start_return_motion(reason)
end

function HelicopterService:is_destroyed_visual_transaction_current(
    transaction
)
    if type(transaction) ~= "table"
        or transaction.retired == true
        or self.destroyed_visual_transaction ~= transaction
        or self.active ~= true
        or self.root.active ~= true
        or self.root.map_loading == true
        or self.recalled_deployment_retired == true
        or self.state ~= HelicopterService.STATES.DESTROYED
    then
        return false
    end
    local helicopter = self.root.helicopter
    local root_zoe = self.root.zoe
    return transaction.runtime_generation == self.root.runtime_generation
        and transaction.actor_generation == self.root.actor_generation
        and transaction.deployment_serial == self.root.deployment_serial
        and transaction.map_transition_serial
            == (tonumber(self.root.map_transition_serial) or 0)
        and transaction.recall_retirement_serial
            == (self.recall_retirement_serial or 0)
        and transaction.session_serial == self.helicopter_session_serial
        and transaction.session_token == self.session_token
        and type(helicopter) == "table"
        and transaction.proxy_address == helicopter.proxy_address
        and type(root_zoe) == "table"
        and transaction.zoe_address == root_zoe.actor_address
end

function HelicopterService:retire_destroyed_visual_transaction(expected_id)
    local transaction = self.destroyed_visual_transaction
    if type(transaction) ~= "table"
        or (expected_id ~= nil and transaction.id ~= expected_id)
    then
        return false
    end
    rawset(transaction, "retired", true)
    rawset(transaction, "phase", "RETIRED")
    self.destroyed_visual_transaction = nil
    return true
end

function HelicopterService:complete_destroyed_visual(expected_id, force_due)
    local transaction = self.destroyed_visual_transaction
    if type(transaction) ~= "table" or transaction.id ~= expected_id then
        return Result.ok(
            false,
            "destroyed_visual_transaction_stale",
            "helicopter_destroy"
        )
    end
    if not self:is_destroyed_visual_transaction_current(transaction) then
        self:retire_destroyed_visual_transaction(expected_id)
        return Result.ok(
            false,
            "destroyed_visual_lifetime_retired",
            "helicopter_destroy"
        )
    end
    if force_due ~= true and self:clock_now() < transaction.due_at then
        return Result.ok(
            false,
            "destroyed_visual_waiting",
            "helicopter_destroy"
        )
    end
    if transaction.phase == "FINISHING" then
        return Result.ok(
            false,
            "destroyed_visual_finish_in_progress",
            "helicopter_destroy"
        )
    end
    transaction.phase = "FINISHING"
    local finished = self:finish_session("zoe_hp_zero")
    if finished ~= true then
        -- A current GetOff fence can only delay completion. Retain scalar
        -- ownership for the stable tick driver; never report a false success.
        transaction.phase = "WAITING"
        return Result.ok(
            false,
            "destroyed_visual_finish_pending",
            "helicopter_destroy"
        )
    end
    transaction.phase = "COMPLETED"
    transaction.retired = true
    if self.destroyed_visual_transaction == transaction then
        self.destroyed_visual_transaction = nil
    end
    return Result.ok(
        true,
        "destroyed_visual_complete",
        "helicopter_destroy"
    )
end

function HelicopterService:update_destroyed_visual(now)
    local transaction = self.destroyed_visual_transaction
    if type(transaction) ~= "table" then
        return false
    end
    if not self:is_destroyed_visual_transaction_current(transaction) then
        self:retire_destroyed_visual_transaction(transaction.id)
        return false
    end
    if (tonumber(now) or self:clock_now()) < transaction.due_at then
        return false
    end
    local completed = self:complete_destroyed_visual(transaction.id, true)
    return completed.ok and completed.value == true
end

function HelicopterService:start_destroyed_visual(reason)
    local existing = self.destroyed_visual_transaction
    if type(existing) == "table"
        and self:is_destroyed_visual_transaction_current(existing)
    then
        return Result.ok(
            false,
            "destroyed_visual_already_started",
            "helicopter_destroy"
        )
    end
    if type(existing) == "table" then
        self:retire_destroyed_visual_transaction(existing.id)
    end

    local helicopter = self.root.helicopter
    local root_zoe = self.root.zoe
    local proxy_address = type(helicopter) == "table"
        and helicopter.proxy_address or nil
    local zoe_address = type(root_zoe) == "table"
        and root_zoe.actor_address or nil
    local session_token = type(self.session_token) == "string"
        and self.session_token or nil
    local identity_complete = type(proxy_address) == "string"
        and type(zoe_address) == "string"
        and type(session_token) == "string"
        and type(self.helicopter_session_serial) == "number"
        and self.proxy_runtime_generation == self.root.runtime_generation
        and self.proxy_actor_generation == self.root.actor_generation
        and self.proxy_deployment_serial == self.root.deployment_serial
        and type(self.proxy_world_address) == "string"
        and type(self.proxy_player_address) == "string"
        and self:is_valid(self.controller_actor)
        and self:address(self.controller_actor) == proxy_address
    if not identity_complete then
        self:finish_session("zoe_hp_zero_identity_unavailable")
        return Result.err(
            "destroyed_visual_identity_unavailable",
            "the exact helicopter session identity could not be proven",
            "helicopter_destroy"
        )
    end

    self.destroyed_visual_serial =
        (self.destroyed_visual_serial or 0) + 1
    local now = self:clock_now()
    local transaction = {
        actor_generation = self.root.actor_generation,
        deployment_serial = self.root.deployment_serial,
        due_at = now + (CONFIG.destroyed_visual_ms / 1000.0),
        id = self.destroyed_visual_serial,
        map_transition_serial =
            tonumber(self.root.map_transition_serial) or 0,
        phase = "WAITING",
        proxy_address = proxy_address,
        recall_retirement_serial = self.recall_retirement_serial or 0,
        retired = false,
        runtime_generation = self.root.runtime_generation,
        session_serial = self.helicopter_session_serial,
        session_token = session_token,
        zoe_address = zoe_address,
    }
    self.destroyed_visual_transaction = transaction
    self:set_bp_state(
        HelicopterService.STATES.DESTROYED,
        reason or "zoe_hp_zero"
    )
    pcall(function()
        self.controller_actor:SetActorHiddenInGame(true)
        self.controller_actor:SetActorEnableCollision(false)
    end)
    local token = self.root:make_runtime_token(self.root:next_action_id())
    local expected_id = transaction.id
    local scheduled = self.actions:schedule(
        DESTROY_FINISH_KEY,
        CONFIG.destroyed_visual_ms,
        token,
        function()
            return self:complete_destroyed_visual(expected_id, false)
        end
    )
    if not scheduled.ok then
        transaction.due_at = now
        return self:complete_destroyed_visual(expected_id, true)
    end
    return scheduled
end

function HelicopterService:on_zoe_zero_hp()
    if self.state == HelicopterService.STATES.DISMOUNTING then
        local transaction = self.native_getoff_transaction
        local promotable = self.dismount_next_state
                == HelicopterService.STATES.RETURNING
            and type(transaction) == "table"
            and self:is_native_getoff_transaction_current(transaction)
            and self.dismount_blocked ~= true
            and self.dismount_contained ~= true
            and self.dismount_stale_retained ~= true
            and self.proxy_cleanup_pending ~= true
            and self.proxy_cleanup_blocked ~= true
            and self.proxy_cleanup_transaction == nil
        if not promotable then
            return false
        end
        -- GetOff already owns this tick. Promote only Lua scalars; UI was
        -- turned off by begin_return and no retained UObject may be revisited.
        self.dismount_next_state = HelicopterService.STATES.DESTROYED
        self.dismount_reason = "zoe_hp_zero"
        self.pending_native_partner_request = nil
        self.root.helicopter.native_partner_request_pending = false
        self.resummon_request = nil
        self.root.helicopter.zoe_zero_events =
            self.root.helicopter.zoe_zero_events + 1
        return true
    end
    if self:is_native_getoff_retry_fenced() then
        return false
    end
    if self.state ~= HelicopterService.STATES.MOUNTED then
        return false
    end
    self.root.helicopter.zoe_zero_events =
        self.root.helicopter.zoe_zero_events + 1
    self:set_partner_toggle_ui_state(false, "zoe_hp_zero")
    self.pending_native_partner_request = nil
    self.root.helicopter.native_partner_request_pending = false
    self.resummon_request = nil
    self.dismount_next_state = HelicopterService.STATES.DESTROYED
    self.dismount_reason = "zoe_hp_zero"
    if self:restore_passengers("zoe_hp_zero") then
        self:continue_after_dismount()
    end
    return true
end

-- Resolve a due mounted-health sample before an ordinary native partner
-- request is dispatched.  A same-tick zero-HP observation owns the terminal
-- transition, so a queued skill-stop must never send GetOff first and then
-- race a second teardown path against it.
function HelicopterService:check_mounted_health(now)
    if self.state ~= HelicopterService.STATES.MOUNTED
        or now < (self.next_health_check_at or 0.0)
    then
        return true
    end

    self.next_health_check_at = now + CONFIG.health_check_seconds
    local player_parameter = self:cached_parameter(
        self.player,
        "player_parameter"
    )
    local player_hp = self:read_hp_raw(player_parameter)
    local zoe_parameter = self:cached_parameter(
        self.zoe,
        "zoe_parameter"
    )
    -- Read-only liveness check. Incoming damage is reduced once by either the
    -- native bridge or the reflected fallback selected at mount time; this
    -- loop never grants HP or immortality.
    local zoe_hp = self:read_hp_raw(zoe_parameter)
    if type(player_hp) == "number" and player_hp <= 0 then
        self.pending_native_partner_request = nil
        self.root.helicopter.native_partner_request_pending = false
        self.resummon_request = nil
        self:force_teardown("player_dead")
        return false
    end
    if type(zoe_hp) == "number" and zoe_hp <= 0 then
        self:on_zoe_zero_hp()
        return false
    end
    return true
end

function HelicopterService:finish_session(reason)
    -- Native trigger release, component destruction and UI dispatch can call
    -- back into teardown before this stack unwinds. Keep one cleanup owner;
    -- pending GetOff and exceptions release the guard for a later retry.
    if self.finish_session_in_progress == true then
        return false
    end
    self.finish_session_in_progress = true
    self:release_mounted_sp_lease(self.mounted_session)
    local completed, result = pcall(self.finish_session_owned, self, reason)
    self.finish_session_in_progress = false
    if not completed then
        error(result, 0)
    end
    return result
end

function HelicopterService:finish_session_owned(reason)
    if self:is_native_getoff_retry_fenced() then
        return false
    end
    if self:is_passenger_restore_retry_fenced()
        and self:has_passenger_restore_residuals()
    then
        -- A direct lifecycle finish must honor the same wrapper boundary as
        -- restore_passengers.  In particular, do not immediately retry a
        -- retained damage/flight restore after OFF removed the GetOff fence.
        return false
    end
    local destroyed_visual = self.destroyed_visual_transaction
    if type(destroyed_visual) == "table"
        and destroyed_visual.phase ~= "FINISHING"
    then
        self:retire_destroyed_visual_transaction(destroyed_visual.id)
    end
    self.actions:cancel(DESTROY_FINISH_KEY, reason or "session_finish")
    self:set_partner_toggle_ui_state(false, reason or "session_finish")
    self:stop_mounted_machinegun_fire(reason or "session_finish")
    self:restore_mounted_ai_action_component_tick(reason or "session_finish")
    self:restore_mounted_zoe_mesh_tick(reason or "session_finish")
    self:restore_mounted_partner_component_tick(reason or "session_finish")
    -- Every mounted path must restore Zoe's transient movement/damage state
    -- before cached component references are cleared.
    -- 이전 세션에서 보존된 비행 스냅샷은 이 게이트를 열지 않는다. 탑승한
    -- 적 없는 세션을 DISMOUNTING 하차 기계로 보내지 않고, 아래의
    -- 마지막 복원 재시도가 그 스냅샷을 소비한다.
    local session_flight_snapshot = type(self.zoe_movement_snapshot) == "table"
        and self.zoe_movement_snapshot.owner_session_token
            == tostring(self.session_token)
    if session_flight_snapshot
        or self.zoe_receive_damage_rate_snapshot ~= nil
        or self.ride_aim_speed_rate_snapshot ~= nil
        or self.zoe_state_snapshot ~= nil
        or self.player_visual_snapshot ~= nil
        or self.zoe_visual_snapshot ~= nil
        or self.mounted_session ~= nil
        or self.ride_target_override_lease ~= nil
        or self.mounted_damage_reaction_lease ~= nil
    then
        self.dismount_next_state = HelicopterService.STATES.ABSENT
        self.dismount_reason = reason or "session_finish"
        if not self:restore_passengers(reason or "session_finish") then
            return false
        end
    end
    self:restore_mounted_aim_speed_override(reason or "session_finish")
    self:restore_mounted_camera_framing()
    local combat_cleanup_context = self:capture_shooter_operation_context()
    self:clear_mounted_combat_context()
    if not self:is_shooter_operation_context_current(combat_cleanup_context) then return false end
    self:restore_zoe_camera_collision()
    self:restore_zoe_shooter()
    if self.zoe_shooter_snapshot ~= nil then
        return false
    end
    -- Preserve the historical stuck-trigger cleanup, but the raw disable bit
    -- belongs exclusively to the conditional lease above. A pre-existing true
    -- value, an unrelated replacement or an absent lease cannot authorize a
    -- forced false write at session end.
    if self:is_valid(self.zoe) then
        local context = self:capture_shooter_operation_context()
        self:quiesce_all_zoe_shooter_triggers("session_finish_failsafe")
        if not self:is_shooter_operation_context_current(context) then return false end
    end
    -- 정상 해제가 소유권 가드에 걸려 실패한 채 세션이 끝나면, 라이드가
    -- 남긴 조준 오버라이드가 고착되어 하차 후에도 마지막 조준점으로만
    -- 사격한다 (2026-08-17 보고). 리스가 아직 남아 있다면 세션 종료
    -- 시점에 플래그를 강제로 끈다.
    local stale_ride_lease = self.ride_target_override_lease
    if type(stale_ride_lease) == "table" then
        local override_parameter = stale_ride_lease.parameter
        if not self:is_valid(override_parameter) then
            override_parameter = self.zoe_parameter
        end
        if self:is_valid(override_parameter) then
            local cleared = self.ue:method(
                override_parameter,
                "SetIsOverrideTarget",
                nil,
                false
            )
            self.logger:emit(
                "INFO",
                "helicopter_ride_target_override_failsafe",
                {
                    cleared = cleared.ok == true,
                    reason = reason or "session_finish",
                }
            )
        end
    end
    -- 유예된 비행 복원의 마지막 재시도. 하차 경로가 컴포넌트 일시 무효로
    -- 복원을 미뤘다면 세션이 끝나는 지금이 마지막 기회다. 여기서도 실패한
    -- 스냅샷은 폐기하지 않고 남긴다 — 다음 세션의 스냅샷 가드가 이 원본을
    -- 보존하고, 그 복원이 마저 소비한다 (2026-08-17 체공 고착 보고).
    if type(self.zoe_movement_snapshot) == "table" then
        self:restore_zoe_flight()
    end
    -- 비행 복원이 유예·소실된 채 세션이 끝나면 조이가 비행 모드(5)에
    -- 갇혀 체공한다. 세션 종료 시점에 아직 비행 모드면 걷기(1)로 강제
    -- 복귀한다. 공중이면 걷기→낙하 전환은 엔진이 처리한다.
    if self:is_valid(self.zoe) then
        local zoe_movement = self:movement_component(self.zoe)
        if self:is_valid(zoe_movement) then
            local read_ok, mode = pcall(function()
                return unwrap(zoe_movement.MovementMode)
            end)
            if read_ok and (mode == 5 or tostring(mode) == "5"
                or tostring(mode):find("Flying") ~= nil)
            then
                local forced = pcall(function()
                    zoe_movement:SetMovementMode(1, 0)
                end)
                self.logger:emit("INFO",
                    "helicopter_zoe_flight_failsafe_grounded", {
                        forced = forced == true,
                        previous_mode = tostring(mode),
                        reason = reason or "session_finish",
                    })
            end
        end
        -- MovementMode 만 걷기로 돌려도 MovementType 이 Fly(1)로 남아
        -- 있으면 파트너 AI 가 조이를 비행 팰로 취급해 다시 띄운다. 이게
        -- "공중에서 안 떨어지고, 그 상태에서 조준이 멎어 마지막 조준점으로만
        -- 사격"의 지속 원인이다 (2026-08-17 보고). 조이는 지상 인간 NPC 라
        -- Fly 가 정당한 값일 수 없으므로 세션 종료 시점에 무조건 지상으로
        -- 되돌린다.
        local checked, type_parameter = pcall(function()
            local cached = self.static_parameter
            if self:is_valid(cached) then
                return cached
            end
            return self:get_component(
                self.zoe,
                STATIC_PARAMETER_COMPONENT_CLASS
            )
        end)
        if checked and self:is_valid(type_parameter) then
            local read_type, movement_type = pcall(function()
                return unwrap(type_parameter.MovementType)
            end)
            if read_type and (movement_type == 1
                or tostring(movement_type) == "1"
                or tostring(movement_type):find("Fly") ~= nil)
            then
                local grounded = pcall(function()
                    type_parameter.MovementType = 0
                end)
                self.logger:emit("INFO",
                    "helicopter_zoe_movement_type_failsafe_grounded", {
                        forced = grounded == true,
                        previous_type = tostring(movement_type),
                        reason = reason or "session_finish",
                    })
            end
        end
    end
    self:destroy_session_ride_marker()
    local actor = self.controller_actor
    local session_token = self.session_token
    -- The dynamic material is outered to the proxy visual. Sever the Lua edge
    -- before the proxy crosses K2_DestroyActor's one-way pending-kill boundary.
    self.helicopter_body_material = nil
    -- Stop the Wwise loop while the attachment actor is still valid. This
    -- single teardown path also covers map changes and exceptional cleanup.
    self:stop_propeller_sound(reason or "session_finish")
    -- Quiesce and destroy the exact session proxy while its wrapper is still
    -- live. A pure one-tick fence separates the next spawn; no global lookup
    -- may rediscover the pending-kill wrapper after K2_DestroyActor.
    if actor ~= nil or session_token ~= nil then
        self:begin_proxy_cleanup(
            actor,
            reason or "session_finish",
            session_token
        )
    end
    local reboard_lease = self.post_dismount_reboard_lease
    if type(reboard_lease) == "table"
        and reboard_lease.session_token ~= nil
        and tostring(reboard_lease.session_token) == tostring(session_token)
    then
        self:clear_post_dismount_reboard_lease("bound_session_finished")
    end
    self.helicopter_actor = nil
    self.controller_actor = nil
    self.session_token = nil
    self.proxy_recovery_tag = nil
    self.proxy_world_address = nil
    self.proxy_player_address = nil
    self.proxy_runtime_generation = nil
    self.proxy_actor_generation = nil
    self.proxy_deployment_serial = nil
    self.clearance_repositioned = false
    self.movement = nil
    self.helicopter_visual = nil
    self.boarding_destination = nil
    self.last_distance = nil
    self.last_tick_clock = nil
    self.next_context_check_at = 0.0
    self.next_health_check_at = 0.0
    self.next_ride_target_observe_at = 0.0
    self.next_mounted_combat_context_refresh_at = 0.0
    self.next_mounted_player_shoot_guard_at = 0.0
    self.next_mounted_ai_action_context_check_at = 0.0
    self.next_mounted_control_observe_at = 0.0
    self.boarding_weapon_wait_signature = nil
    self.mounted_control_signature = nil
    self.context_actor_generation = nil
    self.context_deployment_serial = nil
    self.last_progress_at = nil
    self.approach_started_at = nil
    self.return_started_at = nil
    self.player_parameter = nil
    self.zoe_parameter = nil
    self.rider_component = nil
    self.ride_marker = nil
    self.ride_marker_created = false
    self.static_parameter = nil
    -- zoe_movement_snapshot 은 여기서 지우지 않는다. 복원이 유예된 채
    -- 세션이 끝났다면 이 스냅샷이 조이의 지상 원본을 아는 유일한 기록이고,
    -- 다음 세션의 스냅샷 가드와 복원이 이어받아 소비한다. 같은 월드의
    -- 같은 조이라 값은 그대로 유효하다 (2026-08-17 체공 고착 보고).
    -- 맵 전환·전체 해체는 clear() 가 지운다.
    self.ride_aim_speed_rate_snapshot = nil
    self.zoe_state_snapshot = nil
    self.player_visual_snapshot = nil
    self.zoe_visual_snapshot = nil
    self.mounted_zoe_mesh_tick_snapshot = nil
    self.mounted_partner_component_tick_snapshot = nil
    self.mounted_ai_action_component_tick_snapshot = nil
    self.mounted_damage_reaction_lease = nil
    self.root.helicopter.ai_action_component_tick_isolated = false
    self.root.helicopter.partner_component_tick_isolated = false
    self.player_visual_owned = false
    self.zoe_visual_owned = false
    self.mounted_camera_booms = {}
    self.mounted_camera_framing_active = false
    self.zoe_receive_damage_rate_snapshot = nil
    self.mounted_damage_mode = nil
    self.view_snapshot = nil
    self.pending_boarding = nil
    self.mounted_session = nil
    self.ride_target_override_lease = nil
    self.native_ride_lost_since = nil
    self.native_getoff_transaction = nil
    self.dismount_next_state = nil
    self.dismount_reason = nil
    self.dismount_attempts = 0
    self.dismount_blocked = false
    self.dismount_contained = false
    self.dismount_deadline = 0.0
    self.next_dismount_retry_at = 0.0
    self.root.helicopter.controller_address = nil
    self.root.helicopter.helicopter_address = nil
    self.root.helicopter.proxy_address = nil
    self.root.helicopter.proxy_recovery_tag = nil
    self.root.helicopter.proxy_world_address = nil
    self.root.helicopter.proxy_player_address = nil
    self.root.helicopter.proxy_runtime_generation = nil
    self.root.helicopter.proxy_actor_generation = nil
    self.root.helicopter.proxy_deployment_serial = nil
    if type(self.resummon_request) == "table" then
        self.resummon_request.eligible_tick = math.max(
            tonumber(self.resummon_request.eligible_tick) or 0,
            (self.tick_serial or 0) + 1
        )
    end
    self:set_bp_state(
        HelicopterService.STATES.ABSENT,
        reason or "session_finished"
    )
    self:restore_pending_landing_ai(reason or "session_finished")
    if self.user_enabled ~= true then
        -- The native GetOff and proxy teardown are complete. Only now is it
        -- safe to remove the transient partner-skill component.
        self:finalize_user_disabled(reason or "helicopter_user_disabled")
    end
    -- 세션이 끝나 무기 서비스 유예가 풀려도, 유예 중 대기하던 무기 거래를
    -- 다시 굴릴 신호가 없으면 다음 우연한 이벤트까지 수십 초 정지한다
    -- (2026-08-17 16:28 로그: 하차 직전 예약이 20초 정지해 AI 가 맨손
    -- 근접으로 폴백). 종료 직후 전이 틱을 한 번 예약해 재가동한다.
    if type(self.root.schedule_service_observation) == "function"
        and self.root.active == true
    then
        self.root:schedule_service_observation(0)
    end
    -- 진단: 하차 뒤 2·5·9·14·20초에 조이의 물리/사격/조준/액션 상태를
    -- 연쇄로 찍는다. "낙하 모드인데 안 떨어지고, 그 상태에서 마지막
    -- 조준점으로만 사격"(2026-08-17 재보고)의 소유자를 특정하기 위한
    -- 계측이고, 공중 정지가 확인되면 이동을 한 번 되살린다(un-stick).
    self:schedule_post_dismount_probe_chain(reason)
    -- 낙하 도중 재소환하면 진행 중이던 착지 보조가 새 세션에 양보하고
    -- 끝난다(superseded_by_new_session). 그 세션이 하차 없이 끝나면 아무도
    -- 낙하를 재개하지 않아 조이가 전투 액션 루트모션으로 공중에 남는다
    -- (2026-08-18 22:38 로그: supersede 2건 final_mode=3 후 체공 재보고).
    -- 세션이 끝나는 지금 조이가 공중이면 보조를 다시 연다. 보조는 지상을
    -- 확인하면 조용히 닫히므로 지상 종료에는 비용이 없다.
    local airborne_state = self:zoe_airborne_snapshot()
    if airborne_state ~= nil
        and airborne_state.airborne_mode
        and not airborne_state.base_present
    then
        self.logger:emit("INFO", "helicopter_session_finish_airborne", {
            reason = reason or "session_finish",
            z = airborne_state.z or "unavailable",
        })
        self:begin_post_dismount_landing_assist("session_finish_airborne")
    end
    return true
end

-- 하차 후 프로브 연쇄. 각 프로브는 위치 Z·속도·이동 모드·MovementBase(발밑에
-- 얹힌 액터)·중력·틱 상태를 찍는다. 낙하 모드로 속도 없이 공중에 박힌 것이
-- 두 번 확인되면 이동 컴포넌트를 되살리고 걷기 모드로 강제해 중력 적분을
-- 다시 굴린다. 위치는 절대 쓰지 않는다.
function HelicopterService:schedule_post_dismount_probe_chain(reason)
    if self.root.active ~= true or type(self.root.actions) ~= "table"
        or type(self.root.actions.schedule) ~= "function"
        or type(self.root.make_actor_token) ~= "function"
    then
        return
    end
    local zoe_address = self:address(self.zoe)
    if zoe_address == nil then
        return
    end
    self.post_dismount_probe_serial =
        (self.post_dismount_probe_serial or 0) + 1
    local service = self
    local chain = {
        -- 프로브 시각: 하차 후 1, 2.5, 5, 9, 15초. 공중 정지 2회 연속이면
        -- 약 2.5초 시점에 un-stick 이 발화한다.
        delays_ms = { 1000, 1500, 2500, 4000, 6000 },
        reason = reason or "session_finish",
        serial = 0,
        owner_serial = self.post_dismount_probe_serial,
        runtime_generation = self.root.runtime_generation,
        actor_generation = self.root.actor_generation,
        deployment_serial = self.root.deployment_serial,
        zoe_address = zoe_address,
        idle_shooter_reset_done = false,
        stuck_samples = 0,
        unstick_done = false,
    }
    local run_probe
    local function schedule_next()
        local index = chain.serial + 1
        local delay = chain.delays_ms[index]
        if delay == nil then
            return
        end
        local token = service.root:make_actor_token(service.root:next_action_id())
        service.root.actions:schedule(
            "zsf_post_dismount_probe:" .. tostring(token.action_id),
            delay,
            token,
            run_probe
        )
    end
    run_probe = function()
        chain.serial = chain.serial + 1
        if chain.owner_serial ~= service.post_dismount_probe_serial
            or chain.runtime_generation ~= service.root.runtime_generation
            or chain.actor_generation ~= service.root.actor_generation
            or chain.deployment_serial ~= service.root.deployment_serial
        then
            return Result.ok(
                false,
                "probe_superseded_identity",
                "dismount_probe"
            )
        end
        local zoe = service.zoe
        if not service:is_valid(zoe) then
            return Result.ok(false, "probe_zoe_absent", "dismount_probe")
        end
        if service:address(zoe) ~= chain.zoe_address then
            return Result.ok(
                false,
                "probe_superseded_identity",
                "dismount_probe"
            )
        end
        if service.state ~= HelicopterService.STATES.ABSENT then
            -- 새 세션이 시작됐다. 세션 중 상태는 세션 이벤트가 이미 찍는다.
            return Result.ok(false, "probe_superseded", "dismount_probe")
        end
        local report = {}
        local movement = nil
        pcall(function()
            movement = service:movement_component(zoe)
        end)
        pcall(function()
            if service:is_valid(movement) then
                report.movement_mode = tostring(unwrap(movement.MovementMode))
                report.gravity_scale = tostring(unwrap(movement.GravityScale))
                report.movement_tick = tostring(
                    movement:IsComponentTickEnabled()
                )
                local velocity = copy_vector(movement.Velocity)
                local vx = velocity and tonumber(velocity.X) or nil
                local vy = velocity and tonumber(velocity.Y) or nil
                local vz = velocity and tonumber(velocity.Z) or nil
                if vx ~= nil and vy ~= nil and vz ~= nil then
                    report.speed = math.floor(
                        math.sqrt(vx * vx + vy * vy + vz * vz) + 0.5
                    )
                    report.velocity_z = math.floor(vz + 0.5)
                end
            end
        end)
        pcall(function()
            local location = zoe:K2_GetActorLocation()
            report.location_z = math.floor(
                (tonumber(location.Z) or 0) + 0.5
            )
        end)
        pcall(function()
            report.time_dilation = tostring(unwrap(zoe.CustomTimeDilation))
        end)
        -- 발밑에 얹힌 액터. 보이지 않는 프록시 위에 서서 같이 날아다니는
        -- 시나리오를 확정/기각하는 결정적 필드다.
        local base_actor = nil
        local movement_base_actor_observed = false
        pcall(function()
            local direct = pcall(function()
                base_actor = unwrap(zoe:GetMovementBaseActor(zoe))
            end)
            if (not direct or not service:is_valid(base_actor))
                and service:is_valid(movement)
            then
                pcall(function()
                    local base = unwrap(movement:GetMovementBase())
                    if service:is_valid(base) then
                        base_actor = unwrap(base:GetOwner())
                    end
                end)
            end
            if service:is_valid(base_actor) then
                report.movement_base =
                    tostring(base_actor:GetClass():GetFullName())
                report.movement_base_address =
                    tostring(base_actor:GetAddress())
            else
                base_actor = nil
                report.movement_base = "none"
            end
        end)
        movement_base_actor_observed = base_actor ~= nil
        -- The movement base is diagnostic evidence only. Drop the wrapper
        -- before any recovery mutation; class text/address can never grant
        -- destruction authority over an actor outside the central proxy
        -- cleanup transaction.
        base_actor = nil
        -- 캐릭터 액션 컴포넌트. AI 액션과 별개로, 라이드 잔존 액션이
        -- 남는 곳이 여기다.
        pcall(function()
            local component = service:zoe_action_component()
            local current = service.ue:method_object(
                component,
                "GetCurrentAction"
            )
            if current.ok then
                local description = service.ue:describe_object(current.value)
                report.character_action = description.class or "unavailable"
            else
                report.character_action = "none"
            end
        end)
        pcall(function()
            local static_parameter = service:get_component(
                zoe,
                STATIC_PARAMETER_COMPONENT_CLASS
            )
            if service:is_valid(static_parameter) then
                report.movement_type =
                    tostring(unwrap(static_parameter.MovementType))
            end
        end)
        pcall(function()
            local parameter = service:cached_parameter(zoe, "zoe_parameter")
            if service:is_valid(parameter) then
                report.is_override_target =
                    tostring(unwrap(parameter.IsOverrideTarget))
                -- 조준 잔존 추적: 하차 시점에 기록된 마지막 조준점이
                -- 이후에 바뀌는지(재기록 주체 존재 여부)를 본다.
                local location = copy_vector(parameter.OverrideTargetLocation)
                if location ~= nil then
                    report.override_target_x =
                        math.floor((tonumber(location.X) or 0) + 0.5)
                    report.override_target_y =
                        math.floor((tonumber(location.Y) or 0) + 0.5)
                    report.override_target_z =
                        math.floor((tonumber(location.Z) or 0) + 0.5)
                end
            end
        end)
        pcall(function()
            local shooter = service:get_component(zoe, SHOOTER_COMPONENT_CLASS)
            if service:is_valid(shooter) then
                report.is_shooting = tostring(unwrap(shooter:IsShooting()))
                report.shooting_disabled = tostring(
                    unwrap(shooter.bIsDisableShootingTemporarily)
                )
            end
        end)
        pcall(function()
            service:restore_pending_landing_ai("post_dismount_probe")
            local controller = unwrap(zoe:GetController())
            local component = service:zoe_ai_action_component(controller)
            if not service:is_valid(component) then return end
            local action = component:GetCurrentAction_BP()
            report.current_action = tostring(action:GetClass():GetFullName())
        end)
        -- A stock shooter reporting true in Follow/Standby cannot be a valid
        -- combat burst. This bounded one-shot guard catches a queued native
        -- Ride/AI request that survives the immediate dismount boundaries,
        -- without polling or suppressing later legitimate combat.
        local action_text = report.current_action or ""
        local idle_action = action_text:find("OtomoFollow", 1, true) ~= nil
            or action_text:find("OtomoStandby", 1, true) ~= nil
        local no_character_action = report.character_action == "none"
        if report.is_shooting == "true" and idle_action
            and no_character_action
            and not chain.idle_shooter_reset_done
        then
            local context = service:capture_shooter_operation_context()
            local reset_ok, shooter_count =
                service:quiesce_all_zoe_shooter_triggers(
                    "post_dismount_idle_action"
                )
            if not service:is_shooter_operation_context_current(context) then
                return Result.ok(false, "probe_superseded_identity", "dismount_probe")
            end
            report.idle_shooter_reset = tostring(reset_ok == true)
            report.idle_shooter_reset_count = shooter_count
            if reset_ok then
                chain.idle_shooter_reset_done = true
                service.root.helicopter.post_dismount_idle_shooter_resets =
                    service.root.helicopter.post_dismount_idle_shooter_resets
                        + 1
            end
            service.logger:emit(
                reset_ok and "WARN" or "ERROR",
                "helicopter_post_dismount_idle_shooter_reset",
                {
                    action = action_text,
                    probe_serial = chain.serial,
                    reason = chain.reason,
                    reset = reset_ok == true,
                    shooter_count = shooter_count,
                }
            )
        end
        local mode_text = report.movement_mode or ""
        local falling = mode_text == "3" or mode_text:find("Falling") ~= nil
        local stationary = report.speed ~= nil and report.speed < 10
        if falling and stationary then
            chain.stuck_samples = chain.stuck_samples + 1
        else
            chain.stuck_samples = 0
        end
        report.event = nil
        report.probe_serial = chain.serial
        report.reason = chain.reason
        report.stuck_samples = chain.stuck_samples
        service.logger:emit("INFO", "helicopter_post_dismount_probe", report)
        -- 공중 정지 2회 연속 확인 시 1회 un-stick. 잔존 캐릭터 액션을
        -- 선점하고, 틱·중력·시간 배율을 되살린 뒤, 이동을 멈추고 걷기
        -- 모드로 강제한다. 바닥이 없으면 엔진이 새 낙하로 전환해 중력
        -- 적분이 재개된다. MovementBase는 진단 전용이며 여기서는 어떤
        -- 액터도 파괴하지 않는다. 위치·회전도 쓰지 않는다.
        if chain.stuck_samples >= 2 and not chain.unstick_done
            and service:is_valid(movement)
        then
            chain.unstick_done = true
            local preempted = service:preempt_zoe_character_action(
                "post_dismount_unstick"
            )
            local ticks_forced = pcall(function()
                movement:SetComponentTickEnabled(true)
                zoe:SetActorTickEnabled(true)
            end)
            local gravity_forced = false
            pcall(function()
                local gravity = tonumber(unwrap(movement.GravityScale))
                if gravity ~= nil and gravity < 0.5 then
                    movement.GravityScale = 1.0
                    gravity_forced = true
                end
            end)
            local dilation_forced = false
            pcall(function()
                local dilation = tonumber(unwrap(zoe.CustomTimeDilation))
                if dilation ~= nil and dilation < 0.5 then
                    zoe.CustomTimeDilation = 1.0
                    dilation_forced = true
                end
            end)
            local mode_forced = pcall(function()
                movement:StopMovementImmediately()
                movement:SetMovementMode(1, 0)
            end)
            service.logger:emit("WARN", "helicopter_post_dismount_unstick", {
                character_action_preempted = preempted == true,
                dilation_forced = dilation_forced,
                gravity_forced = gravity_forced,
                mode_forced = mode_forced == true,
                movement_base_actor_observed =
                    movement_base_actor_observed,
                movement_base = report.movement_base or "unavailable",
                probe_serial = chain.serial,
                reason = chain.reason,
                ticks_forced = ticks_forced == true,
            })
        end
        schedule_next()
        return Result.ok(true, "probe_emitted", "dismount_probe")
    end
    schedule_next()
end

function HelicopterService:force_teardown(reason)
    if self:retire_map_loading_session_references(reason) then
        self.root.helicopter.teardown_count =
            self.root.helicopter.teardown_count + 1
        return true
    end
    self:release_mounted_sp_lease(self.mounted_session)
    if self.state == HelicopterService.STATES.MOUNTED
        or self.state == HelicopterService.STATES.BOARDING
        or self.state == HelicopterService.STATES.DISMOUNTING
        or self.mounted_session ~= nil
    then
        self.dismount_next_state = HelicopterService.STATES.ABSENT
        self.dismount_reason = reason or "forced_teardown"
        if not self:restore_passengers(reason or "forced_teardown") then
            return false
        end
    end
    self.root.helicopter.teardown_count =
        self.root.helicopter.teardown_count + 1
    return self:finish_session(reason or "forced_teardown")
end

function HelicopterService:update_approach(now)
    if not self:is_valid(self.controller_actor) then
        self:force_teardown("approach_context_lost")
        self:reset_partner_ready("approach_context_lost")
        return
    end
    if now - (self.approach_started_at or now) >= CONFIG.approach_timeout then
        self:force_teardown("approach_timeout")
        self:reset_partner_ready("approach_timeout")
        return
    end

    local flags_ok, arrived, failed = pcall(function()
        return unwrap(self.controller_actor.bArrived),
            unwrap(self.controller_actor.bFailed)
    end)
    if not flags_ok then
        self:force_teardown("approach_state_unreadable")
        self:reset_partner_ready("approach_state_unreadable")
        return
    end
    if failed == true then
        self:force_teardown("proxy_approach_failed")
        self:reset_partner_ready("proxy_approach_failed")
        return
    end
    if arrived ~= true then
        return
    end

    local base = self:boarding_location()
    local current = self:get_location(self.controller_actor)
    if base == nil or current == nil then
        self:force_teardown("approach_context_lost")
        self:reset_partner_ready("approach_context_lost")
        return
    end
    local destination = nil
    if self.clearance_repositioned then
        -- Once the selected candidate has been reached, validate that exact
        -- moving-player-relative location. Re-running the candidate search
        -- from its first entry here could send the same proxy back to the
        -- formerly blocked overhead point.
        if self:clearance_available(current) then
            destination = current
        else
            destination = self:resolve_boarding_location(base)
        end
    else
        destination = self:resolve_boarding_location(base)
    end
    if destination == nil then
        self.root.helicopter.clearance_rejections =
            self.root.helicopter.clearance_rejections + 1
        self:finish_session("boarding_clearance_unavailable")
        self:reset_partner_ready("boarding_clearance_unavailable")
        return
    end

    if distance(current, destination) > CONFIG.arrival_distance then
        local rebound = pcall(function()
            self.controller_actor.ApproachOffset = subtract(destination, base)
            self.controller_actor.bArrived = false
            self.controller_actor.bFailed = false
            self.controller_actor.FlightMode = FLIGHT_MODE.APPROACH
            self.controller_actor:SetActorEnableCollision(false)
            self.controller_actor:SetActorTickEnabled(true)
        end)
        if not rebound then
            self:finish_session("clearance_reapproach_bind_failed")
            self:reset_partner_ready("clearance_reapproach_bind_failed")
            return
        end
        self.boarding_destination = destination
        self.clearance_repositioned = true
        self.logger:emit("INFO", "helicopter_clearance_reapproach_started", {
            distance = math.floor(distance(current, destination) + 0.5),
        })
        return
    end

    local machinegun_ready, machinegun_reason =
        self:ensure_mounted_machinegun_component()
    if not machinegun_ready then
        self.root.helicopter.boarding_weapon_waits =
            self.root.helicopter.boarding_weapon_waits + 1
        local signature = tostring(machinegun_reason or "unknown")
        if signature ~= self.boarding_weapon_wait_signature then
            self.boarding_weapon_wait_signature = signature
            self.logger:emit("INFO",
                "helicopter_boarding_waiting_for_machinegun_component", {
                    reason = machinegun_reason or "unknown",
                    ground_weapon_untouched = true,
                })
        end
        return
    end
    if self.boarding_weapon_wait_signature ~= nil then
        self.logger:emit("INFO", "helicopter_boarding_machinegun_component_ready", {
            previous_wait = self.boarding_weapon_wait_signature,
        })
        self.boarding_weapon_wait_signature = nil
    end

    pcall(function()
        self.controller_actor:SetActorEnableCollision(false)
    end)
    self:set_bp_state(
        HelicopterService.STATES.BOARDING,
        self.clearance_repositioned
            and "clearance_reapproach_complete" or "arrival_threshold"
    )
    if not self:seat_passengers() then
        self.root.helicopter.blocked_rejections =
            self.root.helicopter.blocked_rejections + 1
        self:finish_session("automatic_boarding_failed")
        self:reset_partner_ready("automatic_boarding_failed")
    end
end

function HelicopterService:update_return(now)
    if now - (self.return_started_at or now) >= CONFIG.return_seconds then
        self:finish_session("return_complete")
    end
end

function HelicopterService:update_user_disabled(now)
    self:clear_user_toggle_requests("helicopter_user_disabled_tick")
    local state = self.state
    if state == HelicopterService.STATES.APPROACHING
        or state == HelicopterService.STATES.BOARDING
        or state == HelicopterService.STATES.MOUNTED
    then
        self:begin_return("helicopter_user_disabled")
    elseif state == HelicopterService.STATES.DISMOUNTING then
        -- Preserve the existing next-state/reason. In particular, a zero-HP
        -- DESTROYED transition must not be rewritten as an ordinary return.
        self:update_dismount(now)
        if self.dismount_contained == true then
            -- The bounded native GetOff policy has reached its fail-closed
            -- terminal state. Retain ownership references for a later world
            -- teardown, but do not burn a permanent 10 Hz disabled loop.
            self.user_transition_pending = false
            self.root.helicopter.user_transition_pending = false
            self.root.helicopter.last_reason =
                "helicopter_user_disabled_dismount_contained"
        end
    elseif state == HelicopterService.STATES.RETURNING then
        self:update_return(now)
    elseif state == HelicopterService.STATES.ABSENT then
        self:finalize_user_disabled("helicopter_user_disabled")
    end
    if self.state == HelicopterService.STATES.ABSENT then
        self:finalize_user_disabled("helicopter_user_disabled")
    end
end

-- Read only the original rider's current action: during full Ride the
-- controller's Pawn is Zoe, not the player running the Homeward action.
-- No global action scan, cached UObject, item replay, or action cancellation.
function HelicopterService:homeward_action_address()
    if not self:is_valid(self.player) then return nil end
    local component = self.ue:method_object(self.player, "GetActionComponent")
    if not component.ok or not self:is_valid(component.value) then return nil end
    local owner = self.ue:method_object(component.value, "GetOwner")
    if not owner.ok or not self:is_same(owner.value, self.player) then return nil end
    local current = self.ue:method_object(component.value, "GetCurrentAction")
    if not current.ok or not self:is_valid(current.value) then return nil end
    local class = self.ue:static_find(HOMEWARD_ACTION_CLASS)
    if not class.ok then return nil end
    local matches = self.ue:method(current.value, "IsA", nil, class.value)
    if not matches.ok or matches.value ~= true then return nil end
    local ended = self.ue:member(current.value, "bIsEndAction")
    if not ended.ok or ended.value ~= false then return nil end
    local character = self.ue:method_object(current.value, "GetActionCharacter")
    if not character.ok or not self:is_same(character.value, self.player) then return nil end
    return self:address(current.value)
end

-- Homeward can stall BEFORE SyncTeleport starts (live phase=0). Detect its
-- owned action as well as the native teleport phase, then stop renewing Ride
-- leases and use the existing bounded GetOff. Never consume another charge.
function HelicopterService:update_teleport_guard(now)
    if self.root.map_loading == true
        or self.context_actor_generation ~= self.root.actor_generation
        or self.context_deployment_serial ~= self.root.deployment_serial then
        return false
    end
    if self.teleport_guard_session ~= self.session_token then
        self.teleport_guard_session = self.session_token
        self.teleport_teardown_pending = false
        self.teleport_teardown_reason = nil
        self.next_teleport_check_at = 0
    end
    local pending = self.teleport_teardown_pending == true
    if not pending then
        if self.state ~= HelicopterService.STATES.MOUNTED
            and self.state ~= HelicopterService.STATES.BOARDING then
            return false
        end
        if now < (self.next_teleport_check_at or 0) then return false end
        self.next_teleport_check_at = now + 0.1
        if not self:is_valid(self.player_controller) then return false end
        local read, teleporting = pcall(function()
            local state = unwrap(self.player_controller.PlayerState)
            if not self:is_valid(state) then return false end
            local component = unwrap(state.SyncTeleportComp)
            if not self:is_valid(component) then return false end
            local phase = unwrap(component.SyncTeleportState)
            if type(phase) == "number" then
                return phase >= 1 and phase <= 3
            end
            local called, value = reflected_call(component, "IsTeleporting")
            return called and unwrap(value) == true
        end)
        local homeward = self:homeward_action_address()
        if homeward == nil and (not read or teleporting ~= true) then return false end
        self.teleport_teardown_reason = homeward ~= nil
            and "native_homeward_action" or "native_sync_teleport"
        self.teleport_teardown_pending = true
        self.pending_native_partner_request = nil
        self.root.helicopter.native_partner_request_pending = false
        self.resummon_request = nil
        self.logger:emit("WARN", "helicopter_teleport_teardown_started", {
            state = self.state, reason = self.teleport_teardown_reason,
            homeward_action = homeward or "none", sync_teleport_started = read and teleporting == true,
        })
    end
    -- This branch owns the tick even if GetOff needs another frame. Falling
    -- through would re-disable AI and restart gun/input work during teleport.
    if self.state == HelicopterService.STATES.DISMOUNTING then
        self:update_dismount(now)
    elseif self.state ~= HelicopterService.STATES.ABSENT then
        self:force_teardown(self.teleport_teardown_reason or "native_sync_teleport")
    end
    if self.state == HelicopterService.STATES.ABSENT then
        self.teleport_teardown_pending = false
        self.logger:emit("WARN", "helicopter_teleport_teardown_complete", {
            reason = self.teleport_teardown_reason or "native_sync_teleport", item_replayed = false,
        })
    end
    return true
end

function HelicopterService:tick()
    if not self.active then
        return TICK_INACTIVE_RESULT
    end
    if self.recalled_deployment_retired == true then
        return Result.ok(
            false,
            "helicopter_recalled_deployment_retired",
            "helicopter_tick"
        )
    end
    self:retain_stale_native_getoff_lifetime(
        self.dismount_reason or "dismount_unconfirmed"
    )
    if self.dismount_stale_retained == true then
        return Result.ok(
            false,
            "helicopter_dismount_stale_lifetime_retained",
            "helicopter_tick"
        )
    end
    self.tick_serial = (self.tick_serial or 0) + 1
    if self.root.performance_metrics_enabled == true then
        self.root.helicopter.tick_count = self.root.helicopter.tick_count + 1
    end
    self:retire_stale_partner_preparation(
        "partner_preparation_stale_on_tick"
    )
    if not self:needs_tick_driver() then
        return self:suspend_tick_driver("absent_without_zoe")
    end
    local now = self:clock_now()
    if self:update_teleport_guard(now) then
        if not self:needs_tick_driver() then
            return self:suspend_tick_driver("native_sync_teleport")
        end
        if self.tick_driver == "legacy_one_shot" then
            return self:schedule_tick(CONFIG.tick_ms)
        end
        return TICK_COMPLETE_RESULT
    end
    local sampled_state = self.state
    local ride_active = nil
    if sampled_state == HelicopterService.STATES.BOARDING
        or sampled_state == HelicopterService.STATES.MOUNTED
    then
        -- Rider/marker reflection is one of the mounted hot-path calls. Sample
        -- it once and reuse the answer across context, input and lifecycle work.
        ride_active = self:is_native_ride_active()
    end
    if self.proxy_cleanup_pending == true then
        self:update_proxy_cleanup(now)
    end
    if self.user_enabled ~= true then
        self:update_user_disabled(now)
        if not self:needs_tick_driver() then
            return self:suspend_tick_driver("helicopter_user_disabled")
        end
        if self.tick_driver == "legacy_one_shot" then
            return self:schedule_tick(CONFIG.tick_ms)
        end
        return TICK_COMPLETE_RESULT
    end
    local context = self.root.observation_context
    if type(context) == "table" and self:is_valid(context.zoe_actor) then
        local deployed = self:is_zoe_available_for_session(ride_active)
        local context_due = now >= (self.next_context_check_at or 0.0)
            or self.context_actor_generation ~= self.root.actor_generation
            or self.context_deployment_serial ~= self.root.deployment_serial
            or (self:is_valid(self.partner_component)
                and self.partner_component_deployment_active ~= deployed)
        -- The lifecycle action is the only path allowed to reflect or attach
        -- the partner component during the post-summon settle window. Party
        -- observation and the ordinary tick can arrive first, so neither may
        -- bypass that deployment-scoped fence.
        if context_due and self.partner_prepare_pending ~= true then
            self:ensure_partner_component(context)
            self.next_context_check_at = now + CONFIG.context_check_seconds
        end
        if not deployed then
            if self.state == HelicopterService.STATES.MOUNTED then
                -- The mounted branch below owns the bounded Ride-loss check.
            elseif self.state == HelicopterService.STATES.BOARDING
                and ride_active == true
            then
                -- Native Ride may temporarily clear the holder's deployed
                -- flag before the next-tick boarding confirmation.
            elseif self.state == HelicopterService.STATES.DISMOUNTING then
                -- GetOff is allowed to clear the holder while restoration is
                -- still being confirmed.
            elseif self.state == HelicopterService.STATES.RETURNING then
                -- GetOff legitimately clears the holder's active slot while
                -- the detached proxy completes its timed return animation.
            elseif self.state == HelicopterService.STATES.DESTROYED
                and self:is_destroyed_visual_transaction_current(
                    self.destroyed_visual_transaction
                )
                and self:is_valid(self.controller_actor)
            then
                -- HP0 owns a bounded 750 ms terminal window. A cleared holder
                -- is expected after GetOff and is not recall authority.
            elseif self.state ~= HelicopterService.STATES.ABSENT then
                self:force_teardown("zoe_recalled")
            else
                self.root.helicopter.partner_skill_ready = false
            end
        end
    elseif self.state == HelicopterService.STATES.RETURNING
        and self:is_valid(self.controller_actor)
    then
        -- The Zoe observation can disappear immediately after native GetOff;
        -- retain only the proxy until update_return reaches its 2.5 s limit.
    elseif self.state == HelicopterService.STATES.DESTROYED
        and self:is_destroyed_visual_transaction_current(
            self.destroyed_visual_transaction
        )
        and self:is_valid(self.controller_actor)
    then
        -- The exact destroyed transaction owns the proxy until its due time.
    elseif self.state == HelicopterService.STATES.MOUNTED
        and self.context_actor_generation == self.root.actor_generation
        and self.context_deployment_serial == self.root.deployment_serial
    then
        -- The mounted branch below owns the bounded Ride-loss check.
    elseif ride_active == true
        and self.context_actor_generation == self.root.actor_generation
        and self.context_deployment_serial == self.root.deployment_serial
    then
        self.root.helicopter.partner_skill_ready =
            self.partner_component_verified == true
    elseif self.state ~= HelicopterService.STATES.ABSENT then
        self:force_teardown("zoe_recalled_or_world_lost")
        self:destroy_session_partner_component()
    else
        self:destroy_session_partner_component()
    end
    -- Health owns the terminal decision when it is due in the same tick as a
    -- queued native partner request.  Only sample after exact mounted objects
    -- and native Ride have been proven current.
    local mounted_alive = true
    if self.state == HelicopterService.STATES.MOUNTED
        and ride_active == true
        and self:is_valid(self.player)
        and self:is_valid(self.zoe)
        and self:is_valid(self.controller_actor)
        and self:is_valid(self.helicopter_actor)
    then
        mounted_alive = self:check_mounted_health(now)
    end
    self:dispatch_pending_native_partner_request(ride_active)
    self:update_partner_summon_hold_fallback(now, ride_active)
    if self.state == HelicopterService.STATES.APPROACHING then
        self:update_approach(now)
    elseif self.state == HelicopterService.STATES.BOARDING then
        self:confirm_boarding(now)
    elseif self.state == HelicopterService.STATES.MOUNTED then
        if not self:is_valid(self.player)
            or not self:is_valid(self.zoe)
            or not self:is_valid(self.controller_actor)
            or not self:is_valid(self.helicopter_actor)
        then
            self:force_teardown("mounted_object_lost")
        elseif ride_active ~= true then
            if self:native_ride_loss_confirmed(now, false) then
                self:force_teardown("native_ride_lost")
            end
        else
            self.native_ride_lost_since = nil
            if now >= (self.next_ride_target_observe_at or 0.0) then
                -- Normal GetOff refreshes this lease synchronously. This
                -- low-frequency watchdog only covers an external Ride loss.
                self:observe_native_ride_target_override(nil, true)
                self.next_ride_target_observe_at = now
                    + CONFIG.ride_target_observe_seconds
            end

            -- Keep the exact cached ActionsComp disabled on every service
            -- Tick. The more expensive controller/component identity lookup
            -- runs only at 2 Hz so a replaced controller is also leased.
            self:enforce_mounted_ai_action_component_tick(
                "mounted_fast_guard"
            )
            self:sync_mounted_pawn_heading(now)
            if now >= (
                self.next_mounted_ai_action_context_check_at or 0.0
            ) then
                self.next_mounted_ai_action_context_check_at = now
                    + CONFIG.mounted_ai_action_context_check_seconds
                self:suppress_mounted_ai_action_component_tick(
                    "mounted_identity_guard"
                )
            end
            if now >= (self.next_mounted_control_observe_at or 0.0) then
                self.next_mounted_control_observe_at = now
                    + CONFIG.mounted_control_observe_seconds
                self:observe_mounted_control_ownership(
                    "mounted_watchdog",
                    false
                )
            end

            -- Player input and Zoe's mounted weapon are separate renewable
            -- leases. Both checks are limited to cached actors/components at
            -- 2 Hz and never invoke the full party observer scan.
            local session = self.mounted_session
            local combat_context_due = type(session) == "table"
                and now >= (
                    self.next_mounted_combat_context_refresh_at or 0.0
                )
            if combat_context_due then
                self:try_prepare_mounted_combat_context(now)
            elseif now >= (
                self.next_mounted_player_shoot_guard_at or 0.0
            ) then
                self.next_mounted_player_shoot_guard_at = now
                    + CONFIG.mounted_player_shoot_guard_seconds
                self:refresh_mounted_player_shoot_blocks(
                    "mounted_input_guard"
                )
                self:refresh_mounted_zoe_shoot_block(
                    "mounted_input_guard"
                )
            end
            -- The stock Ride did not forward its fire action to substituted
            -- weapons in 0.9.17/0.9.18. Poll WeaponUse's current mapped keys
            -- and drive the Zoe-only enemy-helicopter body at 0.05 s.
            self:update_mounted_machinegun_input(now)
            self:update_mounted_interact_adapter(now)
            if now >= (self.next_mounted_interact_enable_check_at or 0.0) then
                -- Auto-pickup needs interact to stay enabled between taps, so
                -- a re-set entry flag is also re-cleared on a slow watchdog.
                self.next_mounted_interact_enable_check_at = now + 0.5
                self:clear_mounted_interact_disable_flags("mounted_watchdog")
                self:ensure_ride_interact_enabled()
            end
            -- Diagnostics keep their 1 Hz cadence, but the production OFF
            -- profile does not enter the census function at all.
            self:maybe_emit_mounted_interact_census(now)
            if mounted_alive and #self.pending_machinegun_shots > 0 then
                -- The camera ray is needed only for an actual bonus-rocket
                -- trial. One fresh sample owns the whole queued batch.
                self.view_snapshot = nil
                self:process_pending_machinegun_shots()
                self.view_snapshot = nil
            end
        end
    elseif self.state == HelicopterService.STATES.DISMOUNTING then
        self:update_dismount(now)
    elseif self.state == HelicopterService.STATES.RETURNING then
        self:update_return(now)
    elseif self.state == HelicopterService.STATES.DESTROYED then
        self:update_destroyed_visual(now)
    end
    if type(self.resummon_request) == "table" then
        local resummon = self:try_dispatch_resummon()
        if not resummon.ok then
            self.logger:result(
                "WARN",
                "helicopter_resummon_failed",
                resummon
            )
        end
    end
    if not self:needs_tick_driver() then
        return self:suspend_tick_driver("work_completed")
    end
    if self.tick_driver == "legacy_one_shot" then
        return self:schedule_tick(CONFIG.tick_ms)
    end
    return TICK_COMPLETE_RESULT
end

function HelicopterService:needs_tick_driver()
    if not self.active or self.root.map_loading == true
        or self.recalled_deployment_retired == true
        or self.dismount_stale_retained == true
        or self:has_stale_native_getoff_transaction()
    then
        return false
    end
    if self.user_enabled ~= true then
        if self.state == HelicopterService.STATES.DISMOUNTING
            and self.dismount_contained == true
        then
            return self.proxy_cleanup_pending == true
        end
        return self.state ~= HelicopterService.STATES.ABSENT
            or self.user_transition_pending == true
            or self.proxy_cleanup_pending == true
    end
    if self.state ~= HelicopterService.STATES.ABSENT then
        return true
    end
    if self.proxy_cleanup_pending == true
        or type(self.resummon_request) == "table"
        or type(self.pending_native_partner_request) == "table"
    then
        return true
    end
    -- Native GetOff can leave the holder flag false while the same Zoe remains
    -- deployed. The immutable post-dismount lease is the established authority
    -- for that short reboard window, so it must keep F-input sampling alive.
    return self:is_zoe_available_for_session()
end

function HelicopterService:suspend_tick_driver(reason)
    if self.tick_driver == "dormant" then
        return Result.ok(false, "helicopter_tick_already_dormant", "helicopter_tick")
    end
    local previous_driver = self.tick_driver
    local cancelled = self.actions:cancel(
        TICK_KEY,
        reason or "helicopter_tick_dormant"
    )
    self.tick_driver = "dormant"
    self.root.helicopter.tick_driver = self.tick_driver
    if previous_driver ~= "unstarted" and previous_driver ~= "stopped"
        and self.root.performance_metrics_enabled == true
    then
        self.root.helicopter.tick_halt_count =
            self.root.helicopter.tick_halt_count + 1
    end
    if not cancelled.ok then
        self.logger:result("WARN", "helicopter_tick_cancel_failed", cancelled, {
            reason = reason or "unspecified",
        })
    end
    return Result.ok(true, "helicopter_tick_dormant", "helicopter_tick")
end

function HelicopterService:wake_tick_driver(reason)
    if not self:needs_tick_driver() then
        return Result.ok(false, "helicopter_tick_wake_not_needed", "helicopter_tick")
    end
    local scheduled = self:schedule_tick_driver()
    if scheduled.ok and scheduled.value ~= false
        and self.root.performance_metrics_enabled == true
    then
        self.root.helicopter.tick_wake_count =
            self.root.helicopter.tick_wake_count + 1
        self.root.helicopter.last_tick_wake_reason = reason or "unspecified"
    end
    return scheduled
end

function HelicopterService:dispatch_tick()
    if not self.active or self.root.active ~= true
        or self.root.map_loading == true
        or self.recalled_deployment_retired == true
    then
        return TICK_INACTIVE_RESULT
    end
    local retirement_serial = self.recall_retirement_serial or 0
    local dispatched, result = pcall(self.tick, self)
    if dispatched and type(result) == "table" and result.ok == true then
        self.tick_exception_streak = 0
        return result
    end
    self.tick_exception_streak = (self.tick_exception_streak or 0) + 1
    -- Preserve the confirmation/flight driver after a transient Lua exception.
    -- Log persistent faults without producing ten identical lines per second.
    if self.tick_exception_streak <= 2
        or self.tick_exception_streak % 100 == 0
    then
        self.logger:emit("ERROR", "helicopter_tick_failed", {
            error = dispatched and type(result) == "table"
                and result.code or tostring(result),
            consecutive_failures = self.tick_exception_streak,
            state = self.state,
        })
    end
    -- The loop already owns its next tick. A legacy one-shot needs an explicit
    -- retry, and only while the same current deployment still owns the service.
    if self.tick_driver == "legacy_one_shot" and self.active
        and self.root.active == true and self.root.map_loading ~= true
        and (self.recall_retirement_serial or 0) == retirement_serial
        and self.recalled_deployment_retired ~= true
    then
        return self:schedule_tick(CONFIG.tick_ms)
    end
    return TICK_COMPLETE_RESULT
end

function HelicopterService:schedule_tick(delay_ms)
    if not self.active or self.root.map_loading == true
        or self.recalled_deployment_retired == true
    then
        return Result.ok(false, "tick_not_scheduled", "helicopter_schedule")
    end
    local retirement_serial = self.recall_retirement_serial or 0
    local token = self.root:make_runtime_token(self.root:next_action_id())
    return self.actions:schedule_unique(
        TICK_KEY,
        delay_ms,
        token,
        function()
            if self.recall_retirement_serial ~= retirement_serial
                or self.recalled_deployment_retired == true
            then
                return Result.ok(
                    false,
                    "helicopter_tick_deployment_retired",
                    "helicopter_tick"
                )
            end
            return self:dispatch_tick()
        end
    )
end

function HelicopterService:schedule_tick_driver()
    if not self.active or self.root.map_loading == true
        or self.recalled_deployment_retired == true
    then
        return Result.ok(false, "tick_not_scheduled", "helicopter_schedule")
    end
    if not self:needs_tick_driver() then
        self.tick_driver = "dormant"
        self.root.helicopter.tick_driver = self.tick_driver
        return Result.ok(false, "helicopter_tick_dormant", "helicopter_schedule")
    end
    -- A temporary native-loop failure may already have queued a fallback
    -- one-shot. schedule_loop() coalesces any live entry at this key, so its
    -- success cannot prove that the existing owner is a loop. Keep the actual
    -- owner's mode or its next tick would skip the one-shot rearm and stop.
    local pending = type(self.actions.entries) == "table"
        and self.actions.entries[TICK_KEY] or nil
    if type(pending) == "table" and pending.looping ~= true then
        self.tick_driver = "legacy_one_shot"
        self.root.helicopter.tick_driver = self.tick_driver
        return Result.ok(false, "helicopter_tick_once_pending", "helicopter_schedule")
    end
    local retirement_serial = self.recall_retirement_serial or 0
    local token = self.root:make_runtime_token(self.root:next_action_id())
    local loop = self.actions:schedule_loop(
        TICK_KEY,
        CONFIG.tick_ms,
        token,
        function()
            if self.recall_retirement_serial ~= retirement_serial
                or self.recalled_deployment_retired == true
            then
                return Result.ok(
                    false,
                    "helicopter_tick_loop_deployment_retired",
                    "helicopter_tick"
                )
            end
            return self:dispatch_tick()
        end
    )
    if loop.ok then
        self.tick_driver = "native_loop"
        self.root.helicopter.tick_driver = self.tick_driver
        if loop.value ~= false then
            self.root.helicopter.tick_loop_registrations =
                self.root.helicopter.tick_loop_registrations + 1
        end
        return loop
    end

    self.tick_driver = "legacy_one_shot"
    self.root.helicopter.tick_driver = self.tick_driver
    self.root.helicopter.tick_driver_fallbacks =
        self.root.helicopter.tick_driver_fallbacks + 1
    self.logger:emit("WARN", "helicopter_tick_loop_fallback", {
        code = loop.code or "unknown",
        delay_ms = CONFIG.tick_ms,
    })
    return self:schedule_tick(CONFIG.tick_ms)
end

function HelicopterService:observe(context)
    if not self.active then
        return Result.ok(false, "service_inactive", "helicopter_observe")
    end
    if self.recalled_deployment_retired == true then
        return Result.ok(
            false,
            "helicopter_recalled_deployment_retired",
            "helicopter_observe"
        )
    end
    if self.user_enabled ~= true then
        return Result.ok(
            false,
            "helicopter_user_disabled",
            "helicopter_observe"
        )
    end
    self:retire_stale_partner_preparation(
        "partner_preparation_stale_on_observe"
    )
    if type(context) == "table" and self:is_valid(context.zoe_actor) then
        if self.partner_prepare_pending == true then
            local scheduled = self:schedule_partner_preparation(
                "zoe_context_observed_while_settling"
            )
            if scheduled.ok then
                return Result.ok(
                    false,
                    "partner_preparation_pending",
                    "helicopter_observe"
                )
            end
            return scheduled
        end
        self:wake_tick_driver("zoe_context_observed")
        local deployed = self:is_zoe_available_for_session()
        local prepared = self:ensure_partner_component(context)
        if self.state == HelicopterService.STATES.MOUNTED then
            if self:native_ride_loss_confirmed(self:clock_now()) then
                self:force_teardown("native_ride_lost")
            end
        elseif not deployed
            and self.state ~= HelicopterService.STATES.ABSENT
            and self.state ~= HelicopterService.STATES.RETURNING
            and not (self.state == HelicopterService.STATES.DESTROYED
                and self:is_destroyed_visual_transaction_current(
                    self.destroyed_visual_transaction
                )
                and self:is_valid(self.controller_actor))
        then
            self:force_teardown("zoe_not_deployed")
        end
        return prepared
    end
    if self.state == HelicopterService.STATES.RETURNING
        and self:is_valid(self.controller_actor)
    then
        return Result.ok(
            true,
            "helicopter_return_in_progress",
            "helicopter_observe"
        )
    end
    if self.state == HelicopterService.STATES.DESTROYED
        and self:is_destroyed_visual_transaction_current(
            self.destroyed_visual_transaction
        )
        and self:is_valid(self.controller_actor)
    then
        return Result.ok(
            true,
            "helicopter_destroyed_visual_in_progress",
            "helicopter_observe"
        )
    end
    if self.state == HelicopterService.STATES.MOUNTED
        and self.context_actor_generation == self.root.actor_generation
        and self.context_deployment_serial == self.root.deployment_serial
        and not self:native_ride_loss_confirmed(self:clock_now())
    then
        return Result.ok(
            true,
            "mounted_native_ride_pending_or_active",
            "helicopter_observe"
        )
    end
    if self:is_native_ride_active()
        and self.context_actor_generation == self.root.actor_generation
        and self.context_deployment_serial == self.root.deployment_serial
    then
        return Result.ok(
            true,
            "mounted_native_ride_active",
            "helicopter_observe"
        )
    end
    if self.state ~= HelicopterService.STATES.ABSENT then
        self:force_teardown("zoe_not_deployed")
    end
    self:destroy_session_partner_component()
    if not self:needs_tick_driver() then
        self:suspend_tick_driver("zoe_context_absent")
    end
    return Result.ok(false, "zoe_not_deployed", "helicopter_observe")
end

function HelicopterService:start()
    if self.active then
        return Result.ok(false, "already_started", "helicopter_start")
    end
    -- LoadMapPost reuses this service object. A retirement latch authorizes
    -- idempotence only inside its old LoadMapPre epoch and must never make a
    -- normal teardown in the new world look complete.
    self.map_session_references_retired = false
    self.map_session_retirement_epoch = nil
    self.passenger_restore_eligible_tick = nil
    self.active = true
    -- Runtime acquisition refuses to publish a replacement root unless the
    -- previous service teardown succeeds. Do not scan the global object array
    -- here: it can still contain an old pending-kill proxy whose Lua wrapper
    -- must never be dereferenced after K2_DestroyActor.
    local hooks = self:install_hooks()
    -- One stable game-thread loop owns flight, cleanup and the guarded human
    -- partner hold while Zoe is deployed or a helicopter session has work.
    -- Lifecycle dispatch wakes it; an absent, recalled Zoe leaves no 10 Hz loop.
    local scheduled = self:schedule_tick_driver()
    return Result.combine(
        "helicopter_start",
        { hooks, scheduled }
    )
end

function HelicopterService:clear(reason)
    -- LoadMapPre must sever every old-world UObject edge before any ordinary
    -- clear callback (notably landing-assist AI restoration) can run. The
    -- helper is authorized only by the exact synchronous retirement epoch.
    local map_references_retired =
        self:retire_map_loading_session_references(reason)
    self:release_mounted_sp_lease(self.mounted_session)
    if not map_references_retired and self:is_native_getoff_retry_fenced() then
        -- Keep the current service alive so its next tick can confirm GetOff.
        -- A reset/hot-reload retry may clear it afterwards; no retained UObject
        -- lease is touched twice in the native dispatch tick.
        return Result.err(
            "helicopter_dismount_confirmation_pending",
            "GetOff must cross its service-tick confirmation fence",
            "helicopter_clear",
            {}
        )
    end

    -- Ordinary reset/reload is a two-phase retirement.  Native GetOff may
    -- dispatch exactly once and still require a later service tick to prove
    -- that PalRiderComponent released its marker (UNKNOWN and the first
    -- OFF_COMPAT sample are pending too).  Start or advance that transaction
    -- while this service and its stable tick are still alive; committing any
    -- cancellation before confirmation would strand the retained Ride
    -- wrappers forever.  Exact synchronous LoadMapPre is the sole exception:
    -- the retiring UWorld already discarded those wrappers above.
    local teardown_completed = true
    if not map_references_retired then
        teardown_completed = self:force_teardown(
            reason or "helicopter_clear"
        )
        if teardown_completed ~= true then
            return Result.err(
                "helicopter_dismount_confirmation_pending",
                "GetOff confirmation still owns the active service tick",
                "helicopter_clear",
                {}
            )
        end
        if self.proxy_cleanup_pending == true then
            -- finish_session may have crossed K2_DestroyActor's one-way
            -- boundary.  A wrapper-free scalar FENCE can be retired by this
            -- terminal owner without pretending that a normal tick observed
            -- success; every other phase must keep the service alive.
            self:retire_proxy_cleanup_for_clear(
                reason or "helicopter_clear"
            )
        end
        if self.proxy_cleanup_pending == true
            or self.proxy_cleanup_blocked == true
        then
            return Result.err(
                "helicopter_proxy_cleanup_unconfirmed",
                "the helicopter proxy cleanup owner is not safely retireable",
                "helicopter_clear",
                {}
            )
        end
    end

    self.active = false
    local pending_recall_cleanup = self.recall_survivor_cleanup
    if type(pending_recall_cleanup) == "table" then
        -- Stopping the only bounded recovery worker cannot silently discard an
        -- unverified proxy. Persist a scalar terminal latch for every exact
        -- UWorld recorded by the cleanup before canceling its callback.
        self:latch_recall_recovery_fault(
            "recovery_aborted_by_clear",
            pending_recall_cleanup
        )
    end
    local map_restore_context = self.map_icon_local_restore_context
    if type(map_restore_context) == "table" then
        map_restore_context.retired = true
        map_restore_context.widget = nil
    end
    self.map_icon_local_restore_context = nil
    self.helicopter_body_material = nil
    self.recall_survivor_cleanup = nil
    self.actions:cancel(
        "zsf_map_icon_local_restore",
        reason or "helicopter_clear"
    )
    self.actions:cancel(
        RECALL_SURVIVOR_RECOVERY_KEY,
        reason or "helicopter_clear"
    )
    self.resummon_request = nil
    self.partner_lifecycle_serial = (self.partner_lifecycle_serial or 0) + 1
    self.partner_prepare_pending = false
    self.partner_prepare_scheduled_serial = nil
    self.root.helicopter.partner_component_prepare_pending = false
    self.partner_predeploy_epoch_key = nil
    self.partner_component_add_mutation_key = nil
    self.partner_component_add_attempted_keys = {}
    self.partner_predeploy_success_key = nil
    self.partner_predeploy_attempts = 0
    self.partner_component_add_attempted = false
    self.partner_predeploy_ready = false
    self.partner_predeploy_component_address = nil
    self.partner_predeploy_runtime_generation = nil
    self.partner_predeploy_actor_generation = nil
    self.partner_predeploy_actor_address = nil
    self.partner_predeploy_primary_handle = nil
    self.root.helicopter.partner_component_predeploy_attempts = 0
    self.root.helicopter.partner_component_predeployed = false
    self.actions:cancel(PARTNER_PREPARE_KEY, reason or "helicopter_clear")
    local landing_assist = self.landing_assist_active
    if type(landing_assist) == "table" then
        if type(landing_assist.restore_ai) == "function" then
            landing_assist.restore_ai()
        end
        landing_assist.finished = true
        self.landing_assist_active = nil
        self.landing_assist_serial = (self.landing_assist_serial or 0) + 1
    end
    self:clear_post_dismount_reboard_lease(reason or "helicopter_clear")
    self.actions:cancel(TICK_KEY, reason or "helicopter_clear")
    self.tick_driver = "stopped"
    self.root.helicopter.tick_driver = self.tick_driver
    self.actions:cancel(DESTROY_FINISH_KEY, reason or "helicopter_clear")
    if map_references_retired then
        -- Preserve the teardown metric/idempotence path without touching an
        -- old-world UObject: force_teardown immediately re-enters the exact
        -- scalar retirement helper and returns.
        teardown_completed = self:force_teardown(
            reason or "helicopter_clear"
        )
    end
    self:restore_mounted_camera_framing()
    -- Cancellation cannot revoke a callback already copied by the dispatcher.
    -- Poison its exact context first; the synchronous best-effort restore below
    -- still owns the snapshot field, while an escaped callback retains none.
    self:retire_character_visual_restore_context(
        PLAYER_VISUAL_RESTORE_KEY
    )
    self:retire_character_visual_restore_context(
        ZOE_VISUAL_RESTORE_KEY
    )
    self.actions:cancel(PLAYER_VISUAL_RESTORE_KEY, reason or "helicopter_clear")
    self.actions:cancel(ZOE_VISUAL_RESTORE_KEY, reason or "helicopter_clear")
    self:restore_expected_character_visual(
        self.player_visual_restore_snapshot
    )
    self:restore_expected_character_visual(self.zoe_visual_restore_snapshot)
    self:restore_expected_character_visual(self.player_visual_snapshot)
    self:restore_expected_character_visual(self.zoe_visual_snapshot)
    self.player_visual_restore_snapshot = nil
    self.zoe_visual_restore_snapshot = nil
    self.player_visual_snapshot = nil
    self.zoe_visual_snapshot = nil
    self.player_visual_owned = false
    self.zoe_visual_owned = false
    self.visual_restore_blocked = false
    self:destroy_session_partner_component()
    self.partner_interaction_latched = false
    self.partner_hold_armed = false
    self.partner_hold_consumed = false
    self.partner_hold_cycle_active = false
    self.pending_native_partner_request = nil
    self.root.helicopter.native_partner_request_pending = false
    self.mounted_interact_cycle = nil
    self.mounted_interact_dispatch_active = false
    self.mounted_native_interact_seen = false
    self.mounted_interact_cleared_flags = nil
    self.mounted_interact_key_names = {}
    self.mounted_interact_mapping_player_input_address = nil
    self.mounted_interact_mapping_signature = nil
    self.next_mounted_interact_mapping_refresh_at = 0.0
    self.root.helicopter.mounted_interact_mapping_keys = "unresolved"
    self.mounted_player_name = nil
    self.partner_toggle_ui_active = false
    self.player = nil
    self.player_controller = nil
    self.player_interact_component = nil
    self.player_interact_sphere = nil
    self.player_interact_sphere_address = nil
    self.player_interact_sphere_tag = nil
    self.player_interact_sphere_owner_address = nil
    self.zoe_interact_component = nil
    self.zoe_interact_component_created = false
    self.zoe = nil
    self.player_parameter = nil
    self.zoe_parameter = nil
    self.gameplay_statics = nil
    self.component_class_cache = {}
    self.kismet_system = nil
    self.pal_utility = nil
    self.pal_master_data_tables = nil
    self.pal_game_setting = nil
    self.ak_gameplay_statics = nil
    self.propeller_event = nil
    self.propeller_actor = nil
    self.propeller_playing_id = nil
    self.mounted_machinegun_sound_events = {}
    self.mounted_machinegun_sound_actor = nil
    self.mounted_machinegun_sound_playing = false
    self.mounted_machinegun_sound_playing_id = nil
    self.proxy_class = nil
    self.proxy_class_generation = nil
    self.proxy_preload_attempt_generation = nil
    self.proxy_recovery_tag = nil
    self.root.helicopter.proxy_recovery_tag = nil
    self.proxy_world_address = nil
    self.proxy_player_address = nil
    self.proxy_runtime_generation = nil
    self.proxy_actor_generation = nil
    self.proxy_deployment_serial = nil
    self.root.helicopter.proxy_world_address = nil
    self.root.helicopter.proxy_player_address = nil
    self.root.helicopter.proxy_runtime_generation = nil
    self.root.helicopter.proxy_actor_generation = nil
    self.root.helicopter.proxy_deployment_serial = nil
    self.proxy_spawn_in_progress_token = nil
    self.proxy_cleanup_release_tick = 0
    self.helicopter_skeletal_mesh = nil
    self.helicopter_animation = nil
    self.rider_component = nil
    self.ride_marker = nil
    self.ride_marker_created = false
    self.static_parameter = nil
    self:clear_mounted_combat_context()
    self.rocket_projectile_class = nil
    self.rocket_weapon = nil
    self.bullet_creator = nil
    self.zoe_movement_snapshot = nil
    self.zoe_state_snapshot = nil
    self:restore_zoe_shooter()
    self.mounted_camera_booms = {}
    self.mounted_camera_framing_active = false
    self.zoe_receive_damage_rate_snapshot = nil
    self.mounted_damage_mode = nil
    self.view_snapshot = nil
    self.pending_boarding = nil
    self.mounted_session = nil
    self.ride_target_override_lease = nil
    self.native_ride_lost_since = nil
    self.native_getoff_transaction = nil
    self.dismount_contained = false
    self.dismount_stale_retained = false
    self.next_context_check_at = 0.0
    self.next_health_check_at = 0.0
    self.next_ride_target_observe_at = 0.0
    self.next_mounted_combat_context_refresh_at = 0.0
    self.next_mounted_player_shoot_guard_at = 0.0
    self.next_mounted_ai_action_context_check_at = 0.0
    self.next_mounted_control_observe_at = 0.0
    self.mounted_control_signature = nil
    self.context_actor_generation = nil
    self.context_deployment_serial = nil
    self.root.helicopter.partner_skill_ready = false
    return Result.ok(
        true,
        "helicopter_cleared",
        "helicopter_clear"
    )
end

return HelicopterService
