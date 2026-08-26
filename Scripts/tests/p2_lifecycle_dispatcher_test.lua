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
local controller = { valid = true }
local trainer = { valid = true }
local holder = { valid = true }
local actor = { valid = true }
local component = { valid = true }
local parameter = { valid = true }
actor.component = component
component.parameter = parameter

local ue = {}
function ue:unwrap_once(value)
    return Result.ok(value, "unwrapped", "test")
end
function ue:is_valid(value)
    return value ~= nil and value.valid == true
        and Result.ok(true, "valid", "test")
        or Result.err("invalid", "invalid", "test")
end
function ue:static_find()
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
local hook_registrations = 0
local hook_unregistrations = 0
local hooks = {}
function hooks:register_hook(_key, _path, before, after)
    hook_registrations = hook_registrations + 1
    hook_before = before
    hook_after = after
    return Result.ok(true, "registered", "test")
end
function hooks:unregister()
    hook_unregistrations = hook_unregistrations + 1
    hook_before = nil
    hook_after = nil
    return Result.ok(true, "unregistered", "test")
end

local accepted = 0
local root = nil
local observer = {}
function observer:accept_lifecycle_context(context, active)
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
function root:wake_party_recovery()
    wakes = wakes + 1
    return Result.ok(true, "wake", "test")
end
local logger = { emit = function() end, result = function() end }
local dispatcher = LifecycleDispatcher.new(root, ue, logger, hooks, observer)
local before_calls = 0
local after_calls = 0
dispatcher:add_listener("test", function(event)
    before_calls = before_calls + 1
    assert_equal(event.actor, actor, "before receives the unwrapped actor")
end, function(event)
    after_calls = after_calls + 1
    assert_equal(event.context.holder, holder,
        "after reuses the prebuilt context")
end)

assert_true(dispatcher:start().ok, "dispatcher starts")
assert_equal(hook_registrations, 1, "one lifecycle hook is registered")
hook_before(holder, actor, true)
hook_after(holder, actor, true)
assert_equal(before_calls, 1, "Zoe pre listener runs once")
assert_equal(after_calls, 1, "Zoe post listener runs once")
assert_equal(accepted, 1, "lifecycle context is accepted once")
assert_equal(wakes, 1, "one bounded recovery wake is requested")
assert_equal(root.lifecycle.object_unwraps, 3,
    "three hook parameters are unwrapped once")
assert_equal(root.lifecycle.zoe_identity_checks, 1,
    "Zoe identity is checked once across pre and post")

hook_before(holder, actor, false)
hook_after(holder, actor, false)
assert_equal(root.observation_context, nil,
    "recall releases the strong observation context")
assert_equal(root.lifecycle.object_unwraps, 6,
    "the second event adds one unwrap pass")
assert_equal(root.lifecycle.zoe_identity_checks, 2,
    "the second event adds one identity check")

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
assert_equal(hook_registrations, 1,
    "map-post reuses rather than replaces the hook")
hook_before(holder, actor, true)
hook_after(holder, actor, true)
assert_equal(before_calls, before_suspend_calls + 1,
    "the preserved hook resumes Zoe delivery")
assert_equal(after_calls, after_suspend_calls + 1,
    "the preserved after callback resumes")
assert_true(dispatcher:clear("first_dispatcher_complete").ok,
    "process teardown removes the preserved hook")
assert_equal(dispatcher:is_registered(), false,
    "only process teardown clears registration ownership")
assert_equal(hook_unregistrations, 1,
    "the process-lifetime hook is unregistered exactly once")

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
function staged_root:make_token(action_id)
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
staged:add_listener("stage_test", nil, function()
    staged_after_calls = staged_after_calls + 1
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
-- 회수는 계단 없이 단일 0ms 조각으로 처리된다.
hook_before(holder, actor, true)
hook_after(holder, actor, true)
local stale_listener = staged_actions.entries["zsf_lifecycle_after:stage_test"]
local stale_wake = staged_actions.entries["zsf_lifecycle_after:wake"]
hook_before(holder, actor, false)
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
assert_equal(staged_root.observation_context, nil,
    "the recall chunk releases the observation context")

-- 조각 실행 시점에 액터가 죽어 있으면 리스너를 건너뛴다.
hook_before(holder, actor, true)
hook_after(holder, actor, true)
actor.valid = false
staged_actions.entries["zsf_lifecycle_after:stage_test"].callback()
assert_equal(staged_after_calls, 2,
    "a summon chunk skips its listener when the actor died in between")
actor.valid = true
assert_true(staged:clear("staged_test").ok, "staged dispatcher clears")

local path = LifecycleDispatcher.HOOK_PATH
assert_true(read_file("zsf/lifecycle_dispatcher.lua"):find(path, 1, true) ~= nil,
    "the central dispatcher owns the lifecycle route")
assert_equal(read_file("zsf/combat/native_target_observer.lua")
    :find(path, 1, true), nil,
    "combat no longer registers the lifecycle route")
assert_equal(read_file("zsf/helicopter/service.lua"):find(path, 1, true), nil,
    "helicopter no longer registers the lifecycle route")

assert_equal(dispatcher:is_registered(), false,
    "dispatcher registration is removed")

print("PASS p2_lifecycle_dispatcher_test")
