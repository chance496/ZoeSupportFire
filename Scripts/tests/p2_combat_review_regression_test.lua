package.path = "./?.lua;./?/init.lua;" .. package.path

local DodgeCounter = require("zsf.combat.dodge_counter")
local Bootstrap = require("zsf.bootstrap")
local CombatObserver = require("zsf.combat.observer")
local MissileSalvo = require("zsf.combat.missile_salvo")
local Mock = require("tests.mock_ue4ss")
local NativeTargetObserver = require("zsf.combat.native_target_observer")
local Result = require("zsf.result")
local UE = require("zsf.ue")

local function equal(actual, expected, label)
    assert(actual == expected, label .. ": expected=" .. tostring(expected)
        .. " actual=" .. tostring(actual))
end

local function wrapped(value)
    return { get = function() return value end }
end

-- Lua file handles are real userdata. Temporarily give each handle the same
-- getter surface as UE4SS RemoteUnrealParam, then restore and close every
-- handle even if an assertion fails.
local userdata_handles = {}
local function userdata_wrapped(value)
    local handle = assert(io.tmpfile())
    userdata_handles[#userdata_handles + 1] = {
        handle = handle, metatable = debug.getmetatable(handle),
    }
    debug.setmetatable(handle, { __index = {
        type = function() return "RemoteUnrealParam" end,
        get = function() return value end,
    } })
    equal(type(handle), "userdata", "engine parameter fixture is userdata")
    return handle
end

local logs = {}
local logger = { emit = function(_, _, event, fields)
    logs[event] = fields
end }

-- Exercise the branch that only exists when the real melee asset has loaded.
-- A syntax check does not detect a missing helper hidden by the outer pcall.
local wrappers_ok, wrappers_failure = pcall(function()
for _, wrap in ipairs({ function(value) return value end, wrapped, userdata_wrapped }) do
    local current_name = "AnimMontage /Mock/AM_NPC_Female_Melee"
    local known, mesh, anim = {}, {}, {}
    local current = { GetFullName = function() return current_name end }
    local stopped = 0
    local is_playing = true
    local ue = {
        static_find = function() return Result.ok(known) end,
        is_valid = function(_, value)
            return value == known and Result.ok(true)
                or Result.err("object_invalid")
        end,
        method_object = function(_, _, name)
            if name == "GetMainMesh" then return Result.ok(mesh) end
            if name == "GetAnimInstance" then return Result.ok(anim) end
            if name == "GetCurrentActiveMontage" then return Result.ok(current) end
            error("unexpected object method " .. name)
        end,
        method = function(_, _, name)
            if name == "Montage_IsPlaying" then return Result.ok(wrap(is_playing)) end
            if name == "Montage_Stop" then
                stopped = stopped + 1
                return Result.ok(true)
            end
            error("unexpected method " .. name)
        end,
    }
    local observer = setmetatable({
        ue = ue, logger = logger,
        root = { actor_generation = 1, combat = {} },
    }, NativeTargetObserver)
    observer:suppress_melee_montage({}, true)
    assert(stopped >= 2, "loaded melee assets and current melee both stopped")
    equal(observer.montage_class_counts[current_name], 1,
        "loaded asset did not abort later suppression layers")
    is_playing = false
    current_name = "AnimMontage /Mock/AM_NPC_Female_Idle"
    local stopped_before = stopped
    observer:suppress_melee_montage({}, true)
    equal(stopped, stopped_before, "wrapped false does not stop an idle montage")
    current_name = "AnimMontage /Mock/AM_NPC_Female_Hit"
    observer.last_observed_montage = current_name
    observer.same_montage_ticks = 13
    observer:suppress_melee_montage({}, true)
    equal(observer.root.combat.stuck_hit_stops, 1,
        "stuck hit recovery still executes after loaded asset lookup")

    for _, flag in ipairs({ true, false }) do
    for _, lease in ipairs({ "none", "helicopter", "salvo" }) do
        local original_flag = wrap(flag)
        local reaction = { IsIgnoreDamageRolling = original_flag }
        local controller = {}
        local actor = { GetController = function() return wrap(controller) end }
        local root = {}
        if lease == "helicopter" then
            root.helicopter_service = { mounted_damage_reaction_lease = {} }
        elseif lease == "salvo" then
            root.missile_salvo_service = { protection = {} }
        end
        local dodge = setmetatable({
            root = root, logger = logger,
            ue = {
                static_find = function() return Result.ok({}) end,
                method_object = function(_, actual)
                    equal(actual, controller, "controller unwrapped")
                    return Result.ok(reaction)
                end,
            },
        }, DodgeCounter)
        dodge:repair_orphaned_rolling_flag(actor)
        equal(logs.dodge_rolling_flag_probe.flag, tostring(flag), "flag was read")
        equal(logs.dodge_rolling_flag_probe.repaired, false,
            "probe has no ownership evidence and cannot repair")
        equal(reaction.IsIgnoreDamageRolling, original_flag,
            "wrapped flag is preserved without a write")
    end
    end
end
end)
for _, saved in ipairs(userdata_handles) do
    debug.setmetatable(saved.handle, saved.metatable)
    assert(saved.handle:close())
end
assert(wrappers_ok, wrappers_failure)

-- The same service instance survives map cleanup while hooks do not.
local registrations = 0
local hooks = { register_hook = function()
    registrations = registrations + 1
    return Result.ok(true)
end }
local salvo = MissileSalvo.new({ actor_generation = 1 }, {
    static_find = function() return Result.ok({}) end,
}, logger, function() return 1 end, hooks)
for cycle = 1, 2 do
    assert(salvo:start().ok, "salvo starts")
    salvo:ensure_sound_hooks()
    salvo:ensure_projectile_damage_hook()
    equal(registrations, cycle * 2, "both hooks registered on each world entry")
    salvo:ensure_sound_hooks()
    salvo:ensure_projectile_damage_hook()
    equal(registrations, cycle * 2, "warmup does not duplicate registered hooks")
    assert(salvo:clear("map_transition", { discard_uobjects = true }).ok)
end

-- If the caller has real party identity evidence, all native combat entry
-- points must preserve it instead of replacing it with Zoe's self address.
do
    local function actor(address)
        return { IsValid = function() return true end,
            GetAddress = function() return address end }
    end
    local ue = UE.new({})
    local root = { runtime_generation = 1, actor_generation = 1,
        deployment_serial = 1 }
    local context = { trainer = actor(101), zoe_actor = actor(102),
        active_party_pal_address = "103" }
    local target = actor(103)
    local quiet = { emit = function() end, is_enabled = function() return false end }
    local observer = CombatObserver.new(root, ue, quiet)
    root.combat_observer = observer
    observer.started = true
    local accepted = observer:accept_native_target(target, "review", context)
    equal(accepted.value.accepted, false, "native party target rejected")
    equal(accepted.value.reason, "PARTY_MEMBER", "actual party identity retained")
    observer.native_candidate = { target = target, target_address = "103",
        actor_generation = 1, runtime_generation = 1, deployment_serial = 1 }
    equal(observer:validate_cached_native_target(context).value, false,
        "cached party target rejected")
    equal(root.combat.verdict_reason, "PARTY_MEMBER", "cached party identity retained")
    local missile = MissileSalvo.new(root, ue, quiet)
    equal(missile:ghost_safety_allows(context, target, "103"), false,
        "ghost retry keeps party protection")
    local dodge = setmetatable({ root = root, ue = ue,
        combat = { last_context = context } }, DodgeCounter)
    local built = dodge:build_safety_context("review_party_identity")
    equal(built.value.active_party_pal_address, "103", "counter keeps party identity")
    context.active_party_pal_address = nil
    built = dodge:build_safety_context("review_no_party_identity")
    equal(built.value.active_party_pal_address, nil,
        "unavailable party identity is not invented from Zoe")
end

-- Quarantine is a two-phase retirement: the service drops raw references,
-- then the runtime advances the actor lifetime and cancels stale timers.
-- Verify that central path before treating the local empty tables as a leak.
do
    local api = Mock.new()
    local started = Bootstrap.start({ api = api, environment = {},
        sink = function() end })
    assert(started.ok, "quarantine fixture startup")
    local root = started.value
    local callbacks, keys, weak = {}, {}, setmetatable({}, { __mode = "v" })
    local fired = 0
    do
        local record = { action_id = 901, actor = {}, pending_grenade_keys = {} }
        local flight = { action_id = 901, address = "projectile", actor = {} }
        weak[1], weak[2] = record, flight
        root.dodge_counter_service.record = record
        root.dodge_counter_service.pending_grenade_keys.spawn = record
        root.dodge_counter_service.grenade_flights.projectile = flight
        for _, suffix in ipairs({ "spawn", "impact", "fuse" }) do
            local key = "review_grenade:" .. suffix
            keys[#keys + 1] = key
            assert(root.actions:schedule(key, 1000,
                root:make_actor_token(root:next_action_id()), function()
                    fired = fired + 1
                    return record, flight
                end).ok)
            callbacks[#callbacks + 1] = root.actions.entries[key].callback
        end
    end
    root.zoe.context_quarantine_id = root.zoe.context_quarantine_id + 1
    assert(root:quarantine_party_context("review_unknown_probe").ok)
    for _, key in ipairs(keys) do
        equal(root.actions.entries[key], nil, "quarantine cancels grenade timer")
    end
    for _, callback in ipairs(callbacks) do callback() end
    equal(fired, 0, "late grenade callbacks cannot execute after quarantine")
    collectgarbage("collect")
    collectgarbage("collect")
    equal(weak[1], nil, "quarantine releases the captured roll record")
    equal(weak[2], nil, "quarantine releases the captured projectile record")
    assert(root:teardown("review_quarantine_complete").ok)
end

print("PASS p2_combat_review_regression_test userdata_parameters=true wrapped_false=true loaded_melee=true reaction_probe_read_only=true hooks_reentry=true party_identity=true quarantine_release=true")
