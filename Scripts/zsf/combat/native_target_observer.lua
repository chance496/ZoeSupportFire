local Result = require("zsf.result")
local Profiler = require("zsf.profiler")
local UnrealParam = require("zsf.unreal_param")

local NativeTargetObserver = {}
NativeTargetObserver.__index = NativeTargetObserver

local LIFECYCLE_ROUTE = "PalOtomoHolderComponentBase.OnChangeOtomoActive"

NativeTargetObserver.BOUNDARIES = {
    {
        key = "p2_zoe_otomo_battle_target_boundary",
        path = "/Game/Pal/Blueprint/Controller/AIAction/Otomo/"
            .. "BP_AIAction_OtomoDefault."
            .. "BP_AIAction_OtomoDefault_C:FindTrainerBattleEnemy",
        phase = "after",
        direct_reservation = true,
        route = "otomo_default.FindTrainerBattleEnemy",
        owner_methods = { "GetCharacter" },
    },
    {
        key = "p2_zoe_otomo_attack_command_boundary",
        path = "/Game/Pal/Blueprint/Controller/Monster/"
            .. "BP_MonsterAIController_Otomo."
            .. "BP_MonsterAIController_Otomo_C:AttackForEnemy",
        phase = "before",
        direct_reservation = true,
        route = "otomo_controller.AttackForEnemy",
        owner_methods = { "K2_GetPawn", "GetPawn" },
    },
    {
        key = "p2_zoe_npc_kill_target_boundary",
        path = "/Game/Pal/Blueprint/Controller/AIAction/NPCOtomo/"
            .. "BP_AIAction_NPCOtomoFollow."
            .. "BP_AIAction_NPCOtomoFollow_C:FindTrainerKillEnemy",
        phase = "after",
        direct_reservation = true,
        route = "npc_otomo.FindTrainerKillEnemy",
        owner_methods = { "GetCharacter" },
    },
}

-- Retained as aliases for older test helpers and diagnostics.
NativeTargetObserver.HOOK_KEY = NativeTargetObserver.BOUNDARIES[3].key
NativeTargetObserver.HOOK_PATH = NativeTargetObserver.BOUNDARIES[3].path
NativeTargetObserver.ROUTE = NativeTargetObserver.BOUNDARIES[3].route

local unwrap = UnrealParam.unwrap

local function stable_address(ue, object)
    local valid = ue:is_valid(object)
    if not valid.ok then
        return Result.err(
            "object_invalid",
            valid.message or valid.code,
            "native_target_stable_address"
        )
    end
    local first = ue:address(object)
    local second = ue:address(object)
    if not first.ok or not second.ok
        or tostring(first.value) ~= tostring(second.value)
    then
        return Result.err(
            "object_address_unstable",
            "object address changed or could not be read twice",
            "native_target_stable_address"
        )
    end
    return Result.ok(
        tostring(first.value),
        "object_address_stable",
        "native_target_stable_address"
    )
end

local function unwrap_object(ue, value)
    local unwrapped = ue:unwrap_once(value)
    if unwrapped.ok and unwrapped.value ~= value then
        local valid = ue:is_valid(unwrapped.value)
        if valid.ok then
            return Result.ok(
                unwrapped.value,
                "wrapped_uobject",
                "native_target_unwrap"
            )
        end
    end
    local direct = ue:is_valid(value)
    if direct.ok then
        return Result.ok(value, "direct_uobject", "native_target_unwrap")
    end
    return Result.err(
        "native_target_parameter_invalid",
        unwrapped.message or direct.message or direct.code,
        "native_target_unwrap"
    )
end

local function has_deployed_zoe(root, context)
    return type(context) == "table"
        and context.zoe_actor ~= nil
        and type(root.zoe) == "table"
        and root.zoe.state == "PARTY_ZOE_DEPLOYED"
        and root.zoe.deployment_baseline_committed == true
        and root.zoe.deployment_active == true
end

local function exact_boolean(value)
    return type(value) == "boolean", "expected an exact boolean"
end

function NativeTargetObserver.new(
    root,
    ue,
    logger,
    hooks,
    combat_observer,
    missile_salvo
)
    return setmetatable({
        root = root,
        ue = ue,
        logger = logger,
        hooks = hooks,
        combat_observer = combat_observer,
        missile_salvo = missile_salvo,
        active = false,
        registered = {},
        context = nil,
        context_actor_generation = nil,
        deployment_serial = tonumber(root.deployment_serial),
        last_recall_serial = nil,
        recall_retired = false,
        last_boundary_status = {},
    }, NativeTargetObserver)
end

function NativeTargetObserver:validate_context(context)
    if type(context) ~= "table" or context.zoe_actor == nil then
        return Result.err(
            "native_target_context_missing",
            "deployed Zoe context is unavailable",
            "native_target_validate_context"
        )
    end
    if self.context_actor_generation ~= self.root.actor_generation then
        return Result.err(
            "stale_actor_generation",
            "native target context actor generation differs",
            "native_target_validate_context"
        )
    end
    local address = stable_address(self.ue, context.zoe_actor)
    if not address.ok
        or address.value ~= tostring(self.root.zoe.actor_address)
    then
        return Result.err(
            "native_target_zoe_changed",
            address.message or "deployed Zoe address differs",
            "native_target_validate_context"
        )
    end
    return Result.ok(address.value, "native_target_context_current",
        "native_target_validate_context")
end

function NativeTargetObserver:ensure_boundary(boundary)
    if self.registered[boundary.key] == true then
        return Result.ok(false, "native_target_hook_current",
            "native_target_ensure_boundary")
    end

    local found = self.ue:static_find(boundary.path)
    if not found.ok then
        local signature = tostring(found.code)
        if self.last_boundary_status[boundary.key] ~= signature then
            self.last_boundary_status[boundary.key] = signature
            self.logger:emit("DEBUG", "native_target_boundary_waiting", {
                path = boundary.path,
                reason = found.code,
                route = boundary.route,
            })
        end
        return Result.ok(false, "native_target_boundary_waiting",
            "native_target_ensure_boundary")
    end

    local before = nil
    local after = nil
    local callback = function(owner_parameter, target_parameter)
        return self:on_native_target(
            owner_parameter,
            target_parameter,
            boundary
        )
    end
    if boundary.phase == "before" then
        before = callback
    else
        after = callback
    end
    local registered = self.hooks:register_hook(
        boundary.key,
        boundary.path,
        before,
        after
    )
    if not registered.ok then
        local message = tostring(registered.message or "")
        if registered.code == "dispatch_failed"
            and string.find(message, "UFunction::Func:%s*0x0") ~= nil
        then
            local signature = "ufunction_not_ready"
            if self.last_boundary_status[boundary.key] ~= signature then
                self.last_boundary_status[boundary.key] = signature
                self.logger:emit("WARN", "native_target_boundary_waiting", {
                    path = boundary.path,
                    reason = signature,
                    route = boundary.route,
                })
            end
            return Result.ok(
                false,
                "native_target_boundary_waiting",
                "native_target_ensure_boundary"
            )
        end
        return registered
    end
    self.registered[boundary.key] = true
    self.last_boundary_status[boundary.key] = "registered"
    -- 맵 전환마다 훅 3종 x 재등록으로 몰리던 반복 INFO. 요약은
    -- runtime_world_resumed 한 줄이 담당하므로 DEBUG 로 강등.
    if self.logger:is_enabled("DEBUG") then
        self.logger:emit("DEBUG", "native_target_hook_registered", {
            path = boundary.path,
            phase = boundary.phase,
            route = boundary.route,
        })
    end
    return Result.ok(true, "native_target_hook_registered",
        "native_target_ensure_boundary")
end

function NativeTargetObserver:ensure_hooks()
    if self.active ~= true then
        return Result.err(
            "native_target_observer_inactive",
            "observer is inactive",
            "native_target_ensure_hooks"
        )
    end
    local results = {}
    for _, boundary in ipairs(NativeTargetObserver.BOUNDARIES) do
        results[#results + 1] = self:ensure_boundary(boundary)
    end
    return Result.combine("native_target_ensure_hooks", results)
end

function NativeTargetObserver:all_target_hooks_registered()
    for _, boundary in ipairs(NativeTargetObserver.BOUNDARIES) do
        if self.registered[boundary.key] ~= true then
            return false
        end
    end
    return true
end

function NativeTargetObserver:schedule_director()
    -- Native events wake a short weapon-transition tick. There is no idle
    -- party scan to preserve or replace.
    return self.root:schedule_service_observation(0)
end

-- The lifecycle native pre-hook calls this before vanilla is allowed to
-- destroy Zoe.  It deliberately performs only Lua-table retirement and
-- scalar action cancellation: cached UE4SS wrappers are never inspected.
function NativeTargetObserver:retire_recalled_deployment(event)
    local event_serial = type(event) == "table"
        and (tonumber(event.deployment_serial)
            or tonumber(event.lifecycle_serial))
        or nil
    event_serial = event_serial or tonumber(self.root.deployment_serial)
    if self.recall_retired == true
        and (event_serial == nil
            or event_serial == self.last_recall_serial)
    then
        return false
    end
    self.recall_retired = true
    self.last_recall_serial = event_serial
    self.deployment_serial = event_serial

    self.context = nil
    self.context_actor_generation = nil
    self.handle_wire_attempts = 0
    self.action_class_counts = nil
    self.montage_class_counts = nil
    self.last_observed_montage = nil
    self.same_montage_ticks = nil
    self:clear_melee_montage_assets()
    self.root.missile_salvo_actor = nil

    local function retire_combat_observer(observer)
        if type(observer) ~= "table" then
            return
        end
        observer.last_context = nil
        observer.native_candidate = nil
        observer.candidate_cache = {}
        observer.presence_by_address = {}
        observer.route_cache = {}
        observer.verdict_cache = {}
    end
    retire_combat_observer(self.combat_observer)
    if self.root.combat_observer ~= self.combat_observer then
        retire_combat_observer(self.root.combat_observer)
    end

    local combat = self.root.combat
    if type(combat) == "table" then
        combat.last_cleared_reason = "zoe_recalled"
        combat.last_cleared_target_address =
            combat.selected_target_address
        combat.last_cleared_target_epoch = combat.target_epoch
        combat.selected_target_object = nil
        combat.selected_target_address = nil
        combat.selected_target_presence_epoch = nil
        combat.selected_target_route = nil
        combat.selected_target_source = nil
        combat.target_action_id = nil
        combat.target_actor_generation = nil
        combat.target_deployment_serial = nil
        combat.target_runtime_generation = nil
        combat.target_verdict = "UNKNOWN"
        combat.verdict_reason = "ZOE_RECALLED"
        combat.state = "DORMANT"
        combat.target_epoch = (tonumber(combat.target_epoch) or 0) + 1
    end

    -- root:advance_deployment_serial already severed every stale actor-token
    -- user callback in pure Lua.  Do not call UE4SS CancelDelayedAction from
    -- inside OnChangeOtomoActive's native pre-hook; the retained scalar guards
    -- will no-op/cancel themselves on their next native tick.

    local salvo = self.missile_salvo
    if type(salvo) == "table" then
        if type(salvo.on_zoe_lifecycle_changing) == "function" then
            salvo:on_zoe_lifecycle_changing(event)
        elseif type(salvo.on_zoe_recalled) == "function" then
            salvo:on_zoe_recalled(event)
        end
    end
    local dodge = self.root.dodge_counter_service
    if type(dodge) == "table" then
        if type(dodge.on_zoe_lifecycle_changing) == "function" then
            dodge:on_zoe_lifecycle_changing(event)
        elseif type(dodge.on_zoe_recalled) == "function" then
            dodge:on_zoe_recalled(event)
        end
    end
    return true
end

function NativeTargetObserver:on_zoe_lifecycle_changing(event)
    if type(event) ~= "table" or event.is_zoe ~= true
        or type(event.active) ~= "boolean"
    then
        return nil
    end
    local event_serial = tonumber(event.deployment_serial)
        or tonumber(event.lifecycle_serial)
        or tonumber(self.root.deployment_serial)
    self.deployment_serial = event_serial
    if event.active == true then
        self.recall_retired = false
        -- Keep child retirement latches usable for legacy runtimes that do
        -- not expose a deployment serial.  A fresh deploy is scalar proof of
        -- a new lifetime even when this observer is their only listener.
        local salvo = self.missile_salvo
        if type(salvo) == "table"
            and type(salvo.on_zoe_lifecycle_changing) == "function"
        then
            salvo:on_zoe_lifecycle_changing(event)
        end
        local dodge = self.root.dodge_counter_service
        if type(dodge) == "table"
            and type(dodge.on_zoe_lifecycle_changing) == "function"
        then
            dodge:on_zoe_lifecycle_changing(event)
        end
        return nil
    end
    self:retire_recalled_deployment(event)
    return nil
end

function NativeTargetObserver:on_zoe_lifecycle_event(event)
    if self.active ~= true or self.root.active ~= true
        or type(event) ~= "table" or event.is_zoe ~= true
        or type(event.active) ~= "boolean"
    then
        return nil
    end
    local event_serial = tonumber(event.deployment_serial)
        or tonumber(event.lifecycle_serial)
        or tonumber(self.root.deployment_serial)
    self.deployment_serial = event_serial
    if event.active == true then
        self.recall_retired = false
        if type(event.context) ~= "table"
            or event.context.zoe_actor == nil
        then
            return nil
        end
        self.context = event.context
        self.context_actor_generation = self.root.actor_generation
        -- 핸들 배선 은퇴(0.8.9): 오토모 조이의 컨트롤러는
        -- BP_MonsterAIController_Otomo_C 계열이고 WeaponHandleClass
        -- 프로퍼티가 없다(0.8.8 라이브 실증). 주먹질의 실체도 근접이
        -- 아니라 맨손 슈터 애니 세트의 PullTrigger 재생으로 판정돼
        -- (NativeAssets/ZoeShooterAnimeNoPunch/README.md) 배선 대상
        -- 자체가 소멸했다. 스케줄만 중단하고 본체는 3세션 정리
        -- 규칙과 함께 제거한다.
        self:ensure_melee_watchdog(event_serial)
        local hooks = self:ensure_hooks()
        if not hooks.ok then
            self.logger:result(
                "WARN",
                "native_target_hook_install_on_deploy_failed",
                hooks,
                { route = event.route or LIFECYCLE_ROUTE }
            )
        end
    else
        -- This is an idempotent backup for callers that have not yet wired
        -- the native pre-hook path above.
        self:retire_recalled_deployment(event)
        return nil
    end
    local scheduled = self:schedule_director()
    if not scheduled.ok then
        self.logger:result(
            "WARN",
            "zoe_lifecycle_tick_schedule_failed",
            scheduled,
            { route = event.route or LIFECYCLE_ROUTE }
        )
    end
    return nil
end

function NativeTargetObserver:resolve_owner_actor(
    owner_parameter,
    boundary
)
    local owner = unwrap_object(self.ue, owner_parameter)
    if not owner.ok then
        return owner
    end
    local failures = {}
    for _, method_name in ipairs(boundary.owner_methods) do
        local actor = self.ue:method_object(owner.value, method_name)
        if actor.ok then
            return actor
        end
        failures[#failures + 1] = method_name .. ":"
            .. tostring(actor.code)
    end
    return Result.err(
        "native_target_owner_actor_unavailable",
        table.concat(failures, ","),
        "native_target_resolve_owner_actor"
    )
end

function NativeTargetObserver:validate_owner(
    owner_parameter,
    boundary,
    context_current
)
    local actor = self:resolve_owner_actor(owner_parameter, boundary)
    if not actor.ok then
        return actor
    end
    local actor_address = stable_address(self.ue, actor.value)
    if not actor_address.ok then
        return actor_address
    end
    if actor_address.value ~= context_current.value then
        return Result.err(
            "native_target_foreign_owner",
            "boundary is not owned by deployed Zoe",
            "native_target_validate_owner",
            {
                observed_character_address = actor_address.value,
                route = boundary.route,
                zoe_address = context_current.value,
            }
        )
    end
    return Result.ok(
        actor.value,
        "native_target_owner_is_zoe",
        "native_target_validate_owner"
    )
end

-- 교전 판별 게이트. 조이의 스톡 진영 판정은 중립 야생 팰도 적으로
-- 고르므로(2026-08-20 실게임: '?' 상태 팰에게 전투 종료 후에도 살보·
-- 사격 지속), 표적이 실제로 우리와 교전 중일 때만 — 표적의 hate 최고
-- 대상이 조이나 트레이너를 향하거나, 조이의 hate 최고 대상이 그
-- 표적일 때만 — 수락한다. hate 시스템 자체를 읽지 못하면 정상 전투를
-- 막지 않도록 통과시킨다(fail-open). 반환: accepted(boolean), reason.
function NativeTargetObserver:target_in_combat_with_us(
    target_value,
    context,
    options
)
    local target = unwrap_object(self.ue, target_value)
    if not target.ok then
        return true, "target_unreadable"
    end
    local target_actor = target.value
    local function most_hate(actor)
        if actor == nil then
            return nil, false
        end
        local hated = nil
        local readable = false
        pcall(function()
            local controller = actor:GetController()
            local unwrapped = self.ue:unwrap_once(controller)
            if unwrapped.ok and unwrapped.value ~= nil then
                controller = unwrapped.value
            end
            if controller == nil
                or not self.ue:is_valid(controller).ok
            then
                return
            end
            local hate = controller:GetHateSystem()
            local hate_unwrapped = self.ue:unwrap_once(hate)
            if hate_unwrapped.ok and hate_unwrapped.value ~= nil then
                hate = hate_unwrapped.value
            end
            if hate == nil or not self.ue:is_valid(hate).ok then
                return
            end
            readable = true
            local found = hate:FindMostHateTarget()
            local found_unwrapped = self.ue:unwrap_once(found)
            if found_unwrapped.ok and found_unwrapped.value ~= nil then
                found = found_unwrapped.value
            end
            if found ~= nil and self.ue:is_valid(found).ok then
                hated = found
            end
        end)
        return hated, readable
    end
    local function same(left, right)
        if left == nil or right == nil then
            return false
        end
        local first = self.ue:address(left)
        local second = self.ue:address(right)
        return first.ok and second.ok
            and tostring(first.value) == tostring(second.value)
    end
    local target_hate, target_readable = most_hate(target_actor)
    if target_hate ~= nil
        and (same(target_hate, context.zoe_actor)
            or same(target_hate, context.trainer))
    then
        return true, "target_hates_us"
    end
    local zoe_hate, zoe_readable = most_hate(context.zoe_actor)
    if zoe_hate ~= nil and same(zoe_hate, target_actor) then
        return true, "zoe_hates_target"
    end
    if not target_readable and not zoe_readable then
        return true, "hate_unreadable"
    end
    -- 교전 확장(0.8.29): 난전에서 적의 최고 헤이트는 플레이어·타 팰을
    -- 향하고 오토모 조이 자신의 헤이트는 비기 일쑤라, 위 두 검사만으론
    -- "그녀가 지금 공격 중인 적"조차 비전투로 오판했다(66~115초 살보
    -- 가뭄의 뿌리). 호출자가 "이 표적은 조이의 현재 액션 표적"임을
    -- 보증하면(action_targeted), 표적에게 헤이트가 존재하는 한 교전으로
    -- 인정한다. 중립 팰 방어 계약은 유지된다 - 풀 뜯는 중립은 헤이트가
    -- 없어(target_hate==nil) 여전히 거부된다(2026-08-20 살보 3~5 재발
    -- 방지).
    if type(options) == "table"
        and options.action_targeted == true
        and target_hate ~= nil
    then
        return true, "engaged_by_action"
    end
    -- 세 번째 반환(0.8.28): 조이의 현재 최고 헤이트 대상. hate_elsewhere
    -- 판정 시 호출자가 표적을 폐기하는 대신 이 대상으로 갈아탈 수 있다.
    return false, (target_hate == nil and zoe_hate == nil)
        and "no_active_hate" or "hate_elsewhere", zoe_hate
end

-- 게이트가 거부한 표적을 기록한다(주소별 1회 INFO + 누적 카운터).
-- 관찰 전용이다: 훅 파라미터나 네이티브 공격 명령에는 일절 손대지
-- 않는다(파라미터 무효화 시도는 크래시 위험 표면으로 폐기, 2026-08-20).
function NativeTargetObserver:reject_neutral_target(
    target_value,
    route_label,
    reason
)
    local state = self.root.missile_salvo
    if type(state) == "table" then
        state.neutral_target_rejections =
            (state.neutral_target_rejections or 0) + 1
    end
    local address = "unreadable"
    local resolved = unwrap_object(self.ue, target_value)
    if resolved.ok then
        local stable = self.ue:address(resolved.value)
        if stable.ok then
            address = tostring(stable.value)
        end
    end
    if type(self.neutral_rejection_logged) ~= "table"
        or self.neutral_rejection_generation ~= self.root.actor_generation
    then
        self.neutral_rejection_logged = {}
        self.neutral_rejection_generation = self.root.actor_generation
    end
    if self.neutral_rejection_logged[address] ~= true then
        self.neutral_rejection_logged[address] = true
        self.logger:emit("INFO", "native_target_rejected_neutral", {
            reason = reason,
            route = route_label or "unspecified",
            target_address = address,
        })
    end
end

function NativeTargetObserver:on_native_target(
    owner_parameter,
    target_parameter,
    boundary
)
    if self.active ~= true or self.root.active ~= true then
        return nil
    end

    local context = self.context
    local context_current = self:validate_context(context)
    if not context_current.ok then
        self.logger:result("DEBUG", "native_target_callback_noop",
            context_current, { route = boundary.route })
        return nil
    end

    local actor = self:validate_owner(
        owner_parameter,
        boundary,
        context_current
    )
    if not actor.ok then
        self.logger:result(
            "DEBUG",
            "native_target_callback_noop",
            actor,
            { route = boundary.route }
        )
        return nil
    end
    -- 우리 조이의 네이티브 전투 증거가 새로 들어왔다 - 재시도 스트릭을
    -- 되돌려 다음 프로브 사슬이 새 수명을 받게 한다. 소유자 검증 뒤에
    -- 두어 다른 오토모 팰의 경계 발화가 스트릭을 흔들지 않게 한다.
    self:note_chain_progress()

    -- A native target event can also be the first event seen after a hot
    -- reload. Confirm the owning actor directly and let that event establish
    -- the current deployment state without restarting a party scan.
    local deployed = self.ue:method(
        actor.value,
        "GetActiveActorFlag",
        exact_boolean
    )
    if not deployed.ok or deployed.value ~= true then
        self.logger:result(
            "DEBUG",
            "native_target_callback_noop",
            deployed,
            { route = boundary.route }
        )
        return nil
    end
    if self.root.zoe.state ~= "PARTY_ZOE_DEPLOYED"
        or self.root.zoe.deployment_active ~= true
    then
        local lifecycle = self.root.observer:accept_lifecycle_context(
            context,
            true
        )
        if not lifecycle.ok then
            self.logger:result(
                "DEBUG",
                "native_target_callback_noop",
                lifecycle,
                { route = boundary.route }
            )
            return nil
        end
        self.context_actor_generation = self.root.actor_generation
    end

    if type(self.root.halt_target_probe) == "function" then
        self.root:halt_target_probe("native_target_event")
    end

    -- 교전 게이트는 이 콜백에서 절대 평가하지 않는다. 이 콜백은
    -- AttackForEnemy pre 훅의 네이티브 디스패치 안이고, hate 판독의
    -- ProcessEvent 재진입은 상류 UE4SS 훅 디스패처 경합(기저 크래시
    -- 계급, 2026-08-20 22:0x 재발)의 표면을 키운다. 게이트는 예약
    -- 경로(쿨다운 프로브와 첫 발사 직전)가 소유한다.
    local accepted = self.combat_observer:accept_native_target(
        target_parameter,
        boundary.route,
        context
    )
    if not accepted.ok then
        self.logger:result("WARN", "native_target_rejected", accepted, {
            route = boundary.route,
        })
        return nil
    end
    if type(accepted.value) ~= "table"
        or accepted.value.accepted ~= true
    then
        return nil
    end
    if accepted.value.changed == false then
        return nil
    end

    -- Every boundary supplies the target chosen by vanilla AI.  The two
    -- search functions are post-hooks, while AttackForEnemy is a pre-hook.
    -- Reserving only changes director ownership; all weapon mutation remains
    -- deferred to the immediate observer callback.  This lets the rocket
    -- transition win before ordinary assault-rifle fire without replacing
    -- vanilla target selection, aiming, or the native attack command body.
    if boundary.direct_reservation == true
        and self.missile_salvo ~= nil
    then
        self:schedule_missile_reservation(
            context,
            boundary,
            accepted.value.target_address
        )
    end

    local scheduled = self:schedule_director()
    if not scheduled.ok then
        self.logger:result(
            "ERROR",
            "native_target_director_schedule_failed",
            scheduled,
            { route = boundary.route }
        )
    end
    return nil
end

-- 살보 예약을 훅 콜스택 밖으로 이관한다(1단계 최적화). 동기 호출이던
-- reserve_automatic_missile 은 내부 hate 게이트가 ProcessEvent 를
-- 재진입하는데, AttackForEnemy pre 훅의 네이티브 디스패치 안에서 이는
-- 위 주석의 크래시 교리("훅 안 hate 판독 금지") 위반이었다. 0ms
-- schedule_unique 라 같은 프레임의 다중 발화는 한 번의 예약으로
-- 병합되고, 무장은 1틱 늦어질 뿐이다(15초 쿨다운 주기 이벤트).
function NativeTargetObserver:schedule_missile_reservation(
    context,
    boundary,
    target_address
)
    if self.root.actions == nil
        or type(self.root.actions.schedule_unique) ~= "function"
        or type(self.root.make_actor_token) ~= "function"
    then
        return
    end
    local route = boundary.route
    local phase = boundary.phase
    local token = self.root:make_actor_token(self.root:next_action_id())
    local deployment_serial = token.deployment_serial
    local scheduled = self.root.actions:schedule_unique(
        "zsf_native_target_reserve",
        0,
        token,
        function()
            if deployment_serial ~= nil
                and deployment_serial
                    ~= tonumber(self.root.deployment_serial)
            then
                return Result.ok(
                    false,
                    "native_target_reserve_deployment_stale",
                    "native_target_reserve"
                )
            end
            -- 훅 시점과 콜백 시점 사이 회수·파괴 대비: 액터 생존 재검증.
            if type(context) ~= "table"
                or context.zoe_actor == nil
                or not self.ue:is_valid(context.zoe_actor).ok
            then
                return Result.ok(
                    true,
                    "native_target_reserve_actor_stale",
                    "native_target_reserve"
                )
            end
            local reserved =
                self.missile_salvo:reserve_automatic_missile(context)
            if not reserved.ok then
                self.logger:result(
                    "ERROR",
                    "native_target_missile_reservation_failed",
                    reserved,
                    { route = route }
                )
            elseif reserved.value ~= false then
                self.logger:emit("INFO", "native_target_missile_reservation", {
                    phase = phase,
                    route = route,
                    target_address = target_address,
                    missile_salvo_state = self.root.missile_salvo.state,
                })
            elseif self.logger:is_enabled("DEBUG") then
                self.logger:emit(
                    "DEBUG",
                    "native_target_missile_reservation_skipped",
                    {
                        phase = phase,
                        reason = reserved.code,
                        route = route,
                        target_address = target_address,
                    }
                )
            end
            return Result.ok(
                true,
                "native_target_reserve_dispatched",
                "native_target_reserve"
            )
        end
    )
    if not scheduled.ok then
        self.logger:result(
            "WARN",
            "native_target_reserve_schedule_failed",
            scheduled,
            { route = route }
        )
    end
end

function NativeTargetObserver:start()
    if self.active == true then
        return Result.ok(false, "already_started", "native_target_start")
    end
    self.active = true
    return self:ensure_hooks()
end

-- 근접 소스킬(0.8.5): 조이 컨트롤러의 WeaponHandleClass 를 근접 없는
-- 무기 핸들 CDO(15키 전면 MeleeAttackWithGun=false + 근접 전투 트리
-- 클래스 null)로 1회 기입한다. 근접 선택의 유일 소비자
-- (Combat_Gun.IsInMeleeAttackRange = GetIsMeleeAttackWithGun AND 근거리)
-- 와 네이티브 직호출이 전부 이 핸들 데이터를 읽으므로, 게임이 스스로
-- 구성한 핸들이 false 를 돌려주는 순간 두 근접(맨손·개머리판) 모두
-- 결정 데이터에서 죽는다. 감시·폴링 아님 - 훅 밖 예약 콜백에서 로드
-- (0.8.2 교리)·기입·검증뿐이다.
local MELEE_FREE_HANDLE_PACKAGE =
    "/Game/Mods/ZoeSupportFire/AI/BP_ZoeNPCAIWeaponHandle"
local MELEE_FREE_HANDLE_CLASS = "BP_ZoeNPCAIWeaponHandle_C"
local HANDLE_WIRE_KEY = "zsf_zoe_handle_wire"
local HANDLE_WIRE_INTERVAL_MS = 500
local HANDLE_WIRE_MAX_ATTEMPTS = 20

function NativeTargetObserver:schedule_melee_free_handle_wire(
    zoe_actor,
    deployment_serial
)
    if self.root.actions == nil
        or type(self.root.actions.schedule_unique) ~= "function"
    then
        return
    end
    self.handle_wire_attempts = 0
    local token = self.root:make_actor_token(self.root:next_action_id())
    local serial = tonumber(deployment_serial) or token.deployment_serial
    self.root.actions:schedule_unique(
        HANDLE_WIRE_KEY,
        0,
        token,
        function()
            if serial ~= nil
                and serial ~= tonumber(self.root.deployment_serial)
            then
                return Result.ok(
                    false,
                    "zoe_handle_wire_deployment_stale",
                    "zoe_handle_wire"
                )
            end
            return self:wire_melee_free_handle(zoe_actor, serial)
        end
    )
end

-- 유계 재시도: 배치 직후엔 GetController 가 nil 이라 첫 시도가 실패한다
-- (0.8.5 실게임: wired=false, 전부 unreadable). 컨트롤러가 살고 살아있는
-- 핸들의 근접 플래그가 false 로 읽힐 때까지 500ms 로 재예약하고, 성공
-- 하면 사슬을 멈춘다(감시 아님 - 성공 시 자가 종료). 클래스만 써두면
-- 매 무기 교체 때 게임의 SetupWeaponHandle 이 우리 핸들을 재구성한다.
function NativeTargetObserver:rearm_handle_wire(zoe_actor, deployment_serial)
    self.handle_wire_attempts = (self.handle_wire_attempts or 0) + 1
    if self.handle_wire_attempts >= HANDLE_WIRE_MAX_ATTEMPTS then
        return
    end
    if self.root.actions == nil
        or type(self.root.actions.schedule_unique) ~= "function"
    then
        return
    end
    local token = self.root:make_actor_token(self.root:next_action_id())
    local serial = tonumber(deployment_serial) or token.deployment_serial
    self.root.actions:schedule_unique(
        HANDLE_WIRE_KEY,
        HANDLE_WIRE_INTERVAL_MS,
        token,
        function()
            if serial ~= nil
                and serial ~= tonumber(self.root.deployment_serial)
            then
                return Result.ok(
                    false,
                    "zoe_handle_wire_deployment_stale",
                    "zoe_handle_wire"
                )
            end
            return self:wire_melee_free_handle(zoe_actor, serial)
        end
    )
end

function NativeTargetObserver:wire_melee_free_handle(
    zoe_actor,
    deployment_serial
)
    if deployment_serial ~= nil
        and deployment_serial ~= tonumber(self.root.deployment_serial)
    then
        return Result.ok(
            false,
            "zoe_handle_wire_deployment_stale",
            "zoe_handle_wire"
        )
    end
    local fields = {
        class_ok = false,
        handle_class_before = "unreadable",
        handle_class_after = "unreadable",
        melee_flag_live = "unreadable",
        setup_dispatched = false,
        wired = false,
    }
    -- 침묵 pcall 금지(세 번째 교훈): 0.8.6 실게임에서 20회 전패의
    -- 원인이 로그에 안 남았다 - 에러 문자열을 반드시 남긴다.
    local ok, err = pcall(function()
        -- actor 선별은 정본 주소 대조로(0.8.8): 0.8.7 실게임에서
        -- missile_salvo_actor 가 이전 세대의 낡은 포인터였고 주소
        -- 재사용으로 플레이어 폰을 가리켰다(controller_class=
        -- BP_PalPlayerController_C 자백 - 그래서 WeaponHandleClass 가
        -- 없어 20회 전패). 런타임이 추적하는 배치 조이 주소
        -- (root.zoe.actor_address)와 일치하는 후보만 쓴다.
        local canonical = tostring(
            type(self.root.zoe) == "table"
                and self.root.zoe.actor_address or ""
        )
        local selected = nil
        for _, candidate in ipairs({
            zoe_actor,
            self.root.missile_salvo_actor,
        }) do
            if candidate ~= nil and self.ue:is_valid(candidate).ok then
                local address = self.ue:address(candidate)
                if address.ok
                    and tostring(address.value) == canonical
                then
                    selected = candidate
                    break
                end
                if selected == nil then
                    selected = candidate
                end
            end
        end
        zoe_actor = selected
        if zoe_actor == nil then
            fields.retry = "actor_unavailable"
            return
        end
        local handle_class = self.ue:static_find(
            MELEE_FREE_HANDLE_PACKAGE .. "." .. MELEE_FREE_HANDLE_CLASS
        )
        if not handle_class.ok
            and type(self.ue.load_packaged_object) == "function"
        then
            handle_class = self.ue:load_packaged_object(
                MELEE_FREE_HANDLE_PACKAGE,
                MELEE_FREE_HANDLE_CLASS
            )
        end
        fields.class_ok = handle_class.ok == true
        if not handle_class.ok then
            return
        end
        local controller_read = self.ue:method_object(
            zoe_actor,
            "GetController"
        )
        local controller = controller_read.ok
            and controller_read.value or nil
        if controller == nil or not self.ue:is_valid(controller).ok then
            fields.retry = "controller_unavailable"
            return
        end
        fields.controller_class = "unreadable"
        pcall(function()
            fields.controller_class =
                tostring(controller:GetClass():GetFullName())
        end)
        -- 플레이어 컨트롤러로 풀렸다면 낡은/오염 actor 다 - 기입 금지,
        -- 재시도.
        if fields.controller_class:find("PlayerController", 1, true) then
            fields.retry = "player_controller_resolved"
            return
        end
        local function handle_class_name()
            local name = nil
            pcall(function()
                local handle = unwrap(controller.WeaponHandle)
                if handle ~= nil then
                    name = tostring(handle:GetClass():GetFullName())
                end
            end)
            return name or "unreadable"
        end
        fields.handle_class_before = handle_class_name()
        local expected = self.ue:address(handle_class.value)
        local expected_address = expected.ok
            and tostring(expected.value) or nil
        local pointer = self.ue:set_member(
            controller,
            "WeaponHandleClass",
            handle_class.value,
            function(observed)
                observed = unwrap(observed)
                local address = self.ue:address(observed)
                return address.ok and expected_address ~= nil
                    and tostring(address.value) == expected_address,
                    "weapon handle class readback differs"
            end
        )
        fields.wired = pointer.ok == true
        -- 현재 핸들이 우리 클래스가 아니면 게임의 자체 구성 경로를
        -- 재가동시킨다. SetupWeaponHandle(Weapon) 은 현재 무기를
        -- 인자로 받는다(덤프 L201017) - 슈터의 현 무기를 넘긴다.
        if pointer.ok
            and fields.handle_class_before:find(
                MELEE_FREE_HANDLE_CLASS, 1, true) == nil
        then
            local weapon = nil
            pcall(function()
                local shooter_class = self.ue:static_find(
                    "/Script/Pal.PalShooterComponent"
                )
                if shooter_class.ok then
                    local shooter = self.ue:method_object(
                        zoe_actor,
                        "GetComponentByClass",
                        shooter_class.value
                    )
                    if shooter.ok then
                        local held = self.ue:method_object(
                            shooter.value,
                            "GetHasWeapon"
                        )
                        if held.ok then
                            weapon = held.value
                        end
                    end
                end
            end)
            fields.setup_dispatched = pcall(function()
                controller:SetupWeaponHandle(weapon)
            end)
        end
        fields.handle_class_after = handle_class_name()
        -- P2: 살아있는 핸들에 근접 플래그를 직접 물어본다(직호출이라
        -- BP post 훅 무발화와 무관).
        pcall(function()
            local handle = unwrap(controller.WeaponHandle)
            if handle ~= nil then
                local flag = self.ue:method(
                    handle,
                    "GetIsMeleeAttackWithGun",
                    nil
                )
                if flag.ok then
                    fields.melee_flag_live = unwrap(flag.value) == true
                end
            end
        end)
    end)
    if not ok then
        local text = tostring(err or "")
        if #text > 160 then
            text = text:sub(1, 160)
        end
        fields.error = text
    end
    local settled = fields.wired == true
        and type(fields.handle_class_after) == "string"
        and fields.handle_class_after:find(
            MELEE_FREE_HANDLE_CLASS, 1, true) ~= nil
        and fields.melee_flag_live == false
    fields.settled = settled
    fields.attempt = (self.handle_wire_attempts or 0) + 1
    self.logger:emit("INFO", "zoe_handle_wired", fields)
    if not settled then
        self:rearm_handle_wire(zoe_actor, deployment_serial)
    end
    return Result.ok(settled, "zoe_handle_wire", "zoe_handle_wire")
end

-- 근접 억제 감시견(0.7.5, 2026-08-19 19:03 실증 구현의 상시판 -
-- 0.8.5부터는 소스킬의 수용 검증 카나리아로 강등: 3세션 무발화 시
-- 삭제 예정). 근접
-- 액션의 진입로는 여러 갈래임이 실측으로 확정됐다(run12~14: 캐릭터 RVA
-- 3곳 훅·AI 틱 정지를 각각 우회하는 개체 존재). 마지막 보장선은 규칙
-- 집행이다 - "조이가 총을 든 채 근접 클래스가 캐릭터의 현재 액션으로
-- 150ms 이상 살아남을 수 없다". 취소는 실증된 CancelAllAction, 구르기
-- 등 다른 클래스는 무접촉. 비용은 150ms 당 판독 한 번.
local MELEE_WATCHDOG_KEY = "zsf_zoe_melee_suppressor"
local MELEE_WATCHDOG_MS = 150
local MELEE_CLASS_FRAGMENT = "BP_Action_NPC_MeleeAttack"

function NativeTargetObserver:ensure_melee_watchdog(deployment_serial)
    if self.active ~= true
        or type(self.root.zoe) ~= "table"
        or self.root.zoe.deployment_active ~= true
        or self.root.actions == nil
        or type(self.root.actions.schedule_unique) ~= "function"
    then
        return
    end
    -- This work dereferences the deployed Zoe every 150ms, so it must be
    -- deployment-scoped.  Recall advances the scalar serial before vanilla
    -- can destroy the actor, invalidating the chain without an UObject probe.
    local token = self.root:make_actor_token(self.root:next_action_id())
    local serial = tonumber(deployment_serial) or token.deployment_serial
    self.root.actions:schedule_unique(
        MELEE_WATCHDOG_KEY,
        MELEE_WATCHDOG_MS,
        token,
        function()
            return self:melee_watchdog_tick(serial)
        end
    )
end

-- 몽타주 층 억제(0.8.1, 0.8.3에서 액션 판독과 분리): 주먹질은 캐릭터
-- 현재 액션에 안 나타난다(인구조사 실증). 액션이 무엇이든 재생 중인
-- 몽타주가 근접 계열이면 그 자리에서 정지한다. GetMainMesh->
-- GetAnimInstance 는 0.6.x 라이브 실증 경로, Montage_Stop·
-- GetCurrentActiveMontage 는 덤프 실증(L22687·L22887).
-- 표적 지목 근접 몽타주(0.8.4): GetCurrentActiveMontage 는 몽타주
-- 하나만 돌려줘 사격 루프(AimFireLoop x47 실측)와 동시에 도는 근접
-- 몽타주를 가린다 - 알려진 자산을 직접 Montage_IsPlaying 으로 묻는다
-- (덤프 L22733, 경로는 덤프 실증).
local MELEE_MONTAGE_ASSETS = {
    "/Game/Pal/Animation/Character/NPC/Female/Melee/"
        .. "AM_NPC_NormalAttack_Melee.AM_NPC_NormalAttack_Melee",
    "/Game/Pal/Animation/Character/NPC/Female/Melee/"
        .. "AM_NPC_JumpAttack_Melee.AM_NPC_JumpAttack_Melee",
}
local MELEE_ASSET_RETRY_TICKS = 7

function NativeTargetObserver:clear_melee_montage_assets()
    -- Only retire Lua references here; recall/map pre-hooks must never query
    -- wrappers belonging to the departing deployment.
    self.melee_montage_assets = nil
    self.melee_asset_lifetime = nil
    self.melee_asset_tick = 0
end

function NativeTargetObserver:begin_melee_montage_sample()
    local lifetime = self.melee_asset_lifetime
    if type(lifetime) ~= "table"
        or lifetime.runtime_generation ~= self.root.runtime_generation
        or lifetime.actor_generation ~= self.root.actor_generation
        or lifetime.deployment_serial ~= self.root.deployment_serial
    then
        self:clear_melee_montage_assets()
        self.melee_asset_lifetime = {
            runtime_generation = self.root.runtime_generation,
            actor_generation = self.root.actor_generation,
            deployment_serial = self.root.deployment_serial,
        }
        self.melee_montage_assets = {}
    end
    self.melee_asset_tick = (self.melee_asset_tick or 0) + 1
end

function NativeTargetObserver:get_melee_montage_asset(asset_path)
    local cache = self.melee_montage_assets
    local entry = cache[asset_path]
    if type(entry) == "table" and entry.object ~= nil then
        -- The lookup result is deployment-scoped, but its validity is not:
        -- asset unloading invalidates this entry immediately on the next tick.
        if self.ue:is_valid(entry.object).ok then
            if Profiler.enabled then Profiler.tally("melee_asset_cache_hit") end
            return entry.object
        end
        cache[asset_path] = nil
        entry = nil
    end
    if type(entry) == "table"
        and self.melee_asset_tick < entry.retry_tick
    then
        return nil
    end
    local found = self.ue:static_find(asset_path)
    if Profiler.enabled then Profiler.tally("melee_asset_lookup") end
    if found.ok then
        cache[asset_path] = { object = found.value }
        return found.value
    end
    -- An unloaded asset cannot be playing. Retry discovery in about a second;
    -- the active-montage and action layers still run on every 150 ms sample.
    cache[asset_path] = {
        retry_tick = self.melee_asset_tick + MELEE_ASSET_RETRY_TICKS,
    }
    return nil
end

function NativeTargetObserver:suppress_melee_montage(zoe, collect_census)
    pcall(function()
        self:begin_melee_montage_sample()
        local phase_started = Profiler.enabled and Profiler.begin() or nil
        local mesh = self.ue:method_object(zoe, "GetMainMesh")
        if Profiler.enabled then Profiler.finish("melee:mesh", phase_started) end
        if not mesh.ok then
            return
        end
        phase_started = Profiler.enabled and Profiler.begin() or nil
        local anim = self.ue:method_object(mesh.value, "GetAnimInstance")
        if Profiler.enabled then Profiler.finish("melee:anim", phase_started) end
        if not anim.ok then
            return
        end
        local function stop_montage(montage_object, montage_name, counter)
            self.ue:method(
                anim.value,
                "Montage_Stop",
                nil,
                0.1,
                montage_object
            )
            local combat = self.root.combat
            if type(combat) == "table" then
                combat[counter] = (combat[counter] or 0) + 1
            end
            if self.melee_montage_logged_generation
                ~= self.root.actor_generation
            then
                self.melee_montage_logged_generation =
                    self.root.actor_generation
                self.logger:emit("INFO", "zoe_melee_montage_stopped", {
                    montage = montage_name,
                    route = counter,
                })
            end
        end
        -- 1층: 알려진 근접 몽타주 자산을 직접 조회(가림 무관).
        for _, asset_path in ipairs(MELEE_MONTAGE_ASSETS) do
            phase_started = Profiler.enabled and Profiler.begin() or nil
            local asset = self:get_melee_montage_asset(asset_path)
            if Profiler.enabled then
                Profiler.finish("melee:asset_lookup", phase_started)
            end
            if asset ~= nil then
                phase_started = Profiler.enabled and Profiler.begin() or nil
                local playing = self.ue:method(
                    anim.value,
                    "Montage_IsPlaying",
                    nil,
                    asset
                )
                if Profiler.enabled then
                    Profiler.finish("melee:montage_playing", phase_started)
                end
                if playing.ok and unwrap(playing.value) == true then
                    stop_montage(
                        asset,
                        asset_path,
                        "melee_montage_stops"
                    )
                end
            end
        end
        -- 2층(벨트): 현재 활성 몽타주의 _Melee 파편 + 인구조사.
        phase_started = Profiler.enabled and Profiler.begin() or nil
        local montage = self.ue:method_object(
            anim.value,
            "GetCurrentActiveMontage"
        )
        if Profiler.enabled then
            Profiler.finish("melee:current_montage", phase_started)
        end
        if not montage.ok then
            return
        end
        local montage_name = nil
        phase_started = Profiler.enabled and Profiler.begin() or nil
        pcall(function()
            montage_name = tostring(montage.value:GetFullName())
        end)
        if Profiler.enabled then
            Profiler.finish("melee:montage_name", phase_started)
        end
        if type(montage_name) ~= "string" then
            return
        end
        if collect_census == true then
            self.montage_class_counts = self.montage_class_counts or {}
            self.montage_class_counts[montage_name] =
                (self.montage_class_counts[montage_name] or 0) + 1
        end
        -- 3층: 고착 루프 절단 - 0.8.3 실게임에서 AM_NPC_Female_Hit 이
        -- 30초 창에 218연속(약 33초 연속 재생) 관측. 정상 피격은 1초
        -- 미만 단발이므로 같은 몽타주 2초(14틱) 연속이면 병리다.
        if montage_name == self.last_observed_montage then
            self.same_montage_ticks = (self.same_montage_ticks or 0) + 1
        else
            self.last_observed_montage = montage_name
            self.same_montage_ticks = 1
        end
        local stuck_hit =
            montage_name:find("AM_NPC_Female_Hit", 1, true) ~= nil
            and (self.same_montage_ticks or 0) >= 14
        if stuck_hit then
            self.same_montage_ticks = 0
            stop_montage(montage.value, montage_name, "stuck_hit_stops")
            return
        end
        if montage_name:find("_Melee", 1, true) == nil then
            return
        end
        stop_montage(montage.value, montage_name, "melee_montage_stops")
    end)
end

function NativeTargetObserver:melee_watchdog_tick(deployment_serial)
    if self.active ~= true or self.root.active ~= true then
        return Result.ok(false, "melee_watchdog_idle", "melee_watchdog")
    end
    if deployment_serial ~= nil
        and deployment_serial ~= tonumber(self.root.deployment_serial)
    then
        return Result.ok(
            false,
            "melee_watchdog_deployment_stale",
            "melee_watchdog"
        )
    end
    if type(self.root.zoe) ~= "table"
        or self.root.zoe.deployment_active ~= true
    then
        return Result.ok(
            false,
            "melee_watchdog_recalled",
            "melee_watchdog"
        )
    end
    -- 사슬을 먼저 잇는다 - 아래 판독이 어떤 이유로 실패해도 감시는
    -- 계속된다.
    self:ensure_melee_watchdog(deployment_serial)
    -- Mod Options 세대 동기화(0.9.1): 계약이 요구하는 "기존 이벤트"가
    -- 이 상시 사슬이다. 브리지 내부 1초 스로틀 + 공유 변수 1회 판독이
    -- 전부라 폴링 비용은 사실상 0이다.
    local mod_options = self.root.mod_options_bridge
    local phase_started = Profiler.enabled and Profiler.begin() or nil
    if type(mod_options) == "table"
        and type(mod_options.sync) == "function"
    then
        mod_options:sync()
    end
    if Profiler.enabled then Profiler.finish("melee:options", phase_started) end
    local zoe = self.root.missile_salvo_actor
    if zoe == nil or not self.ue:is_valid(zoe).ok then
        return Result.ok(false, "melee_watchdog_no_actor", "melee_watchdog")
    end
    -- 몽타주 층 억제는 액션 판독과 독립으로 매 틱 실행한다. 종전
    -- 배치(현재 액션 판독 뒤)는 전투 종료 후 액션 슬롯이 비면 조기
    -- 반환(no_action)에 잘려 정확히 그 창의 주먹질(2026-08-22 사용자
    -- 보고 + 인구조사: 관측 자체가 0)을 놓쳤다.
    -- 운영 배포는 INFO 로그가 꺼져 있다. 그 상태에서 버려질 인구조사
    -- 카운터·정렬·문자열 조립만 생략하고, 실제 몽타주/근접 판정은
    -- 아래에서 똑같이 수행한다.
    local collect_census = self.logger:is_enabled("INFO")
    self:suppress_melee_montage(zoe, collect_census)
    phase_started = Profiler.enabled and Profiler.begin() or nil
    local component = self.ue:method_object(zoe, "GetActionComponent")
    if Profiler.enabled then
        Profiler.finish("melee:action_component", phase_started)
    end
    if not component.ok then
        return Result.ok(false, "melee_watchdog_no_component",
            "melee_watchdog")
    end
    phase_started = Profiler.enabled and Profiler.begin() or nil
    local current = self.ue:method_object(component.value, "GetCurrentAction")
    if Profiler.enabled then
        Profiler.finish("melee:current_action", phase_started)
    end
    if not current.ok then
        return Result.ok(false, "melee_watchdog_no_action", "melee_watchdog")
    end
    local class_name = nil
    phase_started = Profiler.enabled and Profiler.begin() or nil
    pcall(function()
        local action_class = current.value:GetClass()
        if action_class ~= nil then
            class_name = tostring(action_class:GetFullName())
        end
    end)
    if Profiler.enabled then
        Profiler.finish("melee:action_class", phase_started)
    end
    -- 액션 클래스 인구조사(0.7.6): 0.7.5 실게임에서 주먹질이 육안으로
    -- 계속되는데 preempt 0건 - 이 판독이 근접을 못 본다는 뜻이다(원장
    -- 08-19 run13: 근접의 실서식지는 컨트롤러 AI 트리일 수 있음). 30초
    -- 마다 관측된 클래스 분포를 이벤트로 남겨 실제 주먹질 클래스명을
    -- 다음 세션이 특정하게 한다.
    if collect_census then
        if type(class_name) == "string" then
            self.action_class_counts = self.action_class_counts or {}
            self.action_class_counts[class_name] =
                (self.action_class_counts[class_name] or 0) + 1
        end
        local census_now = os.time()
        if census_now >= (self.next_action_census_at or 0)
            and self.action_class_counts ~= nil
        then
            self.next_action_census_at = census_now + 30.0
            local parts = {}
            for name, count in pairs(self.action_class_counts) do
                parts[#parts + 1] = { name = name, count = count }
            end
            table.sort(parts, function(a, b)
                return a.count > b.count
            end)
            local top = {}
            for index = 1, math.min(5, #parts) do
                top[#top + 1] = parts[index].name
                    .. " x" .. tostring(parts[index].count)
            end
            local montage_parts = {}
            for name, count in pairs(self.montage_class_counts or {}) do
                montage_parts[#montage_parts + 1] = {
                    name = name,
                    count = count,
                }
            end
            table.sort(montage_parts, function(a, b)
                return a.count > b.count
            end)
            local montage_top = {}
            for index = 1, math.min(3, #montage_parts) do
                montage_top[#montage_top + 1] = montage_parts[index].name
                    .. " x" .. tostring(montage_parts[index].count)
            end
            if #top > 0 or #montage_top > 0 then
                self.logger:emit("INFO", "zoe_action_census", {
                    top_classes = #top > 0
                        and table.concat(top, " / ") or "none",
                    top_montages = #montage_top > 0
                        and table.concat(montage_top, " / ") or "none",
                })
            end
            self.action_class_counts = {}
            self.montage_class_counts = {}
        end
    end
    if type(class_name) ~= "string"
        or class_name:find(MELEE_CLASS_FRAGMENT, 1, true) == nil
    then
        return Result.ok(false, "melee_watchdog_clear", "melee_watchdog")
    end
    local cancelled = self.ue:method(component.value, "CancelAllAction", nil)
    local combat = self.root.combat
    if type(combat) == "table" then
        combat.melee_preempts = (combat.melee_preempts or 0) + 1
    end
    if self.melee_logged_generation ~= self.root.actor_generation then
        self.melee_logged_generation = self.root.actor_generation
        self.logger:emit("INFO", "zoe_melee_preempted", {
            action = class_name,
            cancelled = cancelled.ok == true,
        })
    end
    return Result.ok(true, "melee_watchdog_preempted", "melee_watchdog")
end

-- 프로브 재시도(0.8.29→0.8.31): 쿨다운 만료 후 재무장 사슬이 일과성
-- 사유로 실패하면 다음 웨이크 없이 다음 AttackForEnemy 까지 살보가
-- 침묵했다(66~115초 실측). 0.8.30 은 재시도를 start_cooldown 으로
-- 걸었는데 이는 실쿨다운을 오염시킨다(FIRST_HOSTILE_SETTLE 5초가
-- 3.5초로 잘린 실측 + 관측 순서에 따라 정당한 예약을 되막는 위험).
-- 0.8.31: 재시도는 쿨다운이 아니라 **순수 웨이크** - 3.5초 뒤 서비스
-- 관측 1회를 예약할 뿐 쿨다운 상태는 일절 건드리지 않는다(3.0초는
-- 수류탄 3000ms 안전신관과 지연 서명이 겹친다). 상시 폴링 방지
-- 게이트: 이번 세대 미교전(missile_ready_at==0 - 평시 오토모 기본
-- 액션도 무표적이라 여기 걸린다)이면 금지, 연속 4회 상한(예약 승인·
-- 네이티브 경계 훅 발화가 스트릭을 되돌린다), schedule_unique 가
-- 창 내 중복 무장을 흡수한다.
NativeTargetObserver.PROBE_RETRY_DELAY_MS = 3500
NativeTargetObserver.PROBE_RETRY_STREAK_LIMIT = 4
local PROBE_RETRY_WAKE_KEY = "native_target:probe_retry_wake"

-- 웨이크 콜백은 프로브를 **직접** 실행한다. 서비스 관측 사슬
-- (observe_transition_tick)은 reserve 만 돌고 프로브에 닿지 않으므로
-- (0.8.31 감사 HOLE A - 프로브 호출자는 파티 문맥 디스패치와 5초
-- 폴백 루프뿐이고 폴백은 네이티브 이벤트에서 정지 후 재기동 없음),
-- 캐시가 빈 뒤의 재획득은 프로브 직접 호출만이 해낸다. 이어서 서비스
-- 관측도 1회 예약해 캐시가 살아있는 경우의 reserve 경로도 함께 돈다.
function NativeTargetObserver:arm_probe_retry(reason, options)
    local actions = self.root.actions
    if actions == nil
        or type(actions.schedule_unique) ~= "function"
    then
        return
    end
    local salvo = self.root.missile_salvo
    if type(salvo) ~= "table" or salvo.missile_ready_at == 0 then
        return
    end
    local exempt_streak = type(options) == "table"
        and options.exempt_streak == true
    local streak = self.probe_retry_streak or 0
    if streak >= NativeTargetObserver.PROBE_RETRY_STREAK_LIMIT then
        return
    end
    if not exempt_streak then
        self.probe_retry_streak = streak + 1
    end
    self.logger:emit("INFO", "probe_retry_armed", {
        delay_ms = NativeTargetObserver.PROBE_RETRY_DELAY_MS,
        reason = tostring(reason),
        streak = self.probe_retry_streak or 0,
    })
    local token = self.root:make_actor_token(self.root:next_action_id())
    local deployment_serial = token.deployment_serial
    actions:schedule_unique(
        PROBE_RETRY_WAKE_KEY,
        NativeTargetObserver.PROBE_RETRY_DELAY_MS,
        token,
        function()
            if self.active ~= true or self.root.active ~= true then
                return Result.ok(false, "probe_retry_wake_inactive",
                    "native_target_probe_retry")
            end
            if deployment_serial ~= nil
                and deployment_serial
                    ~= tonumber(self.root.deployment_serial)
            then
                return Result.ok(
                    false,
                    "probe_retry_wake_deployment_stale",
                    "native_target_probe_retry"
                )
            end
            local context = self.context
            if type(context) == "table" then
                self:probe_current_action_target(context)
            end
            if type(self.root.schedule_service_observation)
                == "function"
            then
                self.root:schedule_service_observation(0)
            end
            return Result.ok(true, "probe_retry_wake_ran",
                "native_target_probe_retry")
        end
    )
end

-- 스트릭 리셋(0.8.31): 사슬이 실제로 전진했다는 증거가 나올 때만
-- 재시도 수명이 갱신된다. 예약 승인(arm_salvo)과 네이티브 경계 훅
-- 발화가 그 증거다.
function NativeTargetObserver:note_chain_progress()
    self.probe_retry_streak = 0
end

-- 현재 액션 판독(0.8.31): 프로브와 살보 유령 게이트가 같은 사다리로
-- "조이가 지금 무엇을 하며 누구를 노리는가"를 읽는다. 실패 코드로
-- 사다리 단계를 구분한다 - 판독 실패(일과성)와 무표적(액션은 읽힘)은
-- 다른 신호다.
function NativeTargetObserver:read_current_action_target(context)
    if type(context) ~= "table" or context.zoe_actor == nil then
        return Result.err(
            "zoe_context_missing",
            "deployed Zoe context is unavailable",
            "native_target_read_current_action"
        )
    end
    local controller = self.ue:method_object(
        context.zoe_actor,
        "GetController"
    )
    if not controller.ok then
        return Result.err(
            "zoe_controller_unavailable",
            controller.message or controller.code,
            "native_target_read_current_action"
        )
    end
    local action_component = self.ue:method_object(
        controller.value,
        "GetAIActionComponent"
    )
    if not action_component.ok then
        return Result.err(
            "zoe_action_component_unavailable",
            action_component.message or action_component.code,
            "native_target_read_current_action"
        )
    end
    local action = self.ue:method_object(
        action_component.value,
        "GetCurrentAction_BP"
    )
    if not action.ok then
        return Result.err(
            "zoe_current_action_unavailable",
            action.message or action.code,
            "native_target_read_current_action"
        )
    end
    local action_class = ""
    pcall(function()
        action_class = tostring(
            self.ue:describe_object(action.value).class
        )
    end)
    local target_value = nil
    local target = self.ue:member(action.value, "TargetActor", nil)
    if target.ok and target.value ~= nil then
        local unwrapped = unwrap_object(self.ue, target.value)
        if unwrapped.ok then
            target_value = unwrapped.value
        end
    end
    return Result.ok(
        { action_class = action_class, target = target_value },
        "current_action_read",
        "native_target_read_current_action"
    )
end

function NativeTargetObserver:probe_current_action_target(context)
    local salvo = self.root.missile_salvo
    local dodge = self.root.dodge_counter
    if not has_deployed_zoe(self.root, context)
        or type(salvo) ~= "table"
        or salvo.action_id ~= nil
    then
        -- 조이 부재 = 평시 종료(무재시도), 살보 진행 중 = 종단이
        -- 스스로 쿨다운을 재무장하므로 역시 무재시도.
        return Result.ok(false, "current_action_probe_not_ready",
            "native_target_current_action_probe")
    end
    if type(dodge) == "table" and dodge.owner_count ~= 0 then
        -- 구르기 창은 짧다 - 사슬을 죽이지 말고 재시도(0.8.30).
        self:arm_probe_retry("dodge_busy")
        return Result.ok(false, "current_action_probe_not_ready",
            "native_target_current_action_probe")
    end

    local clock = self.missile_salvo:current_time()
    if not clock.ok then
        return clock
    end
    self.missile_salvo:update_cooldowns(clock.value)
    if salvo.missile_cooldown_remaining_seconds > 0 then
        return Result.ok(false, "missile_cooldown_active",
            "native_target_current_action_probe")
    end
    if salvo.missile_retry_backoff_remaining_seconds > 0 then
        return Result.ok(false, "missile_retry_backoff_active",
            "native_target_current_action_probe")
    end

    local current = self:validate_context(context)
    if not current.ok then
        return Result.ok(false, current.code,
            "native_target_current_action_probe")
    end
    local combat = self.root.combat
    -- 사슬 증거 = 전투 캐시 생존 또는 진행 중인 재시도 스트릭(유령
    -- 청산 직후엔 캐시가 비지만 armed wake 안이므로 사슬이다 -
    -- 0.8.30 실측에서 AttackForEnemy 는 세션 전체 0회, 이 사슬이
    -- 유일한 생명줄).
    local mid_chain = (type(combat) == "table"
            and combat.selected_target_address ~= nil)
        or (self.probe_retry_streak or 0) > 0
    local read = self:read_current_action_target(context)
    if not read.ok then
        -- 판독 실패(컨트롤러/컴포넌트/현재 액션 부재)는 평시 유휴와
        -- 형태가 같지만, 전투 캐시가 살아 있으면 사슬 한가운데의
        -- 일과성 실패다(0.8.30 실측: 구르기 순간의 판독 불가가
        -- 무재시도 출구로 빠져 사슬이 죽었다). 캐시가 비어 있으면
        -- 평시 - 재시도하지 않아 자연 소멸한다.
        if mid_chain then
            self:arm_probe_retry(read.code)
        end
        return Result.ok(false, read.code,
            "native_target_current_action_probe")
    end
    if read.value.target == nil then
        -- 무표적 순간(0.8.30): 난전에선 회피·경직 등 무표적 리액션이
        -- 잦아 이 출구가 사슬을 죽이는 주범이었다. 평시 액션(Standby/
        -- Follow)이 아니면 전투가 살아있는 것이므로 재시도한다 -
        -- 평시엔 재시도를 걸지 않아 자연 소멸(상시 폴링 아님).
        local action_class = tostring(read.value.action_class or "")
        if action_class:find("Standby", 1, true) == nil
            and action_class:find("Follow", 1, true) == nil
        then
            self:arm_probe_retry("target_empty")
        end
        return Result.ok(false, "zoe_current_action_target_empty",
            "native_target_current_action_probe")
    end
    local target = { value = read.value.target }

    -- 자동 살보 재수락 경로의 교전 게이트. 조이의 스톡 액션이 중립
    -- 팰을 물고 있으면 이 프로브가 15초마다 살보를 재예약하던 것이
    -- 2026-08-20 살보 3~5의 직접 경로였다. 이 프로브는 예약된 게임
    -- 스레드 틱에서 돌므로 hate 판독이 훅 디스패치와 겹치지 않는다.
    local in_combat, combat_reason =
        self:target_in_combat_with_us(
            target.value,
            context,
            { action_targeted = true }
        )
    if not in_combat then
        self:reject_neutral_target(
            target.value,
            "current_action.TargetActor",
            combat_reason
        )
        self:arm_probe_retry("neutral_rejected")
        return Result.ok(false, "native_target_neutral_rejected",
            "native_target_current_action_probe")
    end

    local accepted = self.combat_observer:accept_native_target(
        target.value,
        "current_action.TargetActor",
        context
    )
    if not accepted.ok then
        if accepted.code == "native_target_unstable"
            or accepted.code == "native_target_identity_unavailable"
        then
            self:arm_probe_retry(accepted.code)
            return Result.ok(false, accepted.code,
                "native_target_current_action_probe")
        end
        self:arm_probe_retry(tostring(accepted.code))
        return accepted
    end
    if type(accepted.value) ~= "table"
        or accepted.value.accepted ~= true
    then
        -- Safety 거부(DEAD/UNKNOWN 등)도 난전에선 일과성이다(0.8.31
        -- 감사 HOLE G) - 사슬을 유지한다. 스트릭 상한이 영구 거부를
        -- 자연 소멸시킨다.
        self:arm_probe_retry("accept_denied")
        return accepted
    end
    -- 0.8.29: 표적 불변(changed==false)이어도 예약을 건너뛰지 않는다.
    -- 이 프로브는 쿨다운 만료 웨이크의 유일한 재예약 경로라, 같은
    -- 표적과 계속 싸우는 중이면 여기서 스킵 = 다음 AttackForEnemy
    -- 까지 살보 침묵(66~115초 가뭄의 공범)이었다. 중복 예약은
    -- reserve 자체가 쿨다운·action_id 로 걸러낸다.
    local reserved = self.missile_salvo:reserve_automatic_missile(context)
    if reserved.ok and reserved.value ~= false then
        self:note_chain_progress()
        self.logger:emit("INFO", "current_action_target_missile_reservation", {
            route = "current_action.TargetActor",
            target_address = accepted.value.target_address,
            missile_salvo_state = salvo.state,
        })
    elseif reserved.ok and reserved.value == false then
        -- 예약 거부(유예·재표적·게이트)도 일과성이다 - 사슬 유지
        -- (0.8.30). 쿨다운 게이트는 이미 통과했으므로 실쿨다운을
        -- 자르지 않는다.
        self:arm_probe_retry(tostring(reserved.code))
    end
    return reserved
end

-- 살보 창이 닫힌 뒤 네이티브 전투를 재점화한다. NPC 소총에는 소모
-- 탄약 상태가 없어(0/15 표시는 코스메틱 - 발사 중인 일반 NPC 소총도
-- 동일하게 읽힘) 사격 불능의 뿌리는 탄이 아니라 액션 사슬이다: 창이
-- 닫혀도 스톡 무기 사용 액션이 조준 단계에서 맴돌면 사격 몽타주가
-- 시작되지 않는다. ed54601 이전 세대가 실게임 PASS 로 검증한 유일한
-- 재개 경로(2026-08-09 기록 native-owner-action-restore)를 그대로
-- 쓴다: 컨트롤러에 표적을 재주입하고, 살아 있는 전투 부모 액션에
-- 다음(무기 사용) 액션 생성을 요청한다. 무기·탄약·장착 상태는
-- 건드리지 않으며, 예약된 게임 스레드 경로에서만 호출된다.
function NativeTargetObserver:nudge_native_engagement(reason)
    local zoe = self.root.missile_salvo_actor
    if zoe == nil or not self.ue:is_valid(zoe).ok then
        return false
    end
    local combat = self.root.combat
    local target = type(combat) == "table"
        and combat.selected_target_object or nil
    if target == nil or not self.ue:is_valid(target).ok then
        return false
    end
    -- 살아 있는 교전에만 재점화한다. 표적이 이미 우리와 싸우지 않으면
    -- (전투 종료·이탈) 재주입은 낡은 표적을 향한 전투 보행을 강제해
    -- "안 뛰고 걸어만 다님"을 만들 수 있다(0.6.15 사용자 보고의 유력
    -- 기전). 이 경로는 예약된 게임 스레드라 hate 판독이 허용된다.
    local combat_context = {
        trainer = type(self.root.observation_context) == "table"
            and self.root.observation_context.trainer or nil,
        zoe_actor = zoe,
    }
    local in_combat, combat_reason =
        self:target_in_combat_with_us(target, combat_context)
    if not in_combat then
        self.logger:emit("INFO", "native_reengage_skipped", {
            combat_reason = combat_reason,
            reason = reason,
        })
        return false
    end
    local controller = self.ue:method_object(zoe, "GetController")
    if not controller.ok then
        return false
    end
    local attacked = self.ue:method(
        controller.value,
        "AttackForEnemy",
        nil,
        target
    )
    local next_action_requested = false
    local action_component = self.ue:method_object(
        controller.value,
        "GetAIActionComponent"
    )
    if action_component.ok then
        local action = self.ue:method_object(
            action_component.value,
            "GetCurrentAction_BP"
        )
        if action.ok then
            local set_target = self.ue:method(
                action.value,
                "SetTargetAndNextAction",
                nil,
                target
            )
            local actor_actions = self.ue:method_object(
                action.value,
                "GetActorActionComponentRef"
            )
            if set_target.ok and actor_actions.ok then
                local started = self.ue:method(
                    action.value,
                    "StartNextAction_Event",
                    nil,
                    actor_actions.value
                )
                next_action_requested = started.ok
            end
        end
    end
    self.logger:emit("INFO", "native_reengage_nudged", {
        attacked = attacked.ok,
        next_action_requested = next_action_requested,
        reason = reason,
    })
    return attacked.ok or next_action_requested
end

function NativeTargetObserver:observe(context)
    if self.active ~= true then
        return Result.err(
            "native_target_observer_inactive",
            "observer is inactive",
            "native_target_observe"
        )
    end
    if has_deployed_zoe(self.root, context) then
        self.context = context
        self.context_actor_generation = self.root.actor_generation
        self.deployment_serial = tonumber(self.root.deployment_serial)
        self:ensure_melee_watchdog(self.deployment_serial)
    else
        self.context = nil
        self.context_actor_generation = nil
    end
    local cached = Result.ok(
        self.context ~= nil,
        self.context ~= nil
                and "native_target_context_cached"
            or "native_target_context_waiting",
        "native_target_observe"
    )
    local results = { cached }
    if not self:all_target_hooks_registered() then
        results[#results + 1] = self:ensure_hooks()
    end
    results[#results + 1] = self:probe_current_action_target(context)
    return Result.combine("native_target_observe", results)
end

function NativeTargetObserver:clear(reason)
    local results = {}
    for _, boundary in ipairs(NativeTargetObserver.BOUNDARIES) do
        if self.registered[boundary.key] == true and self.hooks ~= nil then
            results[#results + 1] = self.hooks:unregister(
                boundary.key,
                reason or "clear"
            )
        end
    end
    self.active = false
    self.registered = {}
    self.context = nil
    self.context_actor_generation = nil
    self.last_boundary_status = {}
    self:clear_melee_montage_assets()
    return Result.combine("native_target_clear", results)
end

return NativeTargetObserver
