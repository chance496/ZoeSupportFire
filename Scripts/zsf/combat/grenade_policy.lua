local GrenadePolicy = {}

GrenadePolicy.WEAPONS = {
    ASSAULT_RIFLE = "ASSAULT_RIFLE",
    GRENADE = "GRENADE",
    NONE = "NONE",
    SHOTGUN = "SHOTGUN",
    SNIPER_RIFLE = "SNIPER_RIFLE",
}

GrenadePolicy.DECISIONS = {
    BLOCKED = "BLOCKED",
    KEEP = "KEEP",
    SELECT = "SELECT",
    WAIT_COOLDOWN = "WAIT_COOLDOWN",
    WAIT_DWELL = "WAIT_DWELL",
}

GrenadePolicy.SAFETY_CATEGORY = "EXPLOSIVE_THROWN"
GrenadePolicy.EXACT_IDENTITY = "EPalWeaponType::ThrowObject(1)"
GrenadePolicy.DEFAULTS = {
    entry_min_range_m = 13.0,
    entry_max_range_m = 27.0,
    exit_min_range_m = 12.0,
    exit_max_range_m = 28.0,
    minimum_self_distance_m = 9.0,
    minimum_dwell_samples = 2,
    post_switch_cooldown_samples = 3,
}

local W = GrenadePolicy.WEAPONS
local D = GrenadePolicy.DECISIONS

local function copy_state(previous)
    local source = previous or {}
    return {
        candidate = source.candidate,
        candidate_samples = source.candidate_samples or 0,
        cooldown_samples = source.cooldown_samples or 0,
        target_signature = source.target_signature,
    }
end

local function result(decision, desired, reason, state)
    return {
        decision = decision,
        desired_weapon = desired,
        reason = reason,
        state = state,
    }
end

local function reset_candidate(state)
    state.candidate = nil
    state.candidate_samples = 0
end

local function valid_weapon(value)
    return value == W.ASSAULT_RIFLE
        or value == W.GRENADE
        or value == W.NONE
        or value == W.SHOTGUN
        or value == W.SNIPER_RIFLE
end

local function stable_selection(state, desired, reason, config)
    if state.cooldown_samples > 0 then
        state.cooldown_samples = state.cooldown_samples - 1
        reset_candidate(state)
        return result(D.WAIT_COOLDOWN, desired, "POST_SWITCH_COOLDOWN", state)
    end
    if state.candidate == desired then
        state.candidate_samples = state.candidate_samples + 1
    else
        state.candidate = desired
        state.candidate_samples = 1
    end
    if state.candidate_samples < config.minimum_dwell_samples then
        return result(D.WAIT_DWELL, desired, reason .. "_DWELL", state)
    end
    return result(D.SELECT, desired, reason, state)
end

local function valid_config(config)
    return type(config.entry_min_range_m) == "number"
        and type(config.entry_max_range_m) == "number"
        and type(config.exit_min_range_m) == "number"
        and type(config.exit_max_range_m) == "number"
        and type(config.minimum_self_distance_m) == "number"
        and config.minimum_self_distance_m > 0
        and config.exit_min_range_m <= config.entry_min_range_m
        and config.entry_min_range_m < config.entry_max_range_m
        and config.entry_max_range_m <= config.exit_max_range_m
end

local function explicit_explosive_safety(context, config)
    if context.target_verdict ~= "ALLOW"
        or context.hostile ~= true
        or context.friendly ~= false
        or context.neutral ~= false
        or context.unknown ~= false
        or context.alive ~= true
        or context.stable ~= true
        or context.target_present ~= true
    then
        return false, "TARGET_NOT_EXPLICITLY_HOSTILE_SAFE"
    end
    if context.safety_category ~= GrenadePolicy.SAFETY_CATEGORY
        or context.explosive ~= true
    then
        return false, "UNSUPPORTED_SAFETY_CATEGORY"
    end
    if context.grenade_identity ~= GrenadePolicy.EXACT_IDENTITY then
        return false, "GRENADE_IDENTITY_UNKNOWN"
    end
    if type(context.distance_m) ~= "number" or context.distance_m < 0 then
        return false, "DISTANCE_UNKNOWN"
    end
    if context.distance_m < config.minimum_self_distance_m
        or context.self_distance_clear ~= true
    then
        return false, "UNSAFE_SELF_DISTANCE"
    end
    if context.blast_region_clear ~= true then
        return false, context.blast_region_clear == false
            and "PROTECTED_ACTOR_IN_BLAST_REGION"
            or "BLAST_REGION_SAFETY_UNKNOWN"
    end
    if context.unknown_actor_clear ~= true then
        return false, context.unknown_actor_clear == false
            and "UNKNOWN_ACTOR_IN_BLAST_REGION"
            or "UNKNOWN_ACTOR_SAFETY_UNKNOWN"
    end
    if context.trajectory_clear ~= true then
        return false, context.trajectory_clear == false
            and "TRAJECTORY_UNSAFE"
            or "TRAJECTORY_SAFETY_UNKNOWN"
    end
    return true, "EXPLOSIVE_SAFETY_CLEAR"
end

function GrenadePolicy.initial_state()
    return copy_state(nil)
end

function GrenadePolicy.after_completion(previous, _, settings)
    local config = settings or GrenadePolicy.DEFAULTS
    local state = copy_state(previous)
    reset_candidate(state)
    state.cooldown_samples = config.post_switch_cooldown_samples
    return state
end

function GrenadePolicy.evaluate(input, previous, settings)
    local context = input or {}
    local config = settings or GrenadePolicy.DEFAULTS
    local state = copy_state(previous)
    local current = context.current_weapon
    if not valid_weapon(current) then
        return result(D.BLOCKED, W.NONE, "CURRENT_WEAPON_UNKNOWN", state)
    end
    if not valid_config(config) then
        reset_candidate(state)
        return result(D.BLOCKED, current, "RANGE_CONFIGURATION_AMBIGUOUS", state)
    end

    if context.target_present ~= true then
        state.target_signature = nil
        if current ~= W.GRENADE then
            reset_candidate(state)
            if state.cooldown_samples > 0 then
                state.cooldown_samples = state.cooldown_samples - 1
            end
            return result(D.KEEP, current, "NO_TARGET_NON_GRENADE_STABLE", state)
        end
        return stable_selection(
            state,
            W.ASSAULT_RIFLE,
            "NO_TARGET_FIREARM_RECOVERY",
            config
        )
    end

    local signature = tostring(context.target_signature or "unknown")
    if state.target_signature ~= signature then
        state.target_signature = signature
        reset_candidate(state)
    end

    if type(context.distance_m) ~= "number" or context.distance_m < 0 then
        reset_candidate(state)
        return result(D.BLOCKED, current, "DISTANCE_UNKNOWN", state)
    end

    if current == W.GRENADE then
        if context.distance_m < config.exit_min_range_m
            or context.distance_m > config.exit_max_range_m
        then
            return stable_selection(
                state,
                W.ASSAULT_RIFLE,
                "GRENADE_EXIT_RANGE_QUALIFIED",
                config
            )
        end
    elseif context.distance_m < config.entry_min_range_m
        or context.distance_m > config.entry_max_range_m
    then
        reset_candidate(state)
        if state.cooldown_samples > 0 then
            state.cooldown_samples = state.cooldown_samples - 1
        end
        return result(D.KEEP, current, "OUTSIDE_GRENADE_RANGE", state)
    end

    local safe, safety_reason = explicit_explosive_safety(context, config)
    if not safe then
        reset_candidate(state)
        return result(D.BLOCKED, current, safety_reason, state)
    end

    if current == W.GRENADE then
        reset_candidate(state)
        if state.cooldown_samples > 0 then
            state.cooldown_samples = state.cooldown_samples - 1
        end
        return result(D.KEEP, current, "GRENADE_WITHIN_HYSTERESIS", state)
    end
    return stable_selection(
        state,
        W.GRENADE,
        "SAFE_GRENADE_CONTEXT_QUALIFIED",
        config
    )
end

return GrenadePolicy
