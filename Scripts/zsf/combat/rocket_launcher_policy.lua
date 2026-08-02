local RocketLauncherPolicy = {}

RocketLauncherPolicy.WEAPONS = {
    ASSAULT_RIFLE = "ASSAULT_RIFLE",
    GRENADE = "GRENADE",
    NONE = "NONE",
    ROCKET_LAUNCHER = "ROCKET_LAUNCHER",
    SHOTGUN = "SHOTGUN",
    SNIPER_RIFLE = "SNIPER_RIFLE",
}

RocketLauncherPolicy.DECISIONS = {
    BLOCKED = "BLOCKED",
    KEEP = "KEEP",
    SELECT = "SELECT",
    WAIT_COOLDOWN = "WAIT_COOLDOWN",
    WAIT_DWELL = "WAIT_DWELL",
}

RocketLauncherPolicy.SAFETY_CATEGORY =
    "EXPLOSIVE_PROJECTILE_MAXIMUM_HAZARD"
RocketLauncherPolicy.EXACT_IDENTITY =
    "EPalWeaponType::RocketLauncher(6)"
RocketLauncherPolicy.DEFAULTS = {
    entry_min_range_m = 45.0,
    entry_max_range_m = 75.0,
    exit_min_range_m = 42.0,
    exit_max_range_m = 80.0,
    minimum_self_distance_m = 18.0,
    minimum_dwell_samples = 2,
    post_switch_cooldown_samples = 3,
}

local W = RocketLauncherPolicy.WEAPONS
local D = RocketLauncherPolicy.DECISIONS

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
        or value == W.ROCKET_LAUNCHER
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

local function explicit_rocket_safety(context, config)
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
    if context.safety_category ~= RocketLauncherPolicy.SAFETY_CATEGORY
        or context.explosive ~= true
    then
        return false, "UNSUPPORTED_SAFETY_CATEGORY"
    end
    if context.rocket_launcher_identity
        ~= RocketLauncherPolicy.EXACT_IDENTITY
    then
        return false, "ROCKET_LAUNCHER_IDENTITY_UNKNOWN"
    end
    if type(context.distance_m) ~= "number" or context.distance_m < 0 then
        return false, "DISTANCE_UNKNOWN"
    end
    if context.distance_m < config.minimum_self_distance_m
        or context.self_distance_clear ~= true
    then
        return false, "UNSAFE_SELF_DISTANCE"
    end
    if context.projectile_path_clear ~= true then
        return false, context.projectile_path_clear == false
            and "PROJECTILE_PATH_UNSAFE"
            or "PROJECTILE_PATH_SAFETY_UNKNOWN"
    end
    if context.impact_region_clear ~= true then
        return false, context.impact_region_clear == false
            and "IMPACT_REGION_UNSAFE"
            or "IMPACT_REGION_SAFETY_UNKNOWN"
    end
    return true, "MAXIMUM_HAZARD_SAFETY_CLEAR"
end

function RocketLauncherPolicy.initial_state()
    return copy_state(nil)
end

function RocketLauncherPolicy.after_completion(previous, _, settings)
    local config = settings or RocketLauncherPolicy.DEFAULTS
    local state = copy_state(previous)
    reset_candidate(state)
    state.cooldown_samples = config.post_switch_cooldown_samples
    return state
end

function RocketLauncherPolicy.evaluate(input, previous, settings)
    local context = input or {}
    local config = settings or RocketLauncherPolicy.DEFAULTS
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
        if current ~= W.ROCKET_LAUNCHER then
            reset_candidate(state)
            if state.cooldown_samples > 0 then
                state.cooldown_samples = state.cooldown_samples - 1
            end
            return result(D.KEEP, current, "NO_TARGET_NON_ROCKET_STABLE", state)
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

    if current == W.ROCKET_LAUNCHER then
        if context.distance_m < config.exit_min_range_m
            or context.distance_m > config.exit_max_range_m
        then
            return stable_selection(
                state,
                W.ASSAULT_RIFLE,
                "ROCKET_EXIT_RANGE_QUALIFIED",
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
        return result(D.KEEP, current, "OUTSIDE_ROCKET_RANGE", state)
    end

    local safe, safety_reason = explicit_rocket_safety(context, config)
    if not safe then
        reset_candidate(state)
        return result(D.BLOCKED, current, safety_reason, state)
    end

    if current == W.ROCKET_LAUNCHER then
        reset_candidate(state)
        if state.cooldown_samples > 0 then
            state.cooldown_samples = state.cooldown_samples - 1
        end
        return result(D.KEEP, current, "ROCKET_WITHIN_HYSTERESIS", state)
    end
    return stable_selection(
        state,
        W.ROCKET_LAUNCHER,
        "SAFE_MAXIMUM_HAZARD_CONTEXT_QUALIFIED",
        config
    )
end

return RocketLauncherPolicy
