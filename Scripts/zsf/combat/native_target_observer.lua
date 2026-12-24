local Result = require("zsf.result")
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
    if unwrapped.ok and not rawequal(unwrapped.value, value) then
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
        hit_samples = 0,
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
    self.hit_samples = 0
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
        self:start_hit_watch(event_serial)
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

-- Zoe can get stuck in her hit animation (2026-08-22: AM_NPC_Female_Hit for 33 s on end, where an
-- ordinary hit takes less than a second). Two seconds of it without a break are ended here.
local HIT_WATCH_KEY = "zsf_zoe_hit_watch"
local HIT_WATCH_MS = 150
local HIT_MONTAGE = "AM_NPC_Female_Hit"
local STUCK_HIT_SAMPLES = 14

function NativeTargetObserver:start_hit_watch(deployment_serial)
    local root = self.root
    if self.active ~= true
        or type(root.zoe) ~= "table"
        or root.zoe.deployment_active ~= true
        or root.actions == nil
        or type(root.actions.schedule_unique) ~= "function"
    then
        return
    end
    -- An actor token: a recall ends the watch before the game takes Zoe away.
    local token = root:make_actor_token(root:next_action_id())
    local serial = tonumber(deployment_serial) or token.deployment_serial
    root.actions:schedule_unique(HIT_WATCH_KEY, HIT_WATCH_MS, token, function()
        return self:hit_watch_tick(serial)
    end)
end

function NativeTargetObserver:hit_watch_tick(deployment_serial)
    local root = self.root
    if self.active ~= true
        or root.active ~= true
        or deployment_serial ~= tonumber(root.deployment_serial)
        or type(root.zoe) ~= "table"
        or root.zoe.deployment_active ~= true
    then
        return Result.ok(false, "hit_watch_over", "hit_watch")
    end
    self:start_hit_watch(deployment_serial)
    -- The option menu has to be asked from an event that exists anyway; this one runs whenever Zoe is
    -- out. The bridge itself looks at most once a second.
    local menu = root.mod_options_bridge
    if type(menu) == "table" and type(menu.sync) == "function" then
        menu:sync()
    end
    if root:is_helicopter_session_active() then
        -- She is the helicopter now: nobody sees her.
        self.hit_samples = 0
        return Result.ok(false, "hit_watch_paused", "hit_watch")
    end
    return self:end_stuck_hit(root.missile_salvo_actor)
end

function NativeTargetObserver:end_stuck_hit(zoe)
    local mesh = self.ue:method_object(zoe, "GetMainMesh")
    local anim = self.ue:method_object(mesh.value, "GetAnimInstance")
    local montage = self.ue:method_object(anim.value, "GetCurrentActiveMontage")
    local name = self.ue:method(montage.value, "GetFullName", nil)
    if not name.ok
        or tostring(unwrap(name.value)):find(HIT_MONTAGE, 1, true) == nil
    then
        self.hit_samples = 0
        return Result.ok(false, "hit_watch_clear", "hit_watch")
    end
    self.hit_samples = self.hit_samples + 1
    if self.hit_samples < STUCK_HIT_SAMPLES then
        return Result.ok(false, "hit_watch_counting", "hit_watch")
    end
    self.hit_samples = 0
    local ended = self.ue:method(anim.value, "Montage_Stop", nil, 0.1, montage.value)
    self.logger:result(ended.ok and "INFO" or "WARN", "zoe_stuck_hit_ended", ended)
    return ended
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
function NativeTargetObserver:arm_probe_retry(reason)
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
    local streak = self.probe_retry_streak or 0
    if streak >= NativeTargetObserver.PROBE_RETRY_STREAK_LIMIT then
        return
    end
    self.probe_retry_streak = streak + 1
    self.logger:emit("INFO", "probe_retry_armed", {
        delay_ms = NativeTargetObserver.PROBE_RETRY_DELAY_MS,
        reason = tostring(reason),
        streak = self.probe_retry_streak,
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
        self:start_hit_watch(self.deployment_serial)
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
    return Result.combine("native_target_clear", results)
end

return NativeTargetObserver
