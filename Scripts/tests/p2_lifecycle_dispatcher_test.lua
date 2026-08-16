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
local hooks = {}
function hooks:register_hook(_key, _path, before, after)
    hook_registrations = hook_registrations + 1
    hook_before = before
    hook_after = after
    return Result.ok(true, "registered", "test")
end
function hooks:unregister()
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

local path = LifecycleDispatcher.HOOK_PATH
assert_true(read_file("zsf/lifecycle_dispatcher.lua"):find(path, 1, true) ~= nil,
    "the central dispatcher owns the lifecycle route")
assert_equal(read_file("zsf/combat/native_target_observer.lua")
    :find(path, 1, true), nil,
    "combat no longer registers the lifecycle route")
assert_equal(read_file("zsf/helicopter/service.lua"):find(path, 1, true), nil,
    "helicopter no longer registers the lifecycle route")

assert_true(dispatcher:clear("test").ok, "dispatcher clears")
assert_equal(dispatcher:is_registered(), false,
    "dispatcher registration is removed")

print("PASS p2_lifecycle_dispatcher_test")
