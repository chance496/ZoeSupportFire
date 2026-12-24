local Profiler = require("zsf.profiler")
local Result = require("zsf.result")

local LifecycleDispatcher = {}
LifecycleDispatcher.__index = LifecycleDispatcher

local HOOK_KEY = "zsf_zoe_lifecycle_dispatcher"
local HOOK_PATH =
    "/Script/Pal.PalOtomoHolderComponentBase:OnChangeOtomoActive"
local ROUTE = "PalOtomoHolderComponentBase.OnChangeOtomoActive"
local ROSTER_HOOK_KEY = "zsf_zoe_party_roster_dispatcher"
local ROSTER_HOOK_PATH =
    "/Script/Pal.PalOtomoHolderComponentBase:OnUpdateSlot"
local ROSTER_ROUTE = "PalOtomoHolderComponentBase.OnUpdateSlot"
-- A lifecycle edge already publishes the actor, so two scans cover the
-- observer's two-sample identity baseline. A roster update can precede actor
-- publication by one tick and therefore owns one additional bounded sample.
local LIFECYCLE_RECOVERY_SCAN_BUDGET = 2
local ROSTER_RECOVERY_SCAN_BUDGET = 3
local ZOE_CHARACTER_ID = "GrassBoss"
-- CP0 계측용 고정 스코프 키. 콜백 안에서 문자열을 만들지 않는다.
local PREPARE_SCOPE = "lifecycle:prepare_event"
local ACCEPT_SCOPE = "lifecycle:accept_context"
local RECOVERY_WAKE_SCOPE = "lifecycle:wake_party_recovery"

local function non_nil(value)
    return value ~= nil, "expected a value"
end

local function unwrap_object(ue, value)
    local unwrapped = ue:unwrap_once(value)
    local candidate = unwrapped.ok and unwrapped.value or value
    local valid = ue:is_valid(candidate)
    if valid.ok then
        return Result.ok(candidate, "lifecycle_object", "lifecycle_unwrap")
    end
    return Result.err(
        "lifecycle_object_invalid",
        valid.message or unwrapped.message or valid.code,
        "lifecycle_unwrap"
    )
end

local function unwrap_boolean(ue, value)
    if type(value) == "boolean" then
        return Result.ok(value, "lifecycle_boolean", "lifecycle_unwrap")
    end
    local unwrapped = ue:unwrap_once(value)
    if unwrapped.ok and type(unwrapped.value) == "boolean" then
        return Result.ok(
            unwrapped.value,
            "lifecycle_boolean",
            "lifecycle_unwrap"
        )
    end
    return Result.err(
        "lifecycle_boolean_invalid",
        unwrapped.message or "active flag is not boolean",
        "lifecycle_unwrap"
    )
end

function LifecycleDispatcher.new(root, ue, logger, hooks, observer)
    local deployment_serial = tonumber(root.deployment_serial)
        or tonumber(root.zoe_lifecycle_serial) or 0
    root.deployment_serial = deployment_serial
    -- 이전/병렬 서비스가 이름을 달리 쓰더라도 같은 단조 토큰을 본다.
    root.zoe_lifecycle_serial = deployment_serial
    root.lifecycle = {
        events = 0,
        foreign_events = 0,
        listener_failures = 0,
        object_unwraps = 0,
        ownership_transitions = 0,
        roster_events = 0,
        scan_events = 0,
        zoe_identity_checks = 0,
    }
    return setmetatable({
        active = false,
        hooks = hooks,
        listeners = {},
        logger = logger,
        observer = observer,
        pending = {},
        registered = false,
        roster_registered = false,
        root = root,
        ue = ue,
    }, LifecycleDispatcher)
end

-- Native Ride/GetOff temporarily changes the holder's active-partner slot,
-- but it does not end Zoe's UObject lifetime.  The helicopter service raises
-- a scalar latch only around the exact synchronous native call so this
-- dispatcher can distinguish that ownership bookkeeping edge from a real
-- recall.  Do not broaden this to a helicopter state check: the player may
-- genuinely recall Zoe while the helicopter is approaching or returning.
function LifecycleDispatcher:is_native_ride_ownership_transition(event)
    if type(event) ~= "table" or event.is_zoe ~= true
        or event.active ~= false
    then
        return false
    end
    local service = self.root.helicopter_service
    if type(service) ~= "table"
        or type(service.is_native_ride_lifecycle_transition) ~= "function"
    then
        return false
    end
    local ok, latched = pcall(
        service.is_native_ride_lifecycle_transition,
        service
    )
    return ok and latched == true
end

function LifecycleDispatcher:advance_deployment_serial(event)
    local serial
    if type(self.root.advance_deployment_serial) == "function" then
        serial = self.root:advance_deployment_serial(
            event.active,
            "native_otomo_active_changed"
        )
    else
        serial = (tonumber(self.root.deployment_serial) or 0) + 1
        self.root.deployment_serial = serial
        self.root.zoe_lifecycle_serial = serial
        if type(self.root.zoe) == "table" then
            self.root.zoe.deployment_serial = serial
            self.root.zoe.deployment_active = event.active
        end
    end
    self.after_serial = (tonumber(self.after_serial) or 0) + 1
    event.deployment_serial = serial
    event.lifecycle_serial = serial
    event.dispatch_serial = self.after_serial
    if type(event.context) == "table" then
        event.context.deployment_serial = serial
        event.context.lifecycle_serial = serial
    end
    return serial
end

-- 회수 후 리스너에 넘길 수 있는 값은 스칼라뿐이다. UObject wrapper 를
-- 한 필드라도 남기면 0ms 예약도 바닐라 파괴 경계를 건너 강한 참조가 된다.
function LifecycleDispatcher:sanitize_recall_event(event)
    local root = self.root
    local actor_address = type(root.zoe) == "table"
        and root.zoe.actor_address or nil
    if type(actor_address) ~= "string"
        and type(actor_address) ~= "number"
    then
        actor_address = nil
    end
    local context = {
        actor_address = actor_address,
        actor_generation = tonumber(root.actor_generation),
        deployment_serial = tonumber(event.deployment_serial),
        lifecycle_serial = tonumber(event.lifecycle_serial),
        runtime_generation = tonumber(root.runtime_generation),
        sanitized = true,
    }
    return {
        active = false,
        actor_address = actor_address,
        actor_generation = context.actor_generation,
        context = context,
        deployment_serial = context.deployment_serial,
        dispatch_serial = tonumber(event.dispatch_serial),
        is_zoe = true,
        lifecycle_serial = context.lifecycle_serial,
        route = type(event.route) == "string" and event.route or ROUTE,
        runtime_generation = context.runtime_generation,
        sanitized = true,
    }
end

-- 바닐라 recall 이 액터를 파괴하기 전에 중앙 raw 캐시를 먼저 놓는다.
-- 서비스별 캐시는 각 recall 리스너가 scalar 이벤트를 받아 자체 폐기한다.
function LifecycleDispatcher:clear_recall_references()
    self.root.observation_context = nil
    self.root.missile_salvo_actor = nil
end

-- The native hook is the primary lifetime boundary, but a degraded/missed
-- hook can still be repaired by the bounded party scan.  That scan has already
-- validated the current actor and advanced root.deployment_serial, so it must
-- not unwrap or accept the UObject context a second time.  It does, however,
-- need the exact same scalar pre-retirement fan-out; otherwise combat, voice
-- and helicopter services keep wrappers from the deployment the scan just
-- proved dead.
function LifecycleDispatcher:dispatch_scan_lifecycle(
    active,
    context,
    reason
)
    if self.active ~= true or self.root.map_loading == true
        or type(active) ~= "boolean"
    then
        return Result.ok(
            false,
            "scan_lifecycle_ignored",
            "lifecycle_event"
        )
    end
    local deployment_serial = tonumber(self.root.deployment_serial) or 0
    self.after_serial = (tonumber(self.after_serial) or 0) + 1
    local event = {
        active = active,
        actor_generation = tonumber(self.root.actor_generation),
        context = active == true and context or nil,
        deployment_serial = deployment_serial,
        dispatch_serial = self.after_serial,
        is_zoe = true,
        lifecycle_serial = deployment_serial,
        route = type(reason) == "string" and reason
            or "party_scan_lifecycle_change",
        runtime_generation = tonumber(self.root.runtime_generation),
        scan_fallback = true,
    }
    if active == true and type(context) == "table" then
        event.actor = context.zoe_actor
        event.holder = context.holder
        self.root.observation_context = context
    end
    self.root.lifecycle.events = self.root.lifecycle.events + 1
    self.root.lifecycle.scan_events =
        (self.root.lifecycle.scan_events or 0) + 1
    if active == false then
        event = self:sanitize_recall_event(event)
        event.scan_fallback = true
        self:clear_recall_references()
    end
    -- We are already on a normal game-thread callback, outside the native
    -- OnChangeOtomoActive stack, so no staged post fan-out or recovery wake is
    -- required.  Keep ordering identical to the native path.
    self:notify("before", event)
    local actions = self.root.actions
    if type(actions) == "table"
        and type(actions.cancel_stale_lifetime_actions) == "function"
    then
        actions:cancel_stale_lifetime_actions(
            "scan_lifecycle_advanced"
        )
    end
    self:notify("after", event)
    return Result.ok(
        true,
        active and "scan_deployment_dispatched"
            or "scan_recall_dispatched",
        "lifecycle_event"
    )
end

function LifecycleDispatcher:add_listener(name, before, after)
    local listener_name = name or ("listener_" .. tostring(#self.listeners + 1))
    self.listeners[#self.listeners + 1] = {
        after = after,
        before = before,
        name = listener_name,
        -- CP0: 수명주기 훅 1회가 58~75 ms 로 측정되었다 (docs/02 측정
        -- 기록 1~3). 어느 리스너가 비용을 내는지 나누기 위해 스코프 키를
        -- 등록 시점에 한 번만 만든다.
        scope_before = "lifecycle:" .. listener_name .. ":before",
        scope_after = "lifecycle:" .. listener_name .. ":after",
    }
end

function LifecycleDispatcher:is_registered()
    -- The bounded watchdog may sleep only when both deployment changes and
    -- recalled party-roster changes can wake it. If the roster hook is absent,
    -- report degraded so runtime preserves its continuous correctness fallback.
    return self.registered == true and self.roster_registered == true
end

function LifecycleDispatcher:is_zoe_actor(actor)
    self.root.lifecycle.zoe_identity_checks =
        self.root.lifecycle.zoe_identity_checks + 1
    local component = self.ue:method_object(
        actor,
        "GetCharacterParameterComponent"
    )
    if not component.ok then
        return component
    end
    local parameter = self.ue:method_object(
        component.value,
        "GetIndividualParameter"
    )
    if not parameter.ok then
        return parameter
    end
    local character_id = self.ue:method(
        parameter.value,
        "GetCharacterID",
        non_nil
    )
    if not character_id.ok then
        return character_id
    end
    local text = self.ue:text(character_id.value)
    if not text.ok then
        return text
    end
    return Result.ok(
        text.value == ZOE_CHARACTER_ID,
        text.value == ZOE_CHARACTER_ID and "lifecycle_zoe"
            or "lifecycle_foreign_actor",
        "lifecycle_identity"
    )
end

function LifecycleDispatcher:build_context(holder, actor)
    local trainer = self.ue:method_object(
        holder,
        "TryGetOwnerControlledCharacter"
    )
    if not trainer.ok then
        local cached = self.root.observation_context
        if type(cached) ~= "table" or cached.trainer == nil then
            return trainer
        end
        trainer = Result.ok(
            cached.trainer,
            "cached_trainer",
            "lifecycle_context"
        )
    end
    local controller = self.ue:method_object(trainer.value, "GetController")
    return Result.ok({
        controller = controller.ok and controller.value or nil,
        holder = holder,
        trainer = trainer.value,
        zoe_actor = actor,
        zoe_candidates = {},
    }, "lifecycle_context_ready", "lifecycle_context")
end

function LifecycleDispatcher:prepare_event(
    holder_parameter,
    actor_parameter,
    active_parameter
)
    self.root.lifecycle.object_unwraps =
        self.root.lifecycle.object_unwraps + 3
    local holder = unwrap_object(self.ue, holder_parameter)
    local actor = unwrap_object(self.ue, actor_parameter)
    local active = unwrap_boolean(self.ue, active_parameter)
    if not holder.ok or not actor.ok or not active.ok then
        return Result.err(
            "lifecycle_parameters_invalid",
            "holder, actor, or active flag could not be unwrapped",
            "lifecycle_event"
        )
    end
    local zoe = self:is_zoe_actor(actor.value)
    if not zoe.ok then
        return zoe
    end
    if zoe.value ~= true then
        return Result.ok({
            active = active.value,
            actor = actor.value,
            holder = holder.value,
            is_zoe = false,
            route = ROUTE,
        }, "lifecycle_foreign_actor", "lifecycle_event")
    end
    -- Recall listeners receive a scalar-only event and the observer needs only
    -- Zoe's actor identity to commit that boundary.  Avoid resolving the
    -- trainer/controller through two extra reflected calls while vanilla is
    -- about to destroy the actor.  A full context is built only for summons.
    local context = active.value == true
        and self:build_context(holder.value, actor.value)
        or Result.ok({
            holder = holder.value,
            zoe_actor = actor.value,
            zoe_candidates = {},
        }, "lifecycle_recall_context_ready", "lifecycle_context")
    if not context.ok then
        return context
    end
    return Result.ok({
        active = active.value,
        actor = actor.value,
        context = context.value,
        holder = holder.value,
        is_zoe = true,
        route = ROUTE,
    }, "lifecycle_zoe_event", "lifecycle_event")
end

function LifecycleDispatcher:notify_listener(listener, stage, event)
    local callback = listener[stage]
    if type(callback) ~= "function" then
        return
    end
    local scope = nil
    if Profiler.enabled then
        scope = Profiler.begin()
    end
    local ok, failure = pcall(callback, event)
    if Profiler.enabled then
        Profiler.finish(
            stage == "before" and listener.scope_before
                or listener.scope_after,
            scope
        )
    end
    if not ok then
        self.root.lifecycle.listener_failures =
            self.root.lifecycle.listener_failures + 1
        self.logger:emit("ERROR", "lifecycle_listener_failed", {
            error = tostring(failure),
            listener = listener.name,
            stage = stage,
        })
    end
end

function LifecycleDispatcher:notify(stage, event)
    for _, listener in ipairs(self.listeners) do
        self:notify_listener(listener, stage, event)
    end
end

function LifecycleDispatcher:on_before(...)
    if self.active ~= true or self.root.map_loading == true then
        return nil
    end
    local scope = nil
    if Profiler.enabled then
        scope = Profiler.begin()
    end
    local prepared = self:prepare_event(...)
    if Profiler.enabled then
        Profiler.finish(PREPARE_SCOPE, scope)
    end
    local event = prepared.ok and prepared.value or {
        is_zoe = false,
        prepare_error = prepared,
        route = ROUTE,
    }
    if event.is_zoe ~= true then
        -- 외부 Pal 이벤트도 post-hook 경계까지 UObject 를 붙들 이유가 없다.
        self.pending[#self.pending + 1] = {
            active = type(event.active) == "boolean" and event.active or nil,
            is_zoe = false,
            route = ROUTE,
        }
        self.root.lifecycle.foreign_events =
            self.root.lifecycle.foreign_events + 1
        return nil
    end


    -- Ride/GetOff emits a synchronous inactive edge while the same live Zoe
    -- remains owned by the helicopter.  Consuming it as recall would clear the
    -- current context, advance every async fence and make normal boarding tear
    -- itself down on the next recovery tick.  Keep only a scalar post-hook
    -- pairing marker and leave the deployment lifetime entirely unchanged.
    if self:is_native_ride_ownership_transition(event) then
        self.pending[#self.pending + 1] = {
            active = false,
            is_zoe = false,
            ownership_transition = true,
            route = ROUTE,
        }
        self.root.lifecycle.ownership_transitions =
            self.root.lifecycle.ownership_transitions + 1
        return nil
    end

    -- actor/holder/trainer wrapper 는 native pre-hook 안에서만 검증한다.
    -- 특히 recall 의 post-hook 시점에는 바닐라가 actor 를 이미 파괴했을 수
    -- 있으므로 accept_lifecycle_context 를 절대 뒤로 미루지 않는다.
    local accept_scope = nil
    if Profiler.enabled then
        accept_scope = Profiler.begin()
    end
    local accepted = self.observer:accept_lifecycle_context(
        event.context,
        event.active
    )
    if Profiler.enabled then
        Profiler.finish(ACCEPT_SCOPE, accept_scope)
    end
    if not accepted.ok then
        self.logger:result("WARN", "zoe_lifecycle_event_rejected", accepted, {
            route = ROUTE,
        })
        self.pending[#self.pending + 1] = {
            active = event.active,
            is_zoe = false,
            route = ROUTE,
        }
        return nil
    end

    self:advance_deployment_serial(event)
    self.root.lifecycle.events = self.root.lifecycle.events + 1
    if event.active == false then
        local safe_event = self:sanitize_recall_event(event)
        -- pending 과 before listener 모두 scalar-only 값을 받는다. 이 함수가
        -- 반환되어 바닐라가 recall 을 계속하기 전에 중앙 강한 참조도 끊는다.
        self:clear_recall_references()
        self.pending[#self.pending + 1] = safe_event
        self:notify("before", safe_event)
    else
        self.pending[#self.pending + 1] = event
        self:notify("before", event)
    end
    return nil
end

function LifecycleDispatcher:on_after(...)
    -- Always release the paired pending record first.  A LoadMap pre-hook can
    -- suspend the dispatcher between this UFunction's pre/post callbacks; an
    -- early return before the pop would otherwise retain the summon event's
    -- actor/holder context across world teardown.
    local index = #self.pending
    local event = index > 0 and self.pending[index] or nil
    if index > 0 then
        self.pending[index] = nil
    end
    if self.active ~= true or self.root.map_loading == true then
        return nil
    end
    -- before/post 쌍이 없으면 post-hook 인자로 actor 를 재검증하지 않는다.
    -- recall 뒤의 wrapper 에 IsValid 를 호출하는 것 자체가 native AV 이다.
    if type(event) ~= "table" or event.is_zoe ~= true then
        return nil
    end
    local actions = self.root.actions
    if type(actions) == "table"
        and type(actions.cancel_stale_lifetime_actions) == "function"
    then
        actions:cancel_stale_lifetime_actions(
            "native_lifecycle_advanced"
        )
    end
    -- 네이티브 훅 안에서 리스너 팬아웃과 워치독 wake 까지 돌리면 소환
    -- 1회에 58~75 ms 가 걸리고(docs/02 측정 기록 1~3), 이 UE4SS 빌드에서는
    -- 훅 내부 작업량이 간헐적 EXCEPTION_ACCESS_VIOLATION 으로 이어지는
    -- 정황이 관측되었다(2026-08-17 소환 크래시 3건 — 로그가 모두 after
    -- 체인 한복판에서 끊김). 훅 안에서는 accept 까지의 상태 갱신만 마치고
    -- 나머지는 게임 스레드 틱으로 이관한다.
    --
    -- 소환(active=true)은 리스너별 계단(0/50/100ms)+wake(150ms)로 나눠
    -- 단일 틱 응집을 조각당 1프레임 미만으로 낮춘다. 회수는 분산하지
    -- 않는다 - 철수 처리와 observation_context=nil 이 늦으면 그 창 동안
    -- 살보·헬기가 철수한 조이의 stale 컨텍스트를 읽는다. 세대 토큰은
    -- 같은 월드 내 소환<->회수 교대(주소 동일 = 세대 불변)를 못 잡으므로
    -- 모든 조각은 after_serial 최신성 검사를 추가로 통과해야 한다.
    -- 지연 예약이 불가능한 환경에서만 종전대로 동기 실행한다.
    local deferred = false
    if event.active == true then
        deferred = self:schedule_staged_after(event)
    end
    if not deferred then
        deferred = self:schedule_single_after(event)
    end
    if not deferred then
        self:run_after_work(event)
    end
    return nil
end

function LifecycleDispatcher:can_schedule_after()
    local actions = self.root.actions
    return type(actions) == "table"
        and type(actions.schedule) == "function"
        and type(self.root.make_actor_token) == "function"
        and type(self.root.next_action_id) == "function"
end

-- 조각 실행 자격. deployment_serial 은 소환<->회수 의미 세대이고,
-- dispatch_serial 은 map suspend 까지 포함한 예약 세대다. 두 스칼라가
-- 모두 최신일 때만 현재 root context 를 순간적으로 빌려 쓴다.
function LifecycleDispatcher:stage_current(deployment_serial, dispatch_serial)
    return tonumber(self.root.deployment_serial) == deployment_serial
        and self.after_serial == dispatch_serial
        and self.active == true
        and self.root.map_loading ~= true
end

-- 소환 조각은 hook 시점 event/context 를 캡처하지 않는다. 직렬 번호가
-- 여전히 최신일 때 root 의 현재 컨텍스트로 짧은 동기 이벤트를 재구성한다.
-- UObject:IsValid 는 호출하지 않는다. wrapper 가 폐기된 뒤의 IsValid
-- 자체가 UE4SS native AV 를 낼 수 있기 때문이다.
function LifecycleDispatcher:current_summon_event(
    deployment_serial,
    dispatch_serial
)
    if not self:stage_current(deployment_serial, dispatch_serial) then
        return nil
    end
    if type(self.root.zoe) == "table"
        and self.root.zoe.deployment_active ~= true
    then
        return nil
    end
    local context = self.root.observation_context
    if type(context) ~= "table" or context.zoe_actor == nil then
        return nil
    end
    return {
        active = true,
        actor = context.zoe_actor,
        actor_generation = tonumber(self.root.actor_generation),
        context = context,
        deployment_serial = deployment_serial,
        dispatch_serial = dispatch_serial,
        holder = context.holder,
        is_zoe = true,
        lifecycle_serial = deployment_serial,
        route = ROUTE,
        runtime_generation = tonumber(self.root.runtime_generation),
    }
end

-- 소환 팬아웃 계단 예약. 리스너 순서는 지연 순번(0/50/100ms)으로
-- 보존하고 wake 는 마지막 슬롯에 둔다. 조각 키는 리스너별 고정이라
-- 재소환 연타 시 이전 이벤트의 미발화 조각을 대체한다. 일부 예약이
-- 실패하면 이미 예약된 조각을 회수하고 false 를 돌려 호출자가 순서
-- 보존된 단일 경로로 폴백하게 한다.
local STAGE_STEP_MS = 50

function LifecycleDispatcher:schedule_staged_after(event)
    if not self:can_schedule_after() then
        return false
    end
    local deployment_serial = tonumber(event.deployment_serial)
    local dispatch_serial = tonumber(event.dispatch_serial)
    local scheduled_keys = {}
    local function stage_listener(key, delay_ms, listener)
        local token = self.root:make_actor_token(self.root:next_action_id())
        local scheduled = self.root.actions:schedule(
            key,
            delay_ms,
            token,
            function()
                local current = self:current_summon_event(
                    deployment_serial,
                    dispatch_serial
                )
                if current ~= nil then
                    self:notify_listener(listener, "after", current)
                end
                return Result.ok(
                    true,
                    "lifecycle_after_stage",
                    "lifecycle_event"
                )
            end
        )
        if scheduled.ok then
            scheduled_keys[#scheduled_keys + 1] = key
            return true
        end
        return false
    end

    local function stage_wake(key, delay_ms)
        local token = self.root:make_actor_token(self.root:next_action_id())
        local scheduled = self.root.actions:schedule(
            key,
            delay_ms,
            token,
            function()
                if self:stage_current(
                    deployment_serial,
                    dispatch_serial
                ) then
                    self:wake_recovery()
                end
                return Result.ok(
                    true,
                    "lifecycle_after_stage",
                    "lifecycle_event"
                )
            end
        )
        if scheduled.ok then
            scheduled_keys[#scheduled_keys + 1] = key
            return true
        end
        return false
    end

    local all_scheduled = true
    for index, listener in ipairs(self.listeners) do
        all_scheduled = all_scheduled and stage_listener(
            "zsf_lifecycle_after:" .. listener.name,
            (index - 1) * STAGE_STEP_MS,
            listener
        )
    end
    all_scheduled = all_scheduled and stage_wake(
        "zsf_lifecycle_after:wake",
        #self.listeners * STAGE_STEP_MS
    )
    if not all_scheduled then
        for _, key in ipairs(scheduled_keys) do
            self.root.actions:cancel(key, "lifecycle_stage_incomplete")
        end
        return false
    end
    return true
end

-- 회수(및 계단 예약 실패 폴백) 경로. 회수는 scalar-only 이벤트만
-- 캡처하며, 소환 폴백은 실행 순간의 최신 root context 로 이벤트를 만든다.
function LifecycleDispatcher:schedule_single_after(event)
    if not self:can_schedule_after() then
        return false
    end
    local active = event.active == true
    local deployment_serial = tonumber(event.deployment_serial)
    local dispatch_serial = tonumber(event.dispatch_serial)
    local safe_recall = active and nil or self:sanitize_recall_event(event)
    local token = self.root:make_actor_token(self.root:next_action_id())
    local scheduled = self.root.actions:schedule(
        "zsf_lifecycle_after:all",
        0,
        token,
        function()
            if self:stage_current(deployment_serial, dispatch_serial) then
                local current = safe_recall
                if active then
                    current = self:current_summon_event(
                        deployment_serial,
                        dispatch_serial
                    )
                end
                if current ~= nil then
                    self:run_after_work(current)
                end
            end
            return Result.ok(
                true,
                "lifecycle_after_dispatched",
                "lifecycle_event"
            )
        end
    )
    return scheduled.ok == true
end

function LifecycleDispatcher:wake_recovery(reason, scan_budget)
    if type(self.root.wake_party_recovery) ~= "function" then
        return
    end
    local scope = nil
    if Profiler.enabled then
        scope = Profiler.begin()
    end
    local recovery_reason = reason or ROUTE
    local recovery_budget = tonumber(scan_budget)
        or LIFECYCLE_RECOVERY_SCAN_BUDGET
    local wake_method = self.root.wake_party_recovery
    if recovery_reason == ROSTER_ROUTE
        and type(self.root.wake_party_roster_recovery) == "function"
    then
        wake_method = self.root.wake_party_roster_recovery
    end
    local wake = wake_method(self.root, recovery_reason, recovery_budget)
    if Profiler.enabled then
        Profiler.finish(RECOVERY_WAKE_SCOPE, scope)
    end
    if not wake.ok then
        self.logger:result(
            "WARN",
            recovery_reason == ROSTER_ROUTE
                and "zoe_party_roster_recovery_wake_failed"
                or "zoe_lifecycle_recovery_wake_failed",
            wake,
            { reason = recovery_reason, scan_budget = recovery_budget }
        )
    end
end

-- Party membership can change while Zoe is recalled and the bounded watchdog
-- is asleep. PalOtomoHolderComponentBase publishes that exact slot mutation
-- here, before any later ActivateOtomo/UI enumeration. The native callback
-- performs no UObject inspection or gameplay mutation; it only schedules a
-- small, rate-limited recovery burst outside the hook. Runtime coalesces both
-- same-frame notifications and later notifications while a scan is pending;
-- none may repeatedly reset the scan budget or pull a 500 ms retry to 0 ms.
function LifecycleDispatcher:on_roster_after()
    if self.active ~= true or self.root.map_loading == true then
        return nil
    end
    self.root.lifecycle.roster_events =
        (self.root.lifecycle.roster_events or 0) + 1
    self:wake_recovery(ROSTER_ROUTE, ROSTER_RECOVERY_SCAN_BUDGET)
    return nil
end

function LifecycleDispatcher:install_roster_hook()
    -- Clean-start A/B only: omitting RegisterHook preserves the stock native
    -- UFunction entry, unlike an installed no-op callback. Keep the actual
    -- registration flags untouched; this is not a live-unregistration path.
    -- A fresh disabled dispatcher remains degraded so the watchdog can poll.
    if self.root.party_roster_hook_enabled == false then
        return Result.ok(
            false,
            "party_roster_hook_disabled",
            "lifecycle_dispatcher_start"
        )
    end
    if self.roster_registered == true then
        return Result.ok(
            false,
            "party_roster_hook_resumed",
            "lifecycle_dispatcher_start"
        )
    end
    local found = self.ue:static_find(ROSTER_HOOK_PATH)
    if not found.ok then
        return Result.ok(
            false,
            "party_roster_hook_unavailable",
            "lifecycle_dispatcher_start"
        )
    end
    local registered = self.hooks:register_hook(
        ROSTER_HOOK_KEY,
        ROSTER_HOOK_PATH,
        nil,
        function()
            return self:on_roster_after()
        end
    )
    if not registered.ok then
        self.logger:result(
            "WARN",
            "party_roster_hook_install_failed",
            registered
        )
        return Result.ok(
            false,
            "party_roster_hook_degraded",
            "lifecycle_dispatcher_start"
        )
    end
    self.roster_registered = true
    return Result.ok(
        true,
        "party_roster_hook_registered",
        "lifecycle_dispatcher_start"
    )
end

-- on_after 의 훅 밖 작업 본체. 지연 예약이 실패하면 동기로도 호출된다.
function LifecycleDispatcher:run_after_work(event)
    if event.active ~= true then
        -- 동기 폴백에서도 listener 보다 먼저 raw root 캐시를 폐기한다.
        self:clear_recall_references()
    end
    self:notify("after", event)
    self:wake_recovery()
end

function LifecycleDispatcher:start()
    if self.active == true then
        -- Class metadata can become visible after the first world-start pass.
        -- Keep the live deployment hook untouched and retry only the optional
        -- roster accelerator; register_hook itself remains idempotent through
        -- roster_registered.
        self:install_roster_hook()
        return Result.ok(
            false,
            self:is_registered()
                    and "already_started"
                or "already_started_degraded",
            "lifecycle_dispatcher_start"
        )
    end
    self.active = true
    -- UE4SS defers UFunction-hook removal until that function next executes.
    -- A map-pre unregister followed by an immediate map-post register can
    -- therefore let the old removal erase the new OnChangeOtomoActive hook.
    -- World transitions suspend this dispatcher instead; start simply resumes
    -- the one process-lifetime registration.
    local lifecycle_result = nil
    if self.registered == true then
        lifecycle_result = Result.ok(
            true,
            "lifecycle_hook_resumed",
            "lifecycle_dispatcher_start"
        )
    else
        local found = self.ue:static_find(HOOK_PATH)
        if not found.ok then
            lifecycle_result = Result.ok(
                true,
                "lifecycle_hook_unavailable",
                "lifecycle_dispatcher_start"
            )
        else
            local registered = self.hooks:register_hook(
                HOOK_KEY,
                HOOK_PATH,
                function(...)
                    return self:on_before(...)
                end,
                function(...)
                    return self:on_after(...)
                end
            )
            if not registered.ok then
                self.logger:result(
                    "WARN",
                    "lifecycle_hook_install_failed",
                    registered
                )
                lifecycle_result = Result.ok(
                    true,
                    "lifecycle_hook_degraded",
                    "lifecycle_dispatcher_start"
                )
            else
                self.registered = true
                lifecycle_result = Result.ok(
                    true,
                    "lifecycle_hook_registered",
                    "lifecycle_dispatcher_start"
                )
            end
        end
    end

    -- This hook is an accelerator only when installed, but its absence means
    -- the bounded watchdog cannot safely sleep after seeing NO_PARTY_ZOE.
    -- is_registered() reports that degraded state to runtime.
    self:install_roster_hook()
    return lifecycle_result
end

function LifecycleDispatcher:suspend(reason)
    self.active = false
    self.pending = {}
    -- Cancelled async callbacks can remain strongly referenced for a short
    -- grace period. Advancing the serial keeps every old-world stage inert
    -- even after map-post resumes this same dispatcher.
    self.after_serial = (self.after_serial or 0) + 1
    return Result.ok(
        self.registered == true,
        self.registered == true
            and "lifecycle_hook_suspended" or "lifecycle_hook_not_registered",
        "lifecycle_dispatcher_suspend",
        { reason = reason or "world_transition" }
    )
end

function LifecycleDispatcher:clear(reason)
    self.active = false
    self.pending = {}
    local results = {}
    if self.registered == true then
        local lifecycle_result = self.hooks:unregister(
            HOOK_KEY,
            reason or "clear"
        )
        results[#results + 1] = lifecycle_result
        if lifecycle_result.ok then
            self.registered = false
        end
    end
    if self.roster_registered == true then
        local roster_result = self.hooks:unregister(
            ROSTER_HOOK_KEY,
            reason or "clear"
        )
        results[#results + 1] = roster_result
        if roster_result.ok then
            self.roster_registered = false
        end
    end
    if #results == 0 then
        return Result.ok(
            false,
            "lifecycle_hooks_not_registered",
            "lifecycle_dispatcher_clear"
        )
    end
    return Result.combine("lifecycle_dispatcher_clear", results)
end

LifecycleDispatcher.HOOK_KEY = HOOK_KEY
LifecycleDispatcher.HOOK_PATH = HOOK_PATH
LifecycleDispatcher.ROUTE = ROUTE
LifecycleDispatcher.ROSTER_HOOK_KEY = ROSTER_HOOK_KEY
LifecycleDispatcher.ROSTER_HOOK_PATH = ROSTER_HOOK_PATH
LifecycleDispatcher.ROSTER_ROUTE = ROSTER_ROUTE

return LifecycleDispatcher
