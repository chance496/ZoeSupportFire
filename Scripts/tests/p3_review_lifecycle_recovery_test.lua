package.path = "./?.lua;./?/init.lua;" .. package.path

local Async = require("zsf.async_registry")
local HookRegistry = require("zsf.hook_registry")
local Runtime = require("zsf.runtime")
local Result = require("zsf.result")
local H = require("zsf.helicopter.service")
local file = assert(io.open("tests/p3_helicopter_service_test.lua", "rb"))
local source = file:read("*a"); file:close()
local boundary = assert(source:find("local function bind_proxy_cleanup_identity", 1, true))
local fixture, object = assert(load(source:sub(1, boundary - 1)
    .. "\nreturn new_fixture, object"))()

local function environment()
    local callbacks, logs, next_id = {}, {}, 0
    local api = {}
    local function schedule(_, callback)
        next_id = next_id + 1
        callbacks[next_id] = callback
        return next_id
    end
    api.ExecuteInGameThreadWithDelay = schedule
    api.LoopInGameThreadWithDelay = schedule
    api.CancelDelayedAction = function(id) callbacks[id] = nil; return true end
    api.RegisterLoadMapPreHook = function(callback) api.pre = callback; return 1 end
    api.RegisterLoadMapPostHook = function(callback) api.post = callback; return 2 end
    local logger = {
        emit = function(_, _, event) logs[#logs + 1] = event end,
        result = function(_, _, event) logs[#logs + 1] = event end,
    }
    return api, callbacks, logger, logs
end

local function contains(logs, event)
    for _, value in ipairs(logs) do if value == event then return true end end
    return false
end

local function runtime_fixture()
    local api, callbacks, logger, logs = environment()
    local scope = {}
    local root = assert(Runtime.acquire(scope, logger))
    root.actions = Async.new(root, api, logger)
    local order = {}
    local function clear_service(name)
        return { clear = function()
            order[#order + 1] = name
            return Result.ok(true)
        end }
    end
    root.observer = clear_service("observer")
    root.combat_observer = clear_service("combat")
    root.dodge_counter_service = clear_service("dodge")
    root.missile_salvo_service = clear_service("missile")
    root.helicopter_service = clear_service("helicopter")
    return root, api, callbacks, logger, logs, order, scope
end

-- A failed helicopter clear must not strand another service's old-world
-- callback. Ordinary reset keeps its GetOff owner and remains two-phase.
for _, throws in ipairs({false, true}) do
    local root, _, _, _, logs, order = runtime_fixture()
    local touched = 0
    assert(root.actions:schedule("old_world", 10,
        root:make_runtime_token(root:next_action_id()), function()
            touched = touched + 1
        end).ok)
    local old_callback = root.actions.entries.old_world.callback
    root.helicopter_service.clear = function()
        if throws then error("injected helicopter clear exception") end
        return Result.err("confirmation_pending", "injected")
    end
    local serial = root.deployment_serial
    assert(not root:clear_world_services("reset").ok)
    assert(#order == 0 and root.actions.entries.old_world ~= nil)
    assert(root.deployment_serial == serial, "ordinary GetOff lost its owner")
    assert(not root:on_load_map_pre().ok)
    assert(table.concat(order, ",") == "dodge,missile,combat,observer")
    assert(root.actions:count() == 0, "old-world timer survived failed map clear")
    old_callback()
    assert(touched == 0, "retired native callback reached its UObject owner")
    assert(not root:on_load_map_post().ok and root.map_resume_blocked)
    assert(contains(logs, "runtime_map_post"), "blocked map-post was silent")
    assert(root.actions.entries.zsf_map_resume_retry == nil,
        "failed old-world cleanup must never be retried in the new world")
end

-- A second independent cleanup failure cannot suppress the later owners.
do
    local root, _, _, _, _, order = runtime_fixture()
    root.dodge_counter_service.clear = function() error("injected dodge clear") end
    assert(not root:on_load_map_pre().ok)
    assert(table.concat(order, ",") == "helicopter,missile,combat,observer")
end

for _, throws in ipairs({false, true}) do
    local root, _, callbacks, _, logs = runtime_fixture()
    assert(root:on_load_map_pre().ok)
    local calls = 0
    root.resume_world_services = function()
        calls = calls + 1
        assert(not root.map_retirement_active, "resume reopened old-world retirement")
        if calls == 1 then
            if throws then error("injected resume exception") end
            return Result.err("injected_resume_failure", "retry")
        end
        return Result.ok(true)
    end
    assert(not root:on_load_map_post().ok and root.map_loading)
    local retry = assert(root.actions.entries.zsf_map_resume_retry)
    assert(retry.delay_ms == 250)
    callbacks[retry.handle]()
    assert(calls == 2 and not root.map_loading and not root.map_resume_blocked)
    assert(root.actions.entries.zsf_map_resume_retry == nil)
    assert(contains(logs, "runtime_map_resume_retry"))
end

do
    local root, _, callbacks = runtime_fixture()
    assert(root:on_load_map_pre().ok)
    local calls = 0
    root.resume_world_services = function()
        calls = calls + 1
        return Result.err("persistent_resume_failure", "retry")
    end
    assert(not root:on_load_map_post().ok)
    for _, delay in ipairs({250, 500, 1000}) do
        local retry = assert(root.actions.entries.zsf_map_resume_retry)
        assert(retry.delay_ms == delay)
        callbacks[retry.handle]()
    end
    assert(calls == 4 and root.map_resume_blocked)
    assert(root.actions.entries.zsf_map_resume_retry == nil, "unbounded resume retries")
end

-- New map-pre invalidates even a copied retry callback from a failed resume.
do
    local root = runtime_fixture()
    assert(root:on_load_map_pre().ok)
    local calls = 0
    root.resume_world_services = function()
        calls = calls + 1
        return Result.err("injected_resume_failure", "retry")
    end
    root:on_load_map_post()
    local retry = assert(root.actions.entries.zsf_map_resume_retry)
    local copied = retry.user_callback
    local serial = root.map_transition_serial
    assert(root:on_load_map_pre().ok)
    assert(root.map_transition_serial == serial + 1)
    assert(copied().ok and calls == 1, "old-map retry resumed a newer world")
end

-- The process bridge records exceptions, including failures outside resume.
do
    local root, api, _, _, logs = runtime_fixture()
    assert(root:install_map_lifecycle_hooks(api, {}).ok)
    root.on_load_map_pre = function() error("injected bridge pre") end
    root.on_load_map_post = function() error("injected bridge post") end
    api.pre(); api.post()
    assert(root.map_bridge.callback_failures == 2)
    assert(contains(logs, "runtime_map_pre_callback_failed"))
    assert(contains(logs, "runtime_map_post_callback_failed"))
end

-- Partial hook teardown already supports a safe second acquire: keep its
-- failed native registration owned; publish a replacement only after removal.
do
    local root, _, _, logger, _, _, scope = runtime_fixture()
    local remove = false
    root.hooks = HookRegistry.new(root, {}, logger)
    assert(root.hooks:register_resource("retryable", "test",
        function() return true end, function() return remove end,
        function(value) return value == true end,
        function(value) return value == true end).ok)
    local replacement, failed = Runtime.acquire(scope, logger)
    assert(replacement == nil and not failed.ok and not root.active)
    assert(root.hooks:count() == 1 and scope[Runtime.ROOT_NAME] == root)
    remove = true
    replacement = assert(Runtime.acquire(scope, logger))
    assert(replacement ~= root and root.teardown_complete)
    assert(root.hooks:count() == 0 and replacement.runtime_generation == 2)
end

-- Use the real registry: a throwing 10Hz callback previously canceled itself.
for _, legacy in ipairs({false, true}) do
    local service, root = fixture()
    local api, callbacks, logger, logs = environment()
    if legacy then api.LoopInGameThreadWithDelay = nil end
    local actions = Async.new(root, api, logger)
    service.actions, service.logger = actions, logger
    service.active, service.state = true, H.STATES.MOUNTED
    service.needs_tick_driver = function() return true end
    local calls = 0
    service.tick = function()
        calls = calls + 1
        if calls == 1 then error("injected mounted tick exception") end
        return Result.ok(true)
    end
    assert(service:schedule_tick_driver().ok)
    local key, entry = next(actions.entries)
    assert(entry)
    callbacks[entry.handle]()
    local recovered = assert(actions.entries[key], "tick exception killed its driver")
    callbacks[recovered.handle]()
    assert(calls == 2 and service.tick_exception_streak == 0)
    assert(contains(logs, "helicopter_tick_failed"))
    root.map_loading = true
    service:dispatch_tick()
    assert(calls == 2, "tick recovery entered a loading world")
end

do
    local service = fixture()
    service.active, service.state = true, H.STATES.MOUNTED
    service.player = object("heading-player")
    service.session_token = "first-session"
    service.mounted_map_heading = function() return 0 end
    service.player.K2_GetActorRotation = function() return {Yaw = 0} end
    service:sync_mounted_pawn_heading(1)
    local old = assert(service.pawn_heading_sync)
    old.disabled = true
    service:sync_mounted_pawn_heading(2)
    assert(service.pawn_heading_sync == old and old.disabled)
    service.session_token = "second-session"
    service:sync_mounted_pawn_heading(3)
    assert(service.pawn_heading_sync ~= old and not service.pawn_heading_sync.disabled)
    assert(service.pawn_heading_sync.session_token == "second-session")
end

print("PASS p3_review_lifecycle_recovery_test (12 failure/recovery scenarios)")
