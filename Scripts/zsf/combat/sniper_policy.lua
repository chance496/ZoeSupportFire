local SniperPolicy = {}

SniperPolicy.WEAPONS = {
    ASSAULT_RIFLE = "ASSAULT_RIFLE",
    NONE = "NONE",
    SHOTGUN = "SHOTGUN",
    SNIPER_RIFLE = "SNIPER_RIFLE",
}

SniperPolicy.DECISIONS = {
    BLOCKED = "BLOCKED",
    KEEP = "KEEP",
    SELECT = "SELECT",
    WAIT_COOLDOWN = "WAIT_COOLDOWN",
    WAIT_DWELL = "WAIT_DWELL",
}

SniperPolicy.SAFETY_CATEGORY = "DIRECT_FIRE_PRECISION_NON_EXPLOSIVE"
SniperPolicy.DEFAULTS = {
    entry_range_m = 30.0,
    exit_range_m = 26.0,
    minimum_dwell_samples = 2,
    post_switch_cooldown_samples = 3,
}

local W = SniperPolicy.WEAPONS
local D = SniperPolicy.DECISIONS

local function copy_state(state)
    local source = state or {}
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

local function valid_weapon(value)
    return value == W.ASSAULT_RIFLE
        or value == W.NONE
        or value == W.SHOTGUN
        or value == W.SNIPER_RIFLE
end

local function reset_candidate(state)
    state.candidate = nil
    state.candidate_samples = 0
end

local function select_after_stability(state, desired, reason, config)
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

function SniperPolicy.initial_state()
    return copy_state(nil)
end

function SniperPolicy.after_completion(previous, _, settings)
    local config = settings or SniperPolicy.DEFAULTS
    local state = copy_state(previous)
    reset_candidate(state)
    state.cooldown_samples = config.post_switch_cooldown_samples
    return state
end

function SniperPolicy.evaluate(input, previous, settings)
    local context = input or {}
    local config = settings or SniperPolicy.DEFAULTS
    local state = copy_state(previous)
    local current = context.current_weapon
    if not valid_weapon(current) then
        return result(D.BLOCKED, W.NONE, "CURRENT_WEAPON_UNKNOWN", state)
    end
    if type(config.entry_range_m) ~= "number"
        or type(config.exit_range_m) ~= "number"
        or config.entry_range_m <= config.exit_range_m
    then
        reset_candidate(state)
        return result(D.BLOCKED, current, "RANGE_CONFIGURATION_AMBIGUOUS", state)
    end

    if context.target_present ~= true then
        state.target_signature = nil
        if current ~= W.SNIPER_RIFLE then
            reset_candidate(state)
            if state.cooldown_samples > 0 then
                state.cooldown_samples = state.cooldown_samples - 1
            end
            return result(D.KEEP, current, "NO_TARGET_NON_SNIPER_STABLE", state)
        end
        return select_after_stability(
            state,
            W.ASSAULT_RIFLE,
            "NO_TARGET_RIFLE_RECOVERY",
            config
        )
    end

    if context.safety_category ~= SniperPolicy.SAFETY_CATEGORY
        or context.explosive == true
    then
        reset_candidate(state)
        return result(D.BLOCKED, current, "UNSUPPORTED_SAFETY_CATEGORY", state)
    end
    local hostile_only = context.target_verdict == "ALLOW"
        and context.hostile == true
        and context.friendly == false
        and context.neutral == false
        and context.unknown == false
        and context.alive == true
        and context.stable == true
    if not hostile_only then
        reset_candidate(state)
        return result(
            D.BLOCKED,
            current,
            "TARGET_NOT_EXPLICITLY_HOSTILE_SAFE",
            state
        )
    end
    if context.direct_fire_context_clear ~= true then
        reset_candidate(state)
        return result(D.BLOCKED, current, "DIRECT_FIRE_CONTEXT_UNKNOWN", state)
    end
    if context.protected_region_clear ~= true then
        reset_candidate(state)
        return result(D.BLOCKED, current, "PROTECTED_REGION_UNKNOWN", state)
    end
    if type(context.distance_m) ~= "number" or context.distance_m < 0 then
        reset_candidate(state)
        return result(D.BLOCKED, current, "DISTANCE_UNKNOWN", state)
    end

    local signature = tostring(context.target_signature or "unknown")
    if state.target_signature ~= signature then
        state.target_signature = signature
        reset_candidate(state)
    end

    if current == W.SNIPER_RIFLE then
        if context.distance_m <= config.exit_range_m then
            return select_after_stability(
                state,
                W.ASSAULT_RIFLE,
                "SNIPER_EXIT_RANGE_QUALIFIED",
                config
            )
        end
        reset_candidate(state)
        if state.cooldown_samples > 0 then
            state.cooldown_samples = state.cooldown_samples - 1
        end
        return result(D.KEEP, current, "SNIPER_WITHIN_HYSTERESIS", state)
    end

    if context.distance_m >= config.entry_range_m then
        return select_after_stability(
            state,
            W.SNIPER_RIFLE,
            "LONG_RANGE_CONTEXT_QUALIFIED",
            config
        )
    end
    if context.distance_m > config.exit_range_m then
        reset_candidate(state)
        return result(D.BLOCKED, current, "BLOCKED_AMBIGUOUS_RANGE", state)
    end

    reset_candidate(state)
    if state.cooldown_samples > 0 then
        state.cooldown_samples = state.cooldown_samples - 1
    end
    return result(D.KEEP, current, "NOT_LONG_RANGE", state)
end

return SniperPolicy
