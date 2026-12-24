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

function actions:invoke_key(key)
    local entry = self.entries[key]
    if entry == nil then
        error("warmup action was not scheduled: " .. tostring(key))
    end
    self.entries[key] = nil
    return entry.callback()
end

local helper_class = { valid = true }
local class_loads = 0
local discovered_trainer = nil
local playable_game_state = nil
local find_calls = 0
local forced_member_failure = nil
local member_reads = {}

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

function ue:find_first(class_name)
    find_calls = find_calls + 1
    if class_name == AssetWarmup.PLAYABLE_WORLD_CLASS_NAME
        and playable_game_state ~= nil
    then
        return Result.ok(playable_game_state, "found", "test_find")
    end
    if class_name == "PalPlayerCharacter" and discovered_trainer ~= nil then
        return Result.ok(discovered_trainer, "found", "test_find")
    end
    return Result.err("not_found", "world is not ready", "test_find")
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
    member_reads[#member_reads + 1] = name
    if name == forced_member_failure then
        return Result.err("forced_member_failure", name, "test_member")
    end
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

local function count_logged(level, event)
    local count = 0
    for _, entry in ipairs(logger.events) do
        if entry.level == level and entry.event == event then
            count = count + 1
        end
    end
    return count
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

-- Every Blueprint status field is read before the aggregate verdict. Removing
-- the throwaway Result.combine allocation must preserve that read order and
-- fail closed for each individual field.
for _, failed_name in ipairs({
    "core_ready",
    "voice_ready",
    "loaded_assets",
    "warmup_failed",
}) do
    local failure_root = {}
    local failure_service = AssetWarmup.new(
        failure_root,
        ue,
        logger,
        actions
    )
    failure_service.actor = new_actor(world_one)
    member_reads = {}
    forced_member_failure = failed_name
    local unreadable = failure_service:read_status()
    assert_equal(unreadable.code, "asset_warmup_failed",
        failed_name .. " must fail the aggregate status read")
    assert_equal(table.concat(member_reads, ","),
        "core_ready,voice_ready,loaded_assets,warmup_failed",
        failed_name .. " must not short-circuit later Blueprint reads")
end
forced_member_failure = nil
member_reads = {}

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

-- Bootstrap and LoadMapPost only enqueue this independent action.  No world
-- lookup, class load, or actor spawn is allowed in the native hook frame.
local retry_service = AssetWarmup.new(root, ue, logger, actions)
assert_true(retry_service:start().ok, "retry warmup service did not start")
local schedules_before_wake = actions.schedules
local finds_before_wake = find_calls
local classes_before_wake = class_loads
assert_true(retry_service:wake("load_map_post").ok,
    "independent warmup wake failed")
local start_entry = actions.entries[AssetWarmup.START_KEY]
assert_true(start_entry ~= nil, "independent warmup start was not scheduled")
assert_equal(start_entry.delay_ms, 0, "warmup starts after a zero-delay yield")
assert_equal(find_calls, finds_before_wake,
    "wake must not discover UObjects inside the map hook")
assert_equal(class_loads, classes_before_wake,
    "wake must not load the helper class inside the map hook")
assert_true(retry_service:wake("duplicate_wake").ok,
    "duplicate warmup wake failed")
assert_equal(actions.schedules, schedules_before_wake + 1,
    "same-generation warmup wake must coalesce")

assert_true(actions:invoke_key(AssetWarmup.START_KEY).ok,
    "first world discovery attempt failed")
assert_equal(actions.entries[AssetWarmup.START_KEY].delay_ms,
    AssetWarmup.START_RETRY_INTERVAL_MS,
    "cold world uses the fast discovery interval")
assert_equal(class_loads, classes_before_wake,
    "world discovery retries must not load assets")
assert_equal(root.asset_warmup.poll_elapsed_ms, 0,
    "world discovery time must not consume the async load timeout")

for _ = 2, AssetWarmup.START_FAST_RETRY_LIMIT do
    assert_true(actions:invoke_key(AssetWarmup.START_KEY).ok,
        "fast world discovery retry failed")
    assert_equal(actions.entries[AssetWarmup.START_KEY].delay_ms,
        AssetWarmup.START_RETRY_INTERVAL_MS,
        "fast retry budget changed early")
end
assert_true(actions:invoke_key(AssetWarmup.START_KEY).ok,
    "pre-world fallback retry failed")
assert_equal(actions.entries[AssetWarmup.START_KEY].delay_ms,
    AssetWarmup.START_PRE_WORLD_INTERVAL_MS,
    "non-game maps fall back to a low-frequency retry")
assert_equal(root.asset_warmup.start_attempt_count,
    AssetWarmup.START_FAST_RETRY_LIMIT + 1,
    "fast retry attempt budget")
assert_equal(root.asset_warmup.poll_elapsed_ms, 0,
    "fallback discovery still does not consume warmup time")

local stale_start_callback =
    actions.entries[AssetWarmup.START_KEY].callback
local world_three = new_world(303)
discovered_trainer = { valid = true, world = world_three }
assert_true(actions:invoke_key(AssetWarmup.START_KEY).ok,
    "warmup did not start when the world became ready")
assert_equal(world_three.spawn_count, 1,
    "ready world spawns exactly one warmup helper")
assert_equal(class_loads, classes_before_wake + 1,
    "ready world loads the helper class once")
assert_equal(actions.entries[AssetWarmup.START_KEY], nil,
    "successful world discovery stops start retries")
assert_equal(actions.entries[AssetWarmup.POLL_KEY].delay_ms, 100,
    "successful discovery enters the existing status poll")
assert_equal(root.asset_warmup.poll_elapsed_ms, 0,
    "status timeout starts only after helper spawn")

local third_actor = world_three.last_actor
assert_true(retry_service:clear("stale_start_test").ok,
    "retry warmup clear failed")
assert_true(third_actor.destroyed,
    "retry warmup clear destroys the helper")
assert_true(retry_service:start().ok,
    "new-world warmup service did not restart")
assert_true(retry_service:wake("new_world_generation").ok,
    "new-world warmup wake failed")
local fresh_start_entry = actions.entries[AssetWarmup.START_KEY]
assert_true(fresh_start_entry ~= nil,
    "new world did not receive its own warmup action")
local finds_before_stale = find_calls
local classes_before_stale = class_loads
local spawns_before_stale = world_three.spawn_count
local stale = stale_start_callback()
assert_equal(stale.code, "asset_warmup_stale_world_noop",
    "retired map callback must be a scalar-generation no-op")
assert_equal(find_calls, finds_before_stale,
    "retired map callback must not discover UObjects")
assert_equal(class_loads, classes_before_stale,
    "retired map callback must not load assets")
assert_equal(world_three.spawn_count, spawns_before_stale,
    "retired map callback must not spawn actors")
assert_equal(actions.entries[AssetWarmup.START_KEY], fresh_start_entry,
    "retired map callback must not replace the new-world action")
assert_true(retry_service:clear("new_world_cleanup").ok,
    "new-world warmup cleanup failed")
assert_equal(next(actions.entries), nil,
    "clear cancels both warmup start and status work")

-- A stale gameplay sentinel may survive briefly after MainWorld teardown. Its
-- budget is retained when it disappears so a flapping reflection result cannot
-- reset both phase counters forever.
discovered_trainer = nil
playable_game_state = { valid = true }
local transient_service = AssetWarmup.new(root, ue, logger, actions)
assert_true(transient_service:start().ok,
    "transient-sentinel warmup service did not start")
assert_true(transient_service:wake("transient_sentinel").ok,
    "transient-sentinel warmup wake failed")
assert_true(actions:invoke_key(AssetWarmup.START_KEY).ok,
    "transient gameplay sentinel retry failed")
assert_equal(root.asset_warmup.playable_world_retry_count, 1,
    "valid gameplay sentinel starts its dedicated failure budget")
playable_game_state = nil
assert_true(actions:invoke_key(AssetWarmup.START_KEY).ok,
    "post-game title retry failed")
assert_equal(root.asset_warmup.playable_world_retry_count, 1,
    "vanished gameplay sentinel retains the bounded gameplay budget")
assert_equal(root.asset_warmup.pre_world_retry_count, 1,
    "vanished gameplay sentinel returns to pre-world waiting")
assert_equal(actions.entries[AssetWarmup.START_KEY].delay_ms,
    AssetWarmup.START_RETRY_INTERVAL_MS,
    "post-game title waiting restarts with its fresh fast budget")
assert_true(transient_service:clear("transient_sentinel_cleanup").ok,
    "transient-sentinel warmup cleanup failed")

-- Alternating sentinel visibility must still terminate. Each phase keeps its
-- own monotonic generation-local counter; the shorter pre-world budget reaches
-- timer-free dormancy instead of sustaining a 250 ms loop forever.
playable_game_state = nil
local flapping_service = AssetWarmup.new(root, ue, logger, actions)
assert_true(flapping_service:start().ok,
    "flapping-sentinel warmup service did not start")
assert_true(flapping_service:wake("flapping_sentinel").ok,
    "flapping-sentinel warmup wake failed")
local flapping_result = nil
for attempt = 1, AssetWarmup.MAX_PRE_WORLD_ATTEMPTS * 2 do
    playable_game_state = attempt % 2 == 1 and { valid = true } or nil
    flapping_result = actions:invoke_key(AssetWarmup.START_KEY)
    if flapping_result.code == "asset_warmup_world_discovery_dormant" then
        break
    end
end
assert_equal(flapping_result.code, "asset_warmup_world_discovery_dormant",
    "flapping sentinel reaches a bounded terminal state")
assert_equal(root.asset_warmup.pre_world_retry_count,
    AssetWarmup.MAX_PRE_WORLD_ATTEMPTS,
    "flapping sentinel retains every pre-world miss")
assert_equal(root.asset_warmup.playable_world_retry_count,
    AssetWarmup.MAX_PRE_WORLD_ATTEMPTS,
    "flapping sentinel retains every gameplay miss")
assert_equal(next(actions.entries), nil,
    "flapping sentinel termination leaves no retry timer")
assert_true(flapping_service:clear("flapping_sentinel_cleanup").ok,
    "flapping-sentinel warmup cleanup failed")

-- Login and Title are not failures.  After a bounded low-frequency wait the
-- service becomes fully dormant, leaves no timer, and relies on the next
-- LoadMapPost generation to wake it again.
discovered_trainer = nil
playable_game_state = nil
local dormant_service = AssetWarmup.new(root, ue, logger, actions)
assert_true(dormant_service:start().ok,
    "dormant warmup service did not start")
assert_true(dormant_service:wake("title_test").ok,
    "title warmup wake failed")
local failures_before_dormant = count_logged(
    "ERROR",
    "asset_warmup_core_failed"
)
local dormant_result = nil
for attempt = 1, AssetWarmup.MAX_PRE_WORLD_ATTEMPTS do
    dormant_result = actions:invoke_key(AssetWarmup.START_KEY)
    assert_true(dormant_result.ok,
        "non-game world discovery must never become an error")
    if attempt < AssetWarmup.MAX_PRE_WORLD_ATTEMPTS then
        assert_true(actions.entries[AssetWarmup.START_KEY] ~= nil,
            "pre-world discovery stopped before its dormant budget")
    end
end
assert_equal(dormant_result.code, "asset_warmup_world_discovery_dormant",
    "title wait ends in an explicit dormant state")
assert_equal(root.asset_warmup.warmup_failed, false,
    "title wait must not publish a warmup failure")
assert_equal(root.asset_warmup.failure_reason, nil,
    "title wait must not invent a failure reason")
assert_true(root.asset_warmup.discovery_dormant,
    "title wait publishes its dormant state")
assert_equal(root.asset_warmup.start_attempt_count,
    AssetWarmup.MAX_PRE_WORLD_ATTEMPTS,
    "pre-world discovery attempt cap")
assert_equal(root.asset_warmup.last_world_error_code, "not_found",
    "pre-world discovery preserves the player probe cause")
assert_equal(root.asset_warmup.last_playable_world_error_code, "not_found",
    "pre-world discovery preserves the gameplay sentinel cause")
assert_equal(next(actions.entries), nil,
    "dormant discovery leaves no polling action")
assert_equal(count_logged("ERROR", "asset_warmup_core_failed"),
    failures_before_dormant,
    "title dormancy must not emit the old false ERROR")
assert_equal(dormant_service:wake("duplicate_title_wake").code,
    "asset_warmup_world_discovery_dormant",
    "same-world wake cannot restart dormant polling")
assert_equal(next(actions.entries), nil,
    "same-world dormant wake remains timer-free")

-- A fresh map generation resets the dormant budget and can start normally.
local world_four = new_world(404)
discovered_trainer = { valid = true, world = world_four }
playable_game_state = { valid = true }
assert_true(dormant_service:clear("title_to_game_pre").ok,
    "title-to-game clear failed")
assert_true(dormant_service:start().ok,
    "game-world warmup service did not restart")
assert_true(dormant_service:wake("load_map_post").ok,
    "game-world LoadMapPost did not re-arm warmup")
assert_equal(root.asset_warmup.start_attempt_count, 0,
    "fresh map resets the start-attempt budget")
assert_equal(root.asset_warmup.start_retry_count, 0,
    "fresh map resets the retry budget")
assert_equal(root.asset_warmup.discovery_dormant, false,
    "fresh map clears title dormancy")
assert_true(actions:invoke_key(AssetWarmup.START_KEY).ok,
    "fresh game-world warmup did not start")
assert_equal(world_four.spawn_count, 1,
    "fresh game world spawns exactly one helper")
assert_equal(actions.entries[AssetWarmup.POLL_KEY].delay_ms, 100,
    "fresh game world enters core status polling")
assert_true(dormant_service:clear("fresh_game_cleanup").ok,
    "fresh game-world warmup cleanup failed")

-- Once PalGameStateInGame proves that gameplay is active, a permanently
-- broken player/world route still fails open after the existing long budget.
discovered_trainer = nil
playable_game_state = { valid = true }
local timeout_service = AssetWarmup.new(root, ue, logger, actions)
assert_true(timeout_service:start().ok,
    "gameplay-timeout warmup service did not start")
assert_true(timeout_service:wake("gameplay_timeout_test").ok,
    "gameplay-timeout warmup wake failed")
local failures_before_timeout = count_logged(
    "ERROR",
    "asset_warmup_core_failed"
)
local timeout_result = nil
for attempt = 1, AssetWarmup.MAX_START_ATTEMPTS do
    timeout_result = actions:invoke_key(AssetWarmup.START_KEY)
    if attempt < AssetWarmup.MAX_START_ATTEMPTS then
        assert_true(timeout_result.ok,
            "gameplay world discovery timed out before its safety budget")
    end
end
assert_equal(timeout_result.ok, false,
    "permanent gameplay world discovery failure must stop retrying")
assert_true(root.asset_warmup.warmup_failed,
    "permanent gameplay world failure must publish fail-open state")
assert_true(root.asset_warmup.playable_world_confirmed,
    "gameplay timeout retains its sentinel evidence")
assert_equal(root.asset_warmup.playable_world_retry_count,
    AssetWarmup.MAX_START_ATTEMPTS,
    "gameplay world discovery attempt cap")
assert_equal(root.asset_warmup.last_world_error_code, "not_found",
    "gameplay world discovery preserves its final cause")
assert_equal(next(actions.entries), nil,
    "gameplay world discovery timeout leaves no polling action")
assert_equal(count_logged("ERROR", "asset_warmup_core_failed"),
    failures_before_timeout + 1,
    "real gameplay timeout emits exactly one fail-open ERROR")
assert_true(timeout_service:clear("timeout_cleanup").ok,
    "gameplay-timeout warmup cleanup failed")

-- A timer backend failure must not leave missile readiness waiting forever.
-- Publish warmup_failed and let unrelated systems, especially helicopter,
-- continue through the runtime's fail-open wake path.
local failing_actions = {}
function failing_actions:schedule_unique()
    return Result.err("forced_schedule_failure", "forced", "test_schedule")
end
function failing_actions:cancel()
    return Result.ok(false, "action_not_registered", "test_cancel")
end
local schedule_failure_service = AssetWarmup.new(
    root,
    ue,
    logger,
    failing_actions
)
assert_true(schedule_failure_service:start().ok,
    "schedule failure service did not start")
local schedule_failure = schedule_failure_service:wake("failure_test")
assert_equal(schedule_failure.ok, false,
    "warmup schedule failure must be reported")
assert_true(root.asset_warmup.warmup_failed,
    "warmup schedule failure must release dependent readiness gates")

print("PASS p2_asset_warmup_test")
