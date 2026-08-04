local Result = require("zsf.result")

local WeaponIdentity = {}
WeaponIdentity.__index = WeaponIdentity

WeaponIdentity.STATUS = {
    ASSAULT_RIFLE = "ASSAULT_RIFLE",
    GRENADE = "GRENADE",
    MISSILE_LAUNCHER = "MISSILE_LAUNCHER",
    SHOTGUN = "SHOTGUN",
    SNIPER_RIFLE = "SNIPER_RIFLE",
    WRONG_TYPE = "WRONG_TYPE",
    UNKNOWN = "UNKNOWN",
}

local EXACT_ENUMS = {
    ["1"] = WeaponIdentity.STATUS.GRENADE,
    ["3"] = WeaponIdentity.STATUS.ASSAULT_RIFLE,
    ["4"] = WeaponIdentity.STATUS.SHOTGUN,
    ["5"] = WeaponIdentity.STATUS.SNIPER_RIFLE,
    ["14"] = WeaponIdentity.STATUS.MISSILE_LAUNCHER,
    ["AssaultRifle"] = WeaponIdentity.STATUS.ASSAULT_RIFLE,
    ["ThrowObject"] = WeaponIdentity.STATUS.GRENADE,
    ["Shotgun"] = WeaponIdentity.STATUS.SHOTGUN,
    ["SniperRifle"] = WeaponIdentity.STATUS.SNIPER_RIFLE,
    ["MissileLauncher"] = WeaponIdentity.STATUS.MISSILE_LAUNCHER,
    ["EPalWeaponType::AssaultRifle"] = WeaponIdentity.STATUS.ASSAULT_RIFLE,
    ["EPalWeaponType::ThrowObject"] = WeaponIdentity.STATUS.GRENADE,
    ["EPalWeaponType::Shotgun"] = WeaponIdentity.STATUS.SHOTGUN,
    ["EPalWeaponType::SniperRifle"] = WeaponIdentity.STATUS.SNIPER_RIFLE,
    ["EPalWeaponType::MissileLauncher"] =
        WeaponIdentity.STATUS.MISSILE_LAUNCHER,
    ["EPalWeaponType.AssaultRifle"] = WeaponIdentity.STATUS.ASSAULT_RIFLE,
    ["EPalWeaponType.ThrowObject"] = WeaponIdentity.STATUS.GRENADE,
    ["EPalWeaponType.Shotgun"] = WeaponIdentity.STATUS.SHOTGUN,
    ["EPalWeaponType.SniperRifle"] = WeaponIdentity.STATUS.SNIPER_RIFLE,
    ["EPalWeaponType.MissileLauncher"] =
        WeaponIdentity.STATUS.MISSILE_LAUNCHER,
}

local EXACT_IDENTITY = {
    [WeaponIdentity.STATUS.GRENADE] = "EPalWeaponType::ThrowObject(1)",
    [WeaponIdentity.STATUS.ASSAULT_RIFLE] =
        "EPalWeaponType::AssaultRifle(3)",
    [WeaponIdentity.STATUS.SHOTGUN] = "EPalWeaponType::Shotgun(4)",
    [WeaponIdentity.STATUS.SNIPER_RIFLE] =
        "EPalWeaponType::SniperRifle(5)",
    [WeaponIdentity.STATUS.MISSILE_LAUNCHER] =
        "EPalWeaponType::MissileLauncher(14)",
}

local function non_nil(value)
    return value ~= nil, "expected a value"
end

local function non_empty_string(value)
    return type(value) == "string" and value ~= "", "expected a non-empty string"
end

local function result_text(value)
    return Result.call(
        "weapon_identity_text",
        function()
            return tostring(value)
        end,
        non_nil
    )
end

function WeaponIdentity.new(ue)
    return setmetatable({ ue = ue }, WeaponIdentity)
end

function WeaponIdentity:stable_address(object, operation)
    local first = self.ue:address(object)
    if not first.ok then
        return Result.err(
            "weapon_address_unavailable",
            first.message or first.code,
            operation,
            { first = first }
        )
    end
    local second = self.ue:address(object)
    if not second.ok then
        return Result.err(
            "weapon_address_unavailable",
            second.message or second.code,
            operation,
            { first = first, second = second }
        )
    end
    local first_text = result_text(first.value)
    local second_text = result_text(second.value)
    if not first_text.ok or not second_text.ok then
        return Result.err(
            "weapon_address_unavailable",
            "address could not be represented",
            operation
        )
    end
    if first_text.value ~= second_text.value then
        return Result.err(
            "unstable_weapon_address",
            first_text.value .. " -> " .. second_text.value,
            operation
        )
    end
    return Result.ok(first_text.value, "stable_weapon_address", operation)
end

function WeaponIdentity:normalize_weapon_type(value)
    if value == nil then
        return Result.ok({
            exact = false,
            raw = "nil",
            status = self.STATUS.UNKNOWN,
        }, "weapon_type_missing", "normalize_weapon_type")
    end
    if type(value) == "number" then
        local raw = tostring(value)
        local status = EXACT_ENUMS[raw]
        return Result.ok({
            exact = status ~= nil,
            raw = raw,
            status = status or self.STATUS.WRONG_TYPE,
        }, "numeric_weapon_type", "normalize_weapon_type")
    end

    local converted = nil
    if type(value) == "string" then
        converted = Result.ok(value, "string_weapon_type", "normalize_weapon_type")
    else
        converted = self.ue:text(value)
        if not converted.ok then
            converted = result_text(value)
        end
    end
    if not converted.ok then
        return Result.ok({
            exact = false,
            raw = "unavailable",
            status = self.STATUS.UNKNOWN,
        }, "weapon_type_unrepresentable", "normalize_weapon_type")
    end

    local raw = tostring(converted.value)
    local exact_status = EXACT_ENUMS[raw]
    if exact_status ~= nil then
        return Result.ok({
            exact = true,
            raw = raw,
            status = exact_status,
        }, "exact_supported_enum", "normalize_weapon_type")
    end
    if raw:match("^%-?%d+$") ~= nil then
        return Result.ok({
            exact = false,
            raw = raw,
            status = self.STATUS.WRONG_TYPE,
        }, "numeric_string_weapon_type", "normalize_weapon_type")
    end
    if raw:match("^EPalWeaponType[:%.]+[%w_]+$") ~= nil then
        return Result.ok({
            exact = false,
            raw = raw,
            status = self.STATUS.WRONG_TYPE,
        }, "exact_other_enum", "normalize_weapon_type")
    end
    return Result.ok({
        exact = false,
        raw = raw,
        status = self.STATUS.UNKNOWN,
    }, "unknown_weapon_type", "normalize_weapon_type")
end

function WeaponIdentity:observe(weapon)
    local valid = self.ue:is_valid(weapon)
    if not valid.ok then
        return Result.err(
            "invalid_weapon_object",
            valid.message or valid.code,
            "weapon_identity_observe"
        )
    end
    local address = self:stable_address(weapon, "weapon_identity_address")
    if not address.ok then
        return address
    end
    local full_name = self.ue:method(
        weapon,
        "GetFullName",
        non_empty_string
    )
    local class_object = self.ue:method_object(weapon, "GetClass")
    local class_name = nil
    if class_object.ok then
        class_name = self.ue:method(
            class_object.value,
            "GetFullName",
            non_empty_string
        )
    end
    if not full_name.ok or not class_object.ok
        or class_name == nil or not class_name.ok
    then
        return Result.ok({
            address = address.value,
            class = "unavailable",
            exact = false,
            full_name = "unavailable",
            identity = "UNKNOWN",
            status = self.STATUS.UNKNOWN,
            weapon_type = "unavailable",
        }, "weapon_metadata_unavailable", "weapon_identity_observe")
    end

    local member = self.ue:member(weapon, "WeaponType", nil)
    if not member.ok then
        return Result.ok({
            address = address.value,
            class = class_name.value,
            exact = false,
            full_name = full_name.value,
            identity = "UNKNOWN",
            status = self.STATUS.UNKNOWN,
            weapon_type = "unavailable",
        }, "weapon_type_read_failed", "weapon_identity_observe")
    end
    local normalized = self:normalize_weapon_type(member.value)
    if not normalized.ok then
        return normalized
    end
    local type_evidence = normalized.value
    local exact_identity = EXACT_IDENTITY[type_evidence.status]
    return Result.ok({
        address = address.value,
        class = class_name.value,
        exact = type_evidence.exact,
        full_name = full_name.value,
        identity = exact_identity or type_evidence.raw,
        status = type_evidence.status,
        weapon_type = type_evidence.raw,
    }, "weapon_identity_observed", "weapon_identity_observe")
end

return WeaponIdentity
