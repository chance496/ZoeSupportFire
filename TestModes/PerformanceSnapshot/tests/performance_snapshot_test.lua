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

local function positive_number_field(text, name, label)
    local value = tostring(text):match(
        '"' .. name .. '":([%d%.%-]+)'
    )
    value = tonumber(value)
    if value == nil or value <= 0 then
        error(string.format(
            "%s: expected positive %s, got %s",
            label,
            name,
            tostring(value)
        ))
    end
end

local hooks = {}
local commands = {}
local keybinds = {}
local original_register_hook
local environment = {}
local fake_clock = 0
environment.__ZSFPerformanceSnapshotClock = function()
    fake_clock = fake_clock + 0.001
    return fake_clock
end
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
environment.Key = {
    F8 = "F8",
    F7 = "F7",
}
environment.IsKeyBindRegistered = function(key, ...)
    equal(select('#', ...), 0, "collision check must include bare key owners")
    return keybinds[key] ~= nil
end
environment.RegisterKeyBind = function(key, handler)
    keybinds[key] = handler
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
local machinegun_component = { name = "mounted_machinegun" }
local shootbullet_calls = 0
local machinegun_input_original_calls = 0
local ue = {
    method = function(_, object, method_name)
        if method_name == "ShootBullet" then
            shootbullet_calls = shootbullet_calls + 1
            return Result.ok(object, "shootbullet", "test")
        end
        return Result.ok(true, method_name, "test")
    end,
}
root.helicopter_service = {
    active = true,
    mounted_machinegun_component = machinegun_component,
    state = "MOUNTED",
    ue = ue,
    tick = function(self)
        root.helicopter.tick_count = root.helicopter.tick_count + 1
        return Result.ok(self.state, "tick", "test")
    end,
    is_native_ride_active = function()
        return true
    end,
    rider_marker_state = function()
        return true
    end,
    is_zoe_available_for_session = function()
        return true
    end,
    enforce_mounted_ai_action_component_tick = function()
        return true
    end,
    sync_mounted_pawn_heading = function()
        return true
    end,
    mounted_map_heading = function()
        return 90
    end,
    observe_mounted_control_ownership = function()
        return true
    end,
    try_prepare_mounted_combat_context = function()
        return true
    end,
    cache_mounted_combat_context = function()
        return true
    end,
    refresh_mounted_player_shoot_blocks = function()
        return true
    end,
    refresh_mounted_zoe_shoot_block = function()
        return true
    end,
    ensure_mounted_machinegun_component = function()
        return true
    end,
    primary_interact_keys = function()
        return { "F" }
    end,
    primary_interact_input_state = function(self)
        self:primary_interact_keys()
        return false, 0
    end,
    update_mounted_interact_adapter = function(self)
        self:primary_interact_input_state()
        return false
    end,
    clear_mounted_interact_disable_flags = function()
        return true
    end,
    ensure_ride_interact_enabled = function()
        return true
    end,
    observe_native_ride_target_override = function()
        return true
    end,
    emit_mounted_interact_census = function()
        return true
    end,
    update_mounted_machinegun_input = function()
        return true
    end,
    refresh_mounted_machinegun_fire_mapping = function()
        return true
    end,
    mounted_machinegun_fire_input_down = function()
        machinegun_input_original_calls =
            machinegun_input_original_calls + 1
        return false
    end,
    trace_machinegun_aim_point = function()
        return { X = 1, Y = 2, Z = 3 }, "test_trace"
    end,
    update_mounted_machinegun_aim = function(self)
        return self:trace_machinegun_aim_point({}) ~= nil
    end,
    run_mounted_machinegun_fire_step = function(self)
        return self.ue:method(
            self.mounted_machinegun_component,
            "ShootBullet",
            nil
        ).ok
    end,
    run_mounted_machinegun_due_steps = function(self)
        self:update_mounted_machinegun_aim()
        return self:run_mounted_machinegun_fire_step()
    end,
    spawn_bonus_rocket = function()
        return Result.ok(true, "rocket_spawned", "test")
    end,
    process_pending_machinegun_shots = function(self)
        return self:spawn_bonus_rocket({})
    end,
}
local inherited_tick = root.helicopter_service.tick
root.helicopter_service.tick = nil
setmetatable(root.helicopter_service, {
    __index = { tick = inherited_tick },
})
local original_service_methods = {}
for _, method_name in ipairs({
    "tick",
    "is_native_ride_active",
    "rider_marker_state",
    "is_zoe_available_for_session",
    "enforce_mounted_ai_action_component_tick",
    "sync_mounted_pawn_heading",
    "mounted_map_heading",
    "observe_mounted_control_ownership",
    "try_prepare_mounted_combat_context",
    "cache_mounted_combat_context",
    "refresh_mounted_player_shoot_blocks",
    "refresh_mounted_zoe_shoot_block",
    "ensure_mounted_machinegun_component",
    "update_mounted_interact_adapter",
    "primary_interact_input_state",
    "primary_interact_keys",
    "clear_mounted_interact_disable_flags",
    "ensure_ride_interact_enabled",
    "observe_native_ride_target_override",
    "emit_mounted_interact_census",
    "update_mounted_machinegun_input",
    "refresh_mounted_machinegun_fire_mapping",
    "mounted_machinegun_fire_input_down",
    "trace_machinegun_aim_point",
    "update_mounted_machinegun_aim",
    "run_mounted_machinegun_due_steps",
    "spawn_bonus_rocket",
    "process_pending_machinegun_shots",
}) do
    original_service_methods[method_name] = root.helicopter_service[method_name]
end
local original_ue_method = ue.method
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
equal(type(keybinds.F8), "function", "F8 snapshot keybind installed")
equal(type(keybinds.F7), "function", "F7 fire keybind installed")
equal(root.performance_diagnostics_enabled, false,
    "shipping-parity profile disables diagnostic gates only")

root:schedule_voice_observation(10, true, "event")
root:schedule_voice_observation(10, false, "ambient")
root:schedule_voice_deadline(10, "deadline")
root.helicopter_service:tick()
root.helicopter_service:is_native_ride_active()
root.helicopter_service:rider_marker_state()
root.helicopter_service:is_zoe_available_for_session(true)
root.helicopter_service:enforce_mounted_ai_action_component_tick("test")
root.helicopter_service:sync_mounted_pawn_heading(1)
root.helicopter_service:mounted_map_heading(nil)
root.helicopter_service:observe_mounted_control_ownership("test", false)
root.helicopter_service:try_prepare_mounted_combat_context(1)
root.helicopter_service:cache_mounted_combat_context(nil, 1, true)
root.helicopter_service:refresh_mounted_player_shoot_blocks("test")
root.helicopter_service:refresh_mounted_zoe_shoot_block("test")
root.helicopter_service:ensure_mounted_machinegun_component()
root.helicopter_service:update_mounted_interact_adapter(1)
root.helicopter_service:clear_mounted_interact_disable_flags("test")
root.helicopter_service:ensure_ride_interact_enabled()
root.helicopter_service:observe_native_ride_target_override(nil, true)
root.helicopter_service:emit_mounted_interact_census()
root.helicopter_service:update_mounted_machinegun_input(1)
root.helicopter_service:refresh_mounted_machinegun_fire_mapping(1, false)
root.helicopter_service:mounted_machinegun_fire_input_down()
root.helicopter_service:run_mounted_machinegun_due_steps()
root.helicopter_service:process_pending_machinegun_shots()
ue:method({ name = "unrelated_weapon" }, "ShootBullet", nil)
root.helicopter_service.state = "RETURNING"
root.helicopter_service:tick()
root.helicopter_service:emit_mounted_interact_census()
environment.ZSF_NativePerformanceOnUpdateWorkV1(3)
environment.ZSF_NativePerformanceOnUpdateWorkV1(5)

commands[PerformanceSnapshot.COMMAND]()
equal(#lines, 1, "one command emits exactly one line")
local line = lines[1]
contains(line, '"snapshot_keybind_installed":true', "snapshot binding readiness reported")
contains(line, '"machinegun_test_keybind_installed":true', "fire binding readiness reported")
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
contains(line, '"snapshot_serial":1', "snapshot serial")
contains(line, '"profile_semantics":"shipping_parity"',
    "shipping-parity semantics")
contains(line, '"diagnostic_gates_enabled":false',
    "diagnostic gates are explicitly disabled")
contains(line, '"machinegun_test_fire_activation_count":0',
    "synthetic fire starts inactive")
contains(line, '"machinegun_test_fire_active":false',
    "synthetic fire is inactive before F7")
contains(line, '"timing_clock_supported":true', "timing clock")
contains(
    line,
    '"timing_mounted_interact_adapter_mounted_calls":1',
    "mounted interact adapter calls"
)
contains(
    line,
    '"timing_mounted_interact_mapping_mounted_calls":1',
    "mounted interact mapping calls"
)
contains(
    line,
    '"timing_mounted_heading_sync_mounted_calls":1',
    "mounted heading sync calls"
)
contains(
    line,
    '"timing_mounted_heading_source_mounted_calls":1',
    "mounted heading source calls"
)
contains(
    line,
    '"timing_mounted_combat_context_cache_mounted_calls":1',
    "mounted combat cache calls"
)
contains(
    line,
    '"timing_machinegun_mapping_refresh_mounted_calls":1',
    "machinegun mapping refresh calls"
)
contains(
    line,
    '"timing_machinegun_input_state_mounted_calls":1',
    "machinegun key state calls"
)
contains(
    line,
    '"timing_machinegun_fire_loop_20ms_mounted_calls":1',
    "20 ms loop mounted calls"
)
contains(
    line,
    '"timing_machinegun_aim_update_mounted_calls":1',
    "aim update mounted calls"
)
contains(
    line,
    '"timing_machinegun_aim_trace_mounted_calls":1',
    "aim trace mounted calls"
)
contains(
    line,
    '"timing_shootbullet_dispatch_mounted_calls":1',
    "mounted ShootBullet dispatch calls"
)
contains(
    line,
    '"timing_bonus_rocket_processing_mounted_calls":1',
    "bonus rocket processing calls"
)
contains(
    line,
    '"timing_bonus_rocket_spawn_mounted_calls":1',
    "bonus rocket spawn calls"
)
contains(
    line,
    '"timing_mounted_interact_census_mounted_calls":1',
    "mounted census calls"
)
contains(
    line,
    '"timing_mounted_interact_census_returning_calls":1',
    "returning census calls"
)
positive_number_field(
    line,
    "timing_machinegun_fire_loop_20ms_total_ms",
    "20 ms loop timing"
)
positive_number_field(
    line,
    "timing_shootbullet_dispatch_total_ms",
    "ShootBullet dispatch timing"
)
equal(shootbullet_calls, 2, "profile does not block ShootBullet dispatches")

probe.next_auto_emit_at = fake_clock
environment.ZSF_NativePerformanceOnUpdateWorkV1(6)
equal(#lines, 2, "due automatic snapshot emits one line")
contains(lines[2], '"snapshot_serial":2', "automatic snapshot serial")

root.helicopter_service.state = "MOUNTED"
local input_calls_before_test = machinegun_input_original_calls
equal(
    root.helicopter_service:mounted_machinegun_fire_input_down(),
    false,
    "real input is false before F7"
)
equal(
    machinegun_input_original_calls,
    input_calls_before_test + 1,
    "pre-F7 input delegates to the original method"
)

local original_calls_after_precheck = machinegun_input_original_calls
equal(keybinds.F7(), true, "F7 handler accepts one test hold")
local first_deadline = probe.machinegun_test_fire_until
equal(type(first_deadline), "number", "F7 installs a numeric deadline")
equal(probe.machinegun_test_fire_activation_count, 1,
    "F7 records one activation")
equal(
    root.helicopter_service:mounted_machinegun_fire_input_down(),
    true,
    "F7 forces input true during the hold"
)
equal(
    machinegun_input_original_calls,
    original_calls_after_precheck,
    "synthetic input bypasses the original method"
)

equal(keybinds.F7(), true, "repeated F7 remains a handled keybind")
equal(probe.machinegun_test_fire_until, first_deadline,
    "repeated F7 does not extend an active deadline")
equal(probe.machinegun_test_fire_activation_count, 1,
    "repeated F7 does not count a second activation")

fake_clock = first_deadline - 0.002
equal(
    root.helicopter_service:mounted_machinegun_fire_input_down(),
    true,
    "synthetic input stays true immediately before 1.2 seconds"
)
equal(
    machinegun_input_original_calls,
    original_calls_after_precheck,
    "pre-expiry input still bypasses the original method"
)

fake_clock = first_deadline - 0.001
equal(
    root.helicopter_service:mounted_machinegun_fire_input_down(),
    false,
    "synthetic input expires at 1.2 seconds"
)
equal(probe.machinegun_test_fire_until, nil,
    "expired synthetic deadline is cleared")
equal(
    machinegun_input_original_calls,
    original_calls_after_precheck + 1,
    "expired input delegates back to the original method"
)

local stale_fire_handler = keybinds.F7
equal(stale_fire_handler(), true, "F7 can arm a later independent hold")
equal(type(probe.machinegun_test_fire_until), "number",
    "second independent hold is active before cleanup")
local activations_before_cleanup =
    probe.machinegun_test_fire_activation_count

local cleared = root.hooks:clear("test_complete")
equal(cleared.ok, true, "registry clear")
equal(commands[PerformanceSnapshot.COMMAND], nil, "command removed")
equal(environment.RegisterHook, original_register_hook, "RegisterHook restored")
for method_name, original in pairs(original_service_methods) do
    equal(
        root.helicopter_service[method_name],
        original,
        method_name .. " restored"
    )
end
equal(ue.method, original_ue_method, "UE method restored")
equal(rawget(root.helicopter_service, "tick"), nil, "inherited tick raw slot restored")
equal(rawget(root, "performance_diagnostics_enabled"), nil,
    "diagnostic gate override restored")
equal(probe.machinegun_test_fire_until, nil,
    "cleanup clears an active synthetic deadline")
equal(stale_fire_handler(), true,
    "stale F7 callback remains a harmless handled keybind")
equal(probe.machinegun_test_fire_until, nil,
    "stale F7 callback cannot rearm after cleanup")
equal(
    probe.machinegun_test_fire_activation_count,
    activations_before_cleanup,
    "stale F7 callback cannot increment activation count"
)
local restored_input_calls = machinegun_input_original_calls
equal(
    root.helicopter_service:mounted_machinegun_fire_input_down(),
    false,
    "cleanup restores the real input method"
)
equal(
    machinegun_input_original_calls,
    restored_input_calls + 1,
    "restored real input method receives calls after cleanup"
)
equal(
    environment.ZSF_NativePerformanceOnUpdateWorkV1,
    nil,
    "native counter callback restored"
)

-- Reloads cannot unregister old UE4SS key handlers. Do not stack another
-- callback or overwrite another mod when a key is occupied or uncertain.
local retained_snapshot, retained_fire = keybinds.F8, keybinds.F7
local checks = {
    { label = "occupied", check = function() return true end },
    { label = "unknown", check = function() return nil end },
    { label = "throwing", check = function() error("lookup unavailable") end },
    { label = "missing", check = false },
}
for _, case in ipairs(checks) do
    environment.IsKeyBindRegistered = case.check
    local retry = PerformanceSnapshot.prepare(environment)
    root.hooks = HookRegistry.new(root, environment, logger)
    equal(retry:install(root, environment, function() end).ok, true,
        case.label .. " optional binding does not prevent profile install")
    equal(retry.keybind_installed, false, case.label .. " snapshot not registered")
    equal(retry.machinegun_test_keybind_installed, false,
        case.label .. " fire not registered")
    equal(keybinds.F8, retained_snapshot, case.label .. " F8 owner preserved")
    equal(keybinds.F7, retained_fire, case.label .. " F7 owner preserved")
    equal(root.hooks:clear("collision_test_done").ok, true, case.label .. " cleanup")
end

print("PERFORMANCE_SNAPSHOT_TEST PASS")
