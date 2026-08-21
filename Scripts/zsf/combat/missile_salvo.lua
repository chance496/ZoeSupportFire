local Result = require("zsf.result")
local SalvoStillness = require("zsf.combat.salvo_stillness")
local TacticalWeaponPolicy = require("zsf.combat.tactical_weapon_policy")

-- 조이 전용 4연장 미사일의 단독 소유자 (E1' 보조 살보 방출기).
--
-- 이전 세대(무기 디렉터 + 준비 상태 기계)는 하나뿐인 무기 슬롯을 바닐라
-- AI 와 번갈아 소유했다: 런처 생성 -> 장착 교체 -> 장착 런처 트리거 ->
-- 소총 재생성·복원·강제 재장전. 인계 창마다 "발사 가능한 무기 없음"
-- 상태가 생겨 맨손 근접 폴백이 발생했고, 그것을 덮는 차단기(워치독·
-- 게이트·퍼지·AI 정지)가 누적됐다 (run11~run14, docs/01 원장).
--
-- 이 모듈은 그 상태공간 자체를 제거한다. 소총과 현재 무기 슬롯은 AI 가
-- 영구 단독 소유하고, 미사일은 검증된 비장착 발사 경로(헬기 보너스 로켓·
-- 회피 수류탄과 동일한 BP_PalBulletCreator.SpawnBullet)로 조이 어깨
-- 소켓에서 직접 생성된다. 투사체 BP_ZoeMultiGuidedMissileProjectile 는
-- 스톡 유도 미사일 클론이라 소유 캐릭터 기준으로 표적을 스스로 획득한다.
--
-- 불변조건: 이 모듈은 무기·슈터·액션 상태를 단 한 번도 쓰지 않는다.
-- 장착 교체·무기 생성·재장전·트리거·액션 취소·AI 틱 정지 계열 호출은
-- 전부 금지이며, 정확한 금지 토큰 목록은 릴리스 검사와 run_p1b 퇴역
-- 감시가 기계적으로 강제한다. 읽기는 살보 경계의 불변조건 로그
-- (missile_salvo_start/finish)에만 쓴다.
local MissileSalvo = {}
MissileSalvo.__index = MissileSalvo

MissileSalvo.STATES = {
    IDLE = "IDLE",
    ARMED = "ARMED",
    FIRING = "FIRING",
}
local S = MissileSalvo.STATES

local OWNER = "MISSILE_SALVO"
MissileSalvo.OWNER = OWNER

local SHOTS_REQUIRED = 4
local SHOT_INTERVAL_MS = 500
-- 꺼내기 2단계 연출: 소총이 먼저 사라지고(홀스터), 잠시 뒤 런처가
-- 나타나며, 그 뒤에 첫 발이 나간다. "뿅 하고 생기는" 즉시 교체를 막는다.
local REVEAL_DELAY_MS = 320
-- 꺼내기 몽타주(0.667초)가 첫 발의 stop-all 에 잘리지 않고 완주하도록
-- 첫 발을 몽타주 종료 뒤로 둔다(2026-08-20 실게임: 700ms 에서는 꺼내기
-- 동작의 핵심 구간이 보이기 전에 잘렸다).
local FIRST_SHOT_DELAY_MS = 1050
local REVEAL_KEY = "missile_salvo:launcher_reveal"
-- 구르기 중 살보 유예: 구르기 종료를 300ms 간격으로 살피고(최대 8회 =
-- 2.4초 - 구르기 창 800ms 를 넉넉히 덮는다) 끝나는 즉시 무장한다.
local ROLL_WAIT_MS = 300
local ROLL_WAIT_MAX_TRIES = 8
local ROLL_WAIT_KEY = "missile_salvo:roll_wait"
-- 무기 표시 노티파이는 몽타주 클론에서 자산 수준으로 제거됐다
-- (AM_ZoeSalvoDraw). 소총을 되살릴 주체가 없으므로 재단언 체인은 없다.
-- 정상 완료 시 수납(소총 복귀+사격 잠금 해제)을 마지막 발보다 늦춘다.
-- 즉시 풀면 4발째 미사일과 소총 사격이 겹쳐 보인다.
local STOW_DELAY_MS = 600
local STOW_KEY = "missile_salvo:stow"
-- 구르기(회피) 중에는 발사를 미룬다. 150ms 간격 유계 재시도.
local DODGE_DEFER_MS = 150
local MAX_DODGE_DEFERS = 40
local SHOT_KEY = "missile_salvo:next_shot"
local COOLDOWN_WAKE_KEY = "missile_salvo:cooldown_wake"
-- 자동 미사일의 최대 교전 거리(미터). 라이드 사격이 남긴 원거리 어그로에
-- 살보가 고착되는 것을 막는다 (기존 디렉터 게이트 계승).
local MAX_TARGET_DISTANCE_M = 300
-- 원거리 어그로 절단에 쓰는 스톡 배틀 종료 유형 (EPalPlayerBattleFinishType).
local BATTLE_FINISH_ESCAPE = 1
local PAL_UTILITY_CDO = "/Script/Pal.Default__PalUtility"
local SHOOTER_COMPONENT_CLASS = "/Script/Pal.PalShooterComponent"

-- 런처 연출: 살보가 시작되면 조이가 소총을 들던 바로 그 손 소켓(소총
-- 액터의 부착 소켓을 그대로 읽어옴)에 런처 시각(스톡 런처 몸체 메시 +
-- 모드 핑크 재질)을 붙이고, 소총은 살보 동안 시각적으로만 숨긴다.
-- 살보가 끝나면 런처를 파괴하고 소총을 되보인다.
--
-- 구현은 순수 SkeletalMeshComponent 다. PalWeaponBase 파생 BP 를 소품
-- 액터로 스폰하는 경로는 2026-08-19 22:44 실게임에서 첫 살보 무장
-- 직후 AV 크래시를 냈다(로그 종단·쿨다운 만료 시각 정합) - 무기 파생
-- 클래스의 초기화가 장착 문맥을 전제하므로, 채택 리뷰의 경고대로 그
-- 계열은 소품으로 쓰지 않는다. CurrentWeapon/장착 상태는 단 한 순간도
-- 바뀌지 않는다.
local SKELETAL_MESH_COMPONENT_CLASS = "/Script/Engine.SkeletalMeshComponent"
local LAUNCHER_MESH_ASSET =
    "/Game/Pal/Model/Weapon/RocketLauncher/SK_Weapon_RocketLauncher_003"
    .. "/SK_Weapon_RocketLauncher_003.SK_Weapon_RocketLauncher_003"
local LAUNCHER_MATERIAL_ASSET =
    "/Game/Mods/ZoeSupportFire/Weapons/ZoeMultiGuidedMissileLauncher"
    .. "/Materials/MI_ZoeMultiGuidedMissileLauncher"
    .. ".MI_ZoeMultiGuidedMissileLauncher"
local LAUNCHER_MUZZLE_SOCKET = "Muzzle"
-- 부착은 소총과 같은 오른손 소켓(사용자 합격 견착 자세의 리그). 왼손
-- 소켓 이주(0.6.18)는 에그런처 발사 리그를 따라간 실험이었으나 그
-- 리그는 허리 파지라 견착 요구와 어긋나 회귀했다. 발사감은 게임이 이
-- 런처에 실제로 쓰는 조합(가산 반동 + 총구 연막)이 만든다.
-- 소총 부착 소켓을 읽지 못했을 때의 폴백.
local FALLBACK_HAND_SOCKET = "Socket_Weapon_R"
local FALLBACK_MUZZLE_SOCKET = "spine_03"
local MUZZLE_UP_OFFSET = 55.0
local MUZZLE_CLEARANCE = 35.0
-- 발사 방향: 표적 정조준(상향은 발사 연출용 소량만). 초기 속도는 월드
-- 공간에 직접 기록하므로(헬기 보너스 로켓과 동일 패턴) 스폰 회전 규약과
-- 무관하게 표적으로 출발한다.
--
-- 속도를 스톡 유도가 감당 못 하게 올리면 선회 반경(속도^2/가속)이 커져
-- 미사일이 표적 주위를 도는 궤도에 갇힌다(2026-08-19 실게임 관측:
-- 1600 + 상향 0.18 = 빙빙 돎). 그래서 (1) 초기 방향은 표적 정조준,
-- (2) 발사 속도는 스톡 MaxSpeed 를 절대 넘지 않으며, (3) 스톡 튜닝
-- 필드(MaxSpeed/InitialSpeed)는 쓰지 않는다.
local LAUNCH_UP_BLEND = 0.05
local TARGET_AIM_HEIGHT = 60.0
local MISSILE_LAUNCH_SPEED = 1000.0
-- 기폭 소유권: 스톡 충돌은 SpawnBullet 이 준 상태(비활성) 그대로 둔다.
-- 2026-08-19 23:45 크래시가 증명했듯 충돌만 켜면 준비되지 않은 네이티브
-- 착탄 경로가 실행된다(헬기 로켓의 복원 계약은 BP_HomingMissile 계열로
-- 이식되지 않음 - exploded_reset=false 로 프로퍼티 번들 실패 확인).
-- 대신 미사일마다 근접/시한 신관을 달아, 회피 수류탄이 실전 검증한
-- 명시적 폭발 스폰(BP_ZoeWazaExplosion + SetPower + Instigator)으로
-- 우리가 기폭한다. 미사일 자체 폭발 클래스도 원래 같은 클래스다
-- (GetExplosionClass 바이트코드 해독으로 확인).
-- 근접 신관: 표적 반경 진입, 최근접 통과(표적을 스치고 멀어지기 시작한
-- 순간 - 빗나간 발이 지형까지 날아가 땅속 자폭하는 것을 막는다), 시한
-- 중 먼저 오는 조건으로 기폭한다.
local FUSE_TICK_MS = 120
local FUSE_RADIUS = 220.0
local FUSE_MAX_TICKS = 38
local FUSE_APPROACH_WINDOW = 600.0
local FUSE_RECEDE_MARGIN = 60.0
local FUSE_KEY_PREFIX = "missile_salvo:fuse:"
-- 발사·꺼내기 연출은 조이 자신의 스톡 몽타주 클론으로 재생한다. 소품을
-- 기계적으로 흔드는 반동은 "무반동총" 판정을 받고 폐기됐다. 스톡 draw
-- 몽타주의 무기 표시 노티파이(BP_AnimNotifyState_HiddenWeapon /
-- PalAnimNotifyState_WeaponControl)가 숨긴 소총을 되살렸으므로,
-- 노티파이를 벗겨낸 모드 소유 클론(AM_ZoeSalvoDraw/AM_ZoeSalvoFire -
-- NativeAssets\ZoeSalvoAnimations, LogicMods pak 동봉)을 쓴다. 애니메이션
-- 데이터 자체는 스톡 AS_ 시퀀스를 그대로 참조한다.
local DRAW_MONTAGE_ASSET =
    "/Game/Mods/ZoeSupportFire/Animation/AM_ZoeSalvoDraw"
local DRAW_MONTAGE_OBJECT = DRAW_MONTAGE_ASSET .. ".AM_ZoeSalvoDraw"
-- 발사 연출: 게임이 이 런처를 쏠 때 쓰는 조합 그대로 - 가산 반동
-- 몽타주(AdditiveSlot=AdditiveGroup, 홀드의 DefaultGroup 과 다른
-- 그룹이라 동시 재생 합법 - 스켈레톤 SlotGroups 실증) + 총구 연막
-- (런처 BP 가 참조하는 NS_RocketLauncher_Smoke). 에그런처 발사 클론
-- (0.6.17)은 허리 파지 리그라 견착과 어긋나 은퇴, 리로드 펌프(0.6.16)
-- 는 "장전 모션" 판정으로 은퇴 - 두 에셋은 pak 에만 남는다.
local FIRE_MONTAGE_ASSET =
    "/Game/Mods/ZoeSupportFire/Animation/AM_ZoeSalvoFire"
local FIRE_MONTAGE_OBJECT = FIRE_MONTAGE_ASSET .. ".AM_ZoeSalvoFire"
local MUZZLE_SMOKE_ASSET =
    "/Game/Pal/Effect/Weapon/RocketLauncher/NS_RocketLauncher_Smoke"
local MUZZLE_SMOKE_OBJECT = MUZZLE_SMOKE_ASSET .. ".NS_RocketLauncher_Smoke"
local NIAGARA_LIBRARY_CDO = "/Script/Niagara.Default__NiagaraFunctionLibrary"
-- 발사관 반동 킥(소켓 공간): 그녀의 AnimBP 는 가산 반동 레이어를
-- 소비하지 않는 것으로 최종 판정됐다(몽타주 재생은 성공하나 슬롯
-- 노드 부재 - 0.6.19 실게임에서도 반동 무). 몸 반동이 닿지 않으므로
-- 발사관 자체가 뒤로 밀리며 위로 들리는 회전 킥이 반동을 판다.
-- 0.6.15 의 킥 기각은 "킥 혼자"였을 때의 판정 - 지금은 견착 자세와
-- 총구 연막 위에 얹히는 보조 채널이다. 소켓 자식 상대 변환만 쓴다.
local RECOIL_KICK_X = -8.0
local RECOIL_KICK_Z = 1.0
-- 피치 업 회전(Y축 쿼터니언): 약 5도.
local RECOIL_KICK_QUAT_Y = 0.0436
local RECOIL_KICK_QUAT_W = 0.999
local RECOIL_RESET_MS = 110
local RECOIL_KEY = "missile_salvo:recoil_reset"
-- 몸 반동(사용자 지정: 반동은 몸으로 받는다): 메시 컴포넌트를 부모
-- (캡슐=액터) 공간에서 뒤로 젖혔다가 되돌린다. 메시의 상대 회전은
-- 살보 시작에 원본을 읽어 lease 로 보존하고, 젖힘은 액터 공간 피치
-- 선곱(new = Δpitch * 원본)이라 메시 자체의 축 배치와 무관하게 정확히
-- "몸이 뒤로 기우는" 회전이 된다. 애니메이션 채널(가산 슬롯)은 그녀의
-- AnimBP 가 소비하지 않음이 실증돼, 이 컴포넌트 채널이 몸 반동의
-- 유일한 통로다. 창 종료 시 protection 해제가 원본을 복원한다.
local BODY_RECOIL_PITCH_DEG = 7.0
local BODY_RECOIL_BACK = 5.0
-- 수납 모션: 소총 꺼내기 몽타주 클론. 정상 완료의 지연 수납에서만
-- 재생한다(취소·회수·헬기 소환 계열은 즉시 원상 복구가 우선).
local STOW_MONTAGE_ASSET =
    "/Game/Mods/ZoeSupportFire/Animation/AM_ZoeSalvoStow"
local STOW_MONTAGE_OBJECT = STOW_MONTAGE_ASSET .. ".AM_ZoeSalvoStow"
-- 견착 홀드: 스톡 미사일런처 조준 시퀀스를 감싼 UpperSlot 루프 클론.
-- 팔월드의 런처 파지 자세는 무기 타입이 고르는 베이스 포즈라서(몽타주가
-- 아님), 발사 몽타주(AdditiveSlot 반동 델타)만으로는 팔이 유휴 자세로
-- 남는다. 살보 창에는 이 홀드가 그 베이스 포즈를 대신 공급하고, 발사
-- 반동은 그 위에 겹쳐 재생된다.
local HOLD_MONTAGE_ASSET =
    "/Game/Mods/ZoeSupportFire/Animation/AM_ZoeSalvoHold"
local HOLD_MONTAGE_OBJECT = HOLD_MONTAGE_ASSET .. ".AM_ZoeSalvoHold"
-- 전신 홀드: 같은 조준 시퀀스를 전신 슬롯에 얹은 클론. 상체 슬롯만으론
-- 하체가 일반 서기로 남아 두 자세가 섞여 보인다(사용자 판정) - 사격
-- 자세는 다리를 벌려 지지해야 한다. 슬롯이 그녀의 AnimBP 에 없으면
-- 재생 길이 0 으로 드러나므로 상체 홀드로 자동 폴백한다.
local HOLD_FULL_MONTAGE_ASSET =
    "/Game/Mods/ZoeSupportFire/Animation/AM_ZoeSalvoHoldFull"
local HOLD_FULL_MONTAGE_OBJECT =
    HOLD_FULL_MONTAGE_ASSET .. ".AM_ZoeSalvoHoldFull"
-- 사격 잠금·보호 창 해제는 수납 몽타주(0.667초)가 끝난 뒤로 미룬다.
-- 해제 직후 재개된 AI 사격 몽타주를 수납 몽타주의 stop-all 이 밟으면
-- 조준 자세가 깨진 채 사격이 멈춘다(2026-08-20 실게임: 살보 후 떨림).
local STOW_RELEASE_DELAY_MS = 750
local RELEASE_KEY = "missile_salvo:combat_release"
-- 견착 자세는 홀드 몽타주(스톡 미사일런처 조준 시퀀스의 UpperSlot 루프
-- 클론)가 만든다. 런처는 손 소켓 부착으로 매 프레임 손을 따르고, 소켓
-- 공간 그립 오프셋이 유일한 정렬 노브다. 월드 공간 배치·회전 쓰기는
-- 자세의 주인(애니메이션)과 싸워 허리 들림·얼굴 침범을 만들던 원인이라
-- 삭제됐고, 릴리스 게이트가 재발을 금지한다(2026-08-20/21 판정).
local LAUNCHER_GRIP_OFFSET_X = 0.0
local LAUNCHER_GRIP_OFFSET_Z = 0.0
-- 살보 종료 뒤 소총 상태 프로브 지연. 간헐 "소총 못 쏨"의 발생 시점
-- 상태(무기·액션·틱)를 로그로 남겨 기전을 특정한다.
local POST_RELEASE_PROBE_DELAY_MS = 3000
local POST_RELEASE_PROBE_KEY = "missile_salvo:post_release_probe"
-- 꺼내기 몽타주(등장 320ms + 재생 667ms = 987ms)가 완주한 직후 견착
-- 홀드가 자세를 이어받는다. 0.6.14 는 680ms 에 전신 홀드를 시작해
-- 꺼내기 연출 후반을 덮어버렸다(사용자 판정: 전환 연출 소실) - 홀드는
-- 꺼내기가 끝난 뒤에만 시작한다. 첫 발(1050ms)의 재확인이 안전망이다.
local AIM_SETTLE_DELAY_MS = 1000
local AIM_SETTLE_KEY = "missile_salvo:aim_settle"
-- (리로드 펌프 클론 AM_ZoeSalvoPump 은 pak 에 남아 있으나 발사 연출
-- 로는 은퇴 - "사격이 왜 장전 모션이냐" 판정. 발사는 FireFull 이 맡는다.)
-- 무기 타입 오버라이드 프로브(0.6.11)는 첫 실행에서 게임을 죽였다:
-- 2026-08-21 06:35 덤프(GameThread, PCallStackHash 7B6CB246...) - Lua 가
-- 부른 UFunction 이 게임 코드 5프레임 깊이에서 AV. 그 창의 유일한 신규
-- 호출이 TMap 다수를 값으로 반환하는 애니메이션 정보 조회였고, 이 계열
-- (구조체-값 반환 리플렉션과 타입 오버라이드 쓰기)은 게이트 금지
-- 토큰으로 봉인됐다. 자세는 홀드 몽타주가 단독 소유한다.
-- 초기 정착 5초(사용자 지정 0.6.16): 소환 직후에는 소총 교전이 먼저
-- 보이고, 첫 살보는 5초 뒤에 온다. 즉시 무장(0.6.13)은 소환 즉시
-- 런처로 바뀌는 그림 + 무기 스폰 경합(소총·런처 동시 노출)을 만들었다.
local INITIAL_SETTLE_SECONDS = 5.0
-- 살보 직렬화: 런처를 든 동안 소총 사격을 게임 자체의 이름 붙은 사격
-- 금지 플래그로 멈춘다(헬기가 탑승 중 플레이어 무기에 쓰는
-- SetDisableShootFlag 와 동일 프리미티브). 무기·탄약·장착 상태 변이가
-- 아니고, stow 시 반드시 해제된다.
local SALVO_FIRE_FLAG = "ZSFMissileSalvo"
-- 살보 보호 창(사용자 지정 설계): 살보 동안 피격 반응을 잠그고(슈퍼
-- 아머 - 헬기 탑승이 세션 검증한 리스 4종), 회피를 끄고(회피 서비스가
-- is_protection_window 로 양보), 보상으로 받는 피해를 50%로 줄인다.
-- 역동적 상태 전이(플린치·굴림·반격 수류탄)가 살보 몽타주와 겹치며
-- 애니메이션 파손과 2026-08-20 00:49 크래시(굴림+수류탄+꺼내기 동시
-- 진행)를 만들었다 - 이 창이 그 겹침 자체를 제거한다.
local DAMAGE_REACTION_COMPONENT_CLASS =
    "/Script/Pal.PalDamageReactionComponent"
local AI_DAMAGE_REACTION_COMPONENT_CLASS =
    "/Script/Pal.PalAIDamageReactionComponent"
local PARAMETER_COMPONENT_CLASS =
    "/Script/Pal.PalCharacterParameterComponent"
local SALVO_DAMAGE_RATE = 0.50
local GAMEPLAY_STATICS_DEFAULT = "/Script/Engine.Default__GameplayStatics"
local MISSILE_EXPLOSION_ASSET =
    "/Game/Mods/ZoeSupportFire/Weapons/ZoeExplosions/Blueprints/"
    .. "BP_ZoeWazaExplosion"
local MISSILE_EXPLOSION_CLASS = MISSILE_EXPLOSION_ASSET
    .. ".BP_ZoeWazaExplosion_C"
local MISSILE_PVP_WEAPON_DAMAGE = 0.1
local MISSILE_PVP_BUILDING_DAMAGE = 1.0
local MISSILE_PVP_GUILD_PAL_DAMAGE = 0.5

local PROJECTILE_PACKAGE =
    "/Game/Mods/ZoeSupportFire/Weapons/ZoeMultiGuidedMissileLauncher"
    .. "/Blueprints/BP_ZoeMultiGuidedMissileProjectile"
local PROJECTILE_CLASS_NAME = "BP_ZoeMultiGuidedMissileProjectile_C"
local PROJECTILE_CLASS = PROJECTILE_PACKAGE .. "." .. PROJECTILE_CLASS_NAME
-- 피해 스칼라의 출처. 장착하던 시절의 런처와 같은 클래스 기본값을 복사해
-- 피해 동등성을 유지한다. CDO 는 읽기 전용으로만 쓴다.
local DEFAULTS_PACKAGE =
    "/Game/Mods/ZoeSupportFire/Weapons/ZoeMultiGuidedMissileLauncher"
    .. "/Blueprints/BP_ZoeMultiGuidedMissileLauncher_Salvo_NPC"
local DEFAULTS_CLASS_NAME = "BP_ZoeMultiGuidedMissileLauncher_Salvo_NPC_C"
local DEFAULTS_CLASS = DEFAULTS_PACKAGE .. "." .. DEFAULTS_CLASS_NAME
local BULLET_CREATOR_PACKAGE =
    "/Game/Pal/Blueprint/System/BP_PalBulletCreator"
local BULLET_CREATOR_CLASS_NAME = "BP_PalBulletCreator_C"
local BULLET_CREATOR_CLASS = BULLET_CREATOR_PACKAGE
    .. "." .. BULLET_CREATOR_CLASS_NAME

local function nonnegative_number(value)
    return type(value) == "number" and value >= 0,
        "expected a nonnegative number"
end

local function non_nil(value)
    return value ~= nil, "value is nil"
end

local function unwrap(value)
    if type(value) == "table" and type(value.get) == "function" then
        local ok, inner = pcall(value.get, value)
        if ok then
            return inner
        end
    end
    return value
end

local function copy_vector(value)
    return { X = value.X, Y = value.Y, Z = value.Z }
end

local function normalized(value)
    local length = math.sqrt(
        value.X * value.X + value.Y * value.Y + value.Z * value.Z
    )
    if length <= 0.0001 then
        return nil
    end
    return { X = value.X / length, Y = value.Y / length, Z = value.Z / length }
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

local function rounded_integer(value)
    return math.floor(value + 0.5)
end

function MissileSalvo.new(root, ue, logger, clock)
    root.missile_salvo = {
        action_id = nil,
        dodge_defers = 0,
        last_failure_reason = nil,
        last_terminal = "NONE",
        missile_cooldown_remaining_seconds = 0,
        missile_cooldown_wake_count = 0,
        missile_cooldown_wake_reschedules = 0,
        missile_ready_at = 0,
        missile_retry_backoff_remaining_seconds = 0,
        missile_retry_ready_at = 0,
        salvo_serial = 0,
        salvos_cancelled = 0,
        salvos_completed = 0,
        shots_fired_total = 0,
        spawn_failures = 0,
        state = S.IDLE,
    }
    return setmetatable({
        active = false,
        bullet_creator = nil,
        clock = clock or os.time,
        attach_hide = nil,
        defaults_cache = nil,
        draw_montage = nil,
        explosion_class = nil,
        fire_block = nil,
        fire_montage = nil,
        hold_montage = nil,
        hold_full_montage = nil,
        hold_active_montage = nil,
        montage_length_logged = {},
        flights = {},
        protection = nil,
        hidden_rifle = nil,
        launcher_actor = nil,
        launcher_defaults_cdo = nil,
        montage_failure_logged = false,
        launch_probe_logged = false,
        logger = logger,
        projectile_class = nil,
        record = nil,
        root = root,
        ue = ue,
        aggro_cut_generation = nil,
        aggro_cut_addresses = {},
    }, MissileSalvo)
end

function MissileSalvo:current_time()
    return Result.call(
        "missile_salvo_clock",
        self.clock,
        nonnegative_number
    )
end

function MissileSalvo:start()
    if self.active == true then
        return Result.ok(
            false,
            "missile_salvo_already_started",
            "missile_salvo_start"
        )
    end
    self.active = true
    self.logger:emit("INFO", "missile_salvo_started", {
        cooldown_seconds =
            TacticalWeaponPolicy.DEFAULTS.missile_cooldown_seconds,
        firing_route = "BULLET_CREATOR_SPAWN_UNEQUIPPED",
        max_target_distance_m = MAX_TARGET_DISTANCE_M,
        muzzle_socket = LAUNCHER_MUZZLE_SOCKET,
        owner = OWNER,
        projectile_class = PROJECTILE_CLASS_NAME,
        shot_interval_ms = SHOT_INTERVAL_MS,
        shots_required = SHOTS_REQUIRED,
        weapon_mutation_paths = "none",
    })
    return Result.ok(true, "missile_salvo_started", "missile_salvo_start")
end

function MissileSalvo:is_dodge_rolling()
    local service = self.root.dodge_counter_service
    if service == nil or type(service.is_rolling) ~= "function" then
        return false
    end
    local ok, rolling = pcall(service.is_rolling, service)
    return ok == true and rolling == true
end

function MissileSalvo:has_active_salvo()
    return self.record ~= nil
end

-- 런타임 observe_weapon_service 계약. 살보 진행은 자체 one-shot 콜백이
-- 굴리므로 여기서는 세대 검증과 쿨다운 표시 갱신만 한다.
function MissileSalvo:decorate_callback_token(token)
    token.missile_salvo_action_id = self.root.missile_salvo.action_id
    token.missile_salvo_owner = OWNER
    return token
end

function MissileSalvo:validate_callback_token(token)
    if type(token) ~= "table" then
        return Result.err(
            "invalid_callback_token",
            "callback token is not a table",
            "validate_missile_salvo_callback"
        )
    end
    if token.runtime_generation ~= self.root.runtime_generation then
        return Result.err(
            "stale_runtime_generation",
            "runtime generation differs",
            "validate_missile_salvo_callback"
        )
    end
    if token.actor_generation ~= self.root.actor_generation then
        return Result.err(
            "stale_actor_generation",
            "actor generation differs",
            "validate_missile_salvo_callback"
        )
    end
    if token.missile_salvo_action_id ~= self.root.missile_salvo.action_id then
        return Result.err(
            "stale_missile_salvo_action",
            "missile salvo action id differs",
            "validate_missile_salvo_callback"
        )
    end
    return Result.ok(
        true,
        "missile_salvo_callback_current",
        "validate_missile_salvo_callback"
    )
end

function MissileSalvo:update_cooldowns(now)
    local state = self.root.missile_salvo
    state.missile_cooldown_remaining_seconds = math.max(
        0,
        state.missile_ready_at - now
    )
    state.missile_retry_backoff_remaining_seconds = math.max(
        0,
        state.missile_retry_ready_at - now
    )
end

function MissileSalvo:schedule_cooldown_wake(ready_at)
    if self.root.actions == nil
        or type(self.root.actions.schedule_unique) ~= "function"
    then
        return Result.ok(
            false,
            "missile_cooldown_wake_unavailable",
            "missile_cooldown_wake"
        )
    end
    local clock = self:current_time()
    if not clock.ok then
        return clock
    end
    local delay_ms = math.max(
        1,
        math.ceil(math.max(0, ready_at - clock.value) * 1000)
    )
    -- 이 wake 는 항상 최신 missile_ready_at 을 따라간다. 낡은 wake 가
    -- schedule_unique 중복 제거에 걸리지 않도록 교체 의미론으로 해제한다.
    if type(self.root.actions.cancel) == "function" then
        self.root.actions:cancel(
            COOLDOWN_WAKE_KEY,
            "missile_cooldown_rearmed"
        )
    end
    local token = self.root:make_actor_token(self.root:next_action_id())
    return self.root.actions:schedule_unique(
        COOLDOWN_WAKE_KEY,
        delay_ms,
        token,
        function()
            if self.active ~= true or self.root.active ~= true then
                return Result.ok(
                    false,
                    "missile_cooldown_wake_inactive",
                    "missile_cooldown_wake"
                )
            end
            local current = self:current_time()
            if not current.ok then
                return current
            end
            self:update_cooldowns(current.value)
            if current.value < ready_at then
                self.root.missile_salvo.missile_cooldown_wake_reschedules =
                    self.root.missile_salvo.missile_cooldown_wake_reschedules
                        + 1
                return self:schedule_cooldown_wake(ready_at)
            end
            self.root.missile_salvo.missile_cooldown_wake_count =
                self.root.missile_salvo.missile_cooldown_wake_count + 1
            if type(self.root.schedule_service_observation) ~= "function" then
                return Result.ok(
                    false,
                    "missile_cooldown_wake_observation_unavailable",
                    "missile_cooldown_wake"
                )
            end
            return self.root:schedule_service_observation(0)
        end
    )
end

function MissileSalvo:start_cooldown(now, reason, seconds_override)
    local state = self.root.missile_salvo
    local seconds = tonumber(seconds_override)
        or TacticalWeaponPolicy.DEFAULTS.missile_cooldown_seconds
    state.missile_ready_at = now + seconds
    state.missile_retry_ready_at = 0
    self:update_cooldowns(now)
    local wake = self:schedule_cooldown_wake(state.missile_ready_at)
    if not wake.ok then
        return wake
    end
    self.logger:emit("INFO", "missile_cooldown_started", {
        cooldown_seconds = seconds,
        reason = reason or "salvo_terminal",
    })
    return Result.ok(seconds, "missile_cooldown_started", "missile_cooldown")
end

-- 원거리 어그로 절단 (근본판 (2), 디렉터에서 이식). 라이드 기관총이
-- 어그로시킨 원거리 적 캠프가 하차 후에도 hate 와 배틀 매니저 충돌
-- 목록에 남아 네이티브 AI 를 그쪽으로 질주시키는 문제를 스톡 종료 API
-- 두 개로 닫는다. 표적당 세대별 1회만 시도한다.
function MissileSalvo:cut_far_target_aggro(target, trigger)
    local enemy = target and target.target
    if enemy == nil or target.target_address == nil then
        return false
    end
    if self.aggro_cut_generation ~= self.root.actor_generation then
        self.aggro_cut_generation = self.root.actor_generation
        self.aggro_cut_addresses = {}
    end
    if self.aggro_cut_addresses[target.target_address] == true then
        return false
    end
    self.aggro_cut_addresses[target.target_address] = true

    local actor = self.root.missile_salvo_actor
    local battle_removed = false
    if actor ~= nil then
        local utility = self.ue:static_find(PAL_UTILITY_CDO)
        if utility.ok then
            local manager = self.ue:method_object(
                utility.value,
                "GetBattleManager",
                actor
            )
            if manager.ok then
                local removed = self.ue:method(
                    manager.value,
                    "RemoveEnemyActor_AllPlayer",
                    nil,
                    enemy,
                    BATTLE_FINISH_ESCAPE
                )
                battle_removed = removed.ok == true
            end
        end
    end

    local hate_cut = false
    if actor ~= nil then
        local controller = self.ue:method_object(actor, "GetController")
        if controller.ok then
            local hate = self.ue:method_object(
                controller.value,
                "GetHateSystem"
            )
            if hate.ok then
                local changed = self.ue:method(
                    hate.value,
                    "ChangeHate",
                    nil,
                    enemy,
                    -1000000.0
                )
                hate_cut = changed.ok == true
            end
        end
    end

    self.logger:emit("INFO", "ranged_aggro_cut", {
        battle_removed = battle_removed,
        distance_m = target.distance_m == nil and "unreadable"
            or math.floor(target.distance_m + 0.5),
        hate_cut = hate_cut,
        target_address = target.target_address,
        trigger = trigger or "unspecified",
    })
    return battle_removed or hate_cut
end

-- 하차 시점 진입점. 헬기 서비스가 하차 정규화에서 호출한다.
function MissileSalvo:cut_far_target_aggro_after_dismount(trigger)
    local context = self:target_context()
    if not context.ok or context.value == nil then
        return false
    end
    local target = context.value
    if target.target_present ~= true
        or target.distance_m == nil
        or target.distance_m <= MAX_TARGET_DISTANCE_M
    then
        return false
    end
    return self:cut_far_target_aggro(target, trigger or "dismount")
end

function MissileSalvo:target_context()
    local combat = self.root.combat
    if type(combat) ~= "table"
        or combat.selected_target_address == nil
        or combat.selected_target_object == nil
    then
        return Result.ok({
            hostile = false,
            target_present = false,
            target_verdict = combat and combat.target_verdict or "UNKNOWN",
        }, "missile_salvo_no_target", "missile_salvo_target_context")
    end
    if combat.target_runtime_generation ~= self.root.runtime_generation
        or combat.target_actor_generation ~= self.root.actor_generation
    then
        return Result.err(
            "stale_target_generation",
            "selected target generation differs",
            "missile_salvo_target_context"
        )
    end
    local target = combat.selected_target_object
    local valid = self.ue:is_valid(target)
    if not valid.ok then
        return Result.err(
            "missile_salvo_target_invalid",
            valid.message or valid.code,
            "missile_salvo_target_context"
        )
    end
    local first = self.ue:address(target)
    local second = self.ue:address(target)
    if not first.ok or not second.ok
        or tostring(first.value) ~= tostring(second.value)
        or tostring(first.value) ~= tostring(combat.selected_target_address)
    then
        return Result.err(
            "missile_salvo_target_changed",
            "selected target address is unstable",
            "missile_salvo_target_context"
        )
    end
    local allowed = combat.target_verdict == "ALLOW"
    local distance_m = nil
    local actor = self.root.missile_salvo_actor
    if actor ~= nil then
        local distance = self.ue:method(
            actor,
            "GetDistanceTo",
            nonnegative_number,
            target
        )
        if distance.ok then
            distance_m = distance.value / 100.0
        end
    end
    return Result.ok({
        distance_m = distance_m,
        hostile = allowed,
        target = target,
        target_address = tostring(first.value),
        target_presence_epoch = combat.selected_target_presence_epoch,
        target_present = true,
        target_verdict = combat.target_verdict,
    }, "missile_salvo_target_observed", "missile_salvo_target_context")
end

-- 살보 경계의 불변조건 스냅샷. 읽기 전용이며, 실패해도 살보는 계속된다.
-- salvo_start 와 salvo_finish 의 쌍이 "소총이 단 한 프레임도 바뀌지
-- 않았다"의 실게임 증거가 된다.
function MissileSalvo:weapon_invariant_snapshot(zoe_actor)
    local snapshot = {
        current_weapon_address = "unreadable",
        current_weapon_class = "unreadable",
        current_weapon_magazine = "unreadable",
    }
    if zoe_actor == nil then
        return snapshot
    end
    local component_class = self.ue:static_find(SHOOTER_COMPONENT_CLASS)
    if not component_class.ok then
        return snapshot
    end
    local shooter = self.ue:method_object(
        zoe_actor,
        "GetComponentByClass",
        component_class.value
    )
    if not shooter.ok then
        return snapshot
    end
    local weapon = self.ue:method_object(shooter.value, "GetHasWeapon")
    if not weapon.ok then
        return snapshot
    end
    local address = self.ue:address(weapon.value)
    if address.ok then
        snapshot.current_weapon_address = tostring(address.value)
    end
    local class = self.ue:method_object(weapon.value, "GetClass")
    if class.ok then
        local name = self.ue:method(class.value, "GetFullName", nil)
        if name.ok then
            snapshot.current_weapon_class = tostring(unwrap(name.value))
        end
    end
    local magazine = self.ue:method(weapon.value, "GetRemainBulletCount", nil)
    if magazine.ok then
        local count = tonumber(unwrap(magazine.value))
        if count ~= nil then
            snapshot.current_weapon_magazine = count
        end
    end
    return snapshot
end

-- 네이티브 표적 이벤트가 호출하는 살보 예약 진입점. 기존 디렉터의
-- 진입 계약을 계승한다: 스킵은 Result.ok(false, reason), 예약 성공은
-- Result.ok(true, ...) 다.
-- 구르기가 끝난 직후 살보 예약을 재시도한다. 유계 재시도이며 관측
-- 이벤트가 오면 그쪽 예약이 우선한다(reserve 가 멱등 게이트).
function MissileSalvo:schedule_roll_wait(context)
    if self.root.actions == nil
        or type(self.root.actions.schedule) ~= "function"
    then
        return false
    end
    self.roll_wait_tries = (self.roll_wait_tries or 0) + 1
    if self.roll_wait_tries > ROLL_WAIT_MAX_TRIES then
        self.roll_wait_tries = 0
        return false
    end
    if self.roll_wait_tries == 1 then
        self.logger:emit("INFO", "missile_salvo_roll_deferred", {
            retry_ms = ROLL_WAIT_MS,
        })
    end
    local token = self.root:make_actor_token(self.root:next_action_id())
    local scheduled = self.root.actions:schedule(
        ROLL_WAIT_KEY,
        ROLL_WAIT_MS,
        token,
        function()
            return self:reserve_automatic_missile(context)
        end
    )
    return scheduled.ok
end

function MissileSalvo:reserve_automatic_missile(context)
    local state = self.root.missile_salvo
    if self.active ~= true or self.root.active ~= true then
        return Result.err(
            "missile_salvo_inactive",
            "missile salvo service is inactive",
            "missile_salvo_reserve"
        )
    end
    if self.record ~= nil then
        return Result.ok(
            false,
            "missile_salvo_in_flight",
            "missile_salvo_reserve"
        )
    end
    -- 구르기 중에는 살보를 시작하지 않는다(사용자 지정: 회피 직후로
    -- 유예). 구르기 자세 위에서 무장하면 맨손+허공 발사 그림이 된다.
    -- 짧은 재시도 체인으로 구르기 종료 직후 이어서 무장한다.
    if self:is_dodge_rolling() then
        self:schedule_roll_wait(context)
        return Result.ok(
            false,
            "missile_salvo_roll_deferred",
            "missile_salvo_reserve"
        )
    end
    self.roll_wait_tries = 0
    -- 헬기 세션(접근~복귀) 동안에는 새 살보를 시작하지 않는다.
    if type(self.root.is_helicopter_session_active) == "function"
        and self.root:is_helicopter_session_active()
    then
        return Result.ok(
            false,
            "helicopter_session_active",
            "missile_salvo_reserve"
        )
    end
    if type(context) ~= "table" or context.zoe_actor == nil then
        return Result.err(
            "missile_salvo_actor_missing",
            "deployed Zoe context is unavailable",
            "missile_salvo_reserve"
        )
    end
    self.root.missile_salvo_actor = context.zoe_actor

    local target_result = self:target_context()
    if not target_result.ok then
        return target_result
    end
    local target = target_result.value
    if target.target_present ~= true or target.hostile ~= true then
        return Result.ok(
            false,
            "missile_salvo_no_hostile_target",
            "missile_salvo_reserve"
        )
    end
    if target.distance_m ~= nil
        and target.distance_m > MAX_TARGET_DISTANCE_M
    then
        self:cut_far_target_aggro(target, "distance_gate")
        return Result.ok(
            false,
            "missile_salvo_target_beyond_range",
            "missile_salvo_reserve"
        )
    end
    local clock = self:current_time()
    if not clock.ok then
        return clock
    end
    self:update_cooldowns(clock.value)
    -- 첫 적대 관측은 5초 정착만 시작한다. 정착이 끝나면 쿨다운 웨이크
    -- 연쇄가 관찰-예약을 다시 열어 자동으로 첫 살보가 나간다.
    if state.missile_ready_at == 0 then
        local initial = self:start_cooldown(
            clock.value,
            "FIRST_HOSTILE_SETTLE",
            INITIAL_SETTLE_SECONDS
        )
        if not initial.ok then
            return initial
        end
        return Result.ok(
            false,
            "initial_missile_cooldown_active",
            "missile_salvo_reserve"
        )
    end
    if state.missile_cooldown_remaining_seconds > 0 then
        return Result.ok(
            false,
            "missile_cooldown_active",
            "missile_salvo_reserve"
        )
    end
    if state.missile_retry_backoff_remaining_seconds > 0 then
        return Result.ok(
            false,
            "missile_retry_backoff_active",
            "missile_salvo_reserve"
        )
    end
    if self:is_dodge_rolling() then
        return Result.ok(
            false,
            "missile_salvo_deferred_for_dodge",
            "missile_salvo_reserve"
        )
    end

    return self:arm_salvo(context, target, clock.value)
end

function MissileSalvo:arm_salvo(context, target, now)
    local state = self.root.missile_salvo
    state.salvo_serial = state.salvo_serial + 1
    state.action_id = self.root:next_action_id()
    state.state = S.ARMED
    state.last_terminal = "NONE"
    state.last_failure_reason = nil
    local record = {
        action_id = state.action_id,
        defer_count = 0,
        serial = state.salvo_serial,
        shots_fired = 0,
        started_at = now,
        start_snapshot = self:weapon_invariant_snapshot(context.zoe_actor),
        target_address = target.target_address,
        target_presence_epoch = target.target_presence_epoch,
        token = self.root:make_actor_token(state.action_id),
        trainer = context.trainer,
        zoe_actor = context.zoe_actor,
    }
    self.record = record
    if type(self.root.queue_voice_event) == "function" then
        local voice = self.root:queue_voice_event(
            "missile_salvo",
            { serial = record.serial },
            "missile_salvo_started"
        )
        if not voice.ok then
            self.logger:result("WARN", "voice_missile_event_failed", voice)
        end
    end
    self.logger:emit("INFO", "missile_salvo_start", {
        action_id = record.action_id,
        current_weapon_address = record.start_snapshot.current_weapon_address,
        current_weapon_class = record.start_snapshot.current_weapon_class,
        current_weapon_magazine =
            record.start_snapshot.current_weapon_magazine,
        serial = record.serial,
        shots_required = SHOTS_REQUIRED,
        target_address = record.target_address,
        target_distance_m = target.distance_m == nil and "unreadable"
            or math.floor(target.distance_m + 0.5),
    })
    -- 꺼내기 2단계: 소총이 먼저 사라지고(draw), 한 박자 뒤 런처가
    -- 나타난다(reveal). 실패해도 발사는 폴백 위치에서 계속된다
    -- (소총은 숨기지 않은 상태).
    local drawn = self:draw_launcher(record)
    if drawn ~= nil and self.root.actions ~= nil
        and type(self.root.actions.schedule) == "function"
    then
        self.root.actions:schedule(
            REVEAL_KEY,
            REVEAL_DELAY_MS,
            record.token,
            function()
                return self:reveal_launcher(record)
            end
        )
        self.root.actions:schedule(
            AIM_SETTLE_KEY,
            AIM_SETTLE_DELAY_MS,
            record.token,
            function()
                -- 꺼내기 몽타주가 끝나는 시점: 견착 홀드가 팔 자세를
                -- 이어받는다. 발사 반동은 발마다 이 위에 겹친다.
                if self.record == record then
                    self:play_hold_animation(record.zoe_actor)
                end
                return Result.ok(
                    true,
                    "missile_salvo_aim_settled",
                    "missile_salvo_aim"
                )
            end
        )
    end
    local scheduled = self:schedule_next_shot(record, FIRST_SHOT_DELAY_MS)
    if not scheduled.ok then
        return self:finish_salvo(record, "CANCELLED", scheduled.code)
    end
    return Result.ok(true, "missile_salvo_reserved", "missile_salvo_reserve")
end

function MissileSalvo:schedule_next_shot(record, delay_ms)
    if self.root.actions == nil
        or type(self.root.actions.schedule) ~= "function"
    then
        return Result.err(
            "missile_salvo_scheduler_unavailable",
            "async registry is unavailable",
            "missile_salvo_schedule"
        )
    end
    self.root.actions:cancel(SHOT_KEY, "missile_salvo_reschedule")
    return self.root.actions:schedule(
        SHOT_KEY,
        delay_ms,
        record.token,
        function()
            return self:fire_next_shot(record)
        end
    )
end

function MissileSalvo:fire_next_shot(record)
    if self.record ~= record
        or self.active ~= true
        or self.root.active ~= true
    then
        return Result.ok(
            false,
            "missile_salvo_shot_stale",
            "missile_salvo_shot"
        )
    end
    local zoe_valid = self.ue:is_valid(record.zoe_actor)
    if not zoe_valid.ok then
        return self:finish_salvo(record, "CANCELLED", "zoe_actor_invalid")
    end
    -- 구르기 중에는 발사를 미룬다. 회피와 살보는 소유권을 다투지 않는다.
    if self:is_dodge_rolling() then
        record.defer_count = record.defer_count + 1
        self.root.missile_salvo.dodge_defers =
            self.root.missile_salvo.dodge_defers + 1
        if record.defer_count > MAX_DODGE_DEFERS then
            return self:finish_salvo(
                record,
                "CANCELLED",
                "dodge_defer_exhausted"
            )
        end
        return self:schedule_next_shot(record, DODGE_DEFER_MS)
    end
    -- 적대 표적이 하나도 없으면 남은 발사를 폐기한다. 표적 교체는
    -- 허용한다 - 투사체가 소유 캐릭터 기준으로 재획득하기 때문이다.
    local target_result = self:target_context()
    if not target_result.ok
        or target_result.value.target_present ~= true
        or target_result.value.hostile ~= true
    then
        return self:finish_salvo(record, "CANCELLED", "target_lost")
    end
    -- 첫 발 직전에만 교전 게이트와 정지 lease 를 적용한다. 이 지점은
    -- 예약된 게임 스레드라 AttackForEnemy pre 훅의 네이티브 디스패치
    -- 밖이다 - hate 판독의 ProcessEvent 재진입과 AI 컴포넌트 조작을
    -- 훅 스택 안에서 수행하던 첫 구현은 상류 UE4SS 디스패처 경합
    -- (기저 크래시 계급)의 표면을 키웠다 (2026-08-20 22:0x 재발 대응).
    if record.shots_fired == 0 then
        -- 늦게 스폰된 소총이 있으면 첫 발 전에 마저 숨긴다.
        self:ensure_rifle_hidden(record.zoe_actor)
        local observer = self.root.native_target_observer
        if type(observer) == "table"
            and type(observer.target_in_combat_with_us) == "function"
        then
            local in_combat, combat_reason =
                observer:target_in_combat_with_us(
                    target_result.value.target,
                    {
                        zoe_actor = record.zoe_actor,
                        trainer = record.trainer,
                    }
                )
            if not in_combat then
                observer:reject_neutral_target(
                    target_result.value.target,
                    "salvo_first_shot",
                    combat_reason
                )
                -- 표준 쿨다운으로 재무장 루프를 식힌다. 그 사이 표적이
                -- 반격해 hate 가 생기면 다음 주기가 정상 교전으로 진행된다.
                local clock = self:current_time()
                if clock.ok then
                    self:start_cooldown(clock.value, "NEUTRAL_TARGET_REJECTED")
                end
                return self:finish_salvo(record, "CANCELLED", "neutral_target")
            end
        end
        if self.protection ~= nil and self.protection.stillness == nil then
            local movement = self.ue:method_object(
                record.zoe_actor,
                "GetCharacterMovement"
            )
            local lease, lease_reason = SalvoStillness.acquire(
                self.ue,
                record.zoe_actor,
                movement.ok and movement.value or nil
            )
            self.protection.stillness = lease
            self.logger:emit("INFO", "missile_salvo_hold_still", {
                acquired = lease ~= nil,
                at = "first_shot",
                reason = lease_reason,
                serial = record.serial,
            })
        end
        -- 발사 자세의 뿌리: 몸이 표적을 본다(2026-08-20 스크린샷 판정 -
        -- 몸이 딴 곳을 보면 자세가 무너짐). 정지 lease 가 창 동안 AI 의
        -- 회전 소유권을 내려놓게 하므로, 첫 발 직전의 이 일회 yaw 스냅은
        -- 어떤 소유자와도 다투지 않는다(상시 스냅과 달리 일회·정지 창
        -- 한정). 런처는 손 소켓과 홀드 자세를 따라 몸과 함께 표적을 본다.
        pcall(function()
            local zoe_location = record.zoe_actor:K2_GetActorLocation()
            local target_location =
                target_result.value.target:K2_GetActorLocation()
            local yaw = math.deg(math.atan(
                target_location.Y - zoe_location.Y,
                target_location.X - zoe_location.X
            ))
            record.zoe_actor:K2_SetActorRotation(
                { Pitch = 0.0, Yaw = yaw, Roll = 0.0 },
                false
            )
        end)
    end
    local spawned = self:spawn_one_missile(record, target_result.value.target)
    if not spawned.ok then
        self.root.missile_salvo.spawn_failures =
            self.root.missile_salvo.spawn_failures + 1
        return self:finish_salvo(record, "CANCELLED", spawned.code)
    end
    record.shots_fired = record.shots_fired + 1
    record.defer_count = 0
    self.root.missile_salvo.shots_fired_total =
        self.root.missile_salvo.shots_fired_total + 1
    if self.root.missile_salvo.state ~= S.FIRING then
        self.root.missile_salvo.state = S.FIRING
    end
    -- 발사감 = 가산 반동(홀드 위에 겹침) + 총구 연막. 게임이 이
    -- 런처의 발사를 보여주는 그 조합이다.
    local fire_played, fire_length =
        self:play_fire_animation(record.zoe_actor)
    local smoke_spawned = self:spawn_muzzle_smoke(record)
    local body_recoiled = self:kick_launcher_recoil(record)
    self.logger:emit("INFO", "missile_salvo_shot", {
        body_recoil = body_recoiled,
        action_id = record.action_id,
        bullet_address = spawned.value.bullet_address,
        fire_animation = fire_played,
        fire_animation_length = fire_length == nil
            and "unreadable" or fire_length,
        fuse_armed = spawned.value.fuse_armed,
        launch_speed = spawned.value.launch_speed,
        muzzle_smoke = smoke_spawned,
        serial = record.serial,
        shot = record.shots_fired,
        shots_required = SHOTS_REQUIRED,
        velocity_set = spawned.value.velocity_set,
    })
    if record.shots_fired >= SHOTS_REQUIRED then
        return self:finish_salvo(record, "COMPLETED", "all_shots_fired")
    end
    return self:schedule_next_shot(record, SHOT_INTERVAL_MS)
end

function MissileSalvo:ensure_projectile_class()
    local valid = self.projectile_class ~= nil
        and self.ue:is_valid(self.projectile_class)
    if valid and valid.ok then
        return self.projectile_class
    end
    local found = self.ue:static_find(PROJECTILE_CLASS)
    if found.ok then
        self.projectile_class = found.value
        return found.value
    end
    if type(self.ue.load_asset) == "function" then
        local loaded = self.ue:load_asset(PROJECTILE_CLASS)
        if loaded.ok and loaded.value ~= nil then
            self.projectile_class = loaded.value
            return loaded.value
        end
    end
    return nil
end

function MissileSalvo:ensure_bullet_creator()
    local valid = self.bullet_creator ~= nil
        and self.ue:is_valid(self.bullet_creator)
    if valid and valid.ok then
        return self.bullet_creator
    end
    local class = self.ue:static_find(BULLET_CREATOR_CLASS)
    if not class.ok and type(self.ue.load_asset) == "function" then
        class = self.ue:load_asset(BULLET_CREATOR_CLASS)
    end
    if not class.ok or class.value == nil then
        return nil
    end
    local creator = self.ue:method_object(class.value, "GetCDO")
    self.bullet_creator = creator.ok and creator.value or nil
    return self.bullet_creator
end

function MissileSalvo:ensure_launcher_defaults()
    if self.defaults_cache ~= nil then
        return self.defaults_cache
    end
    local class = self.ue:static_find(DEFAULTS_CLASS)
    if not class.ok and type(self.ue.load_asset) == "function" then
        class = self.ue:load_asset(DEFAULTS_CLASS)
    end
    if not class.ok or class.value == nil then
        return nil
    end
    local cdo = self.ue:method_object(class.value, "GetCDO")
    if not cdo.ok then
        return nil
    end
    self.launcher_defaults_cdo = cdo.value
    local weapon = cdo.value
    local cache = {}
    local damage = self.ue:method(weapon, "GetWeaponDamage", nil)
    cache.damage = damage.ok and tonumber(unwrap(damage.value)) or nil
    if cache.damage == nil then
        return nil
    end
    local pvp = self.ue:member(weapon, "PvPDamageRate", non_nil)
    cache.pvp_damage_rate = pvp.ok and tonumber(unwrap(pvp.value)) or nil
    local function read_numeric(getter)
        local read = self.ue:method(weapon, getter, nil)
        return read.ok and tonumber(unwrap(read.value)) or nil
    end
    cache.pvp_building_rate = read_numeric("GetPvPBuildingDamageRate")
    cache.pvp_guild_pal_rate = read_numeric("GetPvPPlayerToGuildPalDamageRate")
    cache.sneak_attack_rate = read_numeric("GetSneakAttackRate")
    local reaction = self.ue:member(
        weapon,
        "weaponBulletDamageReactionType",
        non_nil
    )
    cache.damage_reaction = reaction.ok and unwrap(reaction.value) or nil
    self.defaults_cache = cache
    return cache
end

function MissileSalvo:load_render_asset(object_path)
    local found = self.ue:static_find(object_path)
    if found.ok then
        return found.value
    end
    if type(self.ue.load_asset) == "function" then
        self.ue:load_asset(object_path)
        found = self.ue:static_find(object_path)
        if found.ok then
            return found.value
        end
    end
    return nil
end

-- 조이가 현재 소총을 들고 있는 손 소켓을 소총 액터에서 직접 읽는다.
-- 읽기 전용이며, 소켓을 읽지 못하면 폴백 소켓 이름을 쓴다.
function MissileSalvo:read_rifle_and_socket(zoe_actor)
    local rifle = nil
    local shooter_component = nil
    local socket_name = nil
    local component_class = self.ue:static_find(SHOOTER_COMPONENT_CLASS)
    if component_class.ok then
        local shooter = self.ue:method_object(
            zoe_actor,
            "GetComponentByClass",
            component_class.value
        )
        if shooter.ok then
            shooter_component = shooter.value
            local weapon = self.ue:method_object(shooter.value, "GetHasWeapon")
            if weapon.ok and self.ue:is_valid(weapon.value).ok then
                rifle = weapon.value
                local rifle_root = self.ue:method_object(
                    rifle,
                    "K2_GetRootComponent"
                )
                if rifle_root.ok then
                    local read = self.ue:method(
                        rifle_root.value,
                        "GetAttachSocketName",
                        nil
                    )
                    if read.ok then
                        socket_name = unwrap(read.value)
                    end
                end
            end
        end
    end
    if socket_name == nil then
        local fallback = self.ue:fname(FALLBACK_HAND_SOCKET)
        socket_name = fallback.ok and fallback.value or nil
    end
    return rifle, socket_name, shooter_component
end

-- 살보 동안 소총 사격을 멈추는 이름 붙은 플래그 잠금. 실패해도 살보는
-- 계속된다(동시 사격 존속이 빈손보다 낫다).
function MissileSalvo:block_rifle_fire(shooter_component)
    if shooter_component == nil
        or not self.ue:is_valid(shooter_component).ok
    then
        return false
    end
    local flag = self.ue:fname(SALVO_FIRE_FLAG)
    if not flag.ok then
        return false
    end
    local blocked = self.ue:method(
        shooter_component,
        "SetDisableShootFlag",
        nil,
        flag.value,
        true
    )
    if blocked.ok then
        self.fire_block = shooter_component
        return true
    end
    return false
end

-- 게임 자체의 부착 무기 숨김(이름 붙은 플래그). 액터 숨김만으로는 사격
-- 중인 소총을 게임 가시성 로직이 되살린다(0.6.16 실게임: 소환 직후
-- 소총 사격 도중 살보가 시작되면 소총·런처 동시 노출). 스톡 벌목·채광
-- 액션이 쓰는 프리미티브라 게임이 스스로 존중하며, 수납이 해제한다.
function MissileSalvo:hide_attached_rifle(shooter_component)
    if shooter_component == nil
        or not self.ue:is_valid(shooter_component).ok
    then
        return false
    end
    local flag = self.ue:fname(SALVO_FIRE_FLAG)
    if not flag.ok then
        return false
    end
    local hidden = self.ue:method(
        shooter_component,
        "SetHiddenAttachWeapon",
        nil,
        flag.value,
        true
    )
    if hidden.ok then
        self.attach_hide = shooter_component
        return true
    end
    return false
end

function MissileSalvo:release_attached_rifle_hide()
    local shooter_component = self.attach_hide
    if shooter_component == nil then
        return false
    end
    if not self.ue:is_valid(shooter_component).ok then
        self.attach_hide = nil
        return false
    end
    local flag = self.ue:fname(SALVO_FIRE_FLAG)
    if not flag.ok then
        return false
    end
    local released = self.ue:method(
        shooter_component,
        "SetHiddenAttachWeapon",
        nil,
        flag.value,
        false
    )
    if released.ok then
        self.attach_hide = nil
        return true
    end
    -- 반사 실패는 소유를 유지해 observe 안전망이 재시도하게 한다.
    return false
end

function MissileSalvo:release_rifle_fire()
    local shooter_component = self.fire_block
    if shooter_component == nil then
        return false
    end
    if not self.ue:is_valid(shooter_component).ok then
        -- 컴포넌트가 사라지면 플래그도 함께 사라진다. 잔무 없음.
        self.fire_block = nil
        return false
    end
    local flag = self.ue:fname(SALVO_FIRE_FLAG)
    if not flag.ok then
        return false
    end
    local released = self.ue:method(
        shooter_component,
        "SetDisableShootFlag",
        nil,
        flag.value,
        false
    )
    if released.ok then
        self.fire_block = nil
        return true
    end
    -- 일시적 반사 실패는 소유를 유지해 observe 안전망이 재시도하게 한다.
    -- 종전에는 실패해도 참조를 버려 플래그가 영구히 남을 수 있었다.
    self.root.missile_salvo.rifle_release_failures =
        (self.root.missile_salvo.rifle_release_failures or 0) + 1
    return false
end

-- 살보 시작: 런처 시각 컴포넌트를 소총 손 소켓에 붙이고, 소총은
-- 시각적으로만 숨긴다. 런처가 완전히 들리기 전에는 소총을 절대 숨기지
-- 않는다 (빈손 방지 fail-closed). 전 단계가 22:22 빌드에서 세션 내내
-- 크래시 없이 돌던 프리미티브(AddComponentByClass + SetSkeletalMeshAsset
-- + 소켓 부착)만 쓴다.
function MissileSalvo:draw_launcher(record)
    if self.launcher_actor ~= nil
        and self.ue:is_valid(self.launcher_actor).ok
    then
        return self.launcher_actor
    end
    self.launcher_actor = nil
    local zoe = record.zoe_actor
    self.logger:emit("INFO", "missile_launcher_draw_started", {
        serial = record.serial,
    })
    local mesh_asset = self:load_render_asset(LAUNCHER_MESH_ASSET)
    local material = self:load_render_asset(LAUNCHER_MATERIAL_ASSET)
    local component_class = self.ue:static_find(
        SKELETAL_MESH_COMPONENT_CLASS
    )
    if mesh_asset == nil or not component_class.ok then
        self.logger:emit("WARN", "missile_launcher_draw_unavailable", {
            component_class = component_class.ok,
            mesh_asset = mesh_asset ~= nil,
        })
        return nil
    end
    local created = self.ue:method_object(
        zoe,
        "AddComponentByClass",
        component_class.value,
        false,
        {
            Rotation = { X = 0.0, Y = 0.0, Z = 0.0, W = 1.0 },
            Translation = { X = 0.0, Y = 0.0, Z = 0.0 },
            Scale3D = { X = 1.0, Y = 1.0, Z = 1.0 },
        },
        false
    )
    if not created.ok then
        self.logger:result("WARN", "missile_launcher_create_failed", created)
        return nil
    end
    local launcher = created.value
    local configured = pcall(function()
        launcher:SetSkeletalMeshAsset(mesh_asset)
        launcher:SetCollisionEnabled(0)
        launcher:SetGenerateOverlapEvents(false)
    end)
    if not configured then
        pcall(function() launcher:K2_DestroyComponent(launcher) end)
        self.logger:emit("WARN", "missile_launcher_configure_failed", {})
        return nil
    end
    if material ~= nil then
        pcall(function()
            launcher:SetMaterial(0, material)
        end)
    end

    local rifle, socket_name, shooter_component =
        self:read_rifle_and_socket(zoe)
    local attach_socket_label = "rifle_socket"
    local attached = false
    local main_mesh = self.ue:method_object(zoe, "GetMainMesh")
    if main_mesh.ok and socket_name ~= nil then
        pcall(function()
            attached = launcher:K2_AttachToComponent(
                main_mesh.value,
                socket_name,
                2,
                2,
                2,
                false
            ) ~= false
        end)
    end
    if not attached then
        pcall(function() launcher:K2_DestroyComponent(launcher) end)
        self.logger:emit("WARN", "missile_launcher_attach_failed", {
            socket_available = socket_name ~= nil,
        })
        return nil
    end
    -- 그립 정렬 오프셋(소켓 공간). 소총과 런처 모두 그립=메시 원점
    -- 규격이라(2026-08-20 스켈레톤 실측) 기본은 0 이고, 홀드 자세에서
    -- 메시가 손과 어긋날 때만 이 노브로 소켓 좌표계에서 보정한다.
    -- 소켓 자식이므로 손을 매 프레임 따라간다 - 월드 좌표 보정은 금지.
    pcall(function()
        launcher:K2_SetRelativeTransform(
            {
                Rotation = { X = 0.0, Y = 0.0, Z = 0.0, W = 1.0 },
                Translation = {
                    X = LAUNCHER_GRIP_OFFSET_X,
                    Y = 0.0,
                    Z = LAUNCHER_GRIP_OFFSET_Z,
                },
                Scale3D = { X = 1.0, Y = 1.0, Z = 1.0 },
            },
            false,
            {},
            true
        )
    end)
    -- 홀스터 단계: 런처는 숨긴 채 준비만 하고, 소총을 먼저 치운다.
    -- 등장은 reveal 콜백이 맡는다.
    pcall(function()
        launcher:SetHiddenInGame(true, false)
        launcher:SetVisibility(false, false)
    end)

    -- 런처 준비가 끝난 뒤에만 소총을 숨긴다 (빈손 방지 fail-closed).
    if rifle ~= nil then
        local hidden = self.ue:method(rifle, "SetActorHiddenInGame", nil, true)
        if hidden.ok then
            self.hidden_rifle = rifle
        end
    end
    -- 직렬화: 런처를 든 동안에는 소총이 쏘지 않는다.
    local fire_blocked = self:block_rifle_fire(shooter_component)
    -- 게임 자체의 부착 무기 숨김 플래그도 함께 건다(사격 중 재노출 방어).
    local attach_hidden = self:hide_attached_rifle(shooter_component)
    -- 보호 창: 슈퍼아머 + 피해 50% (회피는 이 창을 보고 스스로 양보).
    self:acquire_protection(zoe)
    self.launcher_actor = launcher
    self.logger:emit("INFO", "missile_launcher_drawn", {
        attach_hidden = attach_hidden,
        attach_socket = attach_socket_label,
        attached = attached,
        fire_blocked = fire_blocked,
        rifle_hidden = self.hidden_rifle ~= nil,
        serial = record.serial,
    })
    return launcher
end

-- 런처의 위치·방향은 손 소켓 부착과 홀드 몽타주 자세가 전담한다.
-- 컴포넌트에 대한 월드 공간 배치·회전 쓰기는 자세의 주인과 싸우던
-- 경로라 삭제됐고, 릴리스 게이트가 재발을 금지한다. 발사 원점은
-- 런처 메시의 총구 소켓에서 읽는다.

-- 클론 몽타주는 아무도 선로드하지 않으므로 load_asset 이 필수다.
-- load_asset 은 패키지 경로, static_find 는 객체 경로를 받는다
-- (ensure_explosion_class 와 동일 패턴 - 객체 경로를 load_asset 에
-- 넘기면 로드가 실패해 몽타주가 조용히 빠진다: 2026-08-20 06:54 빌드
-- 실게임에서 fire_animation=false x16 으로 확인된 결함).
function MissileSalvo:ensure_montage(cache_field, package_path, object_path)
    local cached = self[cache_field]
    if cached ~= nil and self.ue:is_valid(cached).ok then
        return cached
    end
    self[cache_field] = nil
    local found = self.ue:static_find(object_path)
    if not found.ok then
        -- pak 동봉 자산의 검증 로더(헬기 핑크 텍스처와 동일 경로).
        local asset_name = object_path:match("%.([^%.]+)$")
        if asset_name ~= nil then
            local packaged = self.ue:load_packaged_object(
                package_path,
                asset_name
            )
            if packaged.ok and self.ue:is_valid(packaged.value).ok then
                self[cache_field] = packaged.value
                return self[cache_field]
            end
        end
        if type(self.ue.load_asset) == "function" then
            self.ue:load_asset(package_path)
        end
        found = self.ue:static_find(object_path)
    end
    if found.ok then
        self[cache_field] = found.value
    elseif not self.montage_load_failure_logged then
        self.montage_load_failure_logged = true
        self.logger:emit("WARN", "missile_montage_asset_unavailable", {
            object_path = object_path,
        })
    end
    return self[cache_field]
end

-- 조이 자신의 애님 인스턴스에 스톡 몽타주를 재생한다. 읽기 + 자기
-- 몸의 애니메이션 재생뿐이며, 무기·액션·회전 상태에는 손대지 않는다.
-- stop_all 은 재생 규칙의 핵심이다: 자세를 새로 시작하는 몽타주(draw·
-- stow)만 true, 홀드 위에 겹치는 것(hold·fire)은 false - stop-all 재생이
-- 홀드를 밟으면 팔이 유휴 자세로 떨어진다(0.6.10 허리 들림의 원인).
-- 반환: (재생 성공, 재생 길이). 길이 0 은 슬롯 부재·비호환으로 재생이
-- 실제로 시작되지 않았다는 뜻이라, 리플렉션 성공만으로는 보이지 않던
-- 자세 실패를 드러낸다(라벨당 1회 missile_montage_length 로 판정).
function MissileSalvo:play_zoe_montage(
    zoe_actor,
    montage,
    label,
    stop_all,
    rate,
    start_position
)
    if zoe_actor == nil or montage == nil then
        return false, nil
    end
    local mesh = self.ue:method_object(zoe_actor, "GetMainMesh")
    if not mesh.ok then
        return false, nil
    end
    local anim = self.ue:method_object(mesh.value, "GetAnimInstance")
    if not anim.ok then
        return false, nil
    end
    local played = self.ue:method(
        anim.value,
        "Montage_Play",
        nil,
        montage,
        rate or 1.0,
        0,
        start_position or 0.0,
        stop_all == true
    )
    if not played.ok and not self.montage_failure_logged then
        self.montage_failure_logged = true
        self.logger:result("WARN", "missile_montage_play_failed", played, {
            montage = label,
        })
    end
    local length = played.ok and tonumber(unwrap(played.value)) or nil
    if played.ok and self.montage_length_logged[label] == nil then
        self.montage_length_logged[label] = true
        local level = (length == nil or length <= 0.0) and "WARN" or "INFO"
        self.logger:emit(level, "missile_montage_length", {
            length = length == nil and "unreadable" or length,
            montage = label,
            stop_all = stop_all == true,
        })
    end
    return played.ok, length
end

-- 가산 반동. 홀드(DefaultGroup)와 다른 그룹(AdditiveGroup)이라 홀드를
-- 밟지 않고 위에 겹친다 - 멀티플레이 3인칭에서 다른 플레이어의 런처
-- 발사가 보이는 바로 그 조합의 반동 성분이다.
function MissileSalvo:play_fire_animation(zoe_actor)
    return self:play_zoe_montage(
        zoe_actor,
        self:ensure_montage(
            "fire_montage",
            FIRE_MONTAGE_ASSET,
            FIRE_MONTAGE_OBJECT
        ),
        "fire_heavy_weapon",
        false
    )
end

-- 해밀턴 쿼터니언 곱. 몸 반동의 "부모 공간 피치 선곱"에 쓴다.
local function quat_mul(a, b)
    return {
        X = a.W * b.X + a.X * b.W + a.Y * b.Z - a.Z * b.Y,
        Y = a.W * b.Y - a.X * b.Z + a.Y * b.W + a.Z * b.X,
        Z = a.W * b.Z + a.X * b.Y - a.Y * b.X + a.Z * b.W,
        W = a.W * b.W - a.X * b.X - a.Y * b.Y - a.Z * b.Z,
    }
end

-- 부모(액터) 공간 Y축 피치 쿼터니언. 양의 피치 = 상체가 뒤로 기움.
local function pitch_quat(degrees)
    local half = math.rad(degrees) * 0.5
    return { X = 0.0, Y = math.sin(half), Z = 0.0, W = math.cos(half) }
end

-- 그립 상대 변환(소켓 공간). 부착 기본값과 반동 킥이 공유한다.
function MissileSalvo:apply_grip_transform(x_offset, z_offset, quat_y, quat_w)
    local launcher = self.launcher_actor
    if launcher == nil or not self.ue:is_valid(launcher).ok then
        return false
    end
    local applied = pcall(function()
        launcher:K2_SetRelativeTransform(
            {
                Rotation = {
                    X = 0.0,
                    Y = quat_y or 0.0,
                    Z = 0.0,
                    W = quat_w or 1.0,
                },
                Translation = {
                    X = LAUNCHER_GRIP_OFFSET_X + (x_offset or 0.0),
                    Y = 0.0,
                    Z = LAUNCHER_GRIP_OFFSET_Z + (z_offset or 0.0),
                },
                Scale3D = { X = 1.0, Y = 1.0, Z = 1.0 },
            },
            false,
            {},
            true
        )
    end)
    return applied
end

-- 몸 젖힘 적용/복원. 원본 자세는 protection lease 가 보존한다.
function MissileSalvo:apply_body_recoil(kicked)
    local p = self.protection
    if p == nil or p.mesh == nil or p.mesh_pose == nil
        or not self.ue:is_valid(p.mesh).ok
    then
        return false
    end
    local pose = p.mesh_pose
    local rotation = pose.rotation
    local translation = pose.translation
    if kicked then
        rotation = quat_mul(pitch_quat(BODY_RECOIL_PITCH_DEG), pose.rotation)
        translation = {
            X = pose.translation.X - BODY_RECOIL_BACK,
            Y = pose.translation.Y,
            Z = pose.translation.Z,
        }
    end
    local applied = pcall(function()
        p.mesh:K2_SetRelativeTransform(
            {
                Rotation = rotation,
                Translation = translation,
                Scale3D = pose.scale,
            },
            false,
            {},
            true
        )
    end)
    return applied
end

-- 발사 반동 킥: 몸이 뒤로 젖혀지고(주 채널) 발사관이 함께 밀렸다가
-- 한 박자 뒤 동시에 되돌아온다.
function MissileSalvo:kick_launcher_recoil(record)
    local body_kicked = self:apply_body_recoil(true)
    local tube_kicked = self:apply_grip_transform(
        RECOIL_KICK_X,
        RECOIL_KICK_Z,
        RECOIL_KICK_QUAT_Y,
        RECOIL_KICK_QUAT_W
    )
    if not body_kicked and not tube_kicked then
        return false
    end
    if self.root.actions ~= nil
        and type(self.root.actions.schedule) == "function"
    then
        self.root.actions:cancel(RECOIL_KEY, "missile_salvo_recoil")
        local scheduled = self.root.actions:schedule(
            RECOIL_KEY,
            RECOIL_RESET_MS,
            record.token,
            function()
                self:apply_body_recoil(false)
                self:apply_grip_transform(0.0, 0.0)
                return Result.ok(
                    true,
                    "missile_recoil_reset",
                    "missile_salvo_recoil"
                )
            end
        )
        if scheduled.ok then
            return body_kicked
        end
    end
    self:apply_body_recoil(false)
    self:apply_grip_transform(0.0, 0.0)
    return false
end

-- 총구 연막: 런처 BP 가 참조하는 스톡 나이아가라를 발사구 위치에
-- 스폰한다. 발사감의 주 성분(멀티 3인칭에서도 이것이 "발사"를 만든다).
function MissileSalvo:spawn_muzzle_smoke(record)
    local system = self:load_render_asset(MUZZLE_SMOKE_OBJECT)
    if system == nil then
        return false
    end
    local library = self.ue:static_find(NIAGARA_LIBRARY_CDO)
    if not library.ok then
        return false
    end
    local muzzle = self:muzzle_location(record)
    if muzzle == nil then
        return false
    end
    local spawned = self.ue:method(
        library.value,
        "SpawnSystemAtLocation",
        nil,
        record.zoe_actor,
        system,
        { X = muzzle.X, Y = muzzle.Y, Z = muzzle.Z },
        { Pitch = 0.0, Yaw = 0.0, Roll = 0.0 },
        { X = 1.0, Y = 1.0, Z = 1.0 },
        true,
        true,
        0,
        true
    )
    return spawned.ok
end

function MissileSalvo:play_draw_animation(zoe_actor)
    return self:play_zoe_montage(
        zoe_actor,
        self:ensure_montage(
            "draw_montage",
            DRAW_MONTAGE_ASSET,
            DRAW_MONTAGE_OBJECT
        ),
        "draw_missile_launcher",
        true
    )
end

function MissileSalvo:play_stow_animation(zoe_actor)
    return self:play_zoe_montage(
        zoe_actor,
        self:ensure_montage(
            "stow_montage",
            STOW_MONTAGE_ASSET,
            STOW_MONTAGE_OBJECT
        ),
        "stow_draw_rifle",
        true
    )
end

function MissileSalvo:play_hold_animation(zoe_actor)
    -- 전신 홀드(다리 벌린 지지 자세 포함)를 먼저 시도하고, 슬롯이 죽어
    -- 있으면(길이 0) 상체 홀드로 폴백한다. 실제로 재생된 몽타주를
    -- 기억해 재확인·정지가 같은 대상을 본다.
    local full = self:ensure_montage(
        "hold_full_montage",
        HOLD_FULL_MONTAGE_ASSET,
        HOLD_FULL_MONTAGE_OBJECT
    )
    if full ~= nil then
        local full_played, full_length = self:play_zoe_montage(
            zoe_actor,
            full,
            "hold_missile_launcher_full",
            false
        )
        if full_played and full_length ~= nil and full_length > 0.0 then
            self.hold_active_montage = full
            return full_played, full_length
        end
    end
    local played, length = self:play_zoe_montage(
        zoe_actor,
        self:ensure_montage(
            "hold_montage",
            HOLD_MONTAGE_ASSET,
            HOLD_MONTAGE_OBJECT
        ),
        "hold_missile_launcher",
        false
    )
    if played then
        self.hold_active_montage = self.hold_montage
    end
    return played, length
end

-- 루프 홀드를 명시적으로 끝낸다. 정상 완료는 수납 직전 0.1초 블렌드로
-- 잘라 하체 로코모션을 즉시 되찾고(전신 홀드 잔존이 소총 복귀 후
-- "잠깐 미끄러짐"을 만들었다 - 0.6.14 실게임 판정), 취소 계열은 기본
-- 블렌드로 끝낸다.
function MissileSalvo:stop_hold_pose(zoe_actor, blend_seconds)
    local montage = self.hold_active_montage
    if montage == nil or zoe_actor == nil
        or not self.ue:is_valid(zoe_actor).ok
    then
        return false
    end
    local mesh = self.ue:method_object(zoe_actor, "GetMainMesh")
    if not mesh.ok then
        return false
    end
    local anim = self.ue:method_object(mesh.value, "GetAnimInstance")
    if not anim.ok then
        return false
    end
    local stopped = self.ue:method(
        anim.value,
        "Montage_Stop",
        nil,
        blend_seconds or 0.25,
        montage
    )
    return stopped.ok
end

-- 소총 숨김 재시도: 소환 직후 무장에서는 소총 액터가 draw 시점에 아직
-- 스폰되지 않았을 수 있다(0.6.15 실게임: 첫 살보에 소총·런처 동시
-- 노출). 등장·첫 발 시점에 재확인해 늦게 온 소총을 마저 숨기고 사격
-- 잠금도 마저 건다.
function MissileSalvo:ensure_rifle_hidden(zoe)
    if self.hidden_rifle ~= nil and self.attach_hide ~= nil then
        return true
    end
    local rifle, _, shooter_component = self:read_rifle_and_socket(zoe)
    if self.attach_hide == nil then
        self:hide_attached_rifle(shooter_component)
    end
    if rifle == nil then
        return false
    end
    if self.hidden_rifle == nil then
        local hidden = self.ue:method(
            rifle,
            "SetActorHiddenInGame",
            nil,
            true
        )
        if hidden.ok then
            self.hidden_rifle = rifle
        end
    end
    if self.fire_block == nil then
        self:block_rifle_fire(shooter_component)
    end
    return self.hidden_rifle ~= nil
end

-- 홀스터 다음 박자: 숨겨 두었던 런처를 드러낸다.
function MissileSalvo:reveal_launcher(record)
    if self.record ~= record or self.active ~= true then
        return Result.ok(
            false,
            "missile_launcher_reveal_stale",
            "missile_salvo_reveal"
        )
    end
    local launcher = self.launcher_actor
    if launcher == nil or not self.ue:is_valid(launcher).ok then
        return Result.ok(
            false,
            "missile_launcher_reveal_missing",
            "missile_salvo_reveal"
        )
    end
    local revealed = pcall(function()
        launcher:SetHiddenInGame(false, false)
        launcher:SetVisibility(true, false)
    end)
    -- 정지 lease 를 등장 시점으로 앞당긴다. 첫 발(1.05s)까지 걸어다니면
    -- 전신 견착 자세 위에서 다리가 미끄러져 보인다(0.6.14 실게임 판정).
    -- 이 콜백은 예약 경로라 훅 안 AI 조작 금지 규칙과 충돌하지 않고,
    -- 실패하면 첫 발 직전 획득이 폴백으로 남는다.
    if self.protection ~= nil and self.protection.stillness == nil then
        local movement = self.ue:method_object(
            record.zoe_actor,
            "GetCharacterMovement"
        )
        local lease, lease_reason = SalvoStillness.acquire(
            self.ue,
            record.zoe_actor,
            movement.ok and movement.value or nil
        )
        self.protection.stillness = lease
        self.logger:emit("INFO", "missile_salvo_hold_still", {
            acquired = lease ~= nil,
            at = "reveal",
            reason = lease_reason,
            serial = record.serial,
        })
    end
    -- 늦게 스폰된 소총이 있으면 등장과 함께 마저 숨긴다(스폰 경합 방어).
    self:ensure_rifle_hidden(record.zoe_actor)
    -- 꺼내는 순간 그녀의 스톡 "미사일런처 꺼내기" 몽타주를 재생한다.
    -- 위치는 손 소켓 부착이 책임진다 - 별도 배치는 없다.
    local draw_played, draw_length = self:play_draw_animation(record.zoe_actor)
    self.logger:emit("INFO", "missile_launcher_revealed", {
        draw_animation = draw_played,
        draw_animation_length = draw_length == nil
            and "unreadable" or draw_length,
        revealed = revealed,
        serial = record.serial,
    })
    return Result.ok(true, "missile_launcher_revealed", "missile_salvo_reveal")
end

-- 회피 서비스가 양보 판정에 쓰는 창. 무장부터 지연 수납까지 참이다.
function MissileSalvo:is_protection_window()
    return self.record ~= nil
        or self.hidden_rifle ~= nil
        or self.fire_block ~= nil
        or self.attach_hide ~= nil
        or self.protection ~= nil
end

function MissileSalvo:zoe_component(zoe, class_path)
    local class = self.ue:static_find(class_path)
    if not class.ok then
        return nil
    end
    local component = self.ue:method_object(
        zoe,
        "GetComponentByClass",
        class.value
    )
    return component.ok and component.value or nil
end

-- 살보 보호 창 획득: 헬기 탑승이 세션 검증한 리스와 동일한 4종 + 피해율.
-- 각 항목은 원상을 기록하고 소유 여부를 추적한다. 실패해도 살보는
-- 계속되며(fail-open), stow 가 소유 항목만 되돌린다.
function MissileSalvo:acquire_protection(zoe)
    if self.protection ~= nil then
        return
    end
    local p = { flag = nil }
    local flag = self.ue:fname(SALVO_FIRE_FLAG)
    if flag.ok then
        p.flag = flag.value
    end
    local movement = self.ue:method_object(zoe, "GetCharacterMovement")
    local movement_object = movement.ok and movement.value or nil
    if movement_object == nil then
        local read = self.ue:member(zoe, "CharacterMovement", non_nil)
        local value = read.ok and unwrap(read.value) or nil
        if value ~= nil and self.ue:is_valid(value).ok then
            movement_object = value
        end
    end
    if movement_object ~= nil and p.flag ~= nil then
        local blow = self.ue:method(
            movement_object,
            "SetBlowVelocityDisableFlag",
            nil,
            p.flag,
            true
        )
        local lean = self.ue:method(
            movement_object,
            "SetLeanBackDisableFlag",
            nil,
            p.flag,
            true
        )
        p.movement = movement_object
        p.blow_owned = blow.ok
        p.lean_owned = lean.ok
    end
    -- 살보 창 정지 lease 는 여기서 획득하지 않는다. 이 획득 경로는
    -- AttackForEnemy pre 훅 안에서 동기 실행될 수 있어, AI 컴포넌트
    -- 조작이 그 컨트롤러 자신의 호출 스택과 겹친다. lease 는 첫 발사
    -- 직전(예약 경로)의 fire_next_shot 이 획득하고, 복구는
    -- release_protection 이 다른 해제보다 먼저 수행한다.
    local reaction = self:zoe_component(zoe, DAMAGE_REACTION_COMPONENT_CLASS)
    if reaction ~= nil then
        pcall(function()
            local current = unwrap(reaction.DisableLargeDown)
            if type(current) == "boolean" then
                p.large_down_original = current
                if current ~= true then
                    reaction.DisableLargeDown = true
                    p.large_down_owned =
                        unwrap(reaction.DisableLargeDown) == true
                    p.reaction = reaction
                end
            end
        end)
    end
    pcall(function()
        local controller = unwrap(zoe:GetController())
        if controller == nil then
            return
        end
        local ai_class = self.ue:static_find(
            AI_DAMAGE_REACTION_COMPONENT_CLASS
        )
        if not ai_class.ok then
            return
        end
        local ai_read = self.ue:method_object(
            controller,
            "GetComponentByClass",
            ai_class.value
        )
        if not ai_read.ok then
            return
        end
        local ai_reaction = ai_read.value
        local current = unwrap(ai_reaction.IsIgnoreDamageRolling)
        if type(current) == "boolean" then
            p.ignore_rolling_original = current
            if current ~= true then
                ai_reaction.IsIgnoreDamageRolling = true
                p.ignore_rolling_owned =
                    unwrap(ai_reaction.IsIgnoreDamageRolling) == true
                p.ai_reaction = ai_reaction
            else
                -- 이미 true 인데 헬기 리스도 없다면 고아 값이다. 소유권을
                -- 회수해 이번 해제가 false 로 되돌리게 한다.
                local heli = self.root.helicopter_service
                local heli_owns = heli ~= nil
                    and type(heli.mounted_damage_reaction_lease) == "table"
                if not heli_owns then
                    p.ignore_rolling_original = false
                    p.ignore_rolling_owned = true
                    p.ai_reaction = ai_reaction
                end
            end
        end
    end)
    local parameter = nil
    local parameter_read = self.ue:method_object(
        zoe,
        "GetCharacterParameterComponent"
    )
    if parameter_read.ok then
        parameter = parameter_read.value
    else
        parameter = self:zoe_component(zoe, PARAMETER_COMPONENT_CLASS)
    end
    if parameter ~= nil then
        pcall(function()
            local current = unwrap(
                parameter.AdditionalEnemyReceiveDamageRate
            )
            if type(current) == "number" then
                p.damage_rate_original = current
                parameter.AdditionalEnemyReceiveDamageRate =
                    SALVO_DAMAGE_RATE
                local verified = unwrap(
                    parameter.AdditionalEnemyReceiveDamageRate
                )
                p.damage_rate_owned = verified == SALVO_DAMAGE_RATE
                p.parameter = parameter
            end
        end)
    end
    -- 몸 반동 lease: 메시 상대 트랜스폼 원본(쿼터니언 직접 판독 -
    -- 회전자 변환 규약 리스크 없음)을 보존한다. 반동 킥이 이 원본에
    -- 액터 공간 피치를 선곱해 "뒤로 젖힘"을 만들고, 복원은 항상 이
    -- 원본으로 돌아온다(protection 4개 해제 경로 공유).
    pcall(function()
        local mesh = self.ue:method_object(zoe, "GetMainMesh")
        if not mesh.ok then
            return
        end
        local transform = self.ue:method(
            mesh.value,
            "GetRelativeTransform",
            nil
        )
        if not transform.ok or transform.value == nil then
            return
        end
        local value = unwrap(transform.value)
        local read_ok, pose = pcall(function()
            return {
                rotation = {
                    X = value.Rotation.X,
                    Y = value.Rotation.Y,
                    Z = value.Rotation.Z,
                    W = value.Rotation.W,
                },
                translation = {
                    X = value.Translation.X,
                    Y = value.Translation.Y,
                    Z = value.Translation.Z,
                },
                scale = {
                    X = value.Scale3D.X,
                    Y = value.Scale3D.Y,
                    Z = value.Scale3D.Z,
                },
            }
        end)
        if read_ok then
            p.mesh = mesh.value
            p.mesh_pose = pose
        end
    end)
    self.protection = p
    self.logger:emit("INFO", "missile_salvo_protection_acquired", {
        blow_disabled = p.blow_owned == true,
        damage_rate = p.damage_rate_owned == true
            and SALVO_DAMAGE_RATE or "unchanged",
        ignore_rolling = p.ignore_rolling_original == true
            or p.ignore_rolling_owned == true,
        large_down_disabled = p.large_down_original == true
            or p.large_down_owned == true,
        lean_disabled = p.lean_owned == true,
    })
end

function MissileSalvo:release_protection()
    local p = self.protection
    self.protection = nil
    if p == nil then
        return
    end
    -- 정지 lease 를 가장 먼저 복구해 스톡 AI 가 나머지 해제와 함께
    -- 즉시 소유권을 되찾게 한다. 복구 검증·수리 규칙은 stillness 모듈이
    -- 소유한다(2026-08-20 실측: protection_released 가 찍히고도 +3초
    -- probe 에서 tick=false, 동결된 대시/스턴 = "벌벌 떨며 정지").
    -- 헬기 세션이 소유한 정지는 존중한다.
    local helicopter_owned =
        type(self.root.is_helicopter_session_active) == "function"
        and self.root:is_helicopter_session_active() == true
    local stillness_restored, stillness_repaired =
        SalvoStillness.release_and_repair(
            self.ue,
            p.stillness,
            self.root.missile_salvo_actor,
            helicopter_owned
        )
    if p.movement ~= nil and p.flag ~= nil
        and self.ue:is_valid(p.movement).ok
    then
        if p.blow_owned then
            self.ue:method(
                p.movement,
                "SetBlowVelocityDisableFlag",
                nil,
                p.flag,
                false
            )
        end
        if p.lean_owned then
            self.ue:method(
                p.movement,
                "SetLeanBackDisableFlag",
                nil,
                p.flag,
                false
            )
        end
    end
    if p.large_down_owned and p.reaction ~= nil
        and self.ue:is_valid(p.reaction).ok
    then
        pcall(function()
            p.reaction.DisableLargeDown = p.large_down_original
        end)
    end
    if p.ignore_rolling_owned and p.ai_reaction ~= nil
        and self.ue:is_valid(p.ai_reaction).ok
    then
        pcall(function()
            p.ai_reaction.IsIgnoreDamageRolling =
                p.ignore_rolling_original
        end)
    end
    if p.damage_rate_owned and p.parameter ~= nil
        and self.ue:is_valid(p.parameter).ok
    then
        pcall(function()
            p.parameter.AdditionalEnemyReceiveDamageRate =
                p.damage_rate_original
        end)
    end
    -- 몸 반동 원상 복원: 창이 어떤 경로로 닫혀도 메시는 원본으로.
    if p.mesh ~= nil and p.mesh_pose ~= nil
        and self.ue:is_valid(p.mesh).ok
    then
        pcall(function()
            p.mesh:K2_SetRelativeTransform(
                {
                    Rotation = p.mesh_pose.rotation,
                    Translation = p.mesh_pose.translation,
                    Scale3D = p.mesh_pose.scale,
                },
                false,
                {},
                true
            )
        end)
    end
    self.logger:emit("INFO", "missile_salvo_protection_released", {
        stillness_repaired = stillness_repaired,
        stillness_restored = stillness_restored,
    })
end

-- 살보 종료 +3초 소총 상태 프로브. "런처 뒤 소총 못 쏨"이 간헐 재현될
-- 때의 실제 상태(무기·현재 액션·AI 틱·잔존 사격 잠금)를 한 줄로 남겨
-- 기전을 특정한다. 2026-08-20 18회 살보 세션은 해제 18/18 정상이라
-- 플래그 고착 단독으로는 설명되지 않았다.
function MissileSalvo:schedule_post_release_probe()
    if self.root.actions == nil
        or type(self.root.actions.schedule) ~= "function"
    then
        return
    end
    local serial = self.root.missile_salvo.salvo_serial
    local token = self.root:make_actor_token(self.root:next_action_id())
    self.root.actions:schedule(
        POST_RELEASE_PROBE_KEY,
        POST_RELEASE_PROBE_DELAY_MS,
        token,
        function()
            return self:emit_post_release_probe(serial)
        end
    )
end

function MissileSalvo:emit_post_release_probe(serial)
    local zoe = self.root.missile_salvo_actor
    if zoe == nil or not self.ue:is_valid(zoe).ok then
        return Result.ok(false, "probe_actor_missing", "missile_salvo_probe")
    end
    local snapshot = self:weapon_invariant_snapshot(zoe)
    -- 탄창 의미론 프로브: 전 표본에서 잔탄 0 이 찍혔다(0.6.10). 최대
    -- 탄창이 0 이면 NPC 무기에서 잔탄 읽기가 무의미하다는 뜻이고, 0 보다
    -- 큰데 잔탄이 0 이면 진짜로 말라 있다는 뜻이다 - 다음 세션이 판정.
    local magazine_size = "unreadable"
    local inventory_bullets = "unreadable"
    local shooter_is_shooting = "unreadable"
    -- 이동속도 프로브: "느려진 기분" 보고(0.6.14)의 실측. 우리 lease 는
    -- 속도를 건드리지 않으므로 값이 기준과 다르면 외부 원인이다.
    local max_walk_speed = "unreadable"
    local speed_probe_route = "movement_unavailable"
    pcall(function()
        local movement = self.ue:method_object(zoe, "GetCharacterMovement")
        local movement_object = movement.ok and movement.value or nil
        if movement_object == nil then
            local member_read = self.ue:member(
                zoe,
                "CharacterMovement",
                non_nil
            )
            movement_object = member_read.ok
                and unwrap(member_read.value) or nil
        end
        if movement_object == nil then
            return
        end
        speed_probe_route = "member_max_walk_speed"
        local read = self.ue:member(movement_object, "MaxWalkSpeed", nil)
        local speed = read.ok and tonumber(unwrap(read.value)) or nil
        if speed == nil then
            speed_probe_route = "get_max_speed"
            local method_read = self.ue:method(
                movement_object,
                "GetMaxSpeed",
                nil
            )
            speed = method_read.ok
                and tonumber(unwrap(method_read.value)) or nil
        end
        if speed == nil then
            -- 최후 폴백: 순간 실속도. 최대 속도 판독이 전부 막히면
            -- 이 값의 표본이라도 "걷기 고착" 여부를 가른다.
            speed_probe_route = "velocity_magnitude"
            local velocity = self.ue:method(zoe, "GetVelocity", nil)
            if velocity.ok and velocity.value ~= nil then
                local ok, magnitude = pcall(function()
                    local v = velocity.value
                    return math.sqrt(v.X * v.X + v.Y * v.Y + v.Z * v.Z)
                end)
                if ok and tonumber(magnitude) ~= nil then
                    speed = magnitude
                end
            end
        end
        if speed ~= nil then
            max_walk_speed = speed
        end
    end)
    pcall(function()
        local component_class = self.ue:static_find(SHOOTER_COMPONENT_CLASS)
        if not component_class.ok then
            return
        end
        local shooter = self.ue:method_object(
            zoe,
            "GetComponentByClass",
            component_class.value
        )
        if not shooter.ok then
            return
        end
        -- 사격 사슬 분별: 창 종료 후 슈터가 실제 사격 상태에 들어갔는지.
        pcall(function()
            local shooting = unwrap(shooter.value.bIsShooting)
            if type(shooting) == "boolean" then
                shooter_is_shooting = shooting
            end
        end)
        local weapon = self.ue:method_object(shooter.value, "GetHasWeapon")
        if not weapon.ok then
            return
        end
        local size = self.ue:method(weapon.value, "GetMagazineSize", nil)
        if size.ok then
            magazine_size = tonumber(unwrap(size.value)) or "unreadable"
        end
        local inventory = self.ue:method(
            weapon.value,
            "GetInventoryBulletCount",
            nil
        )
        if inventory.ok then
            inventory_bullets =
                tonumber(unwrap(inventory.value)) or "unreadable"
        end
    end)
    local actions_tick = "unavailable"
    local current_action = "unavailable"
    pcall(function()
        local controller = unwrap(zoe:GetController())
        if controller == nil or not self.ue:is_valid(controller).ok then
            return
        end
        local read = self.ue:member(controller, "ActionsComp", non_nil)
        local comp = read.ok and unwrap(read.value) or nil
        if comp ~= nil and self.ue:is_valid(comp).ok then
            local enabled = unwrap(comp:IsComponentTickEnabled())
            if type(enabled) == "boolean" then
                actions_tick = enabled
            end
        end
        local ai_read = self.ue:method_object(
            controller,
            "GetAIActionComponent"
        )
        if not ai_read.ok then
            return
        end
        local action_read = self.ue:method_object(
            ai_read.value,
            "GetCurrentAction_BP"
        )
        if not action_read.ok then
            current_action = "empty"
            return
        end
        local named = pcall(function()
            current_action = tostring(
                action_read.value:GetClass():GetFullName()
            )
        end)
        if not named then
            current_action = "unreadable"
        end
    end)
    -- "조준만 하고 발사 체인 미시작" 상태(0.6.19 첫 살보 실측:
    -- Combat_Standard + tick 정상 + is_shooting=false - 재점화 1회로
    -- 안 풀린 사례)를 감지하면 그 자리에서 재점화를 1회 더 쏜다.
    local retry_nudged = false
    if actions_tick == true
        and shooter_is_shooting == false
        and type(current_action) == "string"
        and current_action:find("PalAIActionCombat", 1, true) ~= nil
    then
        local observer = self.root.native_target_observer
        if type(observer) == "table"
            and type(observer.nudge_native_engagement) == "function"
        then
            retry_nudged =
                observer:nudge_native_engagement("post_release_probe_retry")
        end
    end
    self.logger:emit("INFO", "missile_salvo_post_release_probe", {
        actions_tick_enabled = actions_tick,
        retry_nudged = retry_nudged,
        current_action = current_action,
        current_weapon_class = snapshot.current_weapon_class,
        current_weapon_magazine = snapshot.current_weapon_magazine,
        attach_hide_outstanding = self.attach_hide ~= nil,
        fire_block_outstanding = self.fire_block ~= nil,
        inventory_bullets = inventory_bullets,
        magazine_size = magazine_size,
        max_walk_speed = max_walk_speed,
        protection_outstanding = self.protection ~= nil,
        serial = serial,
        shooter_is_shooting = shooter_is_shooting,
        speed_probe_route = speed_probe_route,
    })
    return Result.ok(true, "probe_emitted", "missile_salvo_probe")
end

-- 살보 종료: 소총을 되보이고 런처 시각을 파괴한다. 어떤 종단 경로에서도
-- 소총이 숨은 채 남지 않도록 observe 의 안전망과 함께 이중으로 닫는다.
function MissileSalvo:stow_launcher(reason)
    if self.root.actions ~= nil
        and type(self.root.actions.cancel) == "function"
    then
        self.root.actions:cancel(REVEAL_KEY, "missile_launcher_stow")
        self.root.actions:cancel(AIM_SETTLE_KEY, "missile_launcher_stow")
        self.root.actions:cancel(RECOIL_KEY, "missile_launcher_stow")
        self.root.actions:cancel(STOW_KEY, "missile_launcher_stow")
        self.root.actions:cancel(RELEASE_KEY, "missile_launcher_stow")
        self.root.actions:cancel(
            POST_RELEASE_PROBE_KEY,
            "missile_launcher_stow"
        )
    end
    -- 정상 완료는 사격 잠금·보호 해제를 수납 몽타주 뒤로 미룬다.
    -- 그 외(취소·회수·헬기) 경로는 즉시 원상 복구한다.
    local deferred_release = reason ~= nil
        and string.find(reason, "salvo_completed", 1, true) ~= nil
        and self.root.actions ~= nil
        and type(self.root.actions.schedule) == "function"
    local fire_released = "deferred"
    if deferred_release then
        local token = self.root:make_actor_token(self.root:next_action_id())
        local scheduled = self.root.actions:schedule(
            RELEASE_KEY,
            STOW_RELEASE_DELAY_MS,
            token,
            function()
                local released = self:release_rifle_fire()
                self:release_protection()
                self.logger:emit("INFO", "missile_salvo_combat_released", {
                    fire_released = released,
                })
                self:schedule_post_release_probe()
                -- 창이 닫힌 직후 네이티브 사격 사슬을 재점화한다
                -- (검증된 2026-08-09 경로 - 관찰자 모듈이 소유).
                local observer = self.root.native_target_observer
                if type(observer) == "table"
                    and type(observer.nudge_native_engagement) == "function"
                then
                    observer:nudge_native_engagement("salvo_combat_released")
                end
                return Result.ok(
                    true,
                    "missile_salvo_combat_released",
                    "missile_salvo_stow"
                )
            end
        )
        deferred_release = scheduled.ok
    end
    if not deferred_release then
        fire_released = self:release_rifle_fire()
        self:release_protection()
        -- 프로브·재점화는 실제 살보 완료 뒤에만 남긴다. 정리·회수·헬기
        -- 경로의 즉시 해제가 새 예약을 만들면 teardown 위생이 깨진다.
        if reason ~= nil
            and string.find(reason, "salvo_completed", 1, true) ~= nil
        then
            self:schedule_post_release_probe()
            local observer = self.root.native_target_observer
            if type(observer) == "table"
                and type(observer.nudge_native_engagement) == "function"
            then
                observer:nudge_native_engagement("salvo_combat_released")
            end
        end
    end
    -- 정상 완료가 아니면 루프 홀드 자세를 즉시 끝낸다(정상 완료는 stow
    -- 몽타주의 stop-all 재생이 이어받는다).
    if reason == nil
        or string.find(reason, "salvo_completed", 1, true) == nil
    then
        self:stop_hold_pose(self.root.missile_salvo_actor)
    end
    -- 부착 무기 숨김 플래그를 먼저 풀어야 액터 재표시가 게임 로직과
    -- 싸우지 않는다.
    self:release_attached_rifle_hide()
    local rifle = self.hidden_rifle
    self.hidden_rifle = nil
    if rifle ~= nil and self.ue:is_valid(rifle).ok then
        self.ue:method(rifle, "SetActorHiddenInGame", nil, false)
    end
    local launcher = self.launcher_actor
    self.launcher_actor = nil
    local stow_animation = false
    local stow_length = nil
    if launcher ~= nil and self.ue:is_valid(launcher).ok then
        pcall(function() launcher:K2_DestroyComponent(launcher) end)
        -- 정상 완료에서만 소총을 다시 꺼내 드는 모션을 재생한다. 전신
        -- 홀드는 수납 직전 0.1초 블렌드로 먼저 끊어 하체 로코모션과
        -- 수납 모션(상체 슬롯)이 즉시 보이게 한다.
        if reason ~= nil
            and string.find(reason, "salvo_completed", 1, true) ~= nil
        then
            self:stop_hold_pose(self.root.missile_salvo_actor, 0.1)
            stow_animation, stow_length =
                self:play_stow_animation(self.root.missile_salvo_actor)
        end
        self.logger:emit("INFO", "missile_launcher_stowed", {
            fire_released = fire_released,
            reason = reason or "unspecified",
            stow_animation = stow_animation,
            stow_animation_length = stow_length == nil
                and "unreadable" or stow_length,
        })
    end
end

function MissileSalvo:target_aim_point(target)
    local location = self.ue:method(target, "K2_GetActorLocation", non_nil)
    if not location.ok or location.value == nil then
        return nil
    end
    local ok, point = pcall(function()
        return copy_vector(location.value)
    end)
    if not ok then
        return nil
    end
    point.Z = point.Z + TARGET_AIM_HEIGHT
    return point
end

function MissileSalvo:fallback_muzzle_location(zoe_actor)
    local mesh = self.ue:method_object(zoe_actor, "GetMainMesh")
    if mesh.ok then
        local socket_name = self.ue:fname(FALLBACK_MUZZLE_SOCKET)
        if socket_name.ok then
            local socket = self.ue:method(
                mesh.value,
                "GetSocketTransform",
                non_nil,
                socket_name.value,
                0
            )
            if socket.ok and socket.value ~= nil then
                local ok, translation = pcall(function()
                    return copy_vector(socket.value.Translation)
                end)
                if ok then
                    translation.Z = translation.Z + MUZZLE_UP_OFFSET
                    return translation
                end
            end
        end
    end
    local actor_location = self.ue:method(
        zoe_actor,
        "K2_GetActorLocation",
        non_nil
    )
    if not actor_location.ok or actor_location.value == nil then
        return nil
    end
    local ok, translation = pcall(function()
        return copy_vector(actor_location.value)
    end)
    if not ok then
        return nil
    end
    translation.Z = translation.Z + MUZZLE_UP_OFFSET
    return translation
end

function MissileSalvo:muzzle_location(record)
    local launcher = self:draw_launcher(record)
    if launcher ~= nil then
        local socket_name = self.ue:fname(LAUNCHER_MUZZLE_SOCKET)
        if socket_name.ok then
            local exists = self.ue:method(
                launcher,
                "DoesSocketExist",
                nil,
                socket_name.value
            )
            if exists.ok and unwrap(exists.value) == true then
                local socket = self.ue:method(
                    launcher,
                    "GetSocketTransform",
                    non_nil,
                    socket_name.value,
                    0
                )
                if socket.ok and socket.value ~= nil then
                    local ok, translation = pcall(function()
                        return copy_vector(socket.value.Translation)
                    end)
                    if ok then
                        return translation, "launcher_muzzle_socket"
                    end
                end
            end
        end
        local world = self.ue:method(
            launcher,
            "K2_GetComponentLocation",
            non_nil
        )
        if world.ok and world.value ~= nil then
            local ok, translation = pcall(function()
                return copy_vector(world.value)
            end)
            if ok then
                translation.Z = translation.Z + 20.0
                return translation, "launcher_component"
            end
        end
    end
    local fallback = self:fallback_muzzle_location(record.zoe_actor)
    if fallback ~= nil then
        return fallback, "zoe_spine_fallback"
    end
    return nil, "unavailable"
end

function MissileSalvo:muzzle_transform(record, target)
    local muzzle, muzzle_source = self:muzzle_location(record)
    if muzzle == nil then
        return nil
    end
    local aim_point = target ~= nil and self:target_aim_point(target) or nil
    local direction = nil
    if aim_point ~= nil then
        direction = normalized({
            X = aim_point.X - muzzle.X,
            Y = aim_point.Y - muzzle.Y,
            Z = aim_point.Z - muzzle.Z,
        })
    end
    if direction ~= nil then
        -- 표적 지향에 위쪽 성분을 소량 섞어 발사관에서 치솟는 연출을
        -- 만들되, 유도가 없어도 명중권을 벗어나지 않게 한다.
        direction = normalized({
            X = direction.X,
            Y = direction.Y,
            Z = direction.Z + LAUNCH_UP_BLEND,
        }) or direction
    end
    if direction == nil then
        local forward = { X = 1.0, Y = 0.0, Z = 0.0 }
        local forward_read = self.ue:method(
            record.zoe_actor,
            "GetActorForwardVector",
            non_nil
        )
        if forward_read.ok and forward_read.value ~= nil then
            local ok, vector = pcall(function()
                return copy_vector(forward_read.value)
            end)
            if ok then
                forward = vector
            end
        end
        direction = normalized({
            X = forward.X,
            Y = forward.Y,
            Z = 0.35,
        }) or { X = 0.0, Y = 0.0, Z = 1.0 }
    end
    -- 런처의 향은 홀드 자세(몸 기준 견착)와 첫 발의 몸 yaw 스냅이
    -- 결정한다. 컴포넌트 회전 쓰기는 자세와 싸우던 경로라 삭제됐다.
    if not self.launch_probe_logged then
        self.launch_probe_logged = true
        self.logger:emit("INFO", "missile_launch_probe", {
            direction_x = direction.X,
            direction_y = direction.Y,
            direction_z = direction.Z,
            muzzle_source = muzzle_source,
            muzzle_x = math.floor(muzzle.X + 0.5),
            muzzle_y = math.floor(muzzle.Y + 0.5),
            muzzle_z = math.floor(muzzle.Z + 0.5),
        })
    end
    local launch_location = {
        X = muzzle.X + direction.X * MUZZLE_CLEARANCE,
        Y = muzzle.Y + direction.Y * MUZZLE_CLEARANCE,
        Z = muzzle.Z + direction.Z * MUZZLE_CLEARANCE,
    }
    return direction_transform(launch_location, direction), direction
end

-- 스폰한 미사일의 초기 속도를 월드 공간에 직접 기록한다 - 스폰 회전
-- 규약과 무관하게 표적 방향으로 출발한다. 필드 집합은 헬기 보너스
-- 로켓이 세션 단위로 실증한 것(InitialSpeed/MaxSpeed/
-- bInitialVelocityInLocalSpace/Velocity)과 정확히 같다.
--
-- 표적 유도 심기(HomingTargetComponent 약참조 쓰기, PalCharacter 쓰기,
-- Activate 재호출)는 하지 않는다: 2026-08-19 23:14 크래시 덤프가 1발째
-- 유도 기록 0.3초 뒤 UE4SS 내부 0xFFFFFFFFFFFFFFFF 읽기 AV 를 보였고,
-- 그 세 쓰기는 이 저장소에서 유일하게 실증 전례가 없는 리플렉션이다.
-- 유도는 스톡 투사체 BP 의 자체 표적 획득(지상 교전에서 작동 확인)에
-- 맡기고, 초기 속도가 표적 지향이므로 유도가 없어도 명중권이다.
function MissileSalvo:missile_component(bullet, names)
    for _, name in ipairs(names) do
        local read = self.ue:member(bullet, name, non_nil)
        if read.ok then
            local value = unwrap(read.value)
            if value ~= nil and self.ue:is_valid(value).ok then
                return value
            end
        end
    end
    return nil
end

-- 풀에서 재사용된 미사일은 이전 은퇴 처리로 숨겨져 있을 수 있다.
-- 표시와 트레일만 되살린다. 충돌·폭발 상태에는 손대지 않는다.
function MissileSalvo:prepare_missile_flight(bullet)
    self.ue:method(bullet, "SetActorHiddenInGame", nil, false)
    local trail = self:missile_component(
        bullet,
        { "Niagara", "Niagara_GEN_VARIABLE" }
    )
    if trail ~= nil then
        pcall(function()
            trail:SetHiddenInGame(false, false)
            trail:Activate(true)
        end)
    end
end

-- 네이티브 착탄 무장은 시도하지 않는다. 이 투사체 계열의 상속
-- 프로퍼티(IsExploded/CollisionComp/ProjectileMovement)는 UE4SS 리플렉션
-- 경유 접근이 세 번 연속 AV 크래시를 냈다: 유도 쓰기(2026-08-19 23:14),
-- 복원 번들(23:45), 무장 읽기확인(2026-08-20 00:11 - launch_probe 직후
-- 사망). SCS 멤버(ProjectileComp/SphereComp/Niagara)의 메서드 호출과
-- Velocity 계열 필드만 안전하다. 기폭은 신관이 전담한다.
function MissileSalvo:apply_missile_launch(bullet, direction)
    local launch = { launch_speed = 0, velocity_set = false }
    self:prepare_missile_flight(bullet)
    if direction == nil then
        return launch
    end
    local movement = self.ue:member(bullet, "ProjectileComp", non_nil)
    local movement_object = movement.ok and unwrap(movement.value) or nil
    if movement_object ~= nil then
        pcall(function()
            local speed = MISSILE_LAUNCH_SPEED
            local stock_max = tonumber(movement_object.MaxSpeed) or 0.0
            if stock_max > 0.0 then
                speed = math.min(speed, stock_max)
            end
            movement_object.bInitialVelocityInLocalSpace = false
            movement_object.Velocity = {
                X = direction.X * speed,
                Y = direction.Y * speed,
                Z = direction.Z * speed,
            }
            launch.launch_speed = speed
            launch.velocity_set = true
        end)
        -- 풀에서 나온 이동 컴포넌트는 비활성일 수 있다. 헬기 보너스
        -- 로켓과 동일하게 속도 기록 후 재활성화한다.
        self.ue:method(movement_object, "Activate", nil, true)
    end
    return launch
end

function MissileSalvo:ensure_explosion_class()
    if self.explosion_class ~= nil
        and self.ue:is_valid(self.explosion_class).ok
    then
        return self.explosion_class
    end
    self.explosion_class = nil
    local found = self.ue:static_find(MISSILE_EXPLOSION_CLASS)
    if not found.ok and type(self.ue.load_asset) == "function" then
        self.ue:load_asset(MISSILE_EXPLOSION_ASSET)
        found = self.ue:static_find(MISSILE_EXPLOSION_CLASS)
    end
    if found.ok then
        self.explosion_class = found.value
    end
    return self.explosion_class
end

function MissileSalvo:retire_missile(bullet)
    local movement = self.ue:member(bullet, "ProjectileComp", non_nil)
    local movement_object = movement.ok and unwrap(movement.value) or nil
    if movement_object ~= nil then
        self.ue:method(movement_object, "StopMovementImmediately", nil)
        self.ue:method(movement_object, "Deactivate", nil)
    end
    self.ue:method(bullet, "SetActorHiddenInGame", nil, true)
    self.ue:method(bullet, "SetActorEnableCollision", nil, false)
    self.ue:method(bullet, "K2_DestroyActor", nil)
end

-- 회피 수류탄의 실증 기폭 경로 그대로: 미사일 위치에 폭발을 지연
-- 스폰하고, 위력을 런처 CDO 피해로 초기화한 뒤, 미사일을 은퇴시킨다.
function MissileSalvo:detonate_missile(flight, reason)
    local bullet = flight.bullet
    local zoe = self.root.missile_salvo_actor
    local exploded = false
    local transform = self.ue:method(bullet, "GetTransform", non_nil)
    local explosion_class = self:ensure_explosion_class()
    local statics = self.ue:static_find(GAMEPLAY_STATICS_DEFAULT)
    local defaults = self:ensure_launcher_defaults()
    local zoe_valid = zoe ~= nil and self.ue:is_valid(zoe).ok
    if transform.ok and explosion_class ~= nil and statics.ok
        and defaults ~= nil and zoe_valid
    then
        local deferred = self.ue:method_object(
            statics.value,
            "BeginDeferredActorSpawnFromClass",
            bullet,
            explosion_class,
            transform.value,
            1,
            zoe
        )
        if deferred.ok then
            pcall(function()
                deferred.value.Instigator = zoe
            end)
            local power = self.ue:method(
                deferred.value,
                "SetPower",
                nil,
                defaults.damage,
                1.0,
                MISSILE_PVP_WEAPON_DAMAGE,
                MISSILE_PVP_BUILDING_DAMAGE,
                MISSILE_PVP_GUILD_PAL_DAMAGE,
                false
            )
            if power.ok then
                local finished = self.ue:method_object(
                    statics.value,
                    "FinishSpawningActor",
                    deferred.value,
                    transform.value
                )
                exploded = finished.ok
                if not finished.ok then
                    self.ue:method(deferred.value, "K2_DestroyActor", nil)
                end
            else
                self.ue:method(deferred.value, "K2_DestroyActor", nil)
            end
        end
    end
    self:retire_missile(bullet)
    self.logger:emit("INFO", "missile_detonated", {
        exploded = exploded,
        power = defaults ~= nil and defaults.damage or "unavailable",
        reason = reason,
        serial = flight.serial,
        shot = flight.shot,
        ticks = flight.ticks,
    })
    return exploded
end

function MissileSalvo:drop_flight(key)
    local flight = self.flights[key]
    self.flights[key] = nil
    if self.root.actions ~= nil
        and type(self.root.actions.cancel) == "function"
    then
        self.root.actions:cancel(key, "missile_fuse_done")
    end
    return flight
end

-- 근접/시한 신관 tick. 살보 기록보다 오래 살 수 있으므로(마지막 발이
-- 나간 뒤에도 비행 중) 기록이 아니라 세대 토큰과 미사일 자신에게만
-- 묶인다. 조이 회수(actor_generation 변경) 시 토큰이 만료돼 자연 소멸.
function MissileSalvo:fuse_tick(key)
    local flight = self.flights[key]
    if flight == nil then
        return Result.ok(false, "missile_fuse_orphan", "missile_fuse")
    end
    local bullet_valid = self.ue:is_valid(flight.bullet)
    local address = bullet_valid.ok and self.ue:address(flight.bullet) or nil
    if not bullet_valid.ok or address == nil or not address.ok
        or tostring(address.value) ~= flight.address
    then
        self:drop_flight(key)
        return Result.ok(false, "missile_fuse_bullet_gone", "missile_fuse")
    end
    flight.ticks = flight.ticks + 1
    local proximity = false
    local closest_approach = false
    if flight.target ~= nil and self.ue:is_valid(flight.target).ok then
        local bullet_location = self.ue:method(
            flight.bullet,
            "K2_GetActorLocation",
            non_nil
        )
        local target_location = self.ue:method(
            flight.target,
            "K2_GetActorLocation",
            non_nil
        )
        if bullet_location.ok and target_location.ok then
            local ok, distance = pcall(function()
                local b = bullet_location.value
                local t = target_location.value
                local dx = b.X - t.X
                local dy = b.Y - t.Y
                local dz = b.Z - t.Z
                return math.sqrt(dx * dx + dy * dy + dz * dz)
            end)
            if ok and type(distance) == "number" then
                proximity = distance <= FUSE_RADIUS
                if flight.best_distance == nil
                    or distance < flight.best_distance
                then
                    flight.best_distance = distance
                end
                -- 표적 근처(600u 이내)까지 접근했다가 다시 멀어지기
                -- 시작하면 최근접 통과 - 그 자리에서 터뜨린다.
                closest_approach = flight.best_distance ~= nil
                    and flight.best_distance <= FUSE_APPROACH_WINDOW
                    and distance
                        >= flight.best_distance + FUSE_RECEDE_MARGIN
            end
        end
    end
    if proximity then
        self:detonate_missile(flight, "proximity")
        self:drop_flight(key)
        return Result.ok(true, "missile_fuse_proximity", "missile_fuse")
    end
    if closest_approach then
        self:detonate_missile(flight, "closest_approach")
        self:drop_flight(key)
        return Result.ok(
            true,
            "missile_fuse_closest_approach",
            "missile_fuse"
        )
    end
    if flight.ticks >= flight.max_ticks then
        self:detonate_missile(flight, "timeout")
        self:drop_flight(key)
        return Result.ok(true, "missile_fuse_timeout", "missile_fuse")
    end
    if self.root.actions ~= nil
        and type(self.root.actions.schedule) == "function"
    then
        self.root.actions:schedule(
            key,
            flight.tick_ms,
            flight.token,
            function()
                return self:fuse_tick(key)
            end
        )
    end
    return Result.ok(false, "missile_fuse_armed", "missile_fuse")
end

function MissileSalvo:register_missile_fuse(record, bullet, target, address)
    if self.root.actions == nil
        or type(self.root.actions.schedule) ~= "function"
    then
        return false
    end
    local key = FUSE_KEY_PREFIX
        .. tostring(record.serial) .. ":" .. tostring(record.shots_fired + 1)
    self.flights[key] = {
        address = address,
        best_distance = nil,
        bullet = bullet,
        max_ticks = FUSE_MAX_TICKS,
        serial = record.serial,
        shot = record.shots_fired + 1,
        target = target,
        tick_ms = FUSE_TICK_MS,
        ticks = 0,
        token = record.token,
    }
    local scheduled = self.root.actions:schedule(
        key,
        FUSE_TICK_MS,
        record.token,
        function()
            return self:fuse_tick(key)
        end
    )
    if not scheduled.ok then
        self.flights[key] = nil
        return false
    end
    return true
end

-- 비장착 직접 생성 경로. 헬기 보너스 로켓(service.lua spawn_bonus_rocket)과
-- 같은 프리미티브를 쓴다: BP_PalBulletCreator CDO 의 native SpawnBullet 로
-- 투사체를 만들고, 장착하던 런처 클래스의 CDO 에서 피해 스칼라만 복사한다.
function MissileSalvo:spawn_one_missile(record, target)
    local projectile = self:ensure_projectile_class()
    local creator = self:ensure_bullet_creator()
    local defaults = self:ensure_launcher_defaults()
    local transform, launch_direction = self:muzzle_transform(record, target)
    if projectile == nil or creator == nil or defaults == nil
        or transform == nil
    then
        self.logger:emit("WARN", "missile_salvo_dependency_unavailable", {
            creator = creator ~= nil,
            defaults = defaults ~= nil,
            muzzle = transform ~= nil,
            projectile = projectile ~= nil,
        })
        return Result.err(
            "missile_salvo_dependency_unavailable",
            "projectile class, bullet creator, damage defaults,"
                .. " or muzzle transform is unavailable",
            "missile_salvo_spawn"
        )
    end
    local bullet = self.ue:method_object(
        creator,
        "SpawnBullet",
        record.zoe_actor,
        projectile,
        transform,
        1,
        record.zoe_actor,
        record.zoe_actor
    )
    if not bullet.ok then
        return bullet
    end
    local damage_set = self.ue:method(
        bullet.value,
        "SetWeaponDamage",
        nil,
        rounded_integer(defaults.damage)
    )
    if not damage_set.ok then
        self.ue:method(bullet.value, "K2_DestroyActor", nil)
        return Result.err(
            "missile_salvo_damage_apply_failed",
            damage_set.message or damage_set.code,
            "missile_salvo_spawn"
        )
    end
    if defaults.pvp_damage_rate ~= nil then
        self.ue:method(
            bullet.value,
            "SetPvPWeaponDamageRate",
            nil,
            defaults.pvp_damage_rate
        )
    end
    if defaults.pvp_building_rate ~= nil then
        self.ue:method(
            bullet.value,
            "SetPvPBuildingDamageRate",
            nil,
            defaults.pvp_building_rate
        )
    end
    if defaults.pvp_guild_pal_rate ~= nil then
        self.ue:method(
            bullet.value,
            "SetPvPPlayerToGuildPalDamageRate",
            nil,
            defaults.pvp_guild_pal_rate
        )
    end
    if defaults.sneak_attack_rate ~= nil then
        self.ue:method(
            bullet.value,
            "SetSneakAttackRate",
            nil,
            defaults.sneak_attack_rate
        )
    end
    if defaults.damage_reaction ~= nil then
        pcall(function()
            bullet.value.weaponBulletDamageReactionType =
                defaults.damage_reaction
        end)
    end
    for _, actor in ipairs({ record.zoe_actor, record.trainer }) do
        if actor ~= nil then
            local valid = self.ue:is_valid(actor)
            if valid.ok then
                local ignored = self.ue:method(
                    bullet.value,
                    "RegisterIgnoreActor",
                    nil,
                    actor
                )
                if not ignored.ok then
                    self.ue:method(bullet.value, "K2_DestroyActor", nil)
                    return Result.err(
                        "missile_salvo_self_collision_exclusion_failed",
                        ignored.message or ignored.code,
                        "missile_salvo_spawn"
                    )
                end
            end
        end
    end
    local launch = self:apply_missile_launch(bullet.value, launch_direction)
    local address = self.ue:address(bullet.value)
    local address_text = address.ok and tostring(address.value)
        or "unreadable"
    local fuse_armed = self:register_missile_fuse(
        record,
        bullet.value,
        target,
        address_text
    )
    return Result.ok(
        {
            bullet_address = address_text,
            fuse_armed = fuse_armed,
            launch_direction = launch_direction,
            launch_speed = launch.launch_speed,
            velocity_set = launch.velocity_set,
        },
        "missile_salvo_shot_spawned",
        "missile_salvo_spawn"
    )
end

function MissileSalvo:finish_salvo(record, status, reason)
    if self.record ~= record then
        return Result.ok(
            false,
            "missile_salvo_finish_stale",
            "missile_salvo_finish"
        )
    end
    local state = self.root.missile_salvo
    if self.root.actions ~= nil
        and type(self.root.actions.cancel) == "function"
    then
        self.root.actions:cancel(SHOT_KEY, "missile_salvo_finished")
    end
    -- 정상 완료는 수납을 한 박자 늦춰 마지막 미사일과 소총 재개가
    -- 겹치지 않게 한다. 취소·회수 계열은 즉시 원상 복구한다.
    local stow_reason = "salvo_" .. string.lower(status)
    local stow_deferred = false
    if status == "COMPLETED"
        and self.root.actions ~= nil
        and type(self.root.actions.schedule) == "function"
    then
        local scheduled = self.root.actions:schedule(
            STOW_KEY,
            STOW_DELAY_MS,
            record.token,
            function()
                self:stow_launcher(stow_reason .. "_delayed")
                return Result.ok(true, "missile_salvo_stowed", "missile_salvo_stow")
            end
        )
        stow_deferred = scheduled.ok
    end
    if not stow_deferred then
        self:stow_launcher(stow_reason)
    end
    self.record = nil
    state.action_id = nil
    state.state = S.IDLE
    state.last_terminal = status
    state.last_failure_reason = status == "COMPLETED" and nil or reason
    if status == "COMPLETED" then
        state.salvos_completed = state.salvos_completed + 1
    else
        state.salvos_cancelled = state.salvos_cancelled + 1
    end
    local finish_snapshot = self:weapon_invariant_snapshot(record.zoe_actor)
    local start_snapshot = record.start_snapshot or {}
    self.logger:emit("INFO", "missile_salvo_finish", {
        action_id = record.action_id,
        current_weapon_address = finish_snapshot.current_weapon_address,
        current_weapon_class = finish_snapshot.current_weapon_class,
        current_weapon_magazine = finish_snapshot.current_weapon_magazine,
        reason = reason or "unspecified",
        rifle_stable = start_snapshot.current_weapon_address ~= nil
            and start_snapshot.current_weapon_address
                == finish_snapshot.current_weapon_address,
        serial = record.serial,
        shots_fired = record.shots_fired,
        start_weapon_address = start_snapshot.current_weapon_address,
        start_weapon_class = start_snapshot.current_weapon_class,
        start_weapon_magazine = start_snapshot.current_weapon_magazine,
        status = status,
    })
    local clock = self:current_time()
    if clock.ok and self.root.active == true and self.active == true then
        local cooldown = self:start_cooldown(
            clock.value,
            "salvo_" .. string.lower(status)
        )
        if not cooldown.ok then
            self.logger:result(
                "WARN",
                "missile_cooldown_start_failed",
                cooldown
            )
        end
    end
    return Result.ok(
        status == "COMPLETED",
        "missile_salvo_finished",
        "missile_salvo_finish"
    )
end

-- 헬기 세션 시작 시의 정리. 진행 중이던 살보만 취소한다. 무기·AI 상태에는
-- 손댈 것이 없다 - 그게 이 설계의 목적이다.
function MissileSalvo:quiesce_for_helicopter(reason)
    local record = self.record
    if record == nil then
        return Result.ok(
            false,
            "missile_salvo_already_idle",
            "missile_salvo_quiesce"
        )
    end
    local finished = self:finish_salvo(
        record,
        "CANCELLED",
        reason or "helicopter_session_started"
    )
    self.logger:emit("INFO", "missile_salvo_quiesced_for_helicopter", {
        reason = reason or "helicopter_session_started",
        salvo_retired = true,
    })
    return finished
end

-- 런타임 관찰 경로. 살보 진행은 one-shot 콜백이 굴리므로 여기서는
-- 세대가 낡은 기록의 회수, 쿨다운 표시 갱신, 그리고 지속 전투 중의
-- 자동 재예약(쿨다운 wake -> 관찰 -> 예약 연쇄)을 담당한다. 네이티브
-- 표적 이벤트는 표적이 바뀔 때만 도착하므로, 같은 표적과의 장기 교전은
-- 이 경로가 쿨다운 만료 시점의 다음 살보를 연다.
function MissileSalvo:observe(context)
    if self.active ~= true then
        return Result.err(
            "missile_salvo_inactive",
            "missile salvo service is inactive",
            "missile_salvo_observe"
        )
    end
    local record = self.record
    if record ~= nil then
        if record.token.actor_generation ~= self.root.actor_generation
            or record.token.runtime_generation ~= self.root.runtime_generation
        then
            return self:finish_salvo(record, "CANCELLED", "stale_generation")
        end
        local zoe_valid = self.ue:is_valid(record.zoe_actor)
        if not zoe_valid.ok then
            return self:finish_salvo(record, "CANCELLED", "zoe_actor_invalid")
        end
        return Result.ok(
            false,
            "missile_salvo_active",
            "missile_salvo_observe"
        )
    end
    local clock = self:current_time()
    if clock.ok then
        self:update_cooldowns(clock.value)
    end
    -- 안전망: 살보 기록이 없는데 런처 소품·숨은 소총·사격 잠금이 남아
    -- 있으면 원상 복구한다. 단, 정상 완료의 지연 수납이 예약돼 있으면
    -- 그 예약이 소유자다.
    local stow_pending = self.root.actions ~= nil
        and type(self.root.actions.entries) == "table"
        and (self.root.actions.entries[STOW_KEY] ~= nil
            or self.root.actions.entries[RELEASE_KEY] ~= nil)
    if (self.launcher_actor ~= nil
            or self.hidden_rifle ~= nil
            or self.fire_block ~= nil
            or self.attach_hide ~= nil
            or self.protection ~= nil)
        and not stow_pending
    then
        self:stow_launcher("observe_orphan_recovery")
    end
    if type(context) == "table" and context.zoe_actor ~= nil then
        self.root.missile_salvo_actor = context.zoe_actor
        return self:reserve_automatic_missile(context)
    end
    return Result.ok(false, "missile_salvo_idle", "missile_salvo_observe")
end

function MissileSalvo:clear(reason)
    local record = self.record
    if record ~= nil then
        if self.root.actions ~= nil
            and type(self.root.actions.cancel) == "function"
        then
            self.root.actions:cancel(SHOT_KEY, reason or "missile_salvo_clear")
        end
        self.record = nil
    end
    if self.root.actions ~= nil
        and type(self.root.actions.cancel) == "function"
    then
        self.root.actions:cancel(
            COOLDOWN_WAKE_KEY,
            reason or "missile_salvo_clear"
        )
    end
    local state = self.root.missile_salvo
    state.action_id = nil
    state.state = S.IDLE
    if record ~= nil then
        state.salvos_cancelled = state.salvos_cancelled + 1
        state.last_terminal = "CANCELLED"
        state.last_failure_reason = reason or "missile_salvo_clear"
    end
    state.missile_ready_at = 0
    state.missile_retry_ready_at = 0
    state.missile_cooldown_remaining_seconds = 0
    state.missile_retry_backoff_remaining_seconds = 0
    if self.root.actions ~= nil
        and type(self.root.actions.cancel) == "function"
    then
        self.root.actions:cancel(ROLL_WAIT_KEY, "missile_salvo_clear")
    end
    self:stow_launcher(reason or "missile_salvo_clear")
    -- 비행 중인 미사일과 신관을 함께 회수한다. 폭발 없이 조용히 은퇴.
    for key, flight in pairs(self.flights) do
        if self.root.actions ~= nil
            and type(self.root.actions.cancel) == "function"
        then
            self.root.actions:cancel(key, "missile_salvo_clear")
        end
        if self.ue:is_valid(flight.bullet).ok then
            self:retire_missile(flight.bullet)
        end
    end
    self.flights = {}
    self.root.missile_salvo_actor = nil
    self.projectile_class = nil
    self.bullet_creator = nil
    self.launcher_defaults_cdo = nil
    self.explosion_class = nil
    self.fire_montage = nil
    self.draw_montage = nil
    self.stow_montage = nil
    self.hold_montage = nil
    self.hold_full_montage = nil
    self.hold_active_montage = nil
    self.montage_length_logged = {}
    self.defaults_cache = nil
    self.aggro_cut_generation = nil
    self.aggro_cut_addresses = {}
    self.active = false
    self.logger:emit("INFO", "missile_salvo_cleared", {
        reason = reason or "unspecified",
        salvo_retired = record ~= nil,
    })
    return Result.ok(true, "missile_salvo_cleared", "missile_salvo_clear")
end

return MissileSalvo
