local TacticalWeaponPolicy = {}

TacticalWeaponPolicy.WEAPONS = {
    ASSAULT_RIFLE = "ASSAULT_RIFLE",
    DISABLED_FIREARM = "DISABLED_FIREARM",
    GRENADE = "GRENADE",
    MISSILE_LAUNCHER = "MISSILE_LAUNCHER",
    NONE = "NONE",
    UNKNOWN = "UNKNOWN",
}

TacticalWeaponPolicy.DECISIONS = {
    BLOCKED = "BLOCKED",
    KEEP = "KEEP",
    SELECT = "SELECT",
}

TacticalWeaponPolicy.DEFAULTS = {
    missile_cooldown_seconds = 15,
    -- 소환 직후에는 라이플로 시작하되, 첫 미사일까지 15초를 다 기다리지
    -- 않는다. 재발사 주기(missile_cooldown_seconds)와는 별개의 값이다.
    missile_initial_cooldown_seconds = 5,
}

TacticalWeaponPolicy.MISSILE_IDENTITY =
    "EPalWeaponType::MissileLauncher(14)"

local W = TacticalWeaponPolicy.WEAPONS
local D = TacticalWeaponPolicy.DECISIONS

local function decision(kind, desired, reason, fields)
    local value = fields or {}
    value.decision = kind
    value.desired_weapon = desired
    value.reason = reason
    return value
end

local function valid_current_weapon(value)
    return value == W.ASSAULT_RIFLE
        or value == W.DISABLED_FIREARM
        or value == W.GRENADE
        or value == W.MISSILE_LAUNCHER
        or value == W.NONE
        or value == W.UNKNOWN
end

local function target_is_explicitly_safe(context)
    return context.target_present == true
        and context.target_verdict == "ALLOW"
        and context.hostile == true
        and context.friendly == false
        and context.neutral == false
        and context.unknown == false
        and context.alive == true
        and context.stable == true
end

local function missile_identity_is_verified(context)
    return context.missile_identity
        == TacticalWeaponPolicy.MISSILE_IDENTITY
end

function TacticalWeaponPolicy.evaluate(input)
    local context = input or {}
    local current = context.current_weapon
    if not valid_current_weapon(current) then
        return decision(D.BLOCKED, W.NONE, "CURRENT_WEAPON_UNKNOWN")
    end
    if context.target_present ~= true then
        if current ~= W.ASSAULT_RIFLE then
            return decision(
                D.SELECT,
                W.ASSAULT_RIFLE,
                "NO_TARGET_RESTORE_NATIVE_ASSAULT_RIFLE"
            )
        end
        return decision(
            D.KEEP,
            current,
            "NO_TARGET_NATIVE_ASSAULT_RIFLE_IDLE"
        )
    end
    if not target_is_explicitly_safe(context) then
        return decision(
            D.BLOCKED,
            current,
            "TARGET_NOT_EXPLICITLY_HOSTILE_SAFE"
        )
    end

    if context.missile_ready == true
        and missile_identity_is_verified(context)
    then
        return decision(
            D.SELECT,
            W.MISSILE_LAUNCHER,
            "AUTOMATIC_ROCKET_READY_AFTER_INITIAL_TARGET_CHECK",
            { completion_rule = "REMAINING_BULLETS_ZERO" }
        )
    end

    if current == W.ASSAULT_RIFLE then
        return decision(
            D.KEEP,
            W.ASSAULT_RIFLE,
            "NATIVE_ASSAULT_RIFLE_CONTROL"
        )
    end
    return decision(
        D.SELECT,
        W.ASSAULT_RIFLE,
        "SPECIAL_ACTION_COMPLETE_RESTORE_NATIVE_ASSAULT_RIFLE"
    )
end

return TacticalWeaponPolicy
