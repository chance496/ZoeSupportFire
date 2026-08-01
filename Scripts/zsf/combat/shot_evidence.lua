local Result = require("zsf.result")

local ShotEvidence = {}
ShotEvidence.__index = ShotEvidence

ShotEvidence.ROUTES = {
    MONSTER_WEAPON_SHOT = "PalMonsterEquipWeaponBase.ShootOneBullet",
    SHOOTER_SHOT = "PalShooterComponent.OnShootBullet",
}

local ROUTE_PRIORITY = {
    [ShotEvidence.ROUTES.MONSTER_WEAPON_SHOT] = 1,
    [ShotEvidence.ROUTES.SHOOTER_SHOT] = 2,
}

local FIRE_BOOLEAN_MEMBERS = {
    "bIsShooting",
    "bIsRequestPullTrigger",
    "bIsHoldTrigger",
    "bIsShootingHold",
}

local function strict_boolean(value)
    return type(value) == "boolean", "value is not a strict boolean"
end

function ShotEvidence.new(ue)
    return setmetatable({ ue = ue }, ShotEvidence)
end

function ShotEvidence:unwrap(value)
    if value == nil then
        return Result.err("hook_receiver_missing", "nil", "unwrap_hook_receiver")
    end
    local unwrapped = self.ue:unwrap_once(value)
    if unwrapped.ok then
        return unwrapped
    end
    local valid = self.ue:is_valid(value)
    if valid.ok then
        return Result.ok(value, "receiver_already_unwrapped", "unwrap_hook_receiver")
    end
    return Result.err(
        "hook_receiver_unavailable",
        unwrapped.message or unwrapped.code,
        "unwrap_hook_receiver"
    )
end

function ShotEvidence:unwrap_value(value)
    local unwrapped = self.ue:unwrap_once(value)
    if unwrapped.ok then
        return Result.ok(unwrapped.value, "value_unwrapped", "unwrap_hook_value")
    end
    return Result.ok(value, "value_already_unwrapped", "unwrap_hook_value")
end

function ShotEvidence:address(value)
    local receiver = self:unwrap(value)
    if not receiver.ok then
        return receiver
    end
    local address = self.ue:address(receiver.value)
    if not address.ok then
        return address
    end
    return Result.ok({
        address = tostring(address.value),
        object = receiver.value,
    }, "hook_receiver_verified", "hook_receiver_address")
end

function ShotEvidence:read_fire_state(shooter)
    local state = {
        exact = true,
        firing = false,
        route = table.concat(FIRE_BOOLEAN_MEMBERS, ","),
        values = {},
    }
    for _, member_name in ipairs(FIRE_BOOLEAN_MEMBERS) do
        local observed = self.ue:member(shooter, member_name, strict_boolean)
        if not observed.ok then
            state.exact = false
            state.reason = member_name .. ":" .. tostring(observed.code)
            return Result.ok(state, "fire_state_unknown", "read_fire_state")
        end
        state.values[member_name] = observed.value
        if observed.value == true then
            state.firing = true
        end
    end
    return Result.ok(state, "fire_state_exact", "read_fire_state")
end

function ShotEvidence:select_route(shot_counts)
    local selected = nil
    local selected_priority = math.huge
    for route, count in pairs(shot_counts or {}) do
        local priority = ROUTE_PRIORITY[route]
        if type(count) == "number" and count > 0
            and priority ~= nil and priority < selected_priority
        then
            selected = route
            selected_priority = priority
        end
    end
    if selected == nil then
        return Result.err(
            "shot_count_observability_boundary",
            "no exact countable shot route",
            "select_shot_route"
        )
    end
    return Result.ok({
        count = shot_counts[selected],
        route = selected,
    }, "countable_shot_route", "select_shot_route")
end

function ShotEvidence:is_countable_route(route)
    return ROUTE_PRIORITY[route] ~= nil
end

return ShotEvidence
