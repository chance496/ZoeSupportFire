local Profiler = require("zsf.profiler")
local Result = require("zsf.result")

local LifecycleDispatcher = {}
LifecycleDispatcher.__index = LifecycleDispatcher

local HOOK_KEY = "zsf_zoe_lifecycle_dispatcher"
local HOOK_PATH =
    "/Script/Pal.PalOtomoHolderComponentBase:OnChangeOtomoActive"
local ROUTE = "PalOtomoHolderComponentBase.OnChangeOtomoActive"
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
    root.lifecycle = {
        events = 0,
        foreign_events = 0,
        listener_failures = 0,
        object_unwraps = 0,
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
        root = root,
        ue = ue,
    }, LifecycleDispatcher)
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
    return self.registered == true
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
    local context = self:build_context(holder.value, actor.value)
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

function LifecycleDispatcher:notify(stage, event)
    for _, listener in ipairs(self.listeners) do
        local callback = listener[stage]
        if type(callback) == "function" then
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
    self.pending[#self.pending + 1] = event
    if event.is_zoe == true then
        self:notify("before", event)
    else
        self.root.lifecycle.foreign_events =
            self.root.lifecycle.foreign_events + 1
    end
    return nil
end

function LifecycleDispatcher:on_after(...)
    if self.active ~= true or self.root.map_loading == true then
        return nil
    end
    local index = #self.pending
    local event = index > 0 and self.pending[index] or nil
    if index > 0 then
        self.pending[index] = nil
    end
    if type(event) ~= "table" then
        local prepared = self:prepare_event(...)
        event = prepared.ok and prepared.value or nil
    end
    if type(event) ~= "table" or event.is_zoe ~= true then
        return nil
    end

    local scope = nil
    if Profiler.enabled then
        scope = Profiler.begin()
    end
    local accepted = self.observer:accept_lifecycle_context(
        event.context,
        event.active
    )
    if Profiler.enabled then
        Profiler.finish(ACCEPT_SCOPE, scope)
    end
    if not accepted.ok then
        self.logger:result("WARN", "zoe_lifecycle_event_rejected", accepted, {
            route = ROUTE,
        })
        return nil
    end
    self.root.lifecycle.events = self.root.lifecycle.events + 1
    -- 네이티브 훅 안에서 리스너 팬아웃과 워치독 wake 까지 돌리면 소환
    -- 1회에 58~75 ms 가 걸리고(docs/02 측정 기록 1~3), 이 UE4SS 빌드에서는
    -- 훅 내부 작업량이 간헐적 EXCEPTION_ACCESS_VIOLATION 으로 이어지는
    -- 정황이 관측되었다(2026-08-17 소환 크래시 3건 — 로그가 모두 after
    -- 체인 한복판에서 끊김). 훅 안에서는 accept 까지의 상태 갱신만 마치고
    -- 나머지는 다음 게임 스레드 틱으로 이관한다. 지연 예약이 불가능한
    -- 환경에서만 종전대로 동기 실행한다.
    self.after_serial = (self.after_serial or 0) + 1
    local deferred = false
    local actions = self.root.actions
    if type(actions) == "table" and type(actions.schedule) == "function"
        and type(self.root.make_token) == "function"
        and type(self.root.next_action_id) == "function"
    then
        local key = "zsf_lifecycle_after:" .. tostring(self.after_serial)
        local token = self.root:make_token(self.root:next_action_id())
        local scheduled = actions:schedule(key, 0, token, function()
            self:run_after_work(event)
            return Result.ok(
                true,
                "lifecycle_after_dispatched",
                "lifecycle_event"
            )
        end)
        deferred = scheduled.ok == true
    end
    if not deferred then
        self:run_after_work(event)
    end
    return nil
end

-- on_after 의 훅 밖 작업 본체. 지연 예약이 실패하면 동기로도 호출된다.
function LifecycleDispatcher:run_after_work(event)
    self:notify("after", event)
    if event.active ~= true then
        self.root.observation_context = nil
    end
    if type(self.root.wake_party_recovery) == "function" then
        local scope = nil
        if Profiler.enabled then
            scope = Profiler.begin()
        end
        local wake = self.root:wake_party_recovery(ROUTE, 1)
        if Profiler.enabled then
            Profiler.finish(RECOVERY_WAKE_SCOPE, scope)
        end
        if not wake.ok then
            self.logger:result(
                "WARN",
                "zoe_lifecycle_recovery_wake_failed",
                wake
            )
        end
    end
end

function LifecycleDispatcher:start()
    if self.active == true then
        return Result.ok(false, "already_started", "lifecycle_dispatcher_start")
    end
    self.active = true
    local found = self.ue:static_find(HOOK_PATH)
    if not found.ok then
        return Result.ok(
            true,
            "lifecycle_hook_unavailable",
            "lifecycle_dispatcher_start"
        )
    end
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
        self.logger:result("WARN", "lifecycle_hook_install_failed", registered)
        return Result.ok(
            true,
            "lifecycle_hook_degraded",
            "lifecycle_dispatcher_start"
        )
    end
    self.registered = true
    return Result.ok(true, "lifecycle_hook_registered",
        "lifecycle_dispatcher_start")
end

function LifecycleDispatcher:clear(reason)
    self.active = false
    self.pending = {}
    local result = Result.ok(
        false,
        "lifecycle_hook_not_registered",
        "lifecycle_dispatcher_clear"
    )
    if self.registered == true then
        result = self.hooks:unregister(HOOK_KEY, reason or "clear")
    end
    if result.ok then
        self.registered = false
    end
    return result
end

LifecycleDispatcher.HOOK_KEY = HOOK_KEY
LifecycleDispatcher.HOOK_PATH = HOOK_PATH
LifecycleDispatcher.ROUTE = ROUTE

return LifecycleDispatcher
