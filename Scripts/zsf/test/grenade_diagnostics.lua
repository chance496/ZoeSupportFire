local Result = require("zsf.result")

local GrenadeDiagnostics = {}

local BEGIN_PLAY_HOOK = {
    key = "p2_dodge_counter_grenade_begin_play",
    path = "/Game/Mods/ZoeSupportFire/Weapons/ZoePinkFragGrenade/Blueprints/"
        .. "BP_ZoePinkFragGrenade_NPC.BP_ZoePinkFragGrenade_NPC_C:"
        .. "ReceiveBeginPlay",
}
local FUSE_HOOK = {
    key = "p2_dodge_counter_grenade_fuse",
    path = "/Game/Mods/ZoeSupportFire/Weapons/ZoePinkFragGrenade/Blueprints/"
        .. "BP_ZoePinkFragGrenade_NPC.BP_ZoePinkFragGrenade_NPC_C:"
        .. "GetExplosionClass",
}
local DAMAGE_CHECK_KEY_PREFIX =
    "p2_dodge_counter_grenade_damage_check:"
local LIFECYCLE_CHECK_KEY_PREFIX =
    "p2_dodge_counter_grenade_lifecycle_check:"
local DAMAGE_CHECK_MS = 100
local LIFECYCLE_CHECK_MS = 150

local function unwrap_hook_uobject(service, value, operation)
    local unwrapped = service.ue:unwrap_once(value)
    if unwrapped.ok and service.ue:is_valid(unwrapped.value).ok then
        return Result.ok(unwrapped.value, "wrapped_uobject", operation)
    end
    if service.ue:is_valid(value).ok then
        return Result.ok(value, "direct_uobject", operation)
    end
    return Result.err(
        "hook_uobject_unavailable",
        unwrapped.message or unwrapped.code,
        operation
    )
end

local function observe(service, kind, context_param)
    local projectile = unwrap_hook_uobject(
        service,
        context_param,
        "dodge_grenade_" .. string.lower(kind) .. "_context"
    )
    if not projectile.ok then
        service.logger:result(
            "WARN",
            "dodge_grenade_blueprint_event_unresolved",
            projectile,
            { blueprint_event = kind }
        )
        return nil
    end
    local address = service:stable_address(
        projectile.value,
        "dodge_grenade_" .. string.lower(kind) .. "_address"
    )
    if not address.ok then
        service.logger:result(
            "WARN",
            "dodge_grenade_blueprint_event_unresolved",
            address,
            { blueprint_event = kind }
        )
        return nil
    end

    local events = service.grenade_blueprint_events[address.value]
    if type(events) ~= "table" then
        events = {}
        service.grenade_blueprint_events[address.value] = events
    end
    local flight = service.grenade_flights[address.value]
    local state = service.root.dodge_counter
    local first_observation = false
    if kind == "BEGIN_PLAY" and events.begin_play ~= true then
        events.begin_play = true
        first_observation = true
        state.grenade_begin_plays = state.grenade_begin_plays + 1
        if type(flight) == "table" then
            flight.begin_play_observed = true
        end
    elseif kind == "FUSE" and events.fuse ~= true then
        events.fuse = true
        first_observation = true
        state.grenade_fuses_observed = state.grenade_fuses_observed + 1
        if type(flight) == "table" then
            flight.fuse_observed = true
        end
    end
    service.logger:emit("INFO", "dodge_grenade_blueprint_event_observed", {
        action_id = type(flight) == "table" and flight.action_id or "unclaimed",
        blueprint_event = kind,
        first_observation = first_observation,
        grenade_address = address.value,
        correlated_launch = type(flight) == "table",
    })
    return nil
end

function GrenadeDiagnostics:install(service)
    if service.grenade_begin_play_hook_active == true
        and service.grenade_fuse_hook_active == true
    then
        return Result.ok(
            false,
            "dodge_grenade_observers_already_installed",
            "dodge_grenade_observers"
        )
    end
    if service.bullet_class == nil
        or not service.ue:is_valid(service.bullet_class).ok
    then
        return Result.err(
            "dodge_grenade_class_not_loaded",
            "grenade observers require the world-safe projectile class",
            "dodge_grenade_observers"
        )
    end

    local begin_play = service.grenade_begin_play_hook_active == true
        and Result.ok(false, "begin_play_observer_already_installed",
            "dodge_grenade_observers")
        or service.hooks:register_hook(
            BEGIN_PLAY_HOOK.key,
            BEGIN_PLAY_HOOK.path,
            nil,
            function(context_param)
                return observe(service, "BEGIN_PLAY", context_param)
            end
        )
    service.grenade_begin_play_hook_active = begin_play.ok == true
    if not begin_play.ok then
        service.logger:result(
            "WARN",
            "dodge_grenade_begin_play_observer_failed",
            begin_play,
            { gameplay_continues = true, test_profile = true }
        )
    end

    local fuse = service.grenade_fuse_hook_active == true
        and Result.ok(false, "fuse_observer_already_installed",
            "dodge_grenade_observers")
        or service.hooks:register_hook(
            FUSE_HOOK.key,
            FUSE_HOOK.path,
            nil,
            function(context_param)
                return observe(service, "FUSE", context_param)
            end
        )
    service.grenade_fuse_hook_active = fuse.ok == true
    if not fuse.ok then
        service.logger:result(
            "WARN",
            "dodge_grenade_fuse_observer_failed",
            fuse,
            { gameplay_continues = true, test_profile = true }
        )
    end
    return Result.ok(
        service.grenade_begin_play_hook_active
            or service.grenade_fuse_hook_active,
        "dodge_grenade_observers_installed",
        "dodge_grenade_observers",
        { begin_play = begin_play, fuse = fuse, test_profile = true }
    )
end

local function verify_damage(service, flight)
    if service.grenade_flights[flight.address] ~= flight then
        return Result.ok(false, "stale_grenade_damage_check_noop",
            "dodge_grenade_damage_check")
    end
    local target_valid = flight.target ~= nil
        and service.ue:is_valid(flight.target).ok
    local target_address = target_valid and service:stable_address(
        flight.target,
        "dodge_grenade_damage_target_address"
    ) or Result.err("target_invalid", "target is invalid",
        "dodge_grenade_damage_target_address")
    local hp_after = target_address.ok
        and target_address.value == tostring(flight.target_address)
        and service:read_actor_hp(
            flight.target,
            "dodge_grenade_target_hp_after_explosion"
        ) or target_address
    local hp_before = flight.target_hp_before_explosion
        or flight.target_hp_before
    local verified = hp_after.ok
        and type(hp_before) == "number"
        and hp_after.value < hp_before
    if verified and flight.damage_verified ~= true then
        flight.damage_verified = true
        service.root.dodge_counter.grenade_damage_verified =
            service.root.dodge_counter.grenade_damage_verified + 1
    end
    return Result.ok(
        verified,
        verified and "grenade_target_damage_verified"
            or "grenade_target_damage_unverified",
        "dodge_grenade_damage_check"
    )
end

local function verify_lifecycle(service, record, flight, attempt)
    if service.grenade_flights[flight.address] ~= flight then
        return Result.ok(
            false,
            "stale_grenade_lifecycle_check_noop",
            "dodge_grenade_lifecycle_check"
        )
    end
    local events = service.grenade_blueprint_events[flight.address] or {}
    flight.fuse_observed = flight.fuse_observed == true
        or events.fuse == true
    -- K2_DestroyActor is an ownership boundary. This test deliberately checks
    -- only the recorded retirement operations and never dereferences the
    -- destroyed projectile UObject.
    local retirement = flight.retirement or {}
    local verified = flight.detonated == true
        and (flight.detonation_trigger == "PREDICTED_IMPACT"
            or flight.detonation_trigger == "SAFETY_FUSE"
            or flight.detonation_trigger == "PROXIMITY"
            or flight.detonation_trigger == "COLLISION")
        and flight.visual_identity_verified == true
        and flight.visibility_verified == true
        and flight.direction_verified == true
        and flight.retirement_dispatched == true
        and retirement.collision_disabled == true
        and retirement.destroy_requested == true
        and retirement.hidden_requested == true
        and retirement.movement_deactivated == true
        and retirement.movement_stopped == true
        and flight.projectile_reference_released == true
    local state = service.root.dodge_counter
    if verified then
        state.grenade_lifecycle_verified =
            state.grenade_lifecycle_verified + 1
        service.logger:emit("INFO", "dodge_grenade_completed", {
            action_id = record.action_id,
            attempt = attempt,
            blueprint_fuse_observed = events.fuse == true,
            grenade_address = flight.address,
            scheduled_detonation_dispatched = flight.detonated == true,
            detonation_trigger = flight.detonation_trigger or "none",
            direction_verified = flight.direction_verified == true,
            target_damage_verified = flight.damage_verified == true,
            visual_identity_verified = flight.visual_identity_verified == true,
            visibility_verified = flight.visibility_verified == true,
            observed_after_ms = LIFECYCLE_CHECK_MS,
            post_destroy_object_dereferenced = false,
            test_profile = true,
        })
    else
        state.grenade_failures = state.grenade_failures + 1
        state.last_reason = "DODGE_GRENADE_LIFECYCLE_UNVERIFIED"
        service.logger:emit("WARN", "dodge_grenade_completion_failed", {
            action_id = record.action_id,
            attempt = attempt,
            blueprint_fuse_observed = events.fuse == true,
            fuse_observer_active = service.grenade_fuse_hook_active == true,
            grenade_address = flight.address,
            observed_after_ms = LIFECYCLE_CHECK_MS,
            projectile_reference_released =
                flight.projectile_reference_released == true,
            scheduled_detonation_dispatched = flight.detonated == true,
            test_profile = true,
        })
    end
    service.grenade_flights[flight.address] = nil
    service.grenade_blueprint_events[flight.address] = nil
    return Result.ok(
        verified,
        verified and "dodge_grenade_lifecycle_verified"
            or "dodge_grenade_lifecycle_unverified",
        "dodge_grenade_lifecycle_check"
    )
end

function GrenadeDiagnostics:schedule_post_detonation(
    service,
    record,
    flight,
    attempt
)
    local action_id = tostring(record.action_id)
    local token = {
        action_id = record.action_id,
        actor_generation = record.token.actor_generation,
        deployment_serial = record.token.deployment_serial,
        runtime_generation = record.token.runtime_generation,
    }
    local damage = service.actions:schedule(
        DAMAGE_CHECK_KEY_PREFIX .. action_id,
        DAMAGE_CHECK_MS,
        token,
        function()
            return verify_damage(service, flight)
        end
    )
    local lifecycle = service.actions:schedule(
        LIFECYCLE_CHECK_KEY_PREFIX .. action_id,
        LIFECYCLE_CHECK_MS,
        token,
        function()
            return verify_lifecycle(service, record, flight, attempt)
        end
    )
    return Result.combine(
        "dodge_grenade_post_detonation_schedule",
        { damage, lifecycle }
    )
end

function GrenadeDiagnostics:cancel_actions(service, action_id, reason)
    return Result.combine("dodge_grenade_diagnostic_cancel", {
        service.actions:cancel(
            LIFECYCLE_CHECK_KEY_PREFIX .. tostring(action_id),
            reason
        ),
        service.actions:cancel(
            DAMAGE_CHECK_KEY_PREFIX .. tostring(action_id),
            reason
        ),
    })
end

function GrenadeDiagnostics:clear(service, reason)
    return Result.combine("dodge_grenade_diagnostics_clear", {
        service.hooks:unregister(BEGIN_PLAY_HOOK.key, reason),
        service.hooks:unregister(FUSE_HOOK.key, reason),
    })
end

GrenadeDiagnostics.DAMAGE_CHECK_MS = DAMAGE_CHECK_MS
GrenadeDiagnostics.LIFECYCLE_CHECK_MS = LIFECYCLE_CHECK_MS

return GrenadeDiagnostics
