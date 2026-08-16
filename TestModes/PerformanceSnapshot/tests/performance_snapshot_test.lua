local repo = assert(arg[1], "repository root argument is required")
package.path = table.concat({
    repo .. "/TestModes/PerformanceSnapshot/Scripts/?.lua",
    repo .. "/TestModes/PerformanceSnapshot/Scripts/?/init.lua",
    repo .. "/Scripts/?.lua",
    repo .. "/Scripts/?/init.lua",
    package.path,
}, ";")

local HookRegistry = require("zsf.hook_registry")
local PerformanceSnapshot = require("zsf_test.performance_snapshot")
local Result = require("zsf.result")

local function equal(actual, expected, label)
    if actual ~= expected then
        error(string.format(
            "%s: expected %s, got %s",
            label,
            tostring(expected),
            tostring(actual)
        ))
    end
end

local function contains(text, fragment, label)
    if not tostring(text):find(fragment, 1, true) then
        error(label .. ": missing " .. fragment)
    end
end

local hooks = {}
local commands = {}
local original_register_hook
local environment = {}
original_register_hook = function(path, before, after)
    hooks[path] = { before = before, after = after }
    return 10, 11
end
environment.RegisterHook = original_register_hook
environment.UnregisterHook = function(path)
    hooks[path] = nil
    return true
end
environment.RegisterConsoleCommandHandler = function(name, handler)
    commands[name] = handler
    return true
end
environment.UnregisterConsoleCommandHandler = function(name)
    commands[name] = nil
    return true
end
environment.FindAllOf = function(class_name)
    equal(class_name, "BP_ZSFAssetWarmup_C", "warmup class lookup")
    return { { valid = true }, { valid = false } }
end

local logger = {
    emit = function() end,
    result = function() end,
}
local root = {
    active = true,
    runtime_generation = 7,
    party_scan_count = 4,
    party_watchdog_wake_count = 2,
    party_watchdog_halt_count = 1,
    target_probe_count = 3,
    target_probe_wake_count = 2,
    target_probe_halt_count = 1,
    voice_event_tick_count = 5,
    voice_ambient_tick_count = 6,
    voice_deadline_tick_count = 7,
    helicopter = {
        tick_count = 0,
        tick_wake_count = 2,
        tick_halt_count = 1,
    },
    voice = {
        event_ticks = 5,
        ambient_ticks = 6,
        deadline_ticks = 7,
    },
    asset_warmup = {
        spawn_count = 1,
        poll_count = 9,
        core_poll_count = 3,
        voice_poll_count = 6,
        loaded_assets = 55,
    },
    dodge_counter = {
        native_bridge_full_lua_decisions = 8,
        native_bridge_route_callbacks = 21,
        damage_popup_candidates = 6,
        damage_popup_detected = 4,
        damage_popup_suppressed = 1,
    },
}
root.actions = {
    count = function() return 4 end,
    retired_count = function() return 3 end,
    retired_prune_entries = 2,
}
root.helicopter_service = {
    active = true,
    state = "MOUNTED",
    tick = function(self)
        root.helicopter.tick_count = root.helicopter.tick_count + 1
        return Result.ok(self.state, "tick", "test")
    end,
}
local warmup_actor = { valid = true }
root.asset_warmup_service = {
    actor = warmup_actor,
    ue = {
        is_valid = function(_, object)
            return object.valid == true
                and Result.ok(true, "valid", "test")
                or Result.err("invalid", "invalid", "test")
        end,
        member = function(_, _, name)
            local values = {
                core_requested_count = 10,
                voice_requested_count = 45,
            }
            local value = values[name]
            return value ~= nil
                and Result.ok(value, "member", "test")
                or Result.err("missing", name, "test")
        end,
    },
}
root.schedule_voice_observation = function(_, _, exact_event)
    return Result.ok(true, exact_event and "event" or "ambient", "test")
end
root.schedule_voice_deadline = function()
    return Result.ok(true, "deadline", "test")
end

local probe = PerformanceSnapshot.prepare(environment)
environment.ZoeSupportFireRuntimeV1 = root
root.hooks = HookRegistry.new(root, environment, logger)

local before_processed = 0
local registered = root.hooks:register_hook(
    "test_hook",
    "/Script/Test:Hook",
    function()
        before_processed = before_processed + 1
        return "processed"
    end,
    nil
)
equal(registered.ok, true, "hook registration")
local hook = assert(hooks["/Script/Test:Hook"], "wrapped hook missing")
equal(hook.before(), "processed", "active hook result")
equal(before_processed, 1, "active callback processed")
root.active = false
equal(hook.before(), nil, "stale hook no-op")
root.active = true

local lines = {}
probe:set_deferred_profile({
    module_require_ms = 2,
    runtime_start_ms = 6,
    total_deferred_ms = 8,
})
local installed = probe:install(root, environment, function(line)
    lines[#lines + 1] = line
end)
equal(installed.ok, true, "snapshot install")
equal(#lines, 0, "install remains silent")
equal(commands[PerformanceSnapshot.COMMAND] ~= nil, true, "command installed")

root:schedule_voice_observation(10, true, "event")
root:schedule_voice_observation(10, false, "ambient")
root:schedule_voice_deadline(10, "deadline")
root.helicopter_service:tick()
root.helicopter_service.state = "RETURNING"
root.helicopter_service:tick()
environment.ZSF_NativePerformanceOnUpdateWorkV1(3)
environment.ZSF_NativePerformanceOnUpdateWorkV1(5)

commands[PerformanceSnapshot.COMMAND]()
equal(#lines, 1, "one command emits exactly one line")
local line = lines[1]
contains(line, PerformanceSnapshot.LINE_PREFIX, "snapshot prefix")
contains(line, '"module_require_ms":2', "module require timing")
contains(line, '"runtime_start_ms":6', "runtime start timing")
contains(line, '"total_deferred_ms":8', "total deferred timing")
contains(line, '"module_require_ratio_pct":25', "module require ratio")
contains(line, '"party_scan_count":4', "party scan")
contains(line, '"helicopter_tick_mounted_count":1', "mounted tick")
contains(line, '"helicopter_tick_returning_count":1', "returning tick")
contains(line, '"voice_event_wake_count":1', "event wake")
contains(line, '"voice_ambient_wake_count":1', "ambient wake")
contains(line, '"voice_deadline_wake_count":1', "deadline wake")
contains(line, '"warmup_actor_find_all_count":1', "valid warmup actor count")
contains(line, '"warmup_asset_request_count":55', "warmup requests")
contains(line, '"delayed_action_active_count":4', "active delayed actions")
contains(line, '"delayed_action_retired_count":3', "retired delayed actions")
contains(line, '"global_hook_entry_count":2', "global hook entries")
contains(line, '"global_hook_processed_count":1', "processed hooks")
contains(line, '"native_full_lua_damage_decision_count":8', "Lua decisions")
contains(line, '"native_popup_hook_event_count":6', "popup work")
contains(line, '"native_on_update_work_count":5', "on_update work")

local cleared = root.hooks:clear("test_complete")
equal(cleared.ok, true, "registry clear")
equal(commands[PerformanceSnapshot.COMMAND], nil, "command removed")
equal(environment.RegisterHook, original_register_hook, "RegisterHook restored")
equal(
    environment.ZSF_NativePerformanceOnUpdateWorkV1,
    nil,
    "native counter callback restored"
)

print("PERFORMANCE_SNAPSHOT_TEST PASS")
