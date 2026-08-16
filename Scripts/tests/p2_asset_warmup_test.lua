package.path = "./?.lua;./?/init.lua;" .. package.path

local AssetWarmup = require("zsf.asset_warmup")
local Result = require("zsf.result")

local function assert_equal(actual, expected, message)
    if actual ~= expected then
        error(
            (message or "values differ")
                .. ": expected=" .. tostring(expected)
                .. " actual=" .. tostring(actual)
        )
    end
end

local function assert_true(value, message)
    if value ~= true then
        error(message or "expected true")
    end
end

local root = {
    active = true,
    runtime_generation = 7,
    next_action_sequence = 0,
}

function root:next_action_id()
    self.next_action_sequence = self.next_action_sequence + 1
    return self.next_action_sequence
end

function root:make_runtime_token(action_id)
    return {
        runtime_generation = self.runtime_generation,
        action_id = action_id,
    }
end

local actions = {
    entries = {},
    schedules = 0,
    cancellations = 0,
}

function actions:schedule_unique(key, delay_ms, token, callback)
    if self.entries[key] ~= nil then
        return Result.ok(false, "action_already_scheduled", "test_schedule")
    end
    self.schedules = self.schedules + 1
    self.entries[key] = {
        callback = callback,
        delay_ms = delay_ms,
        token = token,
    }
    return Result.ok(true, "action_scheduled", "test_schedule")
end

function actions:cancel(key)
    if self.entries[key] == nil then
        return Result.ok(false, "action_not_registered", "test_cancel")
    end
    self.entries[key] = nil
    self.cancellations = self.cancellations + 1
    return Result.ok(true, "action_cancelled", "test_cancel")
end

function actions:invoke_one()
    for key, entry in pairs(self.entries) do
        self.entries[key] = nil
        return entry.callback()
    end
    error("no warmup poll was scheduled")
end

local helper_class = { valid = true }
local class_loads = 0

local function new_world(address)
    return {
        address = address,
        valid = true,
        spawn_count = 0,
    }
end

local function new_actor(world)
    local actor = {
        valid = true,
        core_ready = false,
        voice_ready = false,
        loaded_assets = 0,
        warmup_failed = false,
        world = world,
        destroyed = false,
    }
    return actor
end

local ue = {}

function ue:is_valid(value)
    if value ~= nil and value.valid == true then
        return Result.ok(true, "valid", "test_is_valid")
    end
    return Result.err("invalid", "object is invalid", "test_is_valid")
end

function ue:find_first()
    return Result.err("not_found", "not used by this test", "test_find")
end

function ue:address(value)
    return Result.ok(value.address, "address", "test_address")
end

function ue:load_blueprint_class()
    class_loads = class_loads + 1
    return Result.ok(helper_class, "class_loaded", "test_class")
end

function ue:method_object(value, method_name, ...)
    if method_name == "GetWorld" then
        return Result.ok(value.world, "world", "test_get_world")
    end
    if method_name == "SpawnActor" then
        value.spawn_count = value.spawn_count + 1
        value.last_actor = new_actor(value)
        return Result.ok(value.last_actor, "spawned", "test_spawn")
    end
    return Result.err("method_missing", method_name, "test_method_object")
end

function ue:member(value, name, validator)
    local observed = value[name]
    local ok, message = validator(observed)
    if not ok then
        return Result.err("invalid_member", message, "test_member")
    end
    return Result.ok(observed, "member", "test_member")
end

function ue:method(value, method_name)
    if method_name == "K2_DestroyActor" then
        value.destroyed = true
        value.valid = false
        return Result.ok(true, "destroyed", "test_destroy")
    end
    return Result.err("method_missing", method_name, "test_method")
end

local logger = { events = {} }
function logger:emit(level, event, fields)
    self.events[#self.events + 1] = {
        event = event,
        fields = fields,
        level = level,
    }
end

local service = AssetWarmup.new(root, ue, logger, actions)
assert_true(service:start().ok, "warmup service did not start")

local world_one = new_world(101)
local trainer_one = { valid = true, world = world_one }
assert_true(
    service:observe({ trainer = trainer_one }).ok,
    "first world warmup observation failed"
)
assert_equal(world_one.spawn_count, 1, "first world must spawn exactly one helper")
assert_equal(class_loads, 1, "helper class must load once")
assert_equal(actions.schedules, 1, "pending warmup must schedule one poll")
assert_equal(actions.entries.zsf_asset_warmup_status.delay_ms, 100,
    "core warmup polls at 100 ms")

assert_true(
    service:observe({ trainer = trainer_one }).ok,
    "same-world repeated observation failed"
)
assert_equal(world_one.spawn_count, 1, "same world must not respawn helper")
assert_equal(actions.schedules, 1, "same generation poll must be coalesced")

world_one.last_actor.core_ready = true
world_one.last_actor.loaded_assets = 10
assert_true(actions:invoke_one().ok, "core completion poll failed")
assert_equal(actions.entries.zsf_asset_warmup_status.delay_ms, 250,
    "voice-only warmup polls at 250 ms")
assert_equal(root.asset_warmup.core_poll_count, 1,
    "one 100 ms core poll is counted")

world_one.last_actor.voice_ready = true
world_one.last_actor.loaded_assets = 55
assert_true(actions:invoke_one().ok, "voice completion poll failed")
assert_equal(root.asset_warmup.loaded_assets, 55, "loaded asset status")
assert_equal(root.asset_warmup.expected_loaded_assets, 55,
    "catalog and Blueprint warmup counts must stay synchronized")
assert_true(root.asset_warmup.core_ready, "core readiness was not published")
assert_true(root.asset_warmup.voice_ready, "voice readiness was not published")
assert_equal(actions.schedules, 2, "completed warmup must stop polling")
assert_equal(root.asset_warmup.voice_poll_count, 1,
    "one 250 ms voice poll is counted")
assert_equal(root.asset_warmup.poll_elapsed_ms, 350,
    "adaptive poll elapsed time is bounded explicitly")
assert_equal(root.asset_warmup.synchronous_core_loads, 0,
    "Lua must never synchronously load core assets")

local first_actor = world_one.last_actor
local world_two = new_world(202)
local trainer_two = { valid = true, world = world_two }
assert_true(
    service:observe({ trainer = trainer_two }).ok,
    "world-change warmup observation failed"
)
assert_true(first_actor.destroyed, "world change must invalidate old helper")
assert_equal(world_two.spawn_count, 1, "new world must spawn one helper")
assert_equal(class_loads, 1, "world change must reuse the helper class")
assert_equal(root.asset_warmup.spawn_count, 2, "spawn count across worlds")
assert_equal(root.asset_warmup.world_address, "202", "world identity")

local second_actor = world_two.last_actor
assert_true(service:clear("test_reload").ok, "warmup clear failed")
assert_true(second_actor.destroyed, "reload clear must destroy the helper")
assert_equal(next(actions.entries), nil, "reload clear must cancel every warmup poll")
assert_equal(root.asset_warmup.active, false, "warmup remained active after clear")

print("PASS p2_asset_warmup_test")
