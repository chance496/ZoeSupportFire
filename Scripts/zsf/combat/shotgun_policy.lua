local ShotgunPolicy = {}

ShotgunPolicy.WEAPONS = {
    ASSAULT_RIFLE = "ASSAULT_RIFLE",
    NONE = "NONE",
    SHOTGUN = "SHOTGUN",
}

ShotgunPolicy.DECISIONS = {
    BLOCKED = "BLOCKED",
    KEEP = "KEEP",
    SELECT = "SELECT",
    WAIT_COOLDOWN = "WAIT_COOLDOWN",
    WAIT_DWELL = "WAIT_DWELL",
}

ShotgunPolicy.SAFETY_CATEGORY = "DIRECT_FIRE_NON_EXPLOSIVE"
ShotgunPolicy.DEFAULTS = {
    close_range_m = 12.0,
    exit_range_m = 15.0,
    minimum_dwell_samples = 2,
    post_switch_cooldown_samples = 3,
}

local W = ShotgunPolicy.WEAPONS
local D = ShotgunPolicy.DECISIONS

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
end

function ShotgunPolicy.initial_state()
    return copy_state(nil)
end

function ShotgunPolicy.after_completion(previous, _, settings)
    local config = settings or ShotgunPolicy.DEFAULTS
    local state = copy_state(previous)
    state.candidate = nil
    state.candidate_samples = 0
    state.cooldown_samples = config.post_switch_cooldown_samples
    return state
end

function ShotgunPolicy.evaluate(input, previous, settings)
    local context = input or {}
    local config = settings or ShotgunPolicy.DEFAULTS
    local state = copy_state(previous)
    local current = context.current_weapon
    if not valid_weapon(current) then
        return result(D.BLOCKED, W.NONE, "CURRENT_WEAPON_UNKNOWN", state)
    end

    if context.safety_category ~= ShotgunPolicy.SAFETY_CATEGORY
        or context.explosive == true
    then
        state.candidate = nil
        state.candidate_samples = 0
        return result(D.BLOCKED, current, "UNSUPPORTED_SAFETY_CATEGORY", state)
    end

    if context.target_present ~= true then
        state.target_signature = nil
        if current == W.ASSAULT_RIFLE then
            state.candidate = nil
            state.candidate_samples = 0
            if state.cooldown_samples > 0 then
                state.cooldown_samples = state.cooldown_samples - 1
            end
            return result(D.KEEP, current, "NO_ALLOWED_TARGET_RIFLE_STABLE", state)
        end
        if state.cooldown_samples > 0 then
            state.cooldown_samples = state.cooldown_samples - 1
            state.candidate = nil
            state.candidate_samples = 0
            return result(
                D.WAIT_COOLDOWN,
                W.ASSAULT_RIFLE,
                "NO_ALLOWED_TARGET_COOLDOWN",
                state
            )
        end
        if state.candidate == W.ASSAULT_RIFLE then
            state.candidate_samples = state.candidate_samples + 1
        else
            state.candidate = W.ASSAULT_RIFLE
            state.candidate_samples = 1
        end
        if state.candidate_samples < config.minimum_dwell_samples then
            return result(
                D.WAIT_DWELL,
                W.ASSAULT_RIFLE,
                "NO_ALLOWED_TARGET_DWELL",
                state
            )
        end
        return result(
            D.SELECT,
            W.ASSAULT_RIFLE,
            "NO_ALLOWED_TARGET_RIFLE_RECOVERY",
            state
        )
    end

    local hostile_only = context.target_verdict == "ALLOW"
        and context.hostile == true
        and context.friendly == false
        and context.neutral == false
        and context.unknown == false
        and context.alive == true
        and context.stable == true
    if not hostile_only then
        state.candidate = nil
        state.candidate_samples = 0
        return result(
            D.BLOCKED,
            current,
            "TARGET_NOT_EXPLICITLY_HOSTILE_SAFE",
            state
        )
    end
    if type(context.distance_m) ~= "number" or context.distance_m < 0 then
        state.candidate = nil
        state.candidate_samples = 0
        return result(D.BLOCKED, current, "DISTANCE_UNKNOWN", state)
    end

    local target_signature = tostring(context.target_signature or "unknown")
    if state.target_signature ~= target_signature then
        state.target_signature = target_signature
        state.candidate = nil
        state.candidate_samples = 0
    end

    local desired = current == W.NONE and W.ASSAULT_RIFLE or current
    if context.distance_m <= config.close_range_m then
        desired = W.SHOTGUN
    elseif context.distance_m >= config.exit_range_m then
        desired = W.ASSAULT_RIFLE
    end

    if desired == current then
        state.candidate = nil
        state.candidate_samples = 0
        if state.cooldown_samples > 0 then
            state.cooldown_samples = state.cooldown_samples - 1
        end
        return result(
            D.KEEP,
            current,
            "CURRENT_WEAPON_WITHIN_HYSTERESIS",
            state
        )
    end

    if state.cooldown_samples > 0 then
        state.cooldown_samples = state.cooldown_samples - 1
        state.candidate = nil
        state.candidate_samples = 0
        return result(D.WAIT_COOLDOWN, desired, "POST_SWITCH_COOLDOWN", state)
    end

    if state.candidate == desired then
        state.candidate_samples = state.candidate_samples + 1
    else
        state.candidate = desired
        state.candidate_samples = 1
    end
    if state.candidate_samples < config.minimum_dwell_samples then
        return result(D.WAIT_DWELL, desired, "STABLE_CONTEXT_DWELL", state)
    end
    return result(D.SELECT, desired, "STABLE_CONTEXT_QUALIFIED", state)
end

return ShotgunPolicy
