local Result = require("zsf.result")
local UnrealParam = require("zsf.unreal_param")
local SalvoStillness = require("zsf.combat.salvo_stillness")
local TacticalWeaponPolicy = require("zsf.combat.tactical_weapon_policy")

-- 조이 전용 4연장 미사일의 단독 소유자 (E2: 장착 살보 창).
--
-- 현재 계약: 살보 창 동안 조이는 패키지 런처를 **게임 자체의 장착
-- 파이프라인으로 실제 장착**한다. 무기 BP 의 OnPullTrigger 는 부모
-- 발사를 정확히 한 번만 호출하고, Lua 가 실제 OnShootBullet 확인 뒤
-- 다음 1발을 요청한다. 발마다 최대 3회 재시도하며 실제 4발이 모두
-- 확인돼야만 성공이다(0.2.39 실게임 검증 경로 복원). 자세·반동·발사
-- 이펙트·투사체 전부가 네이티브다 - 0.6 세대의 비장착 연출 탑(소품
-- 런처·몽타주·오버라이드·수동 연막·근접 신관)은 애니메이션 시스템과
-- 싸우는 구조라 통째로 은퇴했다.
--
-- 과거(무기 디렉터)가 죽은 원인은 장착이 아니라 그 위의 22-상태 관리
-- 기계였다(원장 08-19: "소총은 실제로 장착돼 있었음 - 부기만 붕괴").
-- 이 모듈은 상태기계 없이 "장착 -> 확인 기반 4회 트리거 -> 복귀"의
-- 직선 예약 콜백 사슬로만 진행하며, 모든 실패는 복귀 꼬리로 떨어진다(fail-open,
-- 어떤 종단도 맨손으로 끝나지 않는다).
--
-- AI 복귀(1급 요구): 소총 재생성 후 (1) 슈터 재바인드를 클래스 대조로
-- 검증하고(과도기 판독 불가는 대기 - READY 블립 규칙), (2) 검증된
-- 재점화(2026-08-09 PASS: AttackForEnemy + SetTargetAndNextAction +
-- StartNextAction_Event)를 쏘고, (3) +3초 프로브가 실사격을 수치로
-- 판정하며 조준-정체면 1회 재점화한다. 재장전 요청은 어디에도 없다
-- (NPC 탄창 표시는 코스메틱 - 0.6.13 판정 종결).
--
-- 무기 변이 계약: 변이는 살보 창(missile_salvo_start..finish) 안에서만,
-- 짝을 맞춰 일어난다. 릴리스 게이트가 창 밖 변이 부재와 짝 맞춤 로그를
-- 기계적으로 강제한다.
local MissileSalvo = {}
MissileSalvo.__index = MissileSalvo

MissileSalvo.STATES = {
    IDLE = "IDLE",
    ARMED = "ARMED",
    FIRING = "FIRING",
    RESTORING = "RESTORING",
}
local S = MissileSalvo.STATES

local OWNER = "MISSILE_SALVO"
MissileSalvo.OWNER = OWNER

local SHOTS_REQUIRED = 4
-- None 창 제거 리스: 무기 교체·재생성 사이 슈터의 애니 무기 타입이
-- None 으로 풀리면 맨손 세트(주먹 자세·잽)가 사격을 그린다. 보호 획득
-- 시 타입을 런처(EPalWeaponType 14)로 고정하고 해제 시 스톡
-- ResetOverrideWeaponType 로 돌려준다. 근거:
-- NativeAssets/ZoeShooterAnimeNoPunch/README.md
local POSE_OVERRIDE_WEAPON_TYPE = 14
-- 구르기 중 살보 유예: 구르기 종료를 300ms 간격으로 살피고(최대 8회 =
-- 2.4초 - 구르기 창 800ms 를 넉넉히 덮는다) 끝나는 즉시 무장한다.
local ROLL_WAIT_MS = 300
local ROLL_WAIT_MAX_TRIES = 8
local ROLL_WAIT_KEY = "missile_salvo:roll_wait"
-- 구르기(회피) 중에는 트리거를 미룬다. 150ms 간격 유계 재시도.
local DODGE_DEFER_MS = 150
local MAX_DODGE_DEFERS = 40
local COOLDOWN_WAKE_KEY = "missile_salvo:cooldown_wake"
-- 전투 종료(표적 해제) 순간의 고아 트리거 청소(0.8.12): 살보 프로브의
-- +3초 창 밖에서 전투가 끝나면 홀스터 뒤에도 슈터가 맨손 사격을
-- 이어가 주먹 꼬리(~3방)가 남았다. 표적 해제 이벤트가 0ms/1200ms 두
-- 번의 일회 실행을 예약해 병리쌍(사격중+무기없음)만 해제한다. 두 번째
-- 실행은 홀스터가 전이보다 늦게 끝나는 경우를 덮는다. 틱 감시 아님.
local ORPHAN_TRIGGER_SWEEP_KEY = "missile_salvo:orphan_trigger_sweep"
local ORPHAN_SWEEP_DELAYS_MS = { 0, 1200 }
-- 장착 사슬: 모든 단계가 예약 콜백에서만 돈다(훅 안 무기 변이 금지).
-- 검증은 항상 "유계 대기 후 재판독"이며 재디스패치가 아니다(과거 READY
-- 블립 -> 이중 장착 -> 15초 잠금의 재발 방지 규칙).
local EQUIP_STEP_KEY = "missile_salvo:equip_step"
local EQUIP_STEP_MS = 100
local QUIET_MAX_SAMPLES = 10
local GENERATE_MAX_SAMPLES = 20
local EQUIP_MAX_SAMPLES = 20
-- 확인 기반 4발 시퀀서. 쿡드 BP 는 호출당 부모 발사를 정확히 한 번만
-- 수행한다. 실제 발사 경계가 확인된 뒤에만 다음 펄스를 예약한다.
local MISSILE_NEXT_PULSE_KEY = "missile_salvo:next_pulse"
local MISSILE_SHOT_TIMEOUT_KEY = "missile_salvo:shot_timeout"
local BURST_TERMINAL_KEY = "missile_salvo:burst_terminal"
local BURST_WATCHDOG_KEY = "missile_salvo:burst_watchdog"
local BURST_WATCHDOG_MS = 5000
local MISSILE_INTER_SHOT_DELAY_MS = 500
local MISSILE_SHOT_TIMEOUT_MS = 450
local MISSILE_MAX_RETRIES_PER_SHOT = 3
local SHOT_OBSERVER_KEY = "missile_salvo_burst"
-- 복귀 꼬리: 소총 재생성 후 재바인드를 유계 폴링으로 검증한다.
local RESTORE_STEP_KEY = "missile_salvo:restore_step"
local RESTORE_STEP_MS = 100
local RESTORE_MAX_SAMPLES = 20
local RESTORE_MAX_RETRIES = 1
-- 자동 미사일의 최대 교전 거리(미터). 라이드 사격이 남긴 원거리 어그로에
-- 살보가 고착되는 것을 막는다 (기존 디렉터 게이트 계승).
local MAX_TARGET_DISTANCE_M = 300
-- 원거리 어그로 절단에 쓰는 스톡 배틀 종료 유형 (EPalPlayerBattleFinishType).
local BATTLE_FINISH_ESCAPE = 1
local PAL_UTILITY_CDO = "/Script/Pal.Default__PalUtility"
local SHOOTER_COMPONENT_CLASS = "/Script/Pal.PalShooterComponent"
-- 살보 종료 뒤 소총 상태 프로브 지연. 복귀 판정(실사격 여부)을 수치로
-- 남기고, 조준-정체를 감지하면 재점화를 1회 더 쏜다.
-- 0.8.26 사용자 지정: 3초는 적 공세 속 테스트가 어려워 1초로 단축.
-- 오판 방지 보강 - 정체 판정에 "소총 확보" 조건(미확보=회복 중이지
-- 정체 아님)을 추가하고, 반복을 2회로 늘려 1/2/3초 삼중 검사로 기존
-- 커버리지를 유지한다.
local POST_RELEASE_PROBE_DELAY_MS = 1000
-- AllCancel 후 헤이트 재형성 유예(0.8.27). 진짜 전투 종료라면 이
-- 유예가 지난 뒤의 관측이 유령을 청산한다.
local GHOST_GRACE_AFTER_RESTART_S = 10.0
local POST_RELEASE_PROBE_KEY = "missile_salvo:post_release_probe"
-- 초기 정착 5초(사용자 지정): 소환 직후에는 소총 교전이 먼저 보이고,
-- 첫 살보는 5초 뒤에 온다.
local INITIAL_SETTLE_SECONDS = 5.0
-- 살보 보호 창(사용자 지정 설계): 살보 동안 피격 반응을 잠그고(슈퍼
-- 아머), 회피를 끄고(회피 서비스가 is_protection_window 로 양보), 받는
-- 피해를 50%로 줄인다. 발사 중에는 AI 조준을 켜둔 채 이름 있는 이동
-- 플래그만 유지한다. 별도 stillness lease는 장착 중 AI 평가만 멈춘다.
local SALVO_FIRE_FLAG = "ZSFMissileSalvo"
local DAMAGE_REACTION_COMPONENT_CLASS =
    "/Script/Pal.PalDamageReactionComponent"
local AI_DAMAGE_REACTION_COMPONENT_CLASS =
    "/Script/Pal.PalAIDamageReactionComponent"
local PARAMETER_COMPONENT_CLASS =
    "/Script/Pal.PalCharacterParameterComponent"
local SALVO_DAMAGE_RATE = 0.50

-- 패키지 런처의 등록 사슬(원자적 5요소): BP 클래스 경로 + pak 동봉 +
-- PalSchema actorClass + 아이템 ID + 생성기 무기 맵 양쪽. 아이템 행
-- ZoeMultiGuidedMissileLauncher_NPC(탄창 4)와 무기 BP·투사체는 현재
-- pak 에 배포돼 있음을 2026-08-21 인벤토리로 확증했다.
local LAUNCHER_WEAPON_TYPE = 14
local RIFLE_WEAPON_TYPE = 3
local LAUNCHER_ITEM_NAME = "ZoeMultiGuidedMissileLauncher_NPC"
-- 조이 전용 소총 아이템(0.8.21): 기저 계수 2배(280 = 스톡 140 x2),
-- actorClass 는 스톡 소총 BP 그대로라 외형·동작·정체 검사 불변.
-- 트윈 탄환 스폰(크래시 실증)을 대체하는 데이터 레벨 화력 2배.
-- PalSchema/items/zoe_assault_rifle.json 과 쌍.
local RIFLE_ITEM_NAME = "ZoeAssaultRifle_NPC"
local LAUNCHER_CLASS_PACKAGE =
    "/Game/Mods/ZoeSupportFire/Weapons/ZoeMultiGuidedMissileLauncher"
    .. "/Blueprints/BP_ZoeMultiGuidedMissileLauncher_Salvo_NPC"
local LAUNCHER_CLASS_NAME = "BP_ZoeMultiGuidedMissileLauncher_Salvo_NPC_C"
local LAUNCHER_CLASS_OBJECT =
    LAUNCHER_CLASS_PACKAGE .. "." .. LAUNCHER_CLASS_NAME
local LAUNCHER_CLASS_FRAGMENT = "ZoeMultiGuidedMissileLauncher_Salvo_NPC"
local RIFLE_CLASS_FRAGMENT = "AssaultRifle"
-- 장착 전환 중 핑크 재질을 미리 입혀 스톡 재질 프레임 노출을 막는다
-- (구세대 HIDE>APPLY>CHANGE>EQUIP>REAPPLY>SHOW 실증 시퀀스).
local LAUNCHER_MATERIAL_PACKAGE =
    "/Game/Mods/ZoeSupportFire/Weapons/ZoeMultiGuidedMissileLauncher"
    .. "/Materials/MI_ZoeMultiGuidedMissileLauncher"
local LAUNCHER_MATERIAL_OBJECT =
    LAUNCHER_MATERIAL_PACKAGE .. ".MI_ZoeMultiGuidedMissileLauncher"
-- 무기 BP 의 살보 상태 필드. 실행 제어는 Lua 가 소유하고 이 값은
-- 실게임 판독·회귀 진단을 위한 동기화 표면이다.
local BP_FIELD_ACTIVE = "bSalvoActive_Zoe"
local BP_FIELD_REMAINING = "SalvoRemaining_Zoe"
local BP_FIELD_SHOTS_FIRED = "SalvoShotsFired_Zoe"
local BP_FIELD_AWAITING = "bSalvoAwaitingShot_Zoe"
local BP_FIELD_FAILED = "bSalvoFailed_Zoe"

local function log_enabled(logger, level)
    return type(logger) == "table"
        and (type(logger.is_enabled) ~= "function"
            or logger:is_enabled(level))
end

local function nonnegative_number(value)
    return type(value) == "number" and value >= 0,
        "expected a nonnegative number"
end

local function non_nil(value)
    return value ~= nil, "value is nil"
end

local unwrap = UnrealParam.unwrap

local function truncate_error(message)
    local text = tostring(message or "")
    if #text > 160 then
        return text:sub(1, 160)
    end
    return text
end

-- 맵 값 판독(형태 관용). 라이브 2026-08-22 06:03 실증: 이 UE4SS 계열의
-- TMap Find 는 NameProperty 값을 FName 유저데이터가 아니라 평문
-- 문자열로 돌려줄 수 있다(:ToString() 부재로 attempt to call a nil
-- value). 문자열 -> ToString -> tostring 순으로 시도한다.
local function fname_text(value)
    value = unwrap(value)
    if value == nil then
        return nil
    end
    if type(value) == "string" then
        return value
    end
    local ok, text = pcall(function()
        return value:ToString()
    end)
    if ok and text ~= nil then
        return tostring(text)
    end
    return tostring(value)
end

local function object_address(ue, value)
    if value == nil then
        return nil
    end
    local address = ue:address(value)
    return address.ok and tostring(address.value) or nil
end

local function numeric_fields(ue, owner, method, names)
    local read = ue:method(owner, method, nil)
    if not read.ok then return nil, read.code, read.message end
    local ok, values, reason = pcall(function()
        local value = unwrap(read.value)
        local result = {}
        for _, name in ipairs(names) do
            local number = tonumber(unwrap(value[name]))
            if number == nil or number ~= number
                or math.abs(number) == math.huge
            then
                return nil, "invalid_component_" .. name
            end
            result[name] = number
        end
        return result, "ok"
    end)
    if not ok then return nil, "field_read_failed", values end
    return values, reason
end

-- Transfer cleanup responsibility across recall/reload without carrying a
-- UObject or FName wrapper into the next confirmed owner context.
local function move_release_lease(value)
    if type(value) ~= "table" or rawget(value, "move_owned") ~= true then
        return nil
    end
    local actor = rawget(value, "actor_address")
    local movement = rawget(value, "movement_address")
    if type(actor) ~= "string" or type(movement) ~= "string" then
        return nil
    end
    return {
        actor_address = actor,
        movement_address = movement,
        move_owned = true,
    }
end

function MissileSalvo.new(root, ue, logger, clock, hooks)
    local pending_move_release = move_release_lease(
        root.pending_salvo_move_release
    )
    root.pending_salvo_move_release = nil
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
        clock = clock or os.time,
        hooks = hooks,
        logger = logger,
        protection = nil,
        protection_dirty_lease = pending_move_release,
        record = nil,
        registration = nil,
        root = root,
        ue = ue,
        aggro_cut_generation = nil,
        aggro_cut_addresses = {},
        deployment_serial = tonumber(root.deployment_serial),
        last_recall_serial = nil,
        recall_retired = false,
        projectile_hook_retry_attempts = 0,
        projectile_hook_retry_generation = nil,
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
        firing_route = "EQUIPPED_SALVO_WINDOW",
        launcher_item = LAUNCHER_ITEM_NAME,
        max_target_distance_m = MAX_TARGET_DISTANCE_M,
        owner = OWNER,
        shots_required = SHOTS_REQUIRED,
        weapon_mutation_paths = "scoped_window_paired",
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
    if token.deployment_serial == nil then
        token.deployment_serial = tonumber(self.root.deployment_serial)
    end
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
    if token.deployment_serial ~= nil
        and token.deployment_serial
            ~= tonumber(self.root.deployment_serial)
    then
        return Result.err(
            "stale_deployment_serial",
            "Zoe deployment lifetime differs",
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
        or combat.target_deployment_serial
            ~= self.root.deployment_serial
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
-- salvo_start 와 salvo_finish 의 쌍이 "소총 클래스가 복원됐다"의 실게임
-- 증거가 된다(생성기 경로는 항상 새 인스턴스를 만들므로 주소 동일성은
-- 계약이 아니다 - 클래스 동일성이 계약이다).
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
    -- 둘째 반환: 무기 액터 객체(재부착 복원용).
    return snapshot, weapon.value
end

-- 슈터 컴포넌트/생성기 판독 헬퍼.
function MissileSalvo:get_shooter(zoe_actor)
    if zoe_actor == nil or not self.ue:is_valid(zoe_actor).ok then
        return nil
    end
    local component_class = self.ue:static_find(SHOOTER_COMPONENT_CLASS)
    if not component_class.ok then
        return nil
    end
    local shooter = self.ue:method_object(
        zoe_actor,
        "GetComponentByClass",
        component_class.value
    )
    return shooter.ok and shooter.value or nil
end

-- PalShooter has two independent fire states. ReleaseTrigger stops the
-- weapon-level request, while ChangeIsShooting clears the component latch.
-- The shipping game can report a successful release without clearing
-- bIsShooting, so every salvo-owned release boundary must execute both calls.
function MissileSalvo:quiesce_shooter_trigger(shooter)
    if shooter == nil or not self.ue:is_valid(shooter).ok then
        return false, false
    end
    local released = self.ue:method(shooter, "ReleaseTrigger", nil)
    local state_reset = self.ue:method(
        shooter,
        "ChangeIsShooting",
        nil,
        false,
        false
    )
    return released.ok, state_reset.ok
end

function MissileSalvo:get_generator(zoe_actor)
    if zoe_actor == nil or not self.ue:is_valid(zoe_actor).ok then
        return nil
    end
    local read = self.ue:member(zoe_actor, "WeaponGenerator", non_nil)
    local generator = read.ok and unwrap(read.value) or nil
    if generator ~= nil and self.ue:is_valid(generator).ok then
        return generator
    end
    return nil
end

function MissileSalvo:current_weapon_class_name(shooter)
    if shooter == nil or not self.ue:is_valid(shooter).ok then
        return nil
    end
    local weapon = self.ue:method_object(shooter, "GetHasWeapon")
    if not weapon.ok then
        return nil
    end
    local class = self.ue:method_object(weapon.value, "GetClass")
    if not class.ok then
        return nil
    end
    local name = self.ue:method(class.value, "GetFullName", nil)
    if not name.ok then
        return nil
    end
    return tostring(unwrap(name.value)), weapon.value
end

-- 살보 중에는 클래스가 같은 새 런처도 같은 무기로 취급하지 않는다.
-- 생성 때 기록한 정확한 UObject 주소와 Shooter의 현재 장착 주소가
-- 일치해야만 다음 펄스와 실제 발사 확인을 받아들인다.
function MissileSalvo:launcher_binding_current(record)
    if type(record) ~= "table"
        or record.shooter == nil
        or record.launcher == nil
        or record.launcher_address == nil
        or not self.ue:is_valid(record.launcher).ok
    then
        return false, "launcher_record_invalid"
    end
    local equipped = self.ue:method_object(record.shooter, "GetHasWeapon")
    if not equipped.ok then
        return false, "equipped_weapon_unavailable"
    end
    local address = self.ue:address(equipped.value)
    if not address.ok
        or tostring(address.value) ~= tostring(record.launcher_address)
    then
        return false, "launcher_address_changed"
    end
    local class_name = self:current_weapon_class_name(record.shooter)
    if class_name == nil
        or class_name:find(LAUNCHER_CLASS_FRAGMENT, 1, true) == nil
    then
        return false, "launcher_class_changed"
    end
    return true, class_name
end

-- 네이티브 표적 이벤트가 호출하는 살보 예약 진입점. 기존 디렉터의
-- 진입 계약을 계승한다: 스킵은 Result.ok(false, reason), 예약 성공은
-- Result.ok(true, ...) 다.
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
    local deployment_serial = token.deployment_serial
    local scheduled = self.root.actions:schedule(
        ROLL_WAIT_KEY,
        ROLL_WAIT_MS,
        token,
        function()
            if deployment_serial ~= nil
                and deployment_serial
                    ~= tonumber(self.root.deployment_serial)
            then
                return Result.ok(
                    false,
                    "missile_roll_wait_deployment_stale",
                    "missile_salvo_roll_wait"
                )
            end
            return self:reserve_automatic_missile(context)
        end
    )
    return scheduled.ok
end

-- 유령 게이트의 사슬 유지 웨이크(0.8.31): 재표적·유예·전투 중 청산은
-- 전부 "다음 관측이 이어받는다"를 전제하는데, 관측 웨이크는 쿨다운
-- 사슬에만 있어 그 전제가 공짜가 아니다. 옵저버의 순수 웨이크(쿨다운
-- 무변이·스트릭 유계·프로브 직접 실행)를 빌려 전제를 보증한다.
function MissileSalvo:arm_ghost_probe_retry(reason, options)
    local observer = self.root.native_target_observer
    if type(observer) == "table"
        and type(observer.arm_probe_retry) == "function"
    then
        observer:arm_probe_retry(reason, options)
    end
end

-- Safety 평가(0.8.31): accept 를 거치지 않는 유일한 경로(동일 표적
-- PROCEED)의 시체 창을 닫는다. Safety:evaluate 는 trainer_address·
-- zoe_address 가 없으면 항상 UNKNOWN 을 돌려주므로(0.8.28 재표적
-- 사문화의 원인) 주소를 반드시 채운다.
function MissileSalvo:ghost_safety_allows(context, target_object, target_address)
    local safety = type(self.root.combat_observer) == "table"
        and self.root.combat_observer.safety or nil
    if safety == nil then
        return false
    end
    local trainer_address = self.ue:address(context.trainer)
    local zoe_address = self.ue:address(context.zoe_actor)
    if not trainer_address.ok or not zoe_address.ok then
        return false
    end
    local evaluated = safety:evaluate(
        {
            target = target_object,
            target_address = tostring(target_address),
        },
        {
            active_party_pal_address = context.active_party_pal_address,
            trainer = context.trainer,
            trainer_address = tostring(trainer_address.value),
            zoe_actor = context.zoe_actor,
            zoe_address = tostring(zoe_address.value),
        }
    )
    return evaluated.ok
        and type(evaluated.value) == "table"
        and evaluated.value.verdict == "ALLOW"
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
    -- All callers can race a native recall boundary.  Reject by scalar
    -- lifetime before copying context.zoe_actor into the shared cache; a late
    -- observer callback must not resurrect the wrapper that recall just
    -- retired, even when it never reaches an explicit IsValid call.
    if self.recall_retired == true
        or type(self.root.zoe) ~= "table"
        or self.root.zoe.deployment_active ~= true
        or self.root.zoe.context_authorized == false
        or self.root.zoe.context_quarantined == true
        or self.protection_dirty_lease ~= nil
        or self.root.zoe.actor_address == nil
        or (self.deployment_serial ~= nil
            and tonumber(self.deployment_serial)
                ~= tonumber(self.root.deployment_serial))
    then
        return Result.ok(
            false,
            "missile_salvo_deployment_retired",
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
    -- 유예). 짧은 재시도 체인으로 구르기 종료 직후 이어서 무장한다.
    if self:is_dodge_rolling() then
        if not self:schedule_roll_wait(context) then
            -- 구르기 대기 소진(8x300ms)·예약 불가는 그 순간의 유일한
            -- 웨이크를 소비한다(0.8.31 감사 HOLE C) - 사슬을 잇는다.
            self:arm_ghost_probe_retry("roll_wait_exhausted")
        end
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
        -- 죽은 캐시 표적(0.8.31 감사 HOLE B): 표적이 소멸·주소 불안정
        -- 이면 이 err 가 매 웨이크 반복되며 사슬을 굶긴다. 정본 청소
        -- (clear_native_candidate - 후보·선택·verdict 일관 청산)로
        -- 캐시를 비우고 재관측 웨이크를 걸어 프로브가 새 표적을 줍게
        -- 한다.
        if target_result.code == "missile_salvo_target_invalid"
            or target_result.code == "missile_salvo_target_changed"
            or target_result.code == "stale_target_generation"
        then
            if type(self.root.combat_observer) == "table"
                and type(self.root.combat_observer.clear_native_candidate)
                    == "function"
            then
                self.root.combat_observer:clear_native_candidate(
                    target_result.code
                )
            end
            self:arm_ghost_probe_retry(
                "stale_target:" .. tostring(target_result.code)
            )
        end
        return target_result
    end
    local target = target_result.value
    if target.target_present ~= true or target.hostile ~= true then
        -- 캐시가 남아 있는 무적대 판정은 presence 일시 소실 또는
        -- verdict 잔향(전투 중 일과성)일 수 있다 - 사슬을 잇는다.
        -- 캐시가 비어 있으면 평시라 무장하지 않는다(청산 지점이 이미
        -- 웨이크를 걸었다).
        if self.root.combat.selected_target_address ~= nil then
            self:arm_ghost_probe_retry("no_hostile_with_cache")
        end
        return Result.ok(
            false,
            "missile_salvo_no_hostile_target",
            "missile_salvo_reserve"
        )
    end
    -- hate 게이트(0.7.6): 표적 캐시는 네이티브 훅이 갱신하는 값이라
    -- 전투가 끝나도 남는다. 2026-08-22 07:2x 실게임: AI 가 Follow/
    -- Standby 로 떠난 뒤에도 쿨다운마다 유령 표적에 살보 발사("허공에
    -- 발사") + 복원 넛지가 죽은 교전을 되살려 맨손 전투 자세를 고착.
    -- 재점화 넛지와 같은 hate 검사로 무장 자체를 막고 유령을 청산한다.
    local observer = self.root.native_target_observer
    if type(observer) == "table"
        and type(observer.target_in_combat_with_us) == "function"
    then
        local combat = self.root.combat
        local target_object = type(combat) == "table"
            and combat.selected_target_object or nil
        if target_object ~= nil and self.ue:is_valid(target_object).ok then
            local in_combat, combat_reason, hate_target =
                observer:target_in_combat_with_us(
                    target_object,
                    {
                        trainer = context.trainer,
                        zoe_actor = context.zoe_actor,
                    }
                )
            -- 액션 표적 1급 증거(0.8.31): 0.8.30 실게임(07:39:10)에서
            -- 조이가 PalAIActionCombat_Standard 로 실사격 중인데도 이
            -- 게이트가 헤이트만 보고(hate_elsewhere - 난전에선 적의
            -- 헤이트가 플레이어·타 팰로 이동) 표적을 폐기했고, 폐기가
            -- 마지막 웨이크까지 소비해 사슬이 영구 사망했다. 교리
            -- (0.8.29): 오토모의 교전 판정은 헤이트만으론 불가 - 현재
            -- 액션 표적이 1급 증거다. 유령 판정 전에 그녀의 현재 액션
            -- 을 읽는다: 캐시 표적을 그대로 물고 있으면 교전 실증
            -- (engaged_by_action 계약 - 헤이트 없는 중립 팰은 여전히
            -- 거부), 다른 적을 물고 있으면 그쪽으로 재표적한다.
            local action_evidence = nil
            if type(observer.read_current_action_target) == "function" then
                local read = observer:read_current_action_target({
                    trainer = context.trainer,
                    zoe_actor = context.zoe_actor,
                })
                if read.ok then
                    action_evidence = read.value
                end
            end
            if not in_combat
                and action_evidence ~= nil
                and action_evidence.target ~= nil
            then
                local cached_address = self.ue:address(target_object)
                local action_address =
                    self.ue:address(action_evidence.target)
                local same_target = cached_address.ok
                    and action_address.ok
                    and tostring(cached_address.value)
                        == tostring(action_address.value)
                if same_target then
                    local engaged, engaged_reason =
                        observer:target_in_combat_with_us(
                            target_object,
                            {
                                trainer = context.trainer,
                                zoe_actor = context.zoe_actor,
                            },
                            { action_targeted = true }
                        )
                    -- Safety 재평가(0.8.31 감사): 이 PROCEED 경로는
                    -- 프로브의 accept 재검증을 건너뛰므로, 사망 직후
                    -- 시체 창(컨트롤러·헤이트가 몇 프레임 생존)을
                    -- Safety 로 직접 닫는다.
                    if engaged
                        and self:ghost_safety_allows(
                            context,
                            target_object,
                            tostring(cached_address.value)
                        )
                    then
                        self.logger:emit(
                            "INFO",
                            "missile_salvo_action_engagement",
                            {
                                combat_reason = engaged_reason,
                                hate_reason = combat_reason,
                                target_address = target.target_address,
                            }
                        )
                        in_combat = true
                    end
                elseif action_address.ok then
                    -- 재표적은 정본 수락 경로(accept_native_target)로만
                    -- 한다(0.8.31 감사): 직접 캐시 기입은 Safety 문맥
                    -- 결손(0.8.28 사문화의 원인)과 native_candidate
                    -- 불일치로 인한 verdict 오염(다음 관측이 새 표적을
                    -- hostile=false 로 오판)을 낳는다. accept 는 안정성
                    -- 해석·Safety·정본 선택 기록을 전부 수행한다.
                    local engaged_new =
                        observer:target_in_combat_with_us(
                            action_evidence.target,
                            {
                                trainer = context.trainer,
                                zoe_actor = context.zoe_actor,
                            },
                            { action_targeted = true }
                        )
                    if engaged_new
                        and type(self.root.combat_observer) == "table"
                        and type(self.root.combat_observer
                            .accept_native_target) == "function"
                    then
                        local old_address = target.target_address
                        local adopted =
                            self.root.combat_observer:accept_native_target(
                                action_evidence.target,
                                "current_action.TargetActor",
                                {
                                    trainer = context.trainer,
                                    zoe_actor = context.zoe_actor,
                                }
                            )
                        if adopted.ok
                            and type(adopted.value) == "table"
                            and adopted.value.accepted == true
                        then
                            self.logger:emit(
                                "INFO",
                                "missile_salvo_target_retargeted",
                                {
                                    combat_reason = combat_reason,
                                    new_target_address =
                                        tostring(adopted.value
                                            .target_address),
                                    old_target_address = old_address,
                                    route = "action_retarget",
                                }
                            )
                            self:arm_ghost_probe_retry("action_retargeted")
                            return Result.ok(
                                false,
                                "missile_salvo_retargeted",
                                "missile_salvo_reserve"
                            )
                        end
                    end
                end
            end
            -- 재표적(0.8.28→0.8.31): 난전에서 헤이트 초점은 계속
            -- 이동하는데 살보 표적은 드문 네이티브 검증에만 갱신돼,
            -- 폐기 시 표적 가뭄(실측 24~115초)이 생겼다. 0.8.28 의
            -- 직접 기입판은 Safety 에 주소 없는 문맥을 넘겨 항상
            -- 불허(전 로그 retargeted 0건 - 사문)였다. 0.8.31: 정본
            -- 수락 경로로 갈아탄다 - 검증·기록·verdict 갱신 전부 수행.
            if not in_combat
                and hate_target ~= nil
                and self.ue:is_valid(hate_target).ok
                and type(self.root.combat_observer) == "table"
                and type(self.root.combat_observer.accept_native_target)
                    == "function"
            then
                local old_address = target.target_address
                local adopted =
                    self.root.combat_observer:accept_native_target(
                        hate_target,
                        "zoe_hate_system",
                        {
                            trainer = context.trainer,
                            zoe_actor = context.zoe_actor,
                        }
                    )
                if adopted.ok
                    and type(adopted.value) == "table"
                    and adopted.value.accepted == true
                then
                    self.logger:emit(
                        "INFO",
                        "missile_salvo_target_retargeted",
                        {
                            combat_reason = combat_reason,
                            new_target_address =
                                tostring(adopted.value.target_address),
                            old_target_address = old_address,
                            route = "hate_retarget",
                        }
                    )
                    self:arm_ghost_probe_retry("hate_retargeted")
                    return Result.ok(
                        false,
                        "missile_salvo_retargeted",
                        "missile_salvo_reserve"
                    )
                end
            end
            -- AllCancel 유예(0.8.27): 복원·정체수리의 AllCancel 은
            -- 헤이트 상태를 초기화한다. 그 직후의 no_active_hate 는
            -- "전투 종료"가 아니라 우리 재구축의 잔향이라, 표적을
            -- 버리면 살보마다 표적 가뭄(실측 24~57초)이 생겨 긴
            -- 전투에서 런처가 침묵한다. 유예 창 안에서는 표적을
            -- 유지한 채 무장만 보류한다 - 헤이트가 재형성되는 즉시
            -- 다음 관측에서 무장한다.
            if not in_combat
                and self.last_ai_restart_clock ~= nil
            then
                local clock = self:current_time()
                if clock.ok
                    and clock.value - self.last_ai_restart_clock
                        < GHOST_GRACE_AFTER_RESTART_S
                then
                    self.logger:emit(
                        "INFO",
                        "missile_salvo_ghost_check_deferred",
                        {
                            combat_reason = combat_reason,
                            elapsed = clock.value
                                - self.last_ai_restart_clock,
                        }
                    )
                    -- 유예는 표적을 유지하고 무장만 보류한다 - 다음
                    -- 관측이 보장되지 않으면 유예가 곧 사망이므로
                    -- 재관측 웨이크를 함께 건다(0.8.31). 유예 방문은
                    -- 예정된 자기 잔향이라 스트릭 예산을 태우지
                    -- 않는다(감사 HOLE F).
                    self:arm_ghost_probe_retry(
                        "hate_grace",
                        { exempt_streak = true }
                    )
                    return Result.ok(
                        false,
                        "missile_salvo_hate_grace",
                        "missile_salvo_reserve"
                    )
                end
            end
            if not in_combat then
                -- 유령 청산: 표적 캐시를 비워 이 순환(무장 -> 발사 ->
                -- 넛지)의 연료를 끊는다. 다음 실제 교전은 네이티브
                -- 훅이 새로 채운다.
                combat.selected_target_object = nil
                combat.selected_target_address = nil
                combat.selected_target_route = nil
                -- 전투 중 청산 vs 평시 청산(0.8.31): 청산이 마지막
                -- 웨이크까지 소비하면 사슬이 영구 사망한다(0.8.30
                -- 실측: 07:39:10 청산 후 난전 60초+ 살보 0). 현재
                -- 액션이 평시(Standby/Follow)라는 양성 증거가 없으면
                -- 재관측 웨이크를 걸어 프로브가 새 표적을 줍게 한다 -
                -- 평시엔 스트릭 상한(4회)이 자연 소멸시킨다.
                local peace_action = false
                if action_evidence ~= nil then
                    local class_name =
                        tostring(action_evidence.action_class or "")
                    peace_action =
                        class_name:find("Standby", 1, true) ~= nil
                        or class_name:find("Follow", 1, true) ~= nil
                end
                self.logger:emit("INFO", "missile_salvo_ghost_target_cleared", {
                    combat_reason = combat_reason,
                    retry_armed = not peace_action,
                    target_address = target.target_address,
                })
                if not peace_action then
                    self:arm_ghost_probe_retry("ghost_cleared_in_combat")
                end
                -- 전투 사멸의 실발화 신호(0.8.13): FSM 이 MOVE_OR_AIM
                -- 에서 동결된 세션에서도 이 청산은 발화했다(20:44:22
                -- 실증). 고아 트리거 청소를 여기에도 건다.
                self:schedule_orphan_trigger_sweep("ghost_target_cleared")
                return Result.ok(
                    false,
                    "missile_salvo_target_not_in_combat",
                    "missile_salvo_reserve"
                )
            end
        end
    end
    if target.distance_m ~= nil
        and target.distance_m > MAX_TARGET_DISTANCE_M
    then
        self:cut_far_target_aggro(target, "distance_gate")
        -- 어그로가 절단된 표적은 다음 게이트를 통과할 수 없다(0.8.31
        -- 감사 HOLE D - 오염 캐시 잔류). 정본 청소로 비우고 사슬을
        -- 이어 프로브가 사거리 안의 실표적을 줍게 한다.
        if type(self.root.combat_observer) == "table"
            and type(self.root.combat_observer.clear_native_candidate)
                == "function"
        then
            self.root.combat_observer:clear_native_candidate(
                "missile_salvo_target_beyond_range"
            )
        end
        self:arm_ghost_probe_retry("beyond_range")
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
    -- 연쇄가 관찰-예약을 다시 열어 자동으로 첫 살보가 나간다. 정착
    -- 창은 런처 캐릭터 애니 선로드의 최적 슬롯이기도 하다(첫 장착
    -- 동결 방지 - 무기 BP·투사체는 월드 웜업 헬퍼가 이미 담당).
    if state.missile_ready_at == 0 then
        -- 선로드는 반드시 예약 콜백에서. 이 분기는 AttackForEnemy
        -- pre 훅의 직접 예약 경로로도 진입한다 - 네이티브 훅 콜스택
        -- 안의 동기 LoadAsset 이 2026-08-22 08:53 게임 정지(행)의
        -- 실범이다(로그가 hook_validated ALLOW 에서 종단, 정착·선로드
        -- 로그 0). "변이는 예약 콜백으로" 법칙은 애셋 로드에도 똑같이
        -- 적용된다.
        if self.root.actions ~= nil
            and type(self.root.actions.schedule_unique) == "function"
        then
            local prewarm_token =
                self.root:make_actor_token(self.root:next_action_id())
            self.root.actions:schedule_unique(
                "missile_salvo:anim_prewarm",
                0,
                prewarm_token,
                function()
                    self:prewarm_launcher_animations()
                    return Result.ok(
                        true,
                        "missile_salvo_anim_prewarm",
                        "missile_salvo_prewarm"
                    )
                end
            )
        end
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

    return self:arm_salvo(context, target, clock.value)
end

function MissileSalvo:arm_salvo(context, target, now)
    local state = self.root.missile_salvo
    -- 예약 승인 = 사슬 전진의 증거. 프로브 재시도 스트릭을 되돌린다
    -- (0.8.31 - 관측 경로(3020)의 승인도 포함해야 난전 장기전에서
    -- 스트릭 상한이 산 사슬을 오살하지 않는다).
    local observer = self.root.native_target_observer
    if type(observer) == "table"
        and type(observer.note_chain_progress) == "function"
    then
        observer:note_chain_progress()
    end
    state.salvo_serial = state.salvo_serial + 1
    state.action_id = self.root:next_action_id()
    state.state = S.ARMED
    state.last_terminal = "NONE"
    state.last_failure_reason = nil
    local start_snapshot = self:weapon_invariant_snapshot(context.zoe_actor)
    local record = {
        action_id = state.action_id,
        defer_count = 0,
        equip_samples = 0,
        generate_samples = 0,
        quiet_samples = 0,
        restore_retry = 0,
        restore_samples = 0,
        serial = state.salvo_serial,
        attempts_for_shot = 0,
        awaiting_shot = false,
        retries_for_shot = 0,
        shots_fired = 0,
        started_at = now,
        start_snapshot = start_snapshot,
        target_address = target.target_address,
        target_presence_epoch = target.target_presence_epoch,
        terminal_pending = false,
        token = self.root:make_actor_token(state.action_id),
        trainer = context.trainer,
        triggered = false,
        weapon_mutated = false,
        zoe_actor = context.zoe_actor,
    }
    record.deployment_serial = record.token.deployment_serial
    self.record = record
    self.recall_retired = false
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
        firing_route = "EQUIPPED_SALVO_WINDOW",
        serial = record.serial,
        shots_required = SHOTS_REQUIRED,
        target_address = record.target_address,
        target_distance_m = target.distance_m == nil and "unreadable"
            or math.floor(target.distance_m + 0.5),
    })
    -- 예약 진입은 네이티브 훅 안일 수 있다. 무기 변이는 전부 예약
    -- 콜백(0ms)으로 미룬다.
    local scheduled = self:schedule_equip_step(record, 0, function()
        return self:step_quiet_gate(record)
    end)
    if not scheduled.ok then
        return self:finish_salvo(record, "CANCELLED", scheduled.code)
    end
    return Result.ok(true, "missile_salvo_reserved", "missile_salvo_reserve")
end

function MissileSalvo:schedule_equip_step(record, delay_ms, callback)
    if self.root.actions == nil
        or type(self.root.actions.schedule) ~= "function"
    then
        return Result.err(
            "missile_salvo_scheduler_unavailable",
            "async registry is unavailable",
            "missile_salvo_schedule"
        )
    end
    self.root.actions:cancel(EQUIP_STEP_KEY, "missile_salvo_step")
    return self.root.actions:schedule(
        EQUIP_STEP_KEY,
        delay_ms,
        record.token,
        function()
            if self.record ~= record
                or self.active ~= true
                or self.root.active ~= true
            then
                return Result.ok(
                    false,
                    "missile_salvo_step_stale",
                    "missile_salvo_step"
                )
            end
            if record.deployment_serial ~= nil
                and record.deployment_serial
                    ~= tonumber(self.root.deployment_serial)
            then
                return Result.ok(
                    false,
                    "missile_salvo_step_deployment_stale",
                    "missile_salvo_step"
                )
            end
            if not self.ue:is_valid(record.zoe_actor).ok then
                return self:finish_salvo(
                    record,
                    "CANCELLED",
                    "zoe_actor_invalid"
                )
            end
            return callback()
        end
    )
end

-- 1단계: 조용 게이트. 소총이 사격 중이면 트리거를 놓게 한 뒤 재관측.
-- 보호 창(슈퍼아머·회피 양보·피해 50%)도 여기서 연다(예약 경로).
function MissileSalvo:step_quiet_gate(record)
    local shooter = self:get_shooter(record.zoe_actor)
    if shooter == nil then
        return self:finish_salvo(record, "CANCELLED", "shooter_unavailable")
    end
    record.shooter = shooter
    self:acquire_protection(record.zoe_actor)
    local shooting = false
    pcall(function()
        shooting = unwrap(shooter.bIsShooting) == true
            or unwrap(shooter.bIsRequestPullTrigger) == true
            or unwrap(shooter.bIsHoldTrigger) == true
    end)
    if shooting then
        record.quiet_samples = record.quiet_samples + 1
        if record.quiet_samples > QUIET_MAX_SAMPLES then
            return self:finish_salvo(record, "CANCELLED", "quiet_gate_timeout")
        end
        self:quiesce_shooter_trigger(shooter)
        return self:schedule_equip_step(record, EQUIP_STEP_MS, function()
            return self:step_quiet_gate(record)
        end)
    end
    return self:step_generate(record)
end

-- 첫 살보 동결 방지: 무기 타입 14 최초 장착이 캐릭터 런처 애니
-- 소프트 참조를 동기 로드하며 히치를 만든다(2026-08-22 라이브: 첫
-- 살보만 "모션이 굳어서 안움직였어", 이후 정상 = 캐시 효과). 확정
-- 경로 3종(ZoeSalvoAnimations README 실증) + 추정 2종 - 로드 실패는
-- 계수만 하고 치명적이지 않다.
-- 확정 경로 3종만 로드한다(ZoeSalvoAnimations README 실증). 존재
-- 미확인 추정 경로 로드는 2026-08-22 08:53 게임 정지의 공범 후보라
-- 영구 제거 - LoadAsset 은 실존 실증 경로에만.
local PREWARM_ANIM_ROOT =
    "/Game/Pal/Animation/Character/Player/Female/MissileLauncher/"
local PREWARM_ANIM_ASSETS = {
    PREWARM_ANIM_ROOT
        .. "AS_Player_Female_Aim_MissileLauncher"
        .. ".AS_Player_Female_Aim_MissileLauncher",
    PREWARM_ANIM_ROOT
        .. "AM_Player_Female_Draw_MissileLauncher"
        .. ".AM_Player_Female_Draw_MissileLauncher",
    PREWARM_ANIM_ROOT
        .. "AM_Player_Female_Reload_MultiGuidedMissileLauncher"
        .. ".AM_Player_Female_Reload_MultiGuidedMissileLauncher",
}

-- 발사음(0.8.15): 살보 런처의 NPC 상속 계열엔 사운드 슬롯 참조가
-- 없고(스톡 NPC 런처 동일), 스톡 다연장 슬롯엔 Weapon_Fire 매핑조차
-- 없다(2026-08-22 팩 전수 실증 - 스톡도 이 ID 를 무매핑으로 쏜다).
-- 런처 계열의 실존 발사음 이벤트를 발사 관측마다 조이 위치에
-- 재생한다. 경로는 팩 목록 실증(LoadAsset 실존-경로 규칙 충족),
-- 해석은 예약 콜백(프리웜)에서만, 발사 시점엔 캐시만 쓴다. 재생
-- 형태는 헬기 프로펠러의 실증 패턴(AkGameplayStatics.PostEvent).
local AK_GAMEPLAY_STATICS_DEFAULT =
    "/Script/AkAudio.Default__AkGameplayStatics"
-- 살보 사운드 2종(전부 팩 목록 실증 경로 - LoadAsset 실존-경로 규칙):
--  fire      : 로켓런처 계열 발사음(다연장 슬롯엔 Weapon_Fire 무매핑)
--  explosion : 범용 폭발음. 우리 폭발 액터(BP_ZoeWazaExplosion)의
--              BeginPlay 에서 재생.
-- 비행음은 사용자 판정으로 제외(0.8.15): 스톡 미사일에 원래 비행음이
-- 없고, 대체품(스킬 사운드)을 빌려 붙이지 않는다.
local SALVO_SOUND_EVENTS = {
    fire = {
        package = "/Game/Pal/Sound/Events/SE/Weapon/Gun/RocketLauncher/"
            .. "AKE_Weapon_RocketLauncher_Fire",
        name = "AKE_Weapon_RocketLauncher_Fire",
    },
    -- 0.8.18: 폭발 이벤트 2종(범용·대형)이 위치 재생 디스패치 성공
    -- (posted=true)인데도 무음 - 해당 사운드뱅크가 일반 플레이에서
    -- 로드되지 않는다는 판정. 발사음으로 가청이 실증된 무기 뱅크의
    -- 로켓런처 굉음을 폭발음으로 겸용한다(동일 이벤트, 위치 재생).
    explosion = {
        package = "/Game/Pal/Sound/Events/SE/Weapon/Gun/RocketLauncher/"
            .. "AKE_Weapon_RocketLauncher_Fire",
        name = "AKE_Weapon_RocketLauncher_Fire",
    },
}
-- 폭발 훅 좌표: 모드 전용 클래스(BP_ZoeWazaExplosion)의 BeginPlay.
-- BP 훅은 pre 만 발화(교리 준수) - pre 로 충분하다. 이 클래스는
-- 살보 미사일 폭발뿐 아니라 회피 반격 수류탄의 폭발로도 쓰인다
-- (dodge_counter 공유 자산) - 둘 다 원래 무음이었으므로 폭발음 겸용은
-- 의도된 수용이다(리뷰 지적 명시).
local EXPLOSION_BEGIN_PLAY_HOOK_KEY = "zsf_salvo_explosion_begin_play"
local EXPLOSION_BEGIN_PLAY_HOOK_PATH =
    "/Game/Mods/ZoeSupportFire/Weapons/ZoeExplosions/Blueprints/"
    .. "BP_ZoeWazaExplosion.BP_ZoeWazaExplosion_C:ReceiveBeginPlay"

function MissileSalvo:resolve_salvo_sound_events()
    if self.salvo_sounds == nil then
        self.salvo_sounds = {}
    end
    local ready = 0
    for key, spec in pairs(SALVO_SOUND_EVENTS) do
        local cached = self.salvo_sounds[key]
        if cached ~= nil and self.ue:is_valid(cached).ok then
            ready = ready + 1
        else
            self.salvo_sounds[key] = nil
            local object_path = spec.package .. "." .. spec.name
            local resolved = nil
            local found = self.ue:static_find(object_path)
            if found.ok then
                resolved = found.value
            elseif type(self.ue.load_packaged_object) == "function" then
                local loaded = self.ue:load_packaged_object(
                    spec.package,
                    spec.name
                )
                if loaded.ok and self.ue:is_valid(loaded.value).ok then
                    resolved = loaded.value
                end
            end
            if resolved == nil then
                local raw = self.ue:load_asset(object_path)
                if raw.ok then
                    local again = self.ue:static_find(object_path)
                    if again.ok then
                        resolved = again.value
                    end
                end
            end
            if resolved ~= nil then
                self.salvo_sounds[key] = resolved
                ready = ready + 1
            end
        end
    end
    return ready
end

function MissileSalvo:post_salvo_sound(key, actor)
    local event = self.salvo_sounds ~= nil and self.salvo_sounds[key] or nil
    if event == nil or not self.ue:is_valid(event).ok then
        return false
    end
    if actor == nil or not self.ue:is_valid(actor).ok then
        return false
    end
    local statics = self.ue:static_find(AK_GAMEPLAY_STATICS_DEFAULT)
    if not statics.ok then
        return false
    end
    local posted = self.ue:method(
        statics.value,
        "PostEvent",
        nil,
        event,
        actor,
        0,
        nil,
        true
    )
    return posted.ok
end

function MissileSalvo:play_fire_sound(record)
    return self:post_salvo_sound("fire", record.zoe_actor)
end

-- 폭발음은 위치 재생(0.8.17): BeginPlay pre 시점의 폭발 액터는 컴포넌트
-- 등록 전이라 액터 부착형 PostEvent 가 5/5 실패했다(0.8.16 실게임
-- posted=false 실증). 스폰 트랜스폼은 이미 유효하므로 위치를 읽어
-- PostEventAtLocation(이벤트, 위치, 방향, 월드컨텍스트)으로 재생한다.
function MissileSalvo:post_salvo_sound_at_location(key, actor)
    local event = self.salvo_sounds ~= nil and self.salvo_sounds[key] or nil
    if event == nil or not self.ue:is_valid(event).ok then
        return false, "event_unavailable"
    end
    if actor == nil or not self.ue:is_valid(actor).ok then
        return false, "actor_invalid"
    end
    local location = self.ue:method(actor, "K2_GetActorLocation", nil)
    if not location.ok then
        return false, "location_unreadable"
    end
    local ok, vector = pcall(function()
        local value = unwrap(location.value)
        return { X = value.X, Y = value.Y, Z = value.Z }
    end)
    if not ok or type(vector) ~= "table" then
        return false, "location_shape"
    end
    local statics = self.ue:static_find(AK_GAMEPLAY_STATICS_DEFAULT)
    if not statics.ok then
        return false, "statics_unavailable"
    end
    local posted = self.ue:method(
        statics.value,
        "PostEventAtLocation",
        nil,
        event,
        vector,
        { Pitch = 0.0, Yaw = 0.0, Roll = 0.0 },
        actor
    )
    return posted.ok, posted.ok and "posted" or "dispatch_failed"
end

function MissileSalvo:on_explosion_begin_play(explosion_param)
    local explosion = self.ue:unwrap_once(explosion_param)
    if not explosion.ok then
        return nil
    end
    local posted, route = self:post_salvo_sound_at_location(
        "explosion",
        explosion.value
    )
    -- 캐시 미해석(세대 경계 등)이면 예약 콜백으로 재해석을 건다 -
    -- 이번 폭발은 놓치지만 같은 전투의 다음 폭발부터 회복한다.
    if route == "event_unavailable"
        and self.root.actions ~= nil
        and type(self.root.actions.schedule) == "function"
    then
        local token = self.root:make_actor_token(self.root:next_action_id())
        self.root.actions:schedule(
            "missile_salvo:sound_reresolve",
            0,
            token,
            function()
                self:resolve_salvo_sound_events()
                return Result.ok(true, "sounds_reresolved", "missile_salvo")
            end
        )
    end
    self.logger:emit("INFO", "missile_salvo_explosion_sound", {
        posted = posted,
        route = route,
    })
    return nil
end

-- 미사일 피해 오버라이드(0.9.0): 살보 미사일의 기저 피해는 아이템
-- AttackValue(1600)가 스폰 시 탄에 스탬프된다 - 무기(PalWeaponBase)엔
-- 쓰기 표면이 없고(델리게이트 판독뿐) PalBullet:SetWeaponDamage 가
-- 유일한 실증 쓰기 프리미티브다(보너스 로켓·수류탄과 동일 경로).
-- 투사체 BP_ZoeMultiGuidedMissileProjectile 는 모드 전용 클래스라 우리
-- 런처만 발사한다 - 소유자 필터 없이 BeginPlay(pre) 훅으로 탄을 받아
-- 예약 콜백에서 기입한다(훅 콜스택 무변이 법칙). 레벨 계수는 하류
-- 네이티브 계산이 그대로 적용한다(로켓 실증).
local PROJECTILE_BEGIN_PLAY_HOOK_KEY = "p2_zoe_missile_projectile_damage"
local PROJECTILE_HOOK_RETRY_KEY = "missile_salvo:projectile_hook_retry"
local PROJECTILE_HOOK_RETRY_MS = 200
local PROJECTILE_HOOK_RETRY_LIMIT = 8
local PROJECTILE_BEGIN_PLAY_HOOK_PATH =
    "/Game/Mods/ZoeSupportFire/Weapons/ZoeMultiGuidedMissileLauncher"
    .. "/Blueprints/BP_ZoeMultiGuidedMissileProjectile"
    .. ".BP_ZoeMultiGuidedMissileProjectile_C:ReceiveBeginPlay"

function MissileSalvo:set_missile_damage(value)
    local number = tonumber(value)
    if number == nil then
        return false
    end
    self.missile_damage_override = math.floor(number + 0.5)
    self:ensure_projectile_damage_hook()
    return true
end

function MissileSalvo:schedule_projectile_damage_hook_retry()
    if self.projectile_hook_registered == true
        or self.root.actions == nil
        or type(self.root.actions.schedule) ~= "function"
    then
        return false
    end
    -- Retiring a party context advances the actor generation without clearing
    -- this service. Reset its budget before checking the per-generation cap.
    local generation = tonumber(self.root.actor_generation)
    if self.projectile_hook_retry_generation ~= generation then
        self.projectile_hook_retry_generation = generation
        self.projectile_hook_retry_attempts = 0
    end
    if self.projectile_hook_retry_attempts
        >= PROJECTILE_HOOK_RETRY_LIMIT
    then
        return false
    end
    self.projectile_hook_retry_attempts =
        self.projectile_hook_retry_attempts + 1
    local token = self.root:make_actor_token(self.root:next_action_id())
    local scheduled = self.root.actions:schedule(
        PROJECTILE_HOOK_RETRY_KEY,
        PROJECTILE_HOOK_RETRY_MS,
        token,
        function()
            self:ensure_projectile_damage_hook(true)
            return Result.ok(true, "projectile_hook_retry_complete",
                "missile_salvo_projectile_hook")
        end
    )
    return scheduled.ok == true
end

function MissileSalvo:ensure_projectile_damage_hook(retry_allowed)
    if self.active ~= true
        or self.hooks == nil
        or self.projectile_hook_registered == true
    then
        return
    end
    -- 투사체 BP 클래스는 첫 런처 스폰 전엔 로드돼 있지 않다 - 그 상태의
    -- RegisterHook 은 dispatch_failed ERROR 로 찍힌다(12:30 실측 스팸).
    -- 클래스가 보일 때까지 조용히 대기하고 프리웜마다 재시도한다
    -- (native_target ensure_boundary 와 동일 계약).
    local found = self.ue:static_find(PROJECTILE_BEGIN_PLAY_HOOK_PATH)
    if not found.ok then
        if retry_allowed == true then
            self:schedule_projectile_damage_hook_retry()
        end
        return false
    end
    local registered = self.hooks:register_hook(
        PROJECTILE_BEGIN_PLAY_HOOK_KEY,
        PROJECTILE_BEGIN_PLAY_HOOK_PATH,
        function(projectile_param)
            return self:on_projectile_begin_play(projectile_param)
        end,
        nil
    )
    -- BP 클래스는 팩과 함께 늦게 로드될 수 있다 - 실패는 다음
    -- 프리웜에서 자가 재시도한다(사운드 훅과 동일 계약).
    self.projectile_hook_registered = registered.ok
        or registered.code == "duplicate_registration"
    if self.projectile_hook_registered == true then
        self.projectile_hook_retry_attempts = 0
        return true
    end
    if retry_allowed == true then
        self:schedule_projectile_damage_hook_retry()
    end
    return false
end

function MissileSalvo:on_projectile_begin_play(projectile_param)
    local value = self.missile_damage_override
    if value == nil then
        return nil
    end
    local projectile = self.ue:unwrap_once(projectile_param)
    if not projectile.ok or projectile.value == nil then
        return nil
    end
    local actor = projectile.value
    if self.root.actions == nil
        or type(self.root.actions.schedule) ~= "function"
    then
        return nil
    end
    local token = self.root:make_actor_token(self.root:next_action_id())
    local deployment_serial = token.deployment_serial
    self.root.actions:schedule(
        "missile_salvo:projectile_damage",
        0,
        token,
        function()
            if deployment_serial ~= nil
                and deployment_serial
                    ~= tonumber(self.root.deployment_serial)
            then
                return Result.ok(
                    false,
                    "projectile_damage_deployment_stale",
                    "missile_salvo_projectile_damage"
                )
            end
            if not self.ue:is_valid(actor).ok then
                return Result.ok(false, "projectile_gone",
                    "missile_salvo_projectile_damage")
            end
            local written = self.ue:method(
                actor,
                "SetWeaponDamage",
                nil,
                value
            )
            if self.missile_damage_logged_value ~= value then
                self.missile_damage_logged_value = value
                self.logger:emit("INFO", "missile_damage_override_applied", {
                    damage = value,
                    written = written.ok == true,
                })
            end
            return Result.ok(written.ok, "projectile_damage_written",
                "missile_salvo_projectile_damage")
        end
    )
    return nil
end

function MissileSalvo:ensure_sound_hooks()
    if self.hooks == nil or self.sound_hooks_registered == true then
        return
    end
    local explosion = self.hooks:register_hook(
        EXPLOSION_BEGIN_PLAY_HOOK_KEY,
        EXPLOSION_BEGIN_PLAY_HOOK_PATH,
        function(explosion_param)
            return self:on_explosion_begin_play(explosion_param)
        end,
        nil
    )
    -- 실패 시 재시도는 다음 프리웜인데, 프리웜은 월드 세션당 1회
    -- 성격(missile_ready_at==0 분기)이라 사실상 맵 전환/재로드
    -- 시점이다 - 저하 한정이므로 수용. 중복 등록은 레지스트리가
    -- 거부하며 훅은 이미 살아 있으므로 성공으로 센다(리뷰 반영).
    local registered = explosion.ok
        or explosion.code == "duplicate_registration"
    self.sound_hooks_registered = registered
    self.logger:emit("INFO", "missile_salvo_sound_hooks", {
        explosion_hook = registered,
    })
end

function MissileSalvo:prewarm_launcher_animations()
    -- 사운드 해석·훅 등록은 캐시/플래그 자가 가드라 세대 가드 밖에서
    -- 매 프리웜마다 재시도한다(초기 월드에서 실패했어도 자가 회복).
    local sounds_ready = self:resolve_salvo_sound_events()
    self:ensure_sound_hooks()
    self:ensure_projectile_damage_hook()
    if self.anim_prewarm_generation == self.root.actor_generation then
        return
    end
    self.anim_prewarm_generation = self.root.actor_generation
    -- 로드 3건을 한 프레임에 몰지 않는다(1단계 최적화): 0/250/500ms
    -- 단발 3개로 분산해 전투 중 소환의 단일 프레임 로드 스파이크를
    -- 없앤다. 5초 정착 창 안에 여유 있게 끝나므로 첫 살보 동결 방지
    -- 효과는 동일하고, 완료 로그가 그 검증을 겸한다. 예약이 불가능한
    -- 환경에서만 종전대로 동기 연속 로드한다.
    local progress = {
        failed = 0,
        loaded = 0,
        pending = #PREWARM_ANIM_ASSETS,
    }
    local function load_one(path)
        local result = self.ue:load_asset(path)
        if result.ok then
            progress.loaded = progress.loaded + 1
        else
            progress.failed = progress.failed + 1
        end
        progress.pending = progress.pending - 1
        if progress.pending <= 0 then
            self.logger:emit("INFO", "missile_salvo_anim_prewarm", {
                assets_failed = progress.failed,
                assets_loaded = progress.loaded,
                sound_hooks = self.sound_hooks_registered == true,
                sounds_ready = sounds_ready,
            })
        end
    end
    local actions = self.root.actions
    if actions ~= nil and type(actions.schedule) == "function"
        and type(self.root.make_actor_token) == "function"
    then
        for index, path in ipairs(PREWARM_ANIM_ASSETS) do
            local token =
                self.root:make_actor_token(self.root:next_action_id())
            local scheduled = actions:schedule(
                "missile_salvo:anim_prewarm_load:" .. tostring(index),
                (index - 1) * 250,
                token,
                function()
                    load_one(path)
                    return Result.ok(
                        true,
                        "missile_salvo_anim_prewarm_load",
                        "missile_salvo_prewarm"
                    )
                end
            )
            if not scheduled.ok then
                load_one(path)
            end
        end
        return
    end
    for _, path in ipairs(PREWARM_ANIM_ASSETS) do
        load_one(path)
    end
end

-- 등록 사슬(생성기 인스턴스당 1회, 멱등): 생성기는 네이티브
-- CreateWeapon 이 재생성 때마다 새로 스폰하는 일회용 객체라
-- (BP_NPC_Base_C:CreateWeapon -> SpawnObject) 메모는 인스턴스 주소로
-- 잠근다. 맵 패치는 verify-first: 쿡드 GrassBoss 생성기 CDO 가 이미
-- 14 -> 런처 아이템을 굽고 있으면 Add 없이 통과한다. 모든 실패
-- 문자열을 이벤트에 남긴다 - 라이브 판정 근거가 이 이벤트 하나다.
function MissileSalvo:ensure_registration(record)
    local generator = self:get_generator(record.zoe_actor)
    if generator == nil then
        return false, "generator_unavailable"
    end
    record.generator = generator
    local generator_address = "unknown"
    local address = self.ue:address(generator)
    if address.ok then
        generator_address = tostring(address.value)
    end
    if self.registration ~= nil
        and self.registration.generation == self.root.actor_generation
        and self.registration.generator_address == generator_address
        and self.registration.ok == true
    then
        return true
    end
    -- 클래스 선탐침은 진단용이다(생성 자체는 생성기 -> 아이템 ->
    -- PalSchema actorClass 경로가 해석한다). 실패는 기록만 한다.
    local class_found = self.ue:static_find(LAUNCHER_CLASS_OBJECT)
    if not class_found.ok
        and type(self.ue.load_packaged_object) == "function"
    then
        local packaged = self.ue:load_packaged_object(
            LAUNCHER_CLASS_PACKAGE,
            LAUNCHER_CLASS_NAME
        )
        class_found = packaged
    end
    local item_name = self.ue:fname(LAUNCHER_ITEM_NAME)
    if not item_name.ok then
        return false, "launcher_item_name_unavailable"
    end
    local generator_class = "unreadable"
    local gclass = self.ue:method_object(generator, "GetClass")
    if gclass.ok then
        local gname = self.ue:method(gclass.value, "GetFullName", nil)
        if gname.ok then
            generator_class = tostring(unwrap(gname.value))
        end
    end
    local patched = 0
    local fields = {
        generator_address = generator_address,
        generator_class = generator_class,
        launcher_class = class_found.ok,
        serial = record.serial,
    }
    local prefixes = {
        WeaponIDMap = "normal",
        WeaponIDMap_Otomo = "otomo",
    }
    for _, map_name in ipairs({ "WeaponIDMap", "WeaponIDMap_Otomo" }) do
        local prefix = prefixes[map_name]
        local route = "map_unreadable"
        local read = self.ue:member(generator, map_name, non_nil)
        local map = read.ok and unwrap(read.value) or nil
        if not read.ok then
            fields[prefix .. "_read_err"] = truncate_error(read.message)
        end
        if map ~= nil then
            -- 선판독. 이 UE4SS 계열의 Find 는 부재 키에서 던질 수
            -- 있다 - 던짐과 부재를 구분해 기록한다.
            local find_pre = Result.call(
                "map_find_pre:" .. map_name,
                function()
                    local found = map:Find(LAUNCHER_WEAPON_TYPE)
                    if found == nil then
                        return "absent"
                    end
                    return fname_text(found) or "unreadable"
                end
            )
            local pre_value = find_pre.ok and tostring(find_pre.value) or nil
            fields[prefix .. "_find_pre"] = pre_value
                or ("ERR " .. truncate_error(find_pre.message))
            if pre_value == LAUNCHER_ITEM_NAME then
                route = "preexisting"
                patched = patched + 1
            else
                local added = Result.call(
                    "map_add:" .. map_name,
                    function()
                        map:Add(LAUNCHER_WEAPON_TYPE, item_name.value)
                        return true
                    end
                )
                fields[prefix .. "_add_ok"] = added.ok
                if not added.ok then
                    fields[prefix .. "_add_err"] =
                        truncate_error(added.message)
                end
                local find_post = Result.call(
                    "map_find_post:" .. map_name,
                    function()
                        local found = map:Find(LAUNCHER_WEAPON_TYPE)
                        if found == nil then
                            return "absent"
                        end
                        return fname_text(found) or "unreadable"
                    end
                )
                local post_value = find_post.ok
                    and tostring(find_post.value) or nil
                fields[prefix .. "_find_post"] = post_value
                    or ("ERR " .. truncate_error(find_post.message))
                if post_value == LAUNCHER_ITEM_NAME then
                    route = "patched"
                    patched = patched + 1
                elseif added.ok
                    and post_value ~= nil
                    and post_value ~= "absent"
                then
                    -- 키는 존재하고 Add 도 던지지 않았지만 값 문자열을
                    -- 정확히 복원하지 못한 경우. 등록은 통과시킨다 -
                    -- 문자열 판독은 하드 게이트가 아니다. 진짜 게이트는
                    -- 하류의 생성 검증(생성된 무기 클래스가 우리 런처
                    -- BP 인지)이고, 잘못된 항목이면 그쪽에서
                    -- generate_verify_timeout 으로 끝난다.
                    route = "patched_unverified_text"
                    patched = patched + 1
                else
                    route = "patch_failed"
                end
            end
        end
        fields[prefix .. "_route"] = route
    end
    -- 소총 아이템 교체(0.8.21): 실패해도 스톡 소총이 남으므로
    -- fail-open(등록 성패와 무관). 같은 관용 패턴, 판정은 로그로.
    local rifle_item = self.ue:fname(RIFLE_ITEM_NAME)
    if rifle_item.ok then
        for _, map_name in ipairs({ "WeaponIDMap", "WeaponIDMap_Otomo" }) do
            local prefix = prefixes[map_name] .. "_rifle"
            local route = "map_unreadable"
            local read = self.ue:member(generator, map_name, non_nil)
            local map = read.ok and unwrap(read.value) or nil
            if map ~= nil then
                local find_pre = Result.call(
                    "map_find_pre_rifle:" .. map_name,
                    function()
                        local found = map:Find(RIFLE_WEAPON_TYPE)
                        if found == nil then
                            return "absent"
                        end
                        return fname_text(found) or "unreadable"
                    end
                )
                local pre_value = find_pre.ok
                    and tostring(find_pre.value) or nil
                if pre_value == RIFLE_ITEM_NAME then
                    route = "preexisting"
                else
                    local added = Result.call(
                        "map_add_rifle:" .. map_name,
                        function()
                            map:Add(RIFLE_WEAPON_TYPE, rifle_item.value)
                            return true
                        end
                    )
                    route = added.ok and "patched" or "patch_failed"
                    if not added.ok then
                        fields[prefix .. "_add_err"] =
                            truncate_error(added.message)
                    end
                end
            end
            fields[prefix .. "_route"] = route
        end
    end
    local ok = patched >= 1
    fields.maps_patched = patched
    fields.ok = ok
    self.registration = {
        generation = self.root.actor_generation,
        generator_address = generator_address,
        ok = ok,
    }
    self.logger:emit("INFO", "missile_salvo_registration", fields)
    if not ok then
        return false, "weapon_map_patch_failed"
    end
    return true
end

-- 2단계: 런처 생성. 생성기가 무기 맵을 통해 아이템 -> BP 클래스를
-- 해석한다. IsDefaultEquip=false 라 가시적 스왑 애니메이션 경로를 탄다.
function MissileSalvo:step_generate(record)
    local ok, reason = self:ensure_registration(record)
    if not ok then
        return self:finish_salvo(record, "CANCELLED", reason)
    end
    local generator = record.generator or self:get_generator(record.zoe_actor)
    if generator == nil then
        return self:finish_salvo(record, "CANCELLED", "generator_unavailable")
    end
    record.generator = generator
    -- 변이 추적: 여기서부터 무기 시스템을 건드린다. 디스패치 실패도
    -- 보수적으로 변이로 센다.
    record.weapon_mutated = true
    local generated = self.ue:method(
        generator,
        "GenerateWeapn",
        nil,
        LAUNCHER_WEAPON_TYPE,
        false
    )
    if not generated.ok then
        return self:finish_salvo(record, "CANCELLED", "generate_dispatch_failed")
    end
    return self:step_verify_generate(record)
end

function MissileSalvo:step_verify_generate(record)
    local generator = record.generator
    local weapon = nil
    pcall(function()
        weapon = unwrap(generator.WeaponActorBP)
    end)
    local class_name = nil
    if weapon ~= nil and self.ue:is_valid(weapon).ok then
        local class = self.ue:method_object(weapon, "GetClass")
        if class.ok then
            local name = self.ue:method(class.value, "GetFullName", nil)
            if name.ok then
                class_name = tostring(unwrap(name.value))
            end
        end
    end
    local launcher_address = weapon ~= nil and self.ue:address(weapon) or nil
    if class_name == nil
        or class_name:find(LAUNCHER_CLASS_FRAGMENT, 1, true) == nil
        or launcher_address == nil
        or not launcher_address.ok
    then
        record.generate_samples = record.generate_samples + 1
        if record.generate_samples > GENERATE_MAX_SAMPLES then
            return self:finish_salvo(
                record,
                "CANCELLED",
                "generate_verify_timeout"
            )
        end
        return self:schedule_equip_step(record, EQUIP_STEP_MS, function()
            return self:step_verify_generate(record)
        end)
    end
    record.launcher = weapon
    record.launcher_address = tostring(launcher_address.value)
    -- The generated launcher is positive evidence that its packaged
    -- projectile dependency is entering the object system.  Retry only the
    -- known hook path for a bounded 1.6 seconds; the item AttackValue=1600
    -- remains the safe damage source if the UFunction is still unavailable.
    if self.projectile_hook_retry_generation
        ~= tonumber(self.root.actor_generation)
    then
        self.projectile_hook_retry_generation =
            tonumber(self.root.actor_generation)
        self.projectile_hook_retry_attempts = 0
    end
    self:ensure_projectile_damage_hook(true)
    return self:step_equip(record)
end

-- 3단계: 장착. 액션 슬롯 선점(구르기 중엔 건드리지 않음) + 핑크 재질
-- 선적용 + ChangeWeapon/EquipWeapon + 재적용. 그리고 정지 lease.
function MissileSalvo:step_equip(record)
    local shooter = record.shooter
    local generator = record.generator
    local weapon = record.launcher
    if shooter == nil or generator == nil or weapon == nil
        or not self.ue:is_valid(weapon).ok
    then
        return self:finish_salvo(record, "CANCELLED", "equip_prereq_missing")
    end
    -- Keep movement held after step_trigger releases AI evaluation for aim.
    -- This scheduled boundary never adds a mutation to the native target hook.
    self:acquire_move_hold(record.zoe_actor)
    -- 정지 lease: 장착 중 AI 평가를 멈춘다(예약 경로에서만).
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
        if type(lease) == "table" and lease.actions_comp ~= nil then
            lease.actions_comp_address = object_address(
                self.ue,
                lease.actions_comp
            )
        end
        self.protection.stillness = lease
        self.logger:emit("INFO", "missile_salvo_hold_still", {
            acquired = lease ~= nil,
            at = "equip",
            reason = lease_reason,
            serial = record.serial,
        })
    end
    -- 액션 슬롯 선점: 실행 중 근접/스텝이 장착을 무시하던 결함의 방지.
    if not self:is_dodge_rolling() then
        pcall(function()
            local action_component = self.ue:method_object(
                record.zoe_actor,
                "GetActionComponent"
            )
            local component = action_component.ok
                and action_component.value or nil
            if component == nil then
                local read = self.ue:member(
                    record.zoe_actor,
                    "ActionComponent",
                    non_nil
                )
                component = read.ok and unwrap(read.value) or nil
            end
            if component ~= nil then
                local empty = self.ue:method(component, "ActionIsEmpty", nil)
                if empty.ok and unwrap(empty.value) == false then
                    self.ue:method(component, "CancelAllAction", nil)
                end
            end
        end)
    end
    -- 스톡 재질 프레임 노출 방지: 숨김 -> 재질 -> 교체 -> 재적용 -> 표시.
    pcall(function()
        weapon:SetActorHiddenInGame(true)
    end)
    local material = self.ue:static_find(LAUNCHER_MATERIAL_OBJECT)
    if not material.ok
        and type(self.ue.load_packaged_object) == "function"
    then
        material = self.ue:load_packaged_object(
            LAUNCHER_MATERIAL_PACKAGE,
            "MI_ZoeMultiGuidedMissileLauncher"
        )
    end
    local mesh = nil
    if material.ok then
        local mesh_class = self.ue:static_find(
            "/Script/Engine.SkeletalMeshComponent"
        )
        if mesh_class.ok then
            local read = self.ue:method_object(
                weapon,
                "GetComponentByClass",
                mesh_class.value
            )
            mesh = read.ok and read.value or nil
            if mesh ~= nil then
                pcall(function()
                    mesh:SetMaterial(0, material.value)
                end)
            end
        end
    end
    local changed = self.ue:method(shooter, "ChangeWeapon", nil, weapon, true)
    local equipped = self.ue:method(generator, "EquipWeapon", nil)
    if mesh ~= nil and material.ok then
        pcall(function()
            mesh:SetMaterial(0, material.value)
        end)
    end
    pcall(function()
        weapon:SetActorHiddenInGame(false)
    end)
    self.logger:emit("INFO", "missile_salvo_equip_dispatched", {
        change_ok = changed.ok,
        equip_ok = equipped.ok,
        material_primed = mesh ~= nil,
        serial = record.serial,
    })
    return self:step_verify_equip(record)
end

function MissileSalvo:step_verify_equip(record)
    local shooter = record.shooter
    local bound, class_name = self:launcher_binding_current(record)
    local interp_done = false
    if bound then
        pcall(function()
            local elapsed = tonumber(
                unwrap(shooter.ElapsedTimeSinceWeaponChange)
            )
            local interp = tonumber(unwrap(shooter.ChangeWeaponInterpTime))
            if elapsed ~= nil and interp ~= nil then
                interp_done = elapsed >= interp
            end
        end)
    end
    if not bound or not interp_done then
        -- 과도기 판독 불가는 실패가 아니라 대기다(READY 블립 규칙).
        record.equip_samples = record.equip_samples + 1
        if record.equip_samples > EQUIP_MAX_SAMPLES then
            return self:finish_salvo(record, "CANCELLED", "equip_verify_timeout")
        end
        return self:schedule_equip_step(record, EQUIP_STEP_MS, function()
            return self:step_verify_equip(record)
        end)
    end
    -- 탄창 프로브: 아이템 정의가 두 곳(PalSchema JSON vs 쿡드 DT 행)에
    -- 있어 어느 값이 이기는지 라이브만 안다. 3발 정체의 판정 근거.
    local magazine_remaining = "unreadable"
    local magazine_max = "unreadable"
    local weapon = self.ue:method_object(shooter, "GetHasWeapon")
    if weapon.ok then
        local remaining = self.ue:method(
            weapon.value, "GetRemainBulletCount", nil)
        if remaining.ok and tonumber(unwrap(remaining.value)) ~= nil then
            magazine_remaining = tonumber(unwrap(remaining.value))
        end
        local maximum = self.ue:method(
            weapon.value, "GetMaxMagazineSize", nil)
        if maximum.ok and tonumber(unwrap(maximum.value)) ~= nil then
            magazine_max = tonumber(unwrap(maximum.value))
        end
    end
    self.logger:emit("INFO", "missile_salvo_equipped", {
        equip_samples = record.equip_samples,
        launcher_magazine = magazine_remaining,
        launcher_magazine_max = magazine_max,
        serial = record.serial,
        weapon_class = class_name,
    })
    return self:step_trigger(record)
end

function MissileSalvo:set_burst_blueprint_state(
    record,
    active,
    awaiting_shot,
    failed
)
    local weapon = record.launcher
    if weapon == nil or not self.ue:is_valid(weapon).ok then
        return false
    end
    local remaining = math.max(0, SHOTS_REQUIRED - record.shots_fired)
    local written = false
    local ok = pcall(function()
        weapon[BP_FIELD_ACTIVE] = active == true
        weapon[BP_FIELD_REMAINING] = remaining
        weapon[BP_FIELD_SHOTS_FIRED] = record.shots_fired
        weapon[BP_FIELD_AWAITING] = awaiting_shot == true
        weapon[BP_FIELD_FAILED] = failed == true
        written = unwrap(weapon[BP_FIELD_ACTIVE]) == (active == true)
            and tonumber(unwrap(weapon[BP_FIELD_REMAINING])) == remaining
            and tonumber(unwrap(weapon[BP_FIELD_SHOTS_FIRED]))
                == record.shots_fired
            and unwrap(weapon[BP_FIELD_AWAITING])
                == (awaiting_shot == true)
            and unwrap(weapon[BP_FIELD_FAILED]) == (failed == true)
    end)
    return ok and written
end

function MissileSalvo:cancel_burst_timers(reason)
    if self.root.actions == nil
        or type(self.root.actions.cancel) ~= "function"
    then
        return
    end
    local why = reason or "missile_salvo_burst_cancel"
    self.root.actions:cancel(MISSILE_NEXT_PULSE_KEY, why)
    self.root.actions:cancel(MISSILE_SHOT_TIMEOUT_KEY, why)
    self.root.actions:cancel(BURST_TERMINAL_KEY, why)
    self.root.actions:cancel(BURST_WATCHDOG_KEY, why)
end

-- AsyncRegistry 는 같은 key의 현재 항목을 action_id로 구별한다. 취소된
-- 네이티브 콜백이 늦게 도착해도 새 확인 타이머를 지우지 못하도록 각
-- 예약에 고유 action_id를 준다(살보 소유권은 callback의 record 비교가
-- 계속 담당한다).
function MissileSalvo:make_burst_timer_token()
    return self.root:make_actor_token(self.root:next_action_id())
end

-- BP_MultiGuidedMissileLauncher 는 IsCoolTime 이 true 면 OnPullTrigger 를
-- 조용히 버린다. 장착 직후 첫 호출이 이 창과 겹쳐 사라진 실게임 로그가
-- 있으므로 매 펄스 전에 공개 ResetCoolTime 을 호출하고 읽기 가능한 경우
-- false 를 확인한다. 호출이 없는 비정상 자산에만 멤버 쓰기를 보조로 쓴다.
function MissileSalvo:reset_launcher_cooldown(record)
    local weapon = record.launcher
    if weapon == nil or not self.ue:is_valid(weapon).ok then
        return false, "launcher_invalid"
    end
    local reset = self.ue:method(weapon, "ResetCoolTime", nil)
    local readback = self.ue:member(weapon, "IsCoolTime", function(value)
        return unwrap(value) == false, "launcher cooldown remains active"
    end)
    local fallback = false
    if not readback.ok then
        local written = self.ue:set_member(
            weapon,
            "IsCoolTime",
            false,
            function(value)
                return unwrap(value) == false,
                    "launcher cooldown write did not clear"
            end
        )
        fallback = written.ok
        readback = written
    end
    local verified = readback.ok
    self.logger:emit(verified and "DEBUG" or "WARN",
        "missile_salvo_cooldown_reset", {
            fallback = fallback,
            reset_ok = reset.ok,
            serial = record.serial,
            shot = record.shots_fired + 1,
            verified = verified,
        })
    return verified, reset.ok and "reset_method" or "member_fallback"
end

function MissileSalvo:arm_burst_watchdog(record)
    if self.root.actions == nil
        or type(self.root.actions.schedule) ~= "function"
    then
        return Result.err(
            "missile_salvo_scheduler_unavailable",
            "whole-salvo deadline cannot be armed",
            "missile_salvo_watchdog"
        )
    end
    self.root.actions:cancel(BURST_WATCHDOG_KEY, "missile_salvo_watchdog")
    return self.root.actions:schedule(
        BURST_WATCHDOG_KEY,
        BURST_WATCHDOG_MS,
        self:make_burst_timer_token(),
        function()
            if self.record ~= record then
                return Result.ok(
                    false,
                    "missile_salvo_watchdog_stale",
                    "missile_salvo_watchdog"
                )
            end
            if record.terminal_pending == true then
                return self:finish_salvo(
                    record,
                    record.deferred_terminal_status or "CANCELLED",
                    record.deferred_terminal_reason
                        or "deferred_terminal_watchdog"
                )
            end
            return self:finish_salvo(
                record,
                "CANCELLED",
                "salvo_deadline_timeout"
            )
        end
    )
end

-- OnShootBullet after-hook 안에서는 발사한 런처의 상위 OnPullTrigger BP
-- 스택이 아직 돌아오는 중이다. 여기서 GenerateWeapn으로 소총을 만들면
-- 실행 중 UObject를 교체·파괴할 수 있으므로 종단/복귀는 반드시 0ms
-- 다음 게임 스레드 경계로 넘긴다(0.2.39 실게임 검증 순서 복원).
function MissileSalvo:schedule_burst_terminal(record, status, reason)
    if self.record ~= record then
        return Result.ok(
            false,
            "missile_salvo_terminal_stale",
            "missile_salvo_terminal"
        )
    end
    record.awaiting_shot = false
    record.terminal_pending = true
    record.deferred_terminal_status = status
    record.deferred_terminal_reason = reason
    self:set_burst_blueprint_state(
        record,
        false,
        false,
        status ~= "COMPLETED"
    )
    if self.root.actions == nil
        or type(self.root.actions.schedule) ~= "function"
    then
        self.logger:emit("ERROR", "missile_salvo_terminal_defer_failed", {
            reason = "scheduler_unavailable",
            serial = record.serial,
            status = status,
        })
        -- 기존 전체 watchdog이 훅 밖에서 동일 종단을 이어받는다.
        return Result.ok(
            false,
            "missile_salvo_terminal_waiting_for_watchdog",
            "missile_salvo_terminal"
        )
    end
    self.root.actions:cancel(BURST_TERMINAL_KEY, "missile_salvo_terminal")
    local scheduled = self.root.actions:schedule(
        BURST_TERMINAL_KEY,
        0,
        self:make_burst_timer_token(),
        function()
            if self.record ~= record or record.terminal_pending ~= true then
                return Result.ok(
                    false,
                    "missile_salvo_terminal_stale",
                    "missile_salvo_terminal"
                )
            end
            return self:finish_salvo(record, status, reason)
        end
    )
    if not scheduled.ok then
        self.logger:result(
            "ERROR",
            "missile_salvo_terminal_defer_failed",
            scheduled,
            { serial = record.serial, status = status }
        )
        -- 예약 실패도 동기 무기 교체로 폴백하지 않는다. 이미 무장된
        -- 전체 watchdog이 안전한 비훅 경계에서 종단한다.
        return Result.ok(
            false,
            "missile_salvo_terminal_waiting_for_watchdog",
            "missile_salvo_terminal"
        )
    end
    return Result.ok(
        true,
        "missile_salvo_terminal_deferred",
        "missile_salvo_terminal"
    )
end

function MissileSalvo:schedule_shot_timeout(record, expected_shots)
    if self.root.actions == nil
        or type(self.root.actions.schedule) ~= "function"
    then
        return Result.err(
            "missile_salvo_scheduler_unavailable",
            "shot confirmation timeout cannot be armed",
            "missile_salvo_shot_timeout"
        )
    end
    self.root.actions:cancel(
        MISSILE_SHOT_TIMEOUT_KEY,
        "missile_salvo_shot_timeout"
    )
    return self.root.actions:schedule(
        MISSILE_SHOT_TIMEOUT_KEY,
        MISSILE_SHOT_TIMEOUT_MS,
        self:make_burst_timer_token(),
        function()
            return self:on_burst_shot_timeout(record, expected_shots)
        end
    )
end

function MissileSalvo:schedule_next_burst_pulse(record)
    if self.root.actions == nil
        or type(self.root.actions.schedule) ~= "function"
    then
        return Result.err(
            "missile_salvo_scheduler_unavailable",
            "next missile pulse cannot be scheduled",
            "missile_salvo_next_pulse"
        )
    end
    self.root.actions:cancel(MISSILE_NEXT_PULSE_KEY, "missile_salvo_next_pulse")
    return self.root.actions:schedule(
        MISSILE_NEXT_PULSE_KEY,
        MISSILE_INTER_SHOT_DELAY_MS,
        self:make_burst_timer_token(),
        function()
            return self:request_burst_pulse(record, "actual_shot_confirmed")
        end
    )
end

-- Each existing scheduled pulse attempt gets one instantaneous body turn.
-- No rotation policy or controller state is owned, so there is no old yaw to
-- restore. The first native pull can wait until its 450ms retry; that retry
-- must also observe the current target and any intervening native body turn.
function MissileSalvo:align_pulse_facing(record)
    record.facing_attempts = (record.facing_attempts or 0) + 1
    local function owner_reason()
        local owner = self.root.zoe
        if self.record ~= record or record.terminal_pending == true
            or self.active ~= true or self.root.active ~= true
            or type(owner) ~= "table" or owner.context_authorized ~= true
            or owner.context_quarantined == true
            or owner.deployment_active ~= true
        then
            return "owner_context_retired"
        end
        local token = self.root:validate_token(record.token)
        if not token.ok then return token.code end
        if self:is_dodge_rolling() then return "dodge_active" end
        if type(self.root.is_helicopter_session_active) == "function"
            and self.root:is_helicopter_session_active()
        then
            return "helicopter_active"
        end
        return nil
    end
    local function align()
        if record.facing_attempts
            > SHOTS_REQUIRED * (MISSILE_MAX_RETRIES_PER_SHOT + 1)
        then
            return false, "attempt_limit"
        end
        local retired = owner_reason()
        if retired ~= nil then return false, retired end
        local owner = self.root.zoe
        local actor_address = tostring(owner.actor_address)
        local zoe = record.zoe_actor
        if owner.actor_address == nil
            or object_address(self.ue, zoe) ~= actor_address
        then
            return false, "actor_identity_changed"
        end
        local target = self:target_context()
        if not target.ok then return false, target.code end
        if target.value.hostile ~= true or target.value.target == nil then
            return false, "hostile_target_unavailable"
        end
        local origin, origin_reason = numeric_fields(self.ue, zoe,
            "K2_GetActorLocation", { "X", "Y" })
        local destination, target_reason = numeric_fields(self.ue,
            target.value.target, "K2_GetActorLocation", { "X", "Y" })
        local rotation, rotation_reason = numeric_fields(self.ue, zoe,
            "K2_GetActorRotation", { "Pitch", "Yaw", "Roll" })
        if origin == nil then return false, "origin_" .. origin_reason end
        if destination == nil then return false, "target_" .. target_reason end
        if rotation == nil then return false, "rotation_" .. rotation_reason end
        local dx, dy = destination.X - origin.X, destination.Y - origin.Y
        if dx ~= dx or dy ~= dy or math.abs(dx) == math.huge
            or math.abs(dy) == math.huge
        then
            return false, "target_delta_invalid"
        end
        if math.abs(dx) + math.abs(dy) < 0.001 then
            return false, "target_overlaps_actor"
        end
        retired = owner_reason()
        if retired ~= nil then return false, retired end
        -- Recheck the current binding after the reflective reads and before
        -- writing; no foreign shooter, launcher or newly selected actor wins.
        local bound, binding_reason = self:launcher_binding_current(record)
        if not bound then return false, "launcher_" .. tostring(binding_reason) end
        if self.root.combat.selected_target_address ~= target.value.target_address
            or object_address(self.ue, target.value.target) ~= target.value.target_address
        then
            return false, "target_identity_changed"
        end
        retired = owner_reason()
        if retired ~= nil then return false, retired end
        if tostring(self.root.zoe.actor_address) ~= actor_address then
            return false, "actor_identity_changed"
        end
        rotation.Yaw = math.deg(math.atan(dy, dx))
        local changed = self.ue:method(zoe, "K2_SetActorRotation", nil,
            rotation, false)
        if not changed.ok or unwrap(changed.value) ~= true then
            return false, "rotation_set_failed", changed.message
        end
        return true, "aligned"
    end
    local ok, aligned, reason, detail = pcall(align)
    if not ok then
        detail, reason, aligned = aligned, "reflection_failed", false
    end
    if not aligned then
        record.facing_warning_reasons = record.facing_warning_reasons or {}
        local warnings = record.facing_warning_count or 0
        if warnings < SHOTS_REQUIRED
            and not record.facing_warning_reasons[reason]
        then
            record.facing_warning_count = warnings + 1
            record.facing_warning_reasons[reason] = true
            self.logger:emit("WARN", "missile_salvo_facing_skipped", {
                serial = record.serial,
                shot = record.shots_fired + 1,
                attempt = record.attempts_for_shot,
                reason = reason,
                detail = detail ~= nil and truncate_error(detail) or nil,
            })
        end
    end
    return aligned == true, reason
end

function MissileSalvo:request_burst_pulse(record, reason)
    if self.record ~= record
        or record.triggered ~= true
        or record.terminal_pending == true
    then
        return Result.ok(
            false,
            "missile_salvo_pulse_stale",
            "missile_salvo_pulse"
        )
    end
    local weapon = record.launcher
    if weapon == nil or not self.ue:is_valid(weapon).ok then
        return self:finish_salvo(record, "CANCELLED", "launcher_lost")
    end
    local bound, binding_reason = self:launcher_binding_current(record)
    if not bound then
        return self:finish_salvo(
            record,
            "CANCELLED",
            "launcher_unbound:" .. tostring(binding_reason)
        )
    end
    if record.awaiting_shot == true then
        return Result.ok(
            false,
            "missile_salvo_shot_already_pending",
            "missile_salvo_pulse"
        )
    end

    record.attempts_for_shot = record.attempts_for_shot + 1
    record.retries_for_shot = math.max(0, record.attempts_for_shot - 1)
    record.awaiting_shot = true
    local fields_ok = self:set_burst_blueprint_state(
        record,
        true,
        true,
        false
    )
    local timeout = self:schedule_shot_timeout(record, record.shots_fired)
    if not timeout.ok then
        return self:finish_salvo(
            record,
            "CANCELLED",
            "shot_confirmation_timer_failed"
        )
    end

    local cooldown_reset, cooldown_route =
        self:reset_launcher_cooldown(record)
    local requested_shot = record.shots_fired + 1
    local attempt = record.attempts_for_shot
    local facing_aligned, facing_reason = self:align_pulse_facing(record)
    -- A reflected getter can reenter a native recall listener. That listener
    -- already retired the record; do not pull a cached weapon after it returns.
    if self.record ~= record then
        return Result.ok(false, "missile_salvo_pulse_retired",
            "missile_salvo_pulse")
    end
    local pulled = self.ue:method(weapon, "OnPullTrigger", nil)
    self.logger:emit(pulled.ok and "INFO" or "WARN",
        "missile_salvo_pulse_requested", {
            attempt = attempt,
            cooldown_reset = cooldown_reset,
            cooldown_route = cooldown_route,
            fields_verified = fields_ok,
            facing_aligned = facing_aligned,
            facing_reason = facing_reason,
            pull_ok = pulled.ok,
            reason = reason or "unspecified",
            serial = record.serial,
            shot = requested_shot,
        })
    -- OnPullTrigger 실패도 확인 타임아웃이 같은 유계 재시도 경로로
    -- 처리한다. 즉시 종단하면 일시적인 BP 준비 창을 회복할 수 없다.
    return Result.ok(
        pulled.ok,
        pulled.ok and "missile_salvo_pulse_requested"
            or "missile_salvo_pulse_waiting_for_retry",
        "missile_salvo_pulse"
    )
end

function MissileSalvo:on_burst_shot_timeout(record, expected_shots)
    if self.record ~= record
        or record.triggered ~= true
        or record.awaiting_shot ~= true
        or record.shots_fired ~= expected_shots
    then
        return Result.ok(
            false,
            "missile_salvo_shot_timeout_stale",
            "missile_salvo_shot_timeout"
        )
    end
    record.awaiting_shot = false
    self:set_burst_blueprint_state(record, true, false, false)
    if record.retries_for_shot >= MISSILE_MAX_RETRIES_PER_SHOT then
        return self:finish_salvo(
            record,
            "CANCELLED",
            "shot_" .. tostring(expected_shots + 1)
                .. "_confirmation_timeout"
        )
    end
    self.logger:emit("WARN", "missile_salvo_shot_retry", {
        retry = record.retries_for_shot + 1,
        serial = record.serial,
        shot = expected_shots + 1,
    })
    return self:request_burst_pulse(record, "shot_confirmation_retry")
end

-- 4단계: 관측자를 먼저 열고 5초 전체 제한을 건 뒤 첫 1발을 요청한다.
-- 구르기 중엔 진입만 유계 지연한다. 이후에는 실제 발사 확인만 다음
-- 펄스를 열며, 표적 캐시 소실만으로 진행 중인 원자적 살보를 취소하지
-- 않는다.
function MissileSalvo:step_trigger(record)
    if self:is_dodge_rolling() then
        record.defer_count = record.defer_count + 1
        self.root.missile_salvo.dodge_defers =
            self.root.missile_salvo.dodge_defers + 1
        if record.defer_count > MAX_DODGE_DEFERS then
            return self:finish_salvo(record, "CANCELLED", "dodge_defer_exhausted")
        end
        return self:schedule_equip_step(record, DODGE_DEFER_MS, function()
            return self:step_trigger(record)
        end)
    end
    local weapon = record.launcher
    if weapon == nil or not self.ue:is_valid(weapon).ok then
        return self:finish_salvo(record, "CANCELLED", "launcher_lost")
    end
    -- 무기 정체 재확인: 트리거 직전 GetHasWeapon 이 여전히 런처여야 한다.
    local bound, binding_reason = self:launcher_binding_current(record)
    if not bound then
        return self:finish_salvo(
            record,
            "CANCELLED",
            "launcher_unbound:" .. tostring(binding_reason)
        )
    end
    -- 발 관측: OnShootBullet 릴레이. 슈터 주소 일치 + 무기 정체 재확인.
    local observer = self.root.shot_observer_service
    if observer == nil
        or type(observer.add_shot_observer) ~= "function"
    then
        return self:finish_salvo(
            record,
            "CANCELLED",
            "shot_observer_unavailable"
        )
    end
    local shooter_address = self.ue:address(record.shooter)
    record.shooter_address = shooter_address.ok
        and tostring(shooter_address.value) or nil
    local observed = observer:add_shot_observer(
        SHOT_OBSERVER_KEY,
        function(shooter, address)
            return self:on_burst_shot(record, shooter, address)
        end,
        function()
            return self.record == record and record.triggered == true
        end,
        true
    )
    if not observed.ok or record.shooter_address == nil then
        return self:finish_salvo(
            record,
            "CANCELLED",
            "shot_observer_registration_failed"
        )
    end

    record.attempts_for_shot = 0
    record.retries_for_shot = 0
    record.awaiting_shot = false
    record.triggered = true
    self.root.missile_salvo.state = S.FIRING
    local fields_ok = self:set_burst_blueprint_state(
        record,
        true,
        false,
        false
    )
    local watchdog = self:arm_burst_watchdog(record)
    if not watchdog.ok then
        return self:finish_salvo(
            record,
            "CANCELLED",
            "salvo_deadline_timer_failed"
        )
    end
    -- 조준 추적 복원(0.8.3): 트리거가 당겨진 순간 정지 리스를 조기
    -- 해제한다. 정지는 장착 창의 액션 경합 방지용인데 버스트까지
    -- 유지하면 컨트롤러 ActionsComp 틱과 함께 네이티브 조준 갱신도
    -- 얼어, 표적이 튕겨나가면 조준이 따라가지 못한다(2026-08-22 사용자
    -- 보고). 슈퍼아머·회피 양보·피해 감산 등 나머지 보호 창은 복원
    -- 완료까지 유지된다.
    if self.protection ~= nil and self.protection.stillness ~= nil then
        local helicopter_owned =
            type(self.root.is_helicopter_session_active) == "function"
            and self.root:is_helicopter_session_active() == true
        local stillness_restored = SalvoStillness.release_and_repair(
            self.ue,
            self.protection.stillness,
            record.zoe_actor,
            helicopter_owned
        )
        self.protection.stillness = nil
        self.logger:emit("INFO", "missile_salvo_stillness_released_early", {
            restored = stillness_restored == true,
            serial = record.serial,
        })
    end
    self.logger:emit("INFO", "missile_salvo_triggered", {
        fields_verified = fields_ok,
        serial = record.serial,
        sequencing = "ACTUAL_SHOT_CONFIRMED_FOUR_PULSES",
    })
    return self:request_burst_pulse(record, "salvo_start")
end

-- At most four read-only samples per salvo, attached to actual confirmations.
-- INFO-off does no reflection; failed diagnostic reads cannot cancel a shot.
function MissileSalvo:emit_motion_probe(record)
    if not log_enabled(self.logger, "INFO")
        or record.shots_fired < 1 or record.shots_fired > SHOTS_REQUIRED
        or record.motion_probe_shot == record.shots_fired
    then
        return
    end
    record.motion_probe_shot = record.shots_fired
    local fields = {
        serial = record.serial,
        shot = record.shots_fired,
        speed_cm_s = "unreadable",
        velocity_x = "unreadable",
        velocity_y = "unreadable",
        velocity_z = "unreadable",
        body_yaw = "unreadable",
        body_target_angle_deg = "unreadable",
        facing_dot = "unreadable",
        shooter_target_dot = "unreadable",
        shooter_direction_status = "not_sampled",
        move_disabled = "unreadable",
        actions_tick = "unreadable",
        ai_action_class = "unreadable",
        npc_action_class = "unreadable",
    }
    local function numbers(owner, method, names)
        return numeric_fields(self.ue, owner, method, names)
    end
    local function action_class(component, method)
        local action = self.ue:method_object(component, method)
        if not action.ok then return "none_or_unreadable" end
        local class = self.ue:method_object(action.value, "GetClass")
        if not class.ok then return "unreadable" end
        local name = self.ue:method(class.value, "GetFullName", nil)
        return name.ok and tostring(unwrap(name.value)) or "unreadable"
    end
    pcall(function()
        local zoe = record.zoe_actor
        local velocity = numbers(zoe, "GetVelocity", { "X", "Y", "Z" })
        if velocity ~= nil then
            fields.velocity_x, fields.velocity_y, fields.velocity_z =
                velocity.X, velocity.Y, velocity.Z
            fields.speed_cm_s = math.sqrt(velocity.X * velocity.X
                + velocity.Y * velocity.Y + velocity.Z * velocity.Z)
        end
        local rotation = numbers(zoe, "K2_GetActorRotation", { "Yaw" })
        if rotation ~= nil then fields.body_yaw = rotation.Yaw end
        local movement = self:resolve_movement(zoe)
        local disabled = self.ue:method(movement, "IsMoveDisabled", nil)
        if disabled.ok and type(unwrap(disabled.value)) == "boolean" then
            fields.move_disabled = unwrap(disabled.value)
        end
        local controller = self.ue:method_object(zoe, "GetController")
        if controller.ok then
            local read = self.ue:member(controller.value, "ActionsComp", non_nil)
            local comp = read.ok and unwrap(read.value) or nil
            local tick = self.ue:method(comp, "IsComponentTickEnabled", nil)
            if tick.ok and type(unwrap(tick.value)) == "boolean" then
                fields.actions_tick = unwrap(tick.value)
            end
            fields.ai_action_class = action_class(comp, "GetCurrentAction_BP")
        end
        local action_component = self.ue:method_object(zoe, "GetActionComponent")
        if action_component.ok then
            fields.npc_action_class = action_class(action_component.value,
                "GetCurrentAction")
        end
        local target = self:target_context()
        if not target.ok or target.value.hostile ~= true then return end
        fields.target_address = target.value.target_address
        local origin = numbers(zoe, "K2_GetActorLocation", { "X", "Y" })
        local destination = numbers(target.value.target,
            "K2_GetActorLocation", { "X", "Y" })
        if origin == nil or destination == nil then return end
        local dx, dy = destination.X - origin.X, destination.Y - origin.Y
        local length = math.sqrt(dx * dx + dy * dy)
        if length < 0.001 then return end
        dx, dy = dx / length, dy / length
        if rotation ~= nil then
            local yaw = math.rad(rotation.Yaw)
            fields.facing_dot = math.cos(yaw) * dx + math.sin(yaw) * dy
            fields.body_target_angle_deg =
                (math.deg(math.atan(dy, dx)) - rotation.Yaw + 180) % 360 - 180
        end
        local direction, direction_status, direction_error = numbers(record.shooter,
            "GetTargetDirection", { "X", "Y" })
        fields.shooter_direction_status = direction_status
        fields.shooter_direction_error = direction_error ~= nil
            and truncate_error(direction_error) or nil
        if direction ~= nil then
            fields.shooter_direction_x, fields.shooter_direction_y =
                direction.X, direction.Y
            local size = math.sqrt(direction.X * direction.X
                + direction.Y * direction.Y)
            if size >= 0.001 then
                fields.shooter_target_dot =
                    (direction.X * dx + direction.Y * dy) / size
            else
                fields.shooter_direction_status = "zero_xy"
            end
        end
    end)
    self.logger:emit("INFO", "missile_salvo_motion", fields)
end

function MissileSalvo:on_burst_shot(record, _shooter, shooter_address)
    if self.record ~= record
        or record.triggered ~= true
        or record.terminal_pending == true
    then
        return false
    end
    if record.shooter_address == nil
        or shooter_address == nil
        or tostring(shooter_address) ~= record.shooter_address
    then
        return false
    end
    -- 발마다 무기 정체를 재확인한다(교체 경합 방어).
    local bound = self:launcher_binding_current(record)
    if not bound then
        return false
    end
    if record.awaiting_shot ~= true then
        return false
    end
    if self.root.actions ~= nil
        and type(self.root.actions.cancel) == "function"
    then
        self.root.actions:cancel(
            MISSILE_SHOT_TIMEOUT_KEY,
            "actual_shot_observed"
        )
        self.root.actions:cancel(
            MISSILE_NEXT_PULSE_KEY,
            "actual_shot_observed"
        )
    end
    record.awaiting_shot = false
    record.shots_fired = record.shots_fired + 1
    record.attempts_for_shot = 0
    record.retries_for_shot = 0
    self.root.missile_salvo.shots_fired_total =
        self.root.missile_salvo.shots_fired_total + 1
    self:set_burst_blueprint_state(
        record,
        record.shots_fired < SHOTS_REQUIRED,
        false,
        false
    )
    local fire_sound = self:play_fire_sound(record)
    self.logger:emit("INFO", "missile_salvo_shot", {
        action_id = record.action_id,
        fire_sound = fire_sound,
        firing_route = "EQUIPPED_NATIVE",
        serial = record.serial,
        shot = record.shots_fired,
        shots_required = SHOTS_REQUIRED,
    })
    self:emit_motion_probe(record)
    if record.shots_fired == SHOTS_REQUIRED then
        self:schedule_burst_terminal(
            record,
            "COMPLETED",
            "all_shots_fired"
        )
    else
        local scheduled = self:schedule_next_burst_pulse(record)
        if not scheduled.ok then
            self:schedule_burst_terminal(
                record,
                "CANCELLED",
                "next_shot_timer_failed"
            )
        end
    end
    return true
end

-- 트리거 해제 사슬: 당김의 짝. 0.8.10 실게임이 근원을 자백했다 -
-- 무기 레벨 OnReleaseTrigger 가 ok 를 돌려줘도 슈터 컴포넌트의
-- bIsShooting 류 플래그는 별개 상태라 그대로 걸린 채 남고, 전투가
-- 끝나도 무기 없는 사격(맨손 PullTrigger = 주먹질 루프)이 영구
-- 지속된다(+3초 프로브 shooter_is_shooting=true 실증). 그래서 해제는
-- 폴백이 아니라 무기·슈터 양쪽 무조건 쌍으로 간다.
function MissileSalvo:release_trigger_chain(record)
    local weapon_released = false
    if record.launcher ~= nil and self.ue:is_valid(record.launcher).ok then
        weapon_released = self.ue:method(
            record.launcher,
            "OnReleaseTrigger",
            nil
        ).ok
        pcall(function()
            record.launcher[BP_FIELD_ACTIVE] = false
            record.launcher[BP_FIELD_AWAITING] = false
        end)
    end
    local shooter = record.shooter
    if shooter == nil or not self.ue:is_valid(shooter).ok then
        shooter = self:get_shooter(record.zoe_actor)
    end
    local shooter_released = false
    local shooter_state_reset = false
    if shooter ~= nil then
        shooter_released, shooter_state_reset =
            self:quiesce_shooter_trigger(shooter)
    end
    self.logger:emit("INFO", "missile_salvo_trigger_released", {
        serial = record.serial,
        shooter_released = shooter_released,
        shooter_state_reset = shooter_state_reset,
        weapon_released = weapon_released,
    })
    return weapon_released, shooter_released
end

-- 종단: 트리거 해제 사슬 + 복귀 꼬리. 모든 종단 경로가 이 함수를
-- 통과하며, 복귀 꼬리는 무조건 실행된다.
function MissileSalvo:finish_salvo(record, status, reason)
    if self.record ~= record then
        return Result.ok(
            false,
            "missile_salvo_finish_stale",
            "missile_salvo_finish"
        )
    end
    -- 부분 점사는 성공이 아니다. 이 방어는 향후 호출자가 잘못된 성공
    -- 상태를 넘겨도 4발 계약을 우회하지 못하게 한다.
    if status == "COMPLETED" and record.shots_fired ~= SHOTS_REQUIRED then
        status = "CANCELLED"
        reason = "incomplete_salvo_"
            .. tostring(record.shots_fired) .. "_of_" .. tostring(SHOTS_REQUIRED)
    end
    local state = self.root.missile_salvo
    if self.root.actions ~= nil
        and type(self.root.actions.cancel) == "function"
    then
        self.root.actions:cancel(EQUIP_STEP_KEY, "missile_salvo_finished")
    end
    self:cancel_burst_timers("missile_salvo_finished")
    local observer = self.root.shot_observer_service
    if observer ~= nil
        and type(observer.remove_shot_observer) == "function"
    then
        observer:remove_shot_observer(SHOT_OBSERVER_KEY)
    end
    record.awaiting_shot = false
    record.terminal_pending = false
    self:set_burst_blueprint_state(
        record,
        false,
        false,
        status ~= "COMPLETED"
    )
    if record.triggered then
        self:release_trigger_chain(record)
    end
    record.terminal_status = status
    record.terminal_reason = reason
    state.state = S.RESTORING
    state.last_terminal = status
    state.last_failure_reason = status == "COMPLETED" and nil or reason
    if status == "COMPLETED" then
        state.salvos_completed = state.salvos_completed + 1
    else
        state.salvos_cancelled = state.salvos_cancelled + 1
    end
    return self:restore_begin(record)
end

-- 세대 교체·액터 소멸은 일반 복귀를 실행할 수 없는 종단이다. 그래도
-- 발사 소유권(타이머·관측자·트리거)은 반드시 먼저 반납해야 다음 조이가
-- 이전 세션의 bIsShooting 또는 늦은 펄스를 상속하지 않는다.
function MissileSalvo:cleanup_unrestorable_burst(record, reason)
    if self.root.actions ~= nil
        and type(self.root.actions.cancel) == "function"
    then
        self.root.actions:cancel(EQUIP_STEP_KEY, reason)
        self.root.actions:cancel(RESTORE_STEP_KEY, reason)
    end
    self:cancel_burst_timers(reason)
    local observer = self.root.shot_observer_service
    if observer ~= nil
        and type(observer.remove_shot_observer) == "function"
    then
        observer:remove_shot_observer(SHOT_OBSERVER_KEY)
    end
    record.awaiting_shot = false
    self:set_burst_blueprint_state(record, false, false, true)
    if record.triggered then
        self:release_trigger_chain(record)
    end
end

-- 복귀 꼬리 1: 소총 재생성. 생성기 경로는 항상 새 인스턴스를 만든다 -
-- 클래스 동일성이 계약이다.
function MissileSalvo:restore_begin(record)
    -- 변이 게이트: 이 살보가 무기 변이를 시작한 적이 없으면(등록 실패
    -- 등의 조기 취소) 살아있는 소총을 건드릴 이유가 없다. 재생성도
    -- 폴링도 없이 즉시 종료 꼬리로 간다.
    if record.weapon_mutated ~= true then
        return self:restore_end(record, "no_mutation")
    end
    -- 재생성 확정(0.7.9): 재부착은 3세션 라이브로 폐기됐다 - 원본
    -- 소총은 런처 생성 시점에 네이티브 정리로 파괴되며(지연 소멸),
    -- 재부착 검증은 죽어가는 액터를 잡는다(2026-08-22 08:0x: finish
    -- 판독 정상 -> +3초 프로브 current_weapon=unreadable -> 맨손 질주).
    -- 재생성의 진짜 결함(신품 소총과 기존 전투 트리의 AI 무기 핸들
    -- 어긋남 = 조준 정체 룰렛, 0.7.5 serial 3 실증)은 복귀 꼬리의
    -- AI 액션 재시작이 맡는다.
    record.restore_route = "regenerated"
    local generator = record.generator or self:get_generator(record.zoe_actor)
    if generator ~= nil then
        record.generator = generator
        self.ue:method(generator, "GenerateWeapn", nil, RIFLE_WEAPON_TYPE, false)
    end
    record.restore_samples = 0
    local scheduled = Result.ok(false)
    if self.root.actions ~= nil
        and type(self.root.actions.schedule) == "function"
    then
        self.root.actions:cancel(RESTORE_STEP_KEY, "missile_salvo_restore")
        scheduled = self.root.actions:schedule(
            RESTORE_STEP_KEY,
            RESTORE_STEP_MS,
            record.token,
            function()
                return self:restore_verify(record)
            end
        )
    end
    if not scheduled.ok then
        -- 스케줄러 부재/토큰 만료(회수·teardown): 동기 최선 복귀.
        return self:restore_end(record, "restore_unscheduled")
    end
    return Result.ok(true, "missile_salvo_restoring", "missile_salvo_restore")
end

-- AI 전투 트리 재구축. 두 AllCancel 함수 모두 Instigator(Object) 인자를
-- 요구한다(2026-08-18 실증: 인자 없이 부르면 매 호출 예외). 취소된
-- 트리는 네이티브가 즉시 재구축하며, 그때 무기 핸들이 현재 무기(방금
-- 재생성한 소총)에 새로 물린다.
function MissileSalvo:restart_zoe_ai_actions(zoe_actor)
    local restarted = false
    local clock = self:current_time()
    if clock.ok then
        self.last_ai_restart_clock = clock.value
    end
    pcall(function()
        local controller = unwrap(zoe_actor:GetController())
        if controller == nil or not self.ue:is_valid(controller).ok then
            return
        end
        local component = nil
        local accessor = self.ue:method_object(
            controller,
            "GetAIActionComponent"
        )
        if accessor.ok then
            component = accessor.value
        else
            local read = self.ue:member(controller, "ActionsComp", non_nil)
            component = read.ok and unwrap(read.value) or nil
        end
        if component == nil or not self.ue:is_valid(component).ok then
            return
        end
        local dispatched = pcall(function()
            component:AllCancelAction_Logic_HardScript_Reaction(
                zoe_actor
            )
        end)
        if not dispatched then
            dispatched = pcall(function()
                component:AllCancelActionPriorThanSoftScript(
                    zoe_actor
                )
            end)
        end
        restarted = dispatched
        -- 고아 틱 방지(0.8.32): 방금 AllCancel 이 틱을 꺼둔 리액션을
        -- 죽였으면 다시 켤 주인이 사라져 조준·회전이 동결된다. 복구
        -- 의무 승계는 틱 변이 소유 모듈(SalvoStillness)이 수행한다.
        if dispatched then
            local reenabled = SalvoStillness.reenable_if_disabled(
                self.ue,
                component
            )
            if reenabled ~= nil then
                self.logger:emit("INFO", "zoe_ai_tick_reenabled", {
                    reenabled = reenabled,
                    route = "ai_restart_successor_duty",
                })
            end
        end
    end)
    return restarted
end

-- 복귀 검증 표면: 생성기 소유권(WeaponActorBP). 슈터의 GetHasWeapon 은
-- AI 가 재교전으로 무기를 다시 들 때까지 비어 있어(비조준 운반) 복귀
-- 게이트로 쓰면 구조적으로 타임아웃한다 - 그 값은 +3초 프로브가 잰다.
function MissileSalvo:generator_weapon_class_name(record)
    local generator = record.generator
    if generator == nil or not self.ue:is_valid(generator).ok then
        return nil
    end
    local weapon = nil
    pcall(function()
        weapon = unwrap(generator.WeaponActorBP)
    end)
    if weapon == nil or not self.ue:is_valid(weapon).ok then
        return nil
    end
    local class = self.ue:method_object(weapon, "GetClass")
    if not class.ok then
        return nil
    end
    local name = self.ue:method(class.value, "GetFullName", nil)
    if not name.ok then
        return nil
    end
    return tostring(unwrap(name.value)), weapon
end

function MissileSalvo:restore_verify(record)
    if self.record ~= record then
        return Result.ok(
            false,
            "missile_salvo_restore_stale",
            "missile_salvo_restore"
        )
    end
    local function is_rifle(name)
        return type(name) == "string"
            and (name == record.start_snapshot.current_weapon_class
                or name:find(RIFLE_CLASS_FRAGMENT, 1, true) ~= nil)
    end
    -- 경로별 검증 표면: 재부착은 명시 ChangeWeapon 이 즉시 반영되는
    -- 슈터 슬롯을, 재생성은 조준 상태 무관한 생성기 소유권을 본다.
    local rifle_bound = false
    local class_name, rifle_actor = self:generator_weapon_class_name(record)
    if is_rifle(class_name) then
        rifle_bound = true
        record.restore_weapon_class = class_name
        -- 즉시 재장착: 빈 탄창 런처의 장전 모션을 선점하고 소총을
        -- 바로 손에 되돌린다(2026-08-08 실증 순서: ChangeWeapon ->
        -- EquipWeapon). 네이티브 기본 장착만 기다리면 런처가 장전을
        -- 다 돌 때까지 손에 남는다.
        if rifle_actor ~= nil and record.shooter ~= nil
            and self.ue:is_valid(record.shooter).ok
        then
            self.ue:method(
                record.shooter,
                "ChangeWeapon",
                nil,
                rifle_actor,
                true
            )
        end
        if record.generator ~= nil
            and self.ue:is_valid(record.generator).ok
        then
            self.ue:method(record.generator, "EquipWeapon", nil)
        end
    end
    if rifle_bound then
        return self:restore_end(record, "verified")
    end
    record.restore_samples = record.restore_samples + 1
    if record.restore_samples > RESTORE_MAX_SAMPLES then
        if record.restore_retry < RESTORE_MAX_RETRIES then
            record.restore_retry = record.restore_retry + 1
            record.restore_samples = 0
            local generator = record.generator
            if generator ~= nil then
                self.ue:method(
                    generator,
                    "GenerateWeapn",
                    nil,
                    RIFLE_WEAPON_TYPE,
                    false
                )
            end
        else
            -- 종말 폴백: 어떤 무기든 장착된 채로 끝낸다(맨손 금지).
            -- 생성기의 네이티브 기본 장착이 재생성 무기를 받아 물므로
            -- (원장 08-18 실증) 이 지점의 무기는 소총 아니면 런처다.
            record.restore_weapon_class =
                self:generator_weapon_class_name(record) or "unreadable"
            return self:restore_end(record, "degraded")
        end
    end
    if self.root.actions ~= nil
        and type(self.root.actions.schedule) == "function"
    then
        local scheduled = self.root.actions:schedule(
            RESTORE_STEP_KEY,
            RESTORE_STEP_MS,
            record.token,
            function()
                return self:restore_verify(record)
            end
        )
        if scheduled.ok then
            return Result.ok(
                true,
                "missile_salvo_restore_waiting",
                "missile_salvo_restore"
            )
        end
    end
    return self:restore_end(record, "restore_unscheduled")
end

-- 복귀 꼬리 2: lease 해제 + 재점화 + 프로브 + 종료 로그 + 쿨다운.
function MissileSalvo:restore_end(record, restore_mode)
    if self.record ~= record then
        return Result.ok(
            false,
            "missile_salvo_restore_stale",
            "missile_salvo_restore"
        )
    end
    local state = self.root.missile_salvo
    self:release_protection()
    local status = record.terminal_status or "CANCELLED"
    -- AI 재점화: 정상 완료·워치독 종단에서만. 회수(헬기)·클리어 계열은
    -- 그쪽 소유자가 이어받는다.
    local nudged = false
    local ai_actions_restarted = false
    if restore_mode ~= "quiesced"
        and restore_mode ~= "stale_generation"
        and restore_mode ~= "actor_invalid"
    then
        -- AI 액션 재시작(0.7.9): 재생성된 신품 소총은 기존 Combat_
        -- Standard 의 무기 핸들과 어긋날 수 있고, 어긋나면 조준만 하고
        -- 발사가 없는 정체가 세션 끝까지 고착된다(0.7.5 serial 3 실증;
        -- 소프트 넛지 SetTargetAndNextAction 은 기존 트리를 재사용해
        -- 무효). 실증된 AllCancel(Instigator=조이) 로 트리를 재구축하면
        -- 핸들이 새 소총에 다시 물린다(2026-08-18 하차 실증 경로).
        -- 취소 직후의 재점화 넛지가 새 트리를 표적에 다시 건다.
        if record.weapon_mutated == true then
            ai_actions_restarted = self:restart_zoe_ai_actions(record.zoe_actor)
        end
        local target_observer = self.root.native_target_observer
        if type(target_observer) == "table"
            and type(target_observer.nudge_native_engagement) == "function"
        then
            nudged = target_observer:nudge_native_engagement("salvo_restore")
                == true
        end
        self:schedule_post_release_probe()
    end
    -- These reads only populate the INFO finish event. Weapon restoration,
    -- AI repair and the post-release safety probe remain independent of logs.
    if log_enabled(self.logger, "INFO") then
        local finish_snapshot = self:weapon_invariant_snapshot(record.zoe_actor)
        local start_snapshot = record.start_snapshot or {}
        local generator_weapon_class = self:generator_weapon_class_name(record)
        -- 판정 표면 분리: 생성기 소유권이 복귀 계약의 주인이고, 슈터
        -- 스냅샷(current_weapon_*)은 넛지 직후라 비어 있는 게 정상이다
        -- (AI 가 실제로 다시 들었는지는 +3초 프로브가 잰다).
        local rifle_class_stable
        if restore_mode == "no_mutation" then
            rifle_class_stable =
                start_snapshot.current_weapon_class ~= "unreadable"
        else
            local verified_class = record.restore_weapon_class
                or generator_weapon_class
            rifle_class_stable = type(verified_class) == "string"
                and (verified_class == start_snapshot.current_weapon_class
                    or verified_class:find(RIFLE_CLASS_FRAGMENT, 1, true) ~= nil)
        end
        self.logger:emit("INFO", "missile_salvo_finish", {
            action_id = record.action_id,
            current_weapon_address = finish_snapshot.current_weapon_address,
            current_weapon_class = finish_snapshot.current_weapon_class,
            current_weapon_magazine = finish_snapshot.current_weapon_magazine,
            generator_weapon_class = generator_weapon_class or "unreadable",
            nudged = nudged,
            reason = record.terminal_reason or "unspecified",
            restore_mode = restore_mode,
            ai_actions_restarted = ai_actions_restarted,
            restore_retry = record.restore_retry,
            restore_route = record.restore_route or "none",
            restore_samples = record.restore_samples,
            rifle_class_stable = rifle_class_stable,
            serial = record.serial,
            shots_fired = record.shots_fired,
            start_weapon_class = start_snapshot.current_weapon_class,
            status = status,
            weapon_mutated = record.weapon_mutated == true,
        })
    end
    self.record = nil
    state.action_id = nil
    state.state = S.IDLE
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

-- 회피 서비스가 양보 판정에 쓰는 창. 무장부터 복귀 완료까지 참이다.
function MissileSalvo:is_protection_window()
    return self.record ~= nil or self.protection ~= nil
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
-- 계속되며(fail-open), 복귀 꼬리가 소유 항목만 되돌린다.
function MissileSalvo:acquire_protection(zoe)
    if self.protection ~= nil or self.protection_dirty_lease ~= nil
        or type(self.root.zoe) ~= "table"
        or self.root.zoe.context_authorized == false
        or self.root.zoe.context_quarantined == true
    then
        return
    end
    local p = {
        actor_address = type(self.root.zoe) == "table"
            and self.root.zoe.actor_address or nil,
        flag = nil,
    }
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
        p.movement_address = object_address(self.ue, movement_object)
        p.blow_owned = blow.ok
        p.lean_owned = lean.ok
    end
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
                    p.reaction_address = object_address(self.ue, reaction)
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
                p.ai_reaction_address = object_address(
                    self.ue,
                    ai_reaction
                )
            end
            -- A pre-existing true can belong to another mod or a stock
            -- action. Only a recorded dirty lease proves our ownership.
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
                p.parameter_address = object_address(self.ue, parameter)
            end
        end)
    end
    local shooter = self:get_shooter(zoe)
    if shooter ~= nil then
        local set = self.ue:method(
            shooter,
            "SetOverrideWeaponType",
            nil,
            POSE_OVERRIDE_WEAPON_TYPE
        )
        -- 디스패치 성공을 기록하되, 해제 시에도 현재 값이 우리 타입인지
        -- 확인한다. 이후 다른 모드가 바꾼 자세를 Reset 으로 지우지 않는다.
        p.pose_override_owned = set.ok
        p.shooter = shooter
        p.shooter_address = object_address(self.ue, shooter)
        local readback = "unreadable"
        pcall(function()
            readback = tostring(unwrap(shooter.OverrideWeaponType))
        end)
        p.pose_override_readback = readback
        p.pose_override_verified =
            tonumber(readback) == POSE_OVERRIDE_WEAPON_TYPE
            or readback:find("MissileLauncher", 1, true) ~= nil
    end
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
        pose_override = p.pose_override_owned == true,
        pose_override_readback = p.pose_override_readback,
        pose_override_verified = p.pose_override_verified == true,
    })
end

-- Convert a live protection window to an address/value lease without touching
-- any UObject.  This is safe in native recall pre and in UNKNOWN quarantine.
function MissileSalvo:capture_protection_dirty_lease(reason)
    local p = self.protection
    self.protection = nil
    if type(p) ~= "table" or self.protection_dirty_lease ~= nil then
        return false
    end
    local lease = {
        actor_address = p.actor_address,
        deployment_serial = tonumber(self.root.deployment_serial),
        reason = reason or "owner_context_retired",
        movement_address = p.movement_address,
        blow_owned = p.blow_owned == true,
        lean_owned = p.lean_owned == true,
        move_owned = p.move_owned == true,
        reaction_address = p.reaction_address,
        large_down_owned = p.large_down_owned == true,
        large_down_original = p.large_down_original,
        ai_reaction_address = p.ai_reaction_address,
        ignore_rolling_owned = p.ignore_rolling_owned == true,
        ignore_rolling_original = p.ignore_rolling_original,
        parameter_address = p.parameter_address,
        damage_rate_owned = p.damage_rate_owned == true,
        damage_rate_original = p.damage_rate_original,
        shooter_address = p.shooter_address,
        pose_override_owned = p.pose_override_owned == true,
        actions_comp_address = type(p.stillness) == "table"
            and p.stillness.actions_comp_address or nil,
        stillness_owned = type(p.stillness) == "table",
    }
    if lease.movement_address ~= nil or lease.reaction_address ~= nil
        or lease.ai_reaction_address ~= nil
        or lease.parameter_address ~= nil
        or lease.shooter_address ~= nil
        or lease.actions_comp_address ~= nil
    then
        self.protection_dirty_lease = lease
        return true
    end
    return false
end

function MissileSalvo:resolve_movement(zoe)
    local movement = self.ue:method_object(zoe, "GetCharacterMovement")
    if movement.ok then
        return movement.value
    end
    local read = self.ue:member(zoe, "CharacterMovement", non_nil)
    return read.ok and unwrap(read.value) or nil
end

function MissileSalvo:acquire_move_hold(zoe)
    local p = self.protection
    local owner = self.root.zoe
    if type(p) ~= "table" or p.move_attempted == true
        or type(owner) ~= "table" or owner.context_authorized == false
        or owner.context_quarantined == true
    then
        return false
    end
    p.move_attempted = true
    local movement = self:resolve_movement(zoe)
    local address = object_address(self.ue, movement)
    if p.flag == nil or address == nil
        or object_address(self.ue, zoe) ~= tostring(p.actor_address)
        or (p.movement_address ~= nil and address ~= p.movement_address)
    then
        self.logger:emit("WARN", "missile_salvo_move_hold_unavailable", {})
        return false
    end
    p.movement = movement
    p.movement_address = address
    -- A native setter can write and then throw. Record ownership first so
    -- even failed acquisition has an immediate rollback and terminal retry.
    p.move_owned = true
    local result = self.ue:method(
        movement, "SetMoveDisableFlag", nil, p.flag, true
    )
    local read = self.ue:method(movement, "IsMoveDisabled", nil)
    local acquired = result.ok
        and (not read.ok or unwrap(read.value) ~= false)
    if not acquired then
        local cleanup = self.ue:method(
            movement, "SetMoveDisableFlag", nil, p.flag, false
        )
        p.move_owned = not cleanup.ok
    end
    self.logger:emit(acquired and "INFO" or "WARN",
        "missile_salvo_move_hold", {
            acquired = acquired,
            cleanup_retained = not acquired and p.move_owned == true,
            movement_address = address,
            verified = acquired and read.ok and unwrap(read.value) == true,
        })
    return acquired
end

function MissileSalvo:resolve_ai_reaction(zoe)
    local controller = self.ue:method_object(zoe, "GetController")
    if not controller.ok then
        return nil, nil
    end
    local class = self.ue:static_find(AI_DAMAGE_REACTION_COMPONENT_CLASS)
    if not class.ok then
        return nil, controller.value
    end
    local component = self.ue:method_object(
        controller.value,
        "GetComponentByClass",
        class.value
    )
    return component.ok and component.value or nil, controller.value
end

function MissileSalvo:authorize_context(context)
    local lease = self.protection_dirty_lease
    self.deployment_serial = tonumber(self.root.deployment_serial)
    self.recall_retired = false
    if type(lease) ~= "table" then
        return Result.ok(false, "missile_protection_lease_absent",
            "missile_context_authorize")
    end
    -- A component may legitimately be recreated at the same actor address.
    -- A replaced identity retires the old claim. A failed move-flag release
    -- on the same identity retains only scalar responsibility for the next
    -- confirmed context; it must never leave Zoe permanently immobilized.
    self.protection_dirty_lease = nil
    local zoe = type(context) == "table" and context.zoe_actor or nil
    local actor_address = type(self.root.zoe) == "table"
        and self.root.zoe.actor_address or nil
    if zoe == nil then
        self.protection_dirty_lease = move_release_lease(lease)
        return Result.ok(false, "missile_protection_context_missing",
            "missile_context_authorize")
    end
    if tostring(actor_address) ~= tostring(lease.actor_address)
        or object_address(self.ue, zoe) ~= tostring(lease.actor_address)
    then
        return Result.ok(false, "missile_protection_actor_changed",
            "missile_context_authorize")
    end

    local restored = 0
    local movement = self:resolve_movement(zoe)
    if movement ~= nil
        and object_address(self.ue, movement) == lease.movement_address
        and (lease.blow_owned or lease.lean_owned or lease.move_owned)
    then
        local flag = self.ue:fname(SALVO_FIRE_FLAG)
        if lease.move_owned then
            local released = flag.ok and self.ue:method(
                movement, "SetMoveDisableFlag", nil, flag.value, false
            ).ok
            restored = restored + (released and 1 or 0)
            if not released then
                self.protection_dirty_lease = move_release_lease(lease)
            end
        end
        if flag.ok then
            if lease.blow_owned then
                local result = self.ue:method(
                    movement,
                    "SetBlowVelocityDisableFlag",
                    nil,
                    flag.value,
                    false
                )
                restored = restored + (result.ok and 1 or 0)
            end
            if lease.lean_owned then
                local result = self.ue:method(
                    movement,
                    "SetLeanBackDisableFlag",
                    nil,
                    flag.value,
                    false
                )
                restored = restored + (result.ok and 1 or 0)
            end
        end
    elseif movement == nil and lease.move_owned then
        self.protection_dirty_lease = move_release_lease(lease)
    end

    local reaction = self:zoe_component(
        zoe,
        DAMAGE_REACTION_COMPONENT_CLASS
    )
    if lease.large_down_owned and reaction ~= nil
        and object_address(self.ue, reaction) == lease.reaction_address
    then
        local changed = false
        pcall(function()
            if unwrap(reaction.DisableLargeDown) == true then
                reaction.DisableLargeDown = lease.large_down_original
                changed = unwrap(reaction.DisableLargeDown)
                    == lease.large_down_original
            end
        end)
        restored = restored + (changed and 1 or 0)
    end

    local ai_reaction, controller = self:resolve_ai_reaction(zoe)
    if lease.ignore_rolling_owned and ai_reaction ~= nil
        and object_address(self.ue, ai_reaction)
            == lease.ai_reaction_address
    then
        local changed = false
        pcall(function()
            if unwrap(ai_reaction.IsIgnoreDamageRolling) == true then
                ai_reaction.IsIgnoreDamageRolling =
                    lease.ignore_rolling_original
                changed = unwrap(ai_reaction.IsIgnoreDamageRolling)
                    == lease.ignore_rolling_original
            end
        end)
        restored = restored + (changed and 1 or 0)
    end

    local parameter_read = self.ue:method_object(
        zoe,
        "GetCharacterParameterComponent"
    )
    local parameter = parameter_read.ok and parameter_read.value
        or self:zoe_component(zoe, PARAMETER_COMPONENT_CLASS)
    if lease.damage_rate_owned and parameter ~= nil
        and object_address(self.ue, parameter) == lease.parameter_address
    then
        local changed = false
        pcall(function()
            if unwrap(parameter.AdditionalEnemyReceiveDamageRate)
                == SALVO_DAMAGE_RATE
            then
                parameter.AdditionalEnemyReceiveDamageRate =
                    lease.damage_rate_original
                changed = unwrap(
                    parameter.AdditionalEnemyReceiveDamageRate
                ) == lease.damage_rate_original
            end
        end)
        restored = restored + (changed and 1 or 0)
    end

    local shooter = self:get_shooter(zoe)
    if lease.pose_override_owned and shooter ~= nil
        and object_address(self.ue, shooter) == lease.shooter_address
    then
        local still_owned = false
        pcall(function()
            local current = tostring(unwrap(shooter.OverrideWeaponType))
            still_owned = tonumber(current) == POSE_OVERRIDE_WEAPON_TYPE
                or current:find("MissileLauncher", 1, true) ~= nil
        end)
        if still_owned then
            local reset = self.ue:method(
                shooter,
                "ResetOverrideWeaponType",
                nil
            )
            restored = restored + (reset.ok and 1 or 0)
        end
    end

    local helicopter_owned =
        type(self.root.is_helicopter_session_active) == "function"
        and self.root:is_helicopter_session_active() == true
    if lease.stillness_owned and not helicopter_owned
        and controller ~= nil and lease.actions_comp_address ~= nil
    then
        local read = self.ue:member(controller, "ActionsComp", non_nil)
        local actions_comp = read.ok and unwrap(read.value) or nil
        if actions_comp ~= nil
            and object_address(self.ue, actions_comp)
                == lease.actions_comp_address
        then
            local changed = false
            pcall(function()
                if unwrap(actions_comp:IsComponentTickEnabled()) == false then
                    actions_comp:SetComponentTickEnabled(true)
                    changed = unwrap(
                        actions_comp:IsComponentTickEnabled()
                    ) == true
                end
            end)
            restored = restored + (changed and 1 or 0)
        end
    end
    self.logger:emit("INFO", "missile_dirty_protection_lease_resolved", {
        move_release_pending = self.protection_dirty_lease ~= nil,
        restored = restored,
    })
    return Result.ok(restored, "missile_protection_lease_resolved",
        "missile_context_authorize")
end

function MissileSalvo:release_protection()
    local p = self.protection
    self.protection = nil
    if p == nil then
        return
    end
    local move_released = false
    if p.move_owned then
        local lease = move_release_lease(p)
        local owner = self.root.zoe
        if lease ~= nil and type(owner) == "table"
            and owner.context_authorized ~= false
            and owner.context_quarantined ~= true
            and tostring(owner.actor_address) == lease.actor_address
            and p.flag ~= nil and p.movement ~= nil
            and object_address(self.ue, p.movement) == lease.movement_address
        then
            move_released = self.ue:method(
                p.movement, "SetMoveDisableFlag", nil, p.flag, false
            ).ok
        end
        if not move_released then
            self.protection_dirty_lease = lease
        end
    end
    -- 정지 lease 를 가장 먼저 복구해 스톡 AI 가 나머지 해제와 함께
    -- 즉시 소유권을 되찾게 한다. 헬기 세션이 소유한 정지는 존중한다.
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
            if unwrap(p.reaction.DisableLargeDown) == true then
                p.reaction.DisableLargeDown = p.large_down_original
            end
        end)
    end
    if p.ignore_rolling_owned and p.ai_reaction ~= nil
        and self.ue:is_valid(p.ai_reaction).ok
    then
        pcall(function()
            if unwrap(p.ai_reaction.IsIgnoreDamageRolling) == true then
                p.ai_reaction.IsIgnoreDamageRolling =
                    p.ignore_rolling_original
            end
        end)
    end
    if p.damage_rate_owned and p.parameter ~= nil
        and self.ue:is_valid(p.parameter).ok
    then
        pcall(function()
            if unwrap(p.parameter.AdditionalEnemyReceiveDamageRate)
                == SALVO_DAMAGE_RATE
            then
                p.parameter.AdditionalEnemyReceiveDamageRate =
                    p.damage_rate_original
            end
        end)
    end
    local pose_override_reset = false
    if p.pose_override_owned and p.shooter ~= nil
        and self.ue:is_valid(p.shooter).ok
    then
        local still_owned = false
        pcall(function()
            local current = tostring(unwrap(p.shooter.OverrideWeaponType))
            still_owned = tonumber(current) == POSE_OVERRIDE_WEAPON_TYPE
                or current:find("MissileLauncher", 1, true) ~= nil
        end)
        if still_owned then
            local reset = self.ue:method(
                p.shooter,
                "ResetOverrideWeaponType",
                nil
            )
            pose_override_reset = reset.ok
        end
    end
    self.logger:emit("INFO", "missile_salvo_protection_released", {
        move_released = move_released,
        move_release_pending = self.protection_dirty_lease ~= nil,
        pose_override_reset = pose_override_reset,
        stillness_repaired = stillness_repaired,
        stillness_restored = stillness_restored,
    })
end

-- 살보 종료 +3초 소총 상태 프로브. 복귀 판정(실사격 여부)을 수치로
-- 남기고, 조준-정체를 감지하면 재점화를 1회 더 쏜다.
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

function MissileSalvo:schedule_orphan_trigger_sweep(reason)
    -- 해체 중(active=false)의 표적 해제는 청소 대상이 아니다 -
    -- 레지스트리가 이미 비워진 뒤라 잔류 액션만 남긴다.
    if self.root.active ~= true
        or self.root.actions == nil
        or type(self.root.actions.schedule) ~= "function"
    then
        return
    end
    for _, delay in ipairs(ORPHAN_SWEEP_DELAYS_MS) do
        local token = self.root:make_actor_token(self.root:next_action_id())
        self.root.actions:schedule(
            ORPHAN_TRIGGER_SWEEP_KEY .. ":" .. tostring(delay),
            delay,
            token,
            function()
                return self:sweep_orphan_trigger(reason, delay)
            end
        )
    end
end

function MissileSalvo:sweep_orphan_trigger(reason, delay)
    local zoe = self.root.missile_salvo_actor
    if zoe == nil or not self.ue:is_valid(zoe).ok then
        return Result.ok(false, "sweep_actor_missing", "missile_salvo_sweep")
    end
    local shooter = self:get_shooter(zoe)
    if shooter == nil then
        return Result.ok(false, "sweep_shooter_missing", "missile_salvo_sweep")
    end
    local shooting = false
    pcall(function()
        shooting = unwrap(shooter.bIsShooting) == true
    end)
    if not shooting then
        return Result.ok(false, "sweep_not_shooting", "missile_salvo_sweep")
    end
    -- 병리쌍 판정(0.8.13 확장): 무기 부재뿐 아니라 "무기는 있으나 쏠
    -- 것이 전무"(탄창 0 + 예비 0 - 0.8.12 실게임의 21초 주먹 루프
    -- 상태)도 병리다. 판독 불가 탄약은 정상 사격 절단을 피해 방치한다.
    local weapon = self.ue:method_object(shooter, "GetHasWeapon")
    local weapon_state = "missing"
    if weapon.ok then
        local remain, inventory = nil, nil
        pcall(function()
            remain = tonumber(unwrap(weapon.value:GetRemainBulletCount()))
        end)
        pcall(function()
            inventory = tonumber(
                unwrap(weapon.value:GetInventoryBulletCount())
            )
        end)
        if remain == nil or inventory == nil then
            return Result.ok(
                false, "sweep_ammo_unreadable", "missile_salvo_sweep"
            )
        end
        if remain > 0 or inventory > 0 then
            return Result.ok(
                false, "sweep_weapon_loaded", "missile_salvo_sweep"
            )
        end
        weapon_state = "empty"
    end
    local released, state_reset = self:quiesce_shooter_trigger(shooter)
    self.logger:emit("INFO", "missile_salvo_orphan_trigger_swept", {
        delay_ms = delay,
        released = released,
        route = tostring(reason),
        state_reset = state_reset,
        weapon_state = weapon_state,
    })
    return Result.ok(true, "sweep_released", "missile_salvo_sweep")
end

function MissileSalvo:emit_post_release_probe(serial)
    local zoe = self.root.missile_salvo_actor
    if zoe == nil or not self.ue:is_valid(zoe).ok then
        return Result.ok(false, "probe_actor_missing", "missile_salvo_probe")
    end
    local snapshot = self:weapon_invariant_snapshot(zoe)
    local magazine_size = "unreadable"
    local inventory_bullets = "unreadable"
    local shooter_is_shooting = "unreadable"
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
        local shooter = self:get_shooter(zoe)
        if shooter == nil then
            return
        end
        pcall(function()
            local shooting = unwrap(shooter.bIsShooting)
            if type(shooting) == "boolean" then
                shooter_is_shooting = shooting
            end
        end)
        local weapon = self.ue:method_object(shooter, "GetHasWeapon")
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
    -- 사격 잔류의 일회성 수리(0.8.11, 0.8.13 확장): 병리 = 쏘는 중인데
    -- 쏠 수단이 없음 - 무기 부재(맨손 PullTrigger) 또는 무기는 있으나
    -- 탄창 0 + 예비 0(빈 소총 방아쇠 걸림 - 0.8.12 실게임 21초 루프).
    -- 탄약 전무면 먼저 충전을 시도해 사격 재개를 살리고, 충전이 안
    -- 되면 트리거를 해제한다. +3초 일회 실행이며 정상 사격(탄약 보유)
    -- 은 건드리지 않는다.
    -- 0.8.25 정정: 탄약 채움 기계는 전면 은퇴(사용자 정정 채택 -
    -- NPC 탄창은 코스메틱이고 외부 충전은 전무효, 무한 탄창 플래그는
    -- 오히려 네이티브 재장전 액션을 봉쇄해 넉백으로도 못 푸는 영구
    -- 무사격을 만들었다: 0.8.24 실게임 shooting=true 인데 0발 실증).
    -- 빈 탄창은 신선한 트리의 네이티브 재장전이 스스로 해결한다.
    local weapon_present = snapshot.current_weapon_class ~= "unreadable"
    local still_unarmed = not weapon_present
    local trigger_repair = false
    if shooter_is_shooting == true and still_unarmed then
        pcall(function()
            local shooter = self:get_shooter(zoe)
            if shooter == nil then
                return
            end
            local released, state_reset =
                self:quiesce_shooter_trigger(shooter)
            trigger_repair = released or state_reset
        end)
    end
    -- 조준-정체 대응(0.8.24 개정): 소프트 넛지는 핸들 불일치 정체에
    -- 무효임이 0.7.9 에 실증됐고, 복원 시점의 AllCancel(소총을 아직
    -- 안 든 시점)도 7/10 정체를 못 막았다(0.8.22 실게임). 실증된
    -- 해빙제는 넉백 = "소총을 든 상태에서의 전 액션 강제 취소"다
    -- (사용자 실측: 강타 피격 후 사격 복귀). 프로브가 정체를 확인한
    -- 이 시점은 소총 확보 후이므로 여기서 AllCancel 재구축을 걸고
    -- 넛지로 재표적한다. 정체가 이어지면 +3초 프로브를 1회 더(최대
    -- 2회) 걸어 같은 대응을 반복한다 - 유계 이벤트 구동.
    local retry_nudged = false
    local stall_ai_restarted = false
    if actions_tick == true
        and weapon_present
        and shooter_is_shooting == false
        and type(current_action) == "string"
        and current_action:find("PalAIActionCombat", 1, true) ~= nil
    then
        stall_ai_restarted = self:restart_zoe_ai_actions(zoe) == true
        local observer = self.root.native_target_observer
        if type(observer) == "table"
            and type(observer.nudge_native_engagement) == "function"
        then
            retry_nudged =
                observer:nudge_native_engagement("post_release_probe_retry")
        end
        if serial ~= nil then
            if self.stall_probe_serial ~= serial then
                self.stall_probe_serial = serial
                self.stall_probe_repeats = 0
            end
            if (self.stall_probe_repeats or 0) < 2 then
                self.stall_probe_repeats =
                    (self.stall_probe_repeats or 0) + 1
                self:schedule_post_release_probe()
            end
        end
    end
    -- 고아 틱 수리(0.8.32): 전투 액션이 현재인데 ActionsComp 틱이 꺼져
    -- 있으면 리액션 종료 복구가 유실된 동결 상태다(08:37:52 실측:
    -- current_action=Combat + tick=false - 조준·회전이 잠긴 채 사격만
    -- 지속). 리액션류(Damage/Stun/BlowAway/Down/Reaction)가 현재면
    -- 네이티브 소유 창이므로 존중하고, 헬기 격리 리스도 존중한다.
    local tick_repaired = false
    if actions_tick == false
        and self.record == nil
        and type(current_action) == "string"
        and current_action:find("Combat", 1, true) ~= nil
        and current_action:find("Reaction", 1, true) == nil
        and current_action:find("Damage", 1, true) == nil
        and current_action:find("Stun", 1, true) == nil
        and current_action:find("BlowAway", 1, true) == nil
        and current_action:find("Down", 1, true) == nil
        and (type(self.root.helicopter) ~= "table"
            or self.root.helicopter.ai_action_component_tick_isolated
                ~= true)
    then
        pcall(function()
            local controller = unwrap(zoe:GetController())
            if controller == nil
                or not self.ue:is_valid(controller).ok
            then
                return
            end
            local read = self.ue:member(controller, "ActionsComp", non_nil)
            local comp = read.ok and unwrap(read.value) or nil
            if comp == nil then
                return
            end
            local reenabled = SalvoStillness.reenable_if_disabled(
                self.ue,
                comp
            )
            if reenabled ~= nil then
                tick_repaired = reenabled == true
                self.logger:emit("INFO", "zoe_ai_tick_reenabled", {
                    reenabled = tick_repaired,
                    route = "post_release_probe_orphan_repair",
                })
            end
        end)
    end
    self.logger:emit("INFO", "missile_salvo_post_release_probe", {
        actions_tick_enabled = actions_tick,
        actions_tick_repaired = tick_repaired,
        current_action = current_action,
        current_weapon_class = snapshot.current_weapon_class,
        current_weapon_magazine = snapshot.current_weapon_magazine,
        inventory_bullets = inventory_bullets,
        magazine_size = magazine_size,
        max_walk_speed = max_walk_speed,
        protection_outstanding = self.protection ~= nil,
        retry_nudged = retry_nudged,
        serial = serial,
        shooter_is_shooting = shooter_is_shooting,
        speed_probe_route = speed_probe_route,
        stall_ai_restarted = stall_ai_restarted,
        trigger_repair = trigger_repair,
    })
    return Result.ok(true, "probe_emitted", "missile_salvo_probe")
end

-- 헬기 세션 시작 시의 정리. 진행 중이던 살보를 회수하고 소총 복귀를
-- 동기 최선으로 시도한다(옵서버 의존 없음 - 순환 대기 방지 규칙).
function MissileSalvo:quiesce_for_helicopter(reason)
    local record = self.record
    if record == nil then
        self:release_protection()
        if self.protection_dirty_lease ~= nil
            and self.protection_dirty_lease.move_owned == true
            and type(self.root.zoe) == "table"
            and self.root.zoe.context_authorized == true
            and self.root.zoe.context_quarantined ~= true
        then
            self:authorize_context(self.root.observation_context)
        end
        return Result.ok(
            false,
            "missile_salvo_already_idle",
            "missile_salvo_quiesce"
        )
    end
    record.quiesce = true
    -- 종단 처리(해제 사슬 포함)를 통과시키되, 복귀 검증 폴링 없이
    -- 동기 완료한다.
    if self.root.actions ~= nil
        and type(self.root.actions.cancel) == "function"
    then
        self.root.actions:cancel(EQUIP_STEP_KEY, "missile_salvo_quiesce")
        self.root.actions:cancel(RESTORE_STEP_KEY, "missile_salvo_quiesce")
    end
    self:cancel_burst_timers("missile_salvo_quiesce")
    local observer = self.root.shot_observer_service
    if observer ~= nil
        and type(observer.remove_shot_observer) == "function"
    then
        observer:remove_shot_observer(SHOT_OBSERVER_KEY)
    end
    if record.triggered then
        record.awaiting_shot = false
        self:set_burst_blueprint_state(record, false, false, true)
        self:release_trigger_chain(record)
    end
    local generator = record.generator or self:get_generator(record.zoe_actor)
    if record.weapon_mutated == true and generator ~= nil then
        self.ue:method(generator, "GenerateWeapn", nil, RIFLE_WEAPON_TYPE, false)
    end
    record.terminal_status = "CANCELLED"
    record.terminal_reason = reason or "helicopter_session_started"
    local state = self.root.missile_salvo
    state.salvos_cancelled = state.salvos_cancelled + 1
    state.last_terminal = "CANCELLED"
    state.last_failure_reason = record.terminal_reason
    local finished = self:restore_end(record, "quiesced")
    self.logger:emit("INFO", "missile_salvo_quiesced_for_helicopter", {
        reason = reason or "helicopter_session_started",
        salvo_retired = true,
    })
    return finished
end

-- 런타임 관찰 경로. 살보 진행은 one-shot 콜백이 굴리므로 여기서는
-- 세대가 낡은 기록의 회수, 쿨다운 표시 갱신, 그리고 지속 전투 중의
-- 자동 재예약(쿨다운 wake -> 관찰 -> 예약 연쇄)을 담당한다.
function MissileSalvo:observe(context)
    if self.active ~= true then
        return Result.err(
            "missile_salvo_inactive",
            "missile salvo service is inactive",
            "missile_salvo_observe"
        )
    end
    if type(self.root.zoe) == "table"
        and self.root.zoe.deployment_active == true
        and (self.root.zoe.context_authorized == false
            or self.root.zoe.context_quarantined == true)
    then
        return self:on_context_quarantined({
            deployment_serial = tonumber(self.root.deployment_serial),
            reason = self.root.zoe.context_quarantine_reason
                or "context_not_authorized",
        })
    end
    local record = self.record
    if record ~= nil then
        local record_serial = type(record.token) == "table"
            and record.token.deployment_serial
            or record.deployment_serial
        if record_serial ~= nil
            and record_serial ~= tonumber(self.root.deployment_serial)
        then
            return self:on_zoe_recalled({
                active = false,
                deployment_serial = tonumber(self.root.deployment_serial),
                reason = "stale_deployment",
            })
        end
        if record.token.actor_generation ~= self.root.actor_generation
            or record.token.runtime_generation ~= self.root.runtime_generation
        then
            self:cleanup_unrestorable_burst(record, "stale_generation")
            record.terminal_status = "CANCELLED"
            record.terminal_reason = "stale_generation"
            local state = self.root.missile_salvo
            state.salvos_cancelled = state.salvos_cancelled + 1
            state.last_terminal = "CANCELLED"
            state.last_failure_reason = "stale_generation"
            return self:restore_end(record, "stale_generation")
        end
        local zoe_valid = self.ue:is_valid(record.zoe_actor)
        if not zoe_valid.ok then
            self:cleanup_unrestorable_burst(record, "zoe_actor_invalid")
            record.terminal_status = "CANCELLED"
            record.terminal_reason = "zoe_actor_invalid"
            local state = self.root.missile_salvo
            state.salvos_cancelled = state.salvos_cancelled + 1
            state.last_terminal = "CANCELLED"
            state.last_failure_reason = "zoe_actor_invalid"
            return self:restore_end(record, "actor_invalid")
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
    -- 안전망: 살보 기록이 없는데 보호 창이 남아 있으면 해제한다.
    if self.protection ~= nil then
        self.logger:emit("WARN", "missile_salvo_orphan_protection", {})
        self:release_protection()
    end
    if type(context) == "table" and context.zoe_actor ~= nil then
        return self:reserve_automatic_missile(context)
    end
    return Result.ok(false, "missile_salvo_idle", "missile_salvo_observe")
end

-- Ordinary recall is not a recoverable weapon-transition terminal.  Vanilla
-- may already have destroyed Zoe, her shooter and the generated launcher by
-- the time the lifecycle after-listener runs.  Retire ownership using scalar
-- keys only; probing or restoring any cached UObject here can itself AV in
-- UE4SS.  Deployment advance severs user callback upvalues in pure Lua before
-- this method runs; native delayed-action cancellation is deliberately left
-- to each retained scalar guard outside the lifecycle pre-hook.
function MissileSalvo:on_zoe_recalled(event)
    local reason = type(event) == "table" and event.reason or nil
    local deployment_serial = type(event) == "table"
        and (tonumber(event.deployment_serial)
            or tonumber(event.lifecycle_serial))
        or nil
    self.deployment_serial = deployment_serial
        or tonumber(self.root.deployment_serial)
    if self.recall_retired == true
        and (self.deployment_serial == nil
            or self.deployment_serial == self.last_recall_serial)
    then
        return Result.ok(
            false,
            "missile_salvo_recall_already_retired",
            "missile_salvo_recall"
        )
    end
    self.recall_retired = true
    self.last_recall_serial = self.deployment_serial

    local record_was_active = self.record ~= nil
    -- Drop every owner-attached reference before touching shared registries.
    self:capture_protection_dirty_lease(reason or "zoe_recalled")
    self.record = nil
    self.root.missile_salvo_actor = nil

    local observer = self.root.shot_observer_service
    if observer ~= nil
        and type(observer.remove_shot_observer) == "function"
    then
        observer:remove_shot_observer(SHOT_OBSERVER_KEY)
    end

    local state = self.root.missile_salvo
    if record_was_active then
        state.salvos_cancelled = state.salvos_cancelled + 1
    end
    state.action_id = nil
    state.state = S.IDLE
    state.last_terminal = record_was_active and "CANCELLED"
        or state.last_terminal
    state.last_failure_reason = record_was_active
        and (reason or "zoe_recalled") or state.last_failure_reason
    state.missile_ready_at = 0
    state.missile_retry_ready_at = 0
    state.missile_cooldown_remaining_seconds = 0
    state.missile_retry_backoff_remaining_seconds = 0

    self.registration = nil
    self.aggro_cut_generation = nil
    self.aggro_cut_addresses = {}
    self.roll_wait_tries = 0
    self.stall_probe_serial = nil
    self.stall_probe_repeats = 0
    return Result.ok(
        record_was_active,
        "missile_salvo_recalled",
        "missile_salvo_recall"
    )
end

function MissileSalvo:on_context_quarantined(event)
    local reason = type(event) == "table" and event.reason
        or "party_probe_unknown"
    local record_was_active = self.record ~= nil
    self:capture_protection_dirty_lease(reason)
    self.record = nil
    self.root.missile_salvo_actor = nil
    local observer = self.root.shot_observer_service
    if observer ~= nil
        and type(observer.remove_shot_observer) == "function"
    then
        observer:remove_shot_observer(SHOT_OBSERVER_KEY)
    end
    local state = self.root.missile_salvo
    if record_was_active then
        state.salvos_cancelled = state.salvos_cancelled + 1
        state.last_terminal = "CANCELLED"
        state.last_failure_reason = reason
    end
    state.action_id = nil
    state.state = S.IDLE
    self.registration = nil
    self.aggro_cut_generation = nil
    self.aggro_cut_addresses = {}
    self.roll_wait_tries = 0
    self.stall_probe_serial = nil
    self.stall_probe_repeats = 0
    return Result.ok(record_was_active, "missile_context_quarantined",
        "missile_context_quarantine")
end

-- Scalar-only lifecycle pre-listener.  This may run before the ordinary
-- after-listener and is intentionally safe even when event.context is absent.
function MissileSalvo:on_zoe_lifecycle_changing(event)
    if type(event) ~= "table" or event.is_zoe ~= true
        or type(event.active) ~= "boolean"
    then
        return Result.ok(
            false,
            "missile_salvo_lifecycle_change_ignored",
            "missile_salvo_lifecycle_change"
        )
    end
    self.deployment_serial = tonumber(event.deployment_serial)
        or tonumber(event.lifecycle_serial)
        or tonumber(self.root.deployment_serial)
    if event.active == true then
        self.recall_retired = false
        return Result.ok(
            false,
            "missile_salvo_deployment_advanced",
            "missile_salvo_lifecycle_change"
        )
    end
    return self:on_zoe_recalled(event)
end

function MissileSalvo:clear(reason, options)
    local operation = reason or "missile_salvo_clear"
    local discard_uobjects = type(options) == "table"
        and options.discard_uobjects == true
    local record_was_active = self.record ~= nil

    -- A world-lifetime clear cannot safely validate or restore cached actors,
    -- components, shooters or generators.  Drop every owner-bound wrapper
    -- before registry cancellation.  The ordinary one-argument clear remains
    -- the live-actor path and keeps its synchronous restoration behavior.
    if discard_uobjects then
        if self.root.map_loading ~= true
            and self.root.map_retirement_active ~= true
        then
            self.root.pending_salvo_move_release =
                move_release_lease(self.protection)
                or move_release_lease(self.protection_dirty_lease)
                or move_release_lease(self.root.pending_salvo_move_release)
        else
            self.root.pending_salvo_move_release = nil
        end
        self.record = nil
        self.protection = nil
        self.protection_dirty_lease = nil
        self.root.missile_salvo_actor = nil
        self.registration = nil
        self.aggro_cut_generation = nil
        self.aggro_cut_addresses = {}
        self.deployment_serial = tonumber(self.root.deployment_serial)
        self.last_recall_serial = self.deployment_serial
        self.recall_retired = true
    end

    local observer = self.root.shot_observer_service
    if discard_uobjects and observer ~= nil
        and type(observer.remove_shot_observer) == "function"
    then
        -- The observer closures capture the retired record directly.  Unroot
        -- them in pure Lua before any native delayed-action cancellation.
        observer:remove_shot_observer(SHOT_OBSERVER_KEY)
    end

    if self.root.actions ~= nil
        and type(self.root.actions.cancel) == "function"
    then
        self.root.actions:cancel(EQUIP_STEP_KEY, operation)
        self.root.actions:cancel(
            RESTORE_STEP_KEY,
            operation
        )
        self.root.actions:cancel(
            COOLDOWN_WAKE_KEY,
            operation
        )
        self.root.actions:cancel(ROLL_WAIT_KEY, operation)
        self.root.actions:cancel(
            POST_RELEASE_PROBE_KEY,
            operation
        )
        self.root.actions:cancel(
            PROJECTILE_HOOK_RETRY_KEY,
            operation
        )
    end
    self:cancel_burst_timers(operation)
    if not discard_uobjects and observer ~= nil
        and type(observer.remove_shot_observer) == "function"
    then
        observer:remove_shot_observer(SHOT_OBSERVER_KEY)
    end
    local state = self.root.missile_salvo
    if discard_uobjects then
        if record_was_active then
            state.salvos_cancelled = state.salvos_cancelled + 1
            state.last_terminal = "CANCELLED"
            state.last_failure_reason = operation
        end
    else
        local record = self.record
        if record ~= nil then
            -- 월드 소멸 중의 회수: 동기 최선 복귀(폴링 없음).
            if record.triggered then
                record.awaiting_shot = false
                self:set_burst_blueprint_state(record, false, false, true)
                self:release_trigger_chain(record)
            end
            local generator = record.generator
            if record.weapon_mutated == true
                and generator ~= nil and self.ue:is_valid(generator).ok
            then
                self.ue:method(
                    generator,
                    "GenerateWeapn",
                    nil,
                    RIFLE_WEAPON_TYPE,
                    false
                )
            end
            self.record = nil
            state.salvos_cancelled = state.salvos_cancelled + 1
            state.last_terminal = "CANCELLED"
            state.last_failure_reason = operation
        end
        self:release_protection()
    end
    self.protection_dirty_lease = move_release_lease(self.protection_dirty_lease)
    -- World cleanup unregisters these hooks through the shared registry.
    -- This instance is reused on reentry, so the next warmup must register
    -- them again (the registry handles a still-live duplicate on local clear).
    self.projectile_hook_registered = false
    self.sound_hooks_registered = false
    self.projectile_hook_retry_attempts = 0
    self.projectile_hook_retry_generation = nil
    state.action_id = nil
    state.state = S.IDLE
    state.missile_ready_at = 0
    state.missile_retry_ready_at = 0
    state.missile_cooldown_remaining_seconds = 0
    state.missile_retry_backoff_remaining_seconds = 0
    self.root.missile_salvo_actor = nil
    self.registration = nil
    self.aggro_cut_generation = nil
    self.aggro_cut_addresses = {}
    self.active = false
    self.logger:emit("INFO", "missile_salvo_cleared", {
        reason = reason or "unspecified",
        salvo_retired = record_was_active,
    })
    return Result.ok(true, "missile_salvo_cleared", "missile_salvo_clear")
end

return MissileSalvo
