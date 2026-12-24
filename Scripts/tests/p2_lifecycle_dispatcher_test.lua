package.path = "./?.lua;./?/init.lua;" .. package.path

local LifecycleDispatcher = require("zsf.lifecycle_dispatcher")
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

local function read_file(path)
    local handle = assert(io.open(path, "rb"))
    local content = handle:read("*a")
    handle:close()
    return content
end

local character_id = "GrassBoss"
local controller = { uobject = true, valid = true }
local trainer = { uobject = true, valid = true }
local holder = { uobject = true, valid = true }
local actor = { uobject = true, valid = true }
local component = { uobject = true, valid = true }
local parameter = { uobject = true, valid = true }
actor.component = component
component.parameter = parameter

local function assert_scalar_tree(value, path, visited)
    local value_type = type(value)
    if value_type == "nil" or value_type == "boolean"
        or value_type == "number" or value_type == "string"
    then
        return
    end
    if value_type ~= "table" then
        error((path or "value") .. " contains " .. value_type)
    end
    if rawget(value, "uobject") == true then
        error((path or "value") .. " retained a UObject wrapper")
    end
    visited = visited or {}
    if visited[value] then
        return
    end
    visited[value] = true
    for key, child in pairs(value) do
        assert_scalar_tree(key, (path or "value") .. ".<key>", visited)
        assert_scalar_tree(child, (path or "value") .. "." .. tostring(key),
            visited)
    end
end

local ue = {}
local validity_calls = 0
local owner_context_calls = 0
function ue:unwrap_once(value)
    return Result.ok(value, "unwrapped", "test")
end
function ue:is_valid(value)
    validity_calls = validity_calls + 1
    if type(value) == "table" and rawget(value, "poisoned") == true then
        error("poison UObject wrapper was dereferenced")
    end
    return value ~= nil and value.valid == true
        and Result.ok(true, "valid", "test")
        or Result.err("invalid", "invalid", "test")
end
local roster_find_available = true
function ue:static_find(path)
    if path == LifecycleDispatcher.ROSTER_HOOK_PATH
        and roster_find_available ~= true
    then
        return Result.err("missing", path, "test")
    end
    return Result.ok({}, "found", "test")
end
function ue:method_object(object, method)
    if object == actor and method == "GetCharacterParameterComponent" then
        return Result.ok(component, "component", "test")
    end
    if object == component and method == "GetIndividualParameter" then
        return Result.ok(parameter, "parameter", "test")
    end
    if object == holder and method == "TryGetOwnerControlledCharacter" then
        owner_context_calls = owner_context_calls + 1
        return Result.ok(trainer, "trainer", "test")
    end
    if object == trainer and method == "GetController" then
        return Result.ok(controller, "controller", "test")
    end
    return Result.err("missing", method, "test")
end
function ue:method(object, method)
    if object == parameter and method == "GetCharacterID" then
        return Result.ok(character_id, "character_id", "test")
    end
    return Result.err("missing", method, "test")
end
function ue:text(value)
    return Result.ok(tostring(value), "text", "test")
end

local hook_before = nil
local hook_after = nil
local roster_hook_before = nil
local roster_hook_after = nil
local hook_registrations = 0
local hook_unregistrations = 0
local hooks = {}
function hooks:register_hook(_key, path, before, after)
    hook_registrations = hook_registrations + 1
    if path == LifecycleDispatcher.HOOK_PATH then
        hook_before = before
        hook_after = after
    elseif path == LifecycleDispatcher.ROSTER_HOOK_PATH then
        roster_hook_before = before
        roster_hook_after = after
    end
    return Result.ok(true, "registered", "test")
end
function hooks:unregister(key)
    hook_unregistrations = hook_unregistrations + 1
    if key == LifecycleDispatcher.HOOK_KEY then
        hook_before = nil
        hook_after = nil
    elseif key == LifecycleDispatcher.ROSTER_HOOK_KEY then
        roster_hook_before = nil
        roster_hook_after = nil
    end
    return Result.ok(true, "unregistered", "test")
end

local accepted = 0
local reject_next = false
local root = nil
local observer = {}
function observer:accept_lifecycle_context(context, active)
    if reject_next then
        reject_next = false
        return Result.err("rejected", "test rejection", "test")
    end
    accepted = accepted + 1
    root.observation_context = context
    root.zoe.deployment_active = active
    return Result.ok(context, "accepted", "test")
end

root = {
    active = true,
    map_loading = false,
    observation_context = nil,
    zoe = {},
}
local wakes = 0
local wake_requests = {}
function root:wake_party_recovery(reason, scan_budget)
    wakes = wakes + 1
    wake_requests[#wake_requests + 1] = {
        reason = reason,
        scan_budget = scan_budget,
    }
    return Result.ok(true, "wake", "test")
end
local roster_wakes = 0
function root:wake_party_roster_recovery(reason, scan_budget)
    roster_wakes = roster_wakes + 1
    return self:wake_party_recovery(reason, scan_budget)
end
local logger = { emit = function() end, result = function() end }
local dispatcher = LifecycleDispatcher.new(root, ue, logger, hooks, observer)
local before_calls = 0
local after_calls = 0
dispatcher:add_listener("test", function(event)
    before_calls = before_calls + 1
    if event.active == true then
        assert_equal(event.actor, actor, "summon before receives current actor")
    else
        assert_equal(event.actor, nil, "recall before has no actor wrapper")
        assert_true(event.sanitized == true,
            "recall before is explicitly sanitized")
        assert_scalar_tree(event, "recall_before")
    end
end, function(event)
    after_calls = after_calls + 1
    if event.active == true then
        assert_equal(event.context.holder, holder,
            "summon after uses the current context")
    else
        assert_equal(event.context.holder, nil,
            "recall after context has no holder wrapper")
        assert_true(event.context.sanitized == true,
            "recall after context is explicitly sanitized")
        assert_scalar_tree(event, "recall_after")
    end
end)

assert_true(dispatcher:start().ok, "dispatcher starts")
assert_equal(hook_registrations, 2,
    "lifecycle and party-roster hooks are registered")
hook_before(holder, actor, true)
hook_after(holder, actor, true)
assert_equal(before_calls, 1, "Zoe pre listener runs once")
assert_equal(after_calls, 1, "Zoe post listener runs once")
assert_equal(accepted, 1, "lifecycle context is accepted once")
assert_equal(wakes, 1, "one bounded recovery wake is requested")
assert_equal(wake_requests[1].reason, LifecycleDispatcher.ROUTE,
    "lifecycle recovery uses the exact native route")
assert_equal(wake_requests[1].scan_budget, 2,
    "lifecycle recovery retains both initial-baseline samples")
assert_true(type(roster_hook_after) == "function",
    "party-roster post hook is available")
roster_hook_after()
assert_equal(roster_wakes, 1,
    "roster updates use the rate-limited runtime admission path")
assert_equal(wakes, 2, "one roster update wakes party discovery")
assert_equal(wake_requests[2].reason, LifecycleDispatcher.ROSTER_ROUTE,
    "roster recovery identifies the exact slot-update route")
assert_equal(wake_requests[2].scan_budget, 3,
    "roster recovery covers actor publication plus two baseline samples")
assert_equal(root.lifecycle.object_unwraps, 3,
    "three hook parameters are unwrapped once")
assert_equal(root.lifecycle.zoe_identity_checks, 1,
    "Zoe identity is checked once across pre and post")
assert_equal(owner_context_calls, 1,
    "summon resolves the full owner context exactly once")
assert_equal(root.deployment_serial, 1,
    "the accepted summon advances the canonical deployment serial")
assert_equal(root.zoe_lifecycle_serial, 1,
    "the compatibility lifecycle serial mirrors deployment serial")

-- Stock Ride/GetOff momentarily reports Zoe inactive even though the same
-- actor lifetime continues.  The exact native-call latch must make that edge
-- invisible to deployment observers: no accept, serial advance, context
-- retirement, listener fan-out or recovery wake is permitted.
local ownership_transition_latched = true
root.helicopter_service = {
    is_native_ride_lifecycle_transition = function()
        return ownership_transition_latched
    end,
}
local context_before_ownership_transition = root.observation_context
root.missile_salvo_actor = actor
local accepted_before_ownership_transition = accepted
local before_before_ownership_transition = before_calls
local after_before_ownership_transition = after_calls
local wakes_before_ownership_transition = wakes
local owner_context_before_inactive_edges = owner_context_calls
hook_before(holder, actor, false)
hook_after(holder, actor, false)
assert_equal(root.deployment_serial, 1,
    "native Ride ownership edge preserves deployment serial")
assert_equal(root.observation_context, context_before_ownership_transition,
    "native Ride ownership edge preserves current context")
assert_equal(root.missile_salvo_actor, actor,
    "native Ride ownership edge preserves actor-owned services")
assert_equal(accepted, accepted_before_ownership_transition,
    "native Ride ownership edge skips observer recall acceptance")
assert_equal(before_calls, before_before_ownership_transition,
    "native Ride ownership edge skips pre listeners")
assert_equal(after_calls, after_before_ownership_transition,
    "native Ride ownership edge skips post listeners")
assert_equal(wakes, wakes_before_ownership_transition,
    "native Ride ownership edge skips party recovery")
assert_equal(root.lifecycle.ownership_transitions, 1,
    "native Ride ownership edge is counted as scalar bookkeeping")
assert_equal(owner_context_calls, owner_context_before_inactive_edges,
    "native Ride inactive edge performs no owner/controller reflection")
ownership_transition_latched = false

root.missile_salvo_actor = actor
hook_before(holder, actor, false)
assert_equal(owner_context_calls, owner_context_before_inactive_edges,
    "actual recall performs no owner/controller reflection")
assert_equal(root.observation_context, nil,
    "recall drops observation context before vanilla executes")
assert_equal(root.missile_salvo_actor, nil,
    "recall drops the raw salvo actor before vanilla executes")
hook_after(holder, actor, false)
assert_equal(root.observation_context, nil,
    "recall releases the strong observation context")
assert_equal(root.lifecycle.object_unwraps, 9,
    "ownership and recall events each add one unwrap pass")
assert_equal(root.lifecycle.zoe_identity_checks, 3,
    "ownership and recall events each add one identity check")
assert_equal(root.deployment_serial, 2,
    "the accepted recall advances the canonical deployment serial")

-- 짝이 없는 native post-hook 은 이미 파괴된 인자를 다시 prepare 하지 않는다.
local validity_before_orphan_after = validity_calls
actor.poisoned = true
hook_after(holder, actor, false)
assert_equal(validity_calls, validity_before_orphan_after,
    "orphan post-hook never dereferences its poisoned parameters")
actor.poisoned = false

-- observer 가 거부한 이벤트는 의미 세대도 리스너도 전진시키지 않는다.
reject_next = true
hook_before(holder, actor, true)
hook_after(holder, actor, true)
assert_equal(root.deployment_serial, 2,
    "a rejected event does not advance deployment serial")
assert_equal(before_calls, 2,
    "a rejected event does not notify before listeners")
assert_equal(after_calls, 2,
    "a rejected event does not notify after listeners")

character_id = "SheepBall"
hook_before(holder, actor, true)
hook_after(holder, actor, true)
assert_equal(before_calls, 2, "foreign actors never reach pre listeners")
assert_equal(after_calls, 2, "foreign actors never reach post listeners")
assert_equal(root.lifecycle.foreign_events, 1,
    "foreign lifecycle traffic is rejected centrally")

-- UE4SS removes a UFunction hook lazily when that function next executes.
-- Map transitions therefore suspend the callback gate while preserving the
-- one process-lifetime registration, then resume it without registering a
-- replacement that an old deferred removal could erase.
character_id = "GrassBoss"
local before_suspend_calls = before_calls
local after_suspend_calls = after_calls
local serial_before_suspend = dispatcher.after_serial or 0
assert_true(dispatcher:suspend("map_pre_test").ok,
    "map-pre suspension succeeds")
assert_equal(dispatcher:is_registered(), true,
    "suspension preserves the process-lifetime hook")
assert_equal(hook_unregistrations, 0,
    "map-pre suspension never asks UE4SS to remove the hook")
assert_equal(#dispatcher.pending, 0,
    "map-pre suspension releases all old-world pending contexts")
assert_equal(dispatcher.after_serial, serial_before_suspend + 1,
    "map-pre suspension invalidates every retired async stage")
hook_before(holder, actor, true)
hook_after(holder, actor, true)
assert_equal(before_calls, before_suspend_calls,
    "a suspended map-transition callback is inert")
assert_equal(after_calls, after_suspend_calls,
    "suspended after work is inert")
assert_true(dispatcher:start().ok, "map-post resumes the dispatcher")
assert_equal(hook_registrations, 2,
    "map-post reuses rather than replaces both hooks")
hook_before(holder, actor, true)
hook_after(holder, actor, true)
assert_equal(before_calls, before_suspend_calls + 1,
    "the preserved hook resumes Zoe delivery")
assert_equal(after_calls, after_suspend_calls + 1,
    "the preserved after callback resumes")

-- A map-loading gate can become true after the native pre callback has
-- accepted a summon but before its paired post callback runs.  The post path
-- must release that raw event even while all ordinary after work is gated.
local after_before_mid_hook_map_load = after_calls
hook_before(holder, actor, true)
assert_equal(#dispatcher.pending, 1,
    "summon pre temporarily owns one pending context")
root.map_loading = true
hook_after(holder, actor, true)
assert_equal(#dispatcher.pending, 0,
    "map-gated post releases its paired raw context")
assert_equal(after_calls, after_before_mid_hook_map_load,
    "map-gated post performs no listener work")
root.map_loading = false

assert_true(dispatcher:clear("first_dispatcher_complete").ok,
    "process teardown removes the preserved hook")
assert_equal(dispatcher:is_registered(), false,
    "only process teardown clears registration ownership")
assert_equal(hook_unregistrations, 2,
    "the two process-lifetime hooks are each unregistered exactly once")

-- 1단계 최적화: 소환 팬아웃 계단 분산의 계약 검증. 예약 가능 환경에서는
-- 소환 after 가 리스너별 조각+wake 로 예약되고, 회수는 단일 0ms 조각으로
-- 유지되며, 새 이벤트(after_serial 전진)가 이전 이벤트의 미발화 조각을
-- 무효화하고, 조각은 실행 시점에 액터 생존을 재검증한다.
local staged_root = nil
local staged_actions = { entries = {} }
function staged_actions:schedule(key, delay_ms, _token, callback)
    self.entries[key] = { callback = callback, delay_ms = delay_ms }
    return Result.ok(true, "scheduled", "test")
end
function staged_actions:cancel(key)
    self.entries[key] = nil
    return Result.ok(true, "cancelled", "test")
end
local staged_observer = {}
function staged_observer:accept_lifecycle_context(context, active)
    staged_root.observation_context = context
    staged_root.zoe.deployment_active = active
    return Result.ok(context, "accepted", "test")
end
staged_root = {
    active = true,
    actions = staged_actions,
    map_loading = false,
    next_action_serial = 0,
    observation_context = nil,
    zoe = {},
}
function staged_root:make_actor_token(action_id)
    return { action_id = action_id }
end
function staged_root:next_action_id()
    self.next_action_serial = self.next_action_serial + 1
    return self.next_action_serial
end
local staged_wakes = 0
function staged_root:wake_party_recovery()
    staged_wakes = staged_wakes + 1
    return Result.ok(true, "wake", "test")
end
character_id = "GrassBoss"
local staged = LifecycleDispatcher.new(
    staged_root, ue, logger, hooks, staged_observer
)
local staged_after_calls = 0
local staged_recall_event = nil
staged:add_listener("stage_test", nil, function(event)
    staged_after_calls = staged_after_calls + 1
    if event.active == false then
        staged_recall_event = event
        assert_scalar_tree(event, "staged_recall")
    end
end)
assert_true(staged:start().ok, "staged dispatcher starts")

-- 소환: 훅 안에서는 리스너가 돌지 않고 조각과 wake 만 예약된다.
hook_before(holder, actor, true)
hook_after(holder, actor, true)
assert_equal(staged_after_calls, 0, "summon fan-out is deferred out of the hook")
assert_equal(staged_wakes, 0, "recovery wake is deferred out of the hook")
local listener_chunk = staged_actions.entries["zsf_lifecycle_after:stage_test"]
local wake_chunk = staged_actions.entries["zsf_lifecycle_after:wake"]
assert_true(listener_chunk ~= nil, "the listener chunk is scheduled")
assert_true(wake_chunk ~= nil, "the wake chunk is scheduled")
assert_equal(listener_chunk.delay_ms, 0,
    "the first listener chunk runs on the next tick")
assert_true(wake_chunk.delay_ms > listener_chunk.delay_ms,
    "the wake slot follows the listener slots")
listener_chunk.callback()
wake_chunk.callback()
assert_equal(staged_after_calls, 1, "the pumped chunk runs the listener once")
assert_equal(staged_wakes, 1, "the pumped wake chunk wakes recovery once")

-- 소환 직후 회수(연타): 미발화 소환 조각은 after_serial 가드로 무효화되고
-- 회수는 계단 없이 단일 0ms 조각으로 처리된다. 바닐라가 actor 를
-- 파괴했다고 가정해 post-hook 및 늦게 발화한 콜백에 poison wrapper 를 둔다.
hook_before(holder, actor, true)
hook_after(holder, actor, true)
local stale_listener = staged_actions.entries["zsf_lifecycle_after:stage_test"]
local stale_wake = staged_actions.entries["zsf_lifecycle_after:wake"]
staged_root.missile_salvo_actor = actor
hook_before(holder, actor, false)
assert_equal(staged_root.observation_context, nil,
    "rapid recall drops context in the pre-hook")
assert_equal(staged_root.missile_salvo_actor, nil,
    "rapid recall drops raw actor cache in the pre-hook")
actor.poisoned = true
hook_after(holder, actor, false)
local recall_chunk = staged_actions.entries["zsf_lifecycle_after:all"]
assert_true(recall_chunk ~= nil, "recall schedules one merged chunk")
assert_equal(recall_chunk.delay_ms, 0, "recall is not staged")
stale_listener.callback()
stale_wake.callback()
assert_equal(staged_after_calls, 1,
    "stale summon chunks are voided by the newer recall event")
assert_equal(staged_wakes, 1, "stale wake chunks are voided as well")
recall_chunk.callback()
assert_equal(staged_after_calls, 2, "the recall chunk runs the listener")
assert_equal(staged_wakes, 2, "the recall chunk wakes recovery")
assert_true(staged_recall_event ~= nil,
    "the recall listener receives its sanitized event")
assert_equal(staged_recall_event.actor, nil,
    "the deferred recall event never retains the poisoned actor")
assert_equal(staged_recall_event.context.zoe_actor, nil,
    "the deferred recall context never retains the poisoned actor")
assert_equal(staged_root.observation_context, nil,
    "the recall chunk releases the observation context")
actor.poisoned = false

-- 희귀 크래시는 짧은 실게임 표본의 0건만으로 비교할 수 없다. 대신 같은
-- 주소의 소환/회수 경계를 1,000회 교대하고, 매 회수 직후 actor wrapper를
-- 독성 상태로 만든다. 이전 소환 조각이 한 번이라도 wrapper를 검사하면 이
-- 테스트가 즉시 실패한다.
local stress_cycles = 1000
local stress_serial_start = staged_root.deployment_serial
local stress_after_start = staged_after_calls
for _ = 1, stress_cycles do
    hook_before(holder, actor, true)
    hook_after(holder, actor, true)
    local retired_summon =
        staged_actions.entries["zsf_lifecycle_after:stage_test"]
    hook_before(holder, actor, false)
    actor.poisoned = true
    hook_after(holder, actor, false)
    retired_summon.callback()
    staged_actions.entries["zsf_lifecycle_after:all"].callback()
    actor.poisoned = false
end
assert_equal(
    staged_root.deployment_serial,
    stress_serial_start + stress_cycles * 2,
    "each stress summon/recall advances one deployment lifetime"
)
assert_equal(
    staged_after_calls,
    stress_after_start + stress_cycles,
    "only scalar recall callbacks survive the rapid-cycle stress"
)

-- 조각 실행 시점에 현재 컨텍스트가 사라졌으면 캡처한 actor 를 IsValid 로
-- 만지지 않고 건너뛴다. actor 는 독성 wrapper 로 바꿔 native AV 계약을
-- 모의한다.
hook_before(holder, actor, true)
hook_after(holder, actor, true)
local validity_before_late_stage = validity_calls
staged_root.observation_context = nil
actor.poisoned = true
staged_actions.entries["zsf_lifecycle_after:stage_test"].callback()
assert_equal(staged_after_calls, stress_after_start + stress_cycles,
    "a summon chunk skips when the current context disappeared")
assert_equal(validity_calls, validity_before_late_stage,
    "late summon chunks never call IsValid on captured wrappers")
actor.poisoned = false
assert_true(staged:clear("staged_test").ok, "staged dispatcher clears")

-- If the native hook is degraded or misses one edge, the party scan must run
-- the same scalar retirement fan-out.  A scan-proven recall cannot merely
-- change root.deployment_serial while leaving service-owned wrappers alive.
local scan_root = {
    active = true,
    actor_generation = 4,
    deployment_serial = 20,
    map_loading = false,
    missile_salvo_actor = actor,
    observation_context = { zoe_actor = actor },
    runtime_generation = 2,
    zoe = {
        actor_address = "scan-zoe",
        deployment_active = true,
    },
}
local scan_dispatcher = LifecycleDispatcher.new(
    scan_root, ue, logger, hooks, observer
)
scan_dispatcher.active = true
local scan_before = 0
local scan_after = 0
local scan_recall_event = nil
scan_dispatcher:add_listener("scan_test", function(event)
    scan_before = scan_before + 1
    if event.active == false then
        scan_recall_event = event
        assert_scalar_tree(event, "scan_recall_before")
    end
end, function(event)
    scan_after = scan_after + 1
    if event.active == false then
        assert_scalar_tree(event, "scan_recall_after")
    end
end)
scan_root.deployment_serial = 21
scan_root.zoe.deployment_active = false
local validity_before_scan_recall = validity_calls
assert_true(scan_dispatcher:dispatch_scan_lifecycle(
    false, nil, "active_actor_flag_false"
).ok, "scan fallback recall dispatches")
assert_equal(validity_calls, validity_before_scan_recall,
    "scan fallback recall never probes the retired actor")
assert_equal(scan_root.observation_context, nil,
    "scan fallback recall clears the root context")
assert_equal(scan_root.missile_salvo_actor, nil,
    "scan fallback recall clears raw salvo actor")
assert_equal(scan_before, 1,
    "scan fallback recall reaches pre listeners once")
assert_equal(scan_after, 1,
    "scan fallback recall reaches after listeners once")
assert_true(scan_recall_event ~= nil
    and scan_recall_event.scan_fallback == true,
    "scan fallback recall is explicitly marked")

local fresh_scan_actor = { uobject = true, valid = true }
local fresh_scan_context = { zoe_actor = fresh_scan_actor }
scan_root.deployment_serial = 22
scan_root.zoe.deployment_active = true
assert_true(scan_dispatcher:dispatch_scan_lifecycle(
    true, fresh_scan_context, "active_actor_flag_true"
).ok, "scan fallback redeploy dispatches")
assert_equal(scan_root.observation_context, fresh_scan_context,
    "scan fallback redeploy publishes the fresh context before listeners")
assert_equal(scan_before, 2,
    "scan fallback redeploy resets pre-listener lifetime latches")
assert_equal(scan_after, 2,
    "scan fallback redeploy reaches after listeners")
assert_equal(scan_root.lifecycle.scan_events, 2,
    "scan fallback lifecycle events are counted")

local path = LifecycleDispatcher.HOOK_PATH
local dispatcher_source = read_file("zsf/lifecycle_dispatcher.lua")
assert_true(dispatcher_source:find(path, 1, true) ~= nil,
    "the central dispatcher owns the lifecycle route")
assert_equal(dispatcher_source:find("self.ue:is_valid(event.actor)", 1, true),
    nil, "deferred lifecycle code has no captured-actor IsValid gate")
assert_true(dispatcher_source:find("sanitize_recall_event", 1, true) ~= nil,
    "the dispatcher structurally owns recall event sanitization")
assert_equal(dispatcher_source:find("self.root:make_token", 1, true), nil,
    "lifecycle fan-out never binds to target selection epochs")
assert_true(dispatcher_source:find("self.root:make_actor_token", 1, true)
    ~= nil, "lifecycle fan-out uses actor/deployment lifetime tokens")
assert_equal(read_file("zsf/combat/native_target_observer.lua")
    :find(path, 1, true), nil,
    "combat no longer registers the lifecycle route")
assert_equal(require("tests.helicopter_source").text:find(path, 1, true), nil,
    "helicopter no longer registers the lifecycle route")

assert_equal(dispatcher:is_registered(), false,
    "dispatcher registration is removed")

-- Static UFunction publication can lag the first service start. Re-entering
-- start on an already-active degraded dispatcher must retry only the missing
-- roster hook; otherwise this world remains on the 10-second fallback cadence.
local retry_root = {
    active = true,
    map_loading = false,
    observation_context = nil,
    zoe = {},
}
function retry_root:wake_party_recovery()
    return Result.ok(true, "wake", "test")
end
local retry_dispatcher = LifecycleDispatcher.new(
    retry_root, ue, logger, hooks, observer
)
local registrations_before_retry = hook_registrations
roster_find_available = false
assert_true(retry_dispatcher:start().ok,
    "degraded dispatcher starts with the deployment hook")
assert_equal(retry_dispatcher.registered, true,
    "deployment hook remains available during roster degradation")
assert_equal(retry_dispatcher.roster_registered, false,
    "unpublished roster hook is not claimed")
assert_equal(retry_dispatcher:is_registered(), false,
    "composite readiness reports the missing roster hook")
assert_equal(hook_registrations, registrations_before_retry + 1,
    "degraded start registers only the available deployment hook")

roster_find_available = true
assert_true(retry_dispatcher:start().ok,
    "active degraded dispatcher retries the missing roster hook")
assert_equal(retry_dispatcher.roster_registered, true,
    "same-world retry claims the newly published roster hook")
assert_equal(retry_dispatcher:is_registered(), true,
    "composite readiness recovers after the roster retry")
assert_equal(hook_registrations, registrations_before_retry + 2,
    "same-world retry does not duplicate the deployment hook")
assert_true(retry_dispatcher:clear("retry_test").ok,
    "retried dispatcher clears both hooks")

-- The glider A/B must omit native hook installation itself, not install a
-- no-op callback that still replaces UFunction::Func. Each case starts a new
-- dispatcher: switching this diagnostic setting in a live process is not a
-- supported unregistration path.
local function assert_roster_hook_setting(setting, label, expected_enabled)
    local setting_root = {
        active = true,
        map_loading = false,
        party_roster_hook_enabled = setting,
        zoe = {},
    }
    local finds = {}
    local registrations = {}
    local removals = {}
    local setting_ue = {}
    function setting_ue:static_find(function_path)
        finds[function_path] = (finds[function_path] or 0) + 1
        return Result.ok({}, "found", "test")
    end
    local setting_hooks = {}
    function setting_hooks:register_hook(_key, function_path)
        registrations[function_path] =
            (registrations[function_path] or 0) + 1
        return Result.ok(true, "registered", "test")
    end
    function setting_hooks:unregister(key)
        removals[key] = (removals[key] or 0) + 1
        return Result.ok(true, "unregistered", "test")
    end
    local setting_dispatcher = LifecycleDispatcher.new(
        setting_root, setting_ue, logger, setting_hooks, observer
    )

    if expected_enabled == false then
        local disabled = setting_dispatcher:install_roster_hook()
        assert_true(disabled.ok, label .. " is a supported diagnostic state")
        assert_equal(disabled.value, false, label .. " installs no hook")
        assert_equal(disabled.code, "party_roster_hook_disabled",
            label .. " reports explicit disabled result")
        assert_equal(next(finds), nil,
            label .. " skips even the native UFunction lookup")
        assert_equal(next(registrations), nil,
            label .. " never calls the native hook registrar")
    end

    assert_true(setting_dispatcher:start().ok, label .. " starts")
    assert_true(setting_dispatcher:start().ok, label .. " repeated start succeeds")
    assert_equal(setting_dispatcher.registered, true,
        label .. " keeps the deployment hook")
    assert_equal(setting_dispatcher.roster_registered, expected_enabled,
        label .. " reports actual roster registration ownership")
    assert_equal(setting_dispatcher:is_registered(), expected_enabled,
        label .. " keeps composite readiness consistent for the watchdog")
    assert_equal(finds[LifecycleDispatcher.HOOK_PATH], 1,
        label .. " looks up the deployment hook only once")
    assert_equal(registrations[LifecycleDispatcher.HOOK_PATH], 1,
        label .. " registers the deployment hook only once")
    assert_equal(finds[LifecycleDispatcher.ROSTER_HOOK_PATH] or 0,
        expected_enabled and 1 or 0,
        label .. " has the expected native roster lookup count")
    assert_equal(registrations[LifecycleDispatcher.ROSTER_HOOK_PATH] or 0,
        expected_enabled and 1 or 0,
        label .. " has the expected native roster registration count")
    assert_true(setting_dispatcher:clear("setting_test").ok,
        label .. " clears owned hooks")
    assert_equal(removals[LifecycleDispatcher.ROSTER_HOOK_KEY] or 0,
        expected_enabled and 1 or 0,
        label .. " removes only a roster hook it actually installed")
end

assert_roster_hook_setting(false, "explicit roster OFF", false)
assert_roster_hook_setting(true, "explicit roster ON", true)
assert_roster_hook_setting(nil, "default roster setting", true)

print("PASS p2_lifecycle_dispatcher_test")
