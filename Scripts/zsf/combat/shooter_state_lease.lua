local Result = require("zsf.result")

local ShooterStateLease = {}
ShooterStateLease.__index = ShooterStateLease

local function non_nil(value)
    return value ~= nil, "expected a non-nil value"
end

local function exact_boolean(value)
    return type(value) == "boolean", "expected an exact boolean"
end

local function component(value, key)
    local ok, observed = pcall(function()
        return value[key]
    end)
    if not ok then
        return nil
    end
    return tonumber(observed)
end

local function shaped_copy(value, keys)
    local copied = {}
    for _, key in ipairs(keys) do
        local observed = component(value, key)
        if observed == nil then
            return nil
        end
        copied[key] = observed
    end
    return copied
end

local function copy_value(value)
    if value == nil or type(value) ~= "table" then
        return value
    end
    return shaped_copy(value, { "X", "Y", "Z" })
        or shaped_copy(value, { "Pitch", "Yaw", "Roll" })
        or value
end

local function numeric_equal(left, right)
    local left_number = tonumber(left)
    local right_number = tonumber(right)
    return left_number ~= nil
        and right_number ~= nil
        and math.abs(left_number - right_number) <= 0.0001
end

local function shaped_equal(left, right, keys)
    for _, key in ipairs(keys) do
        local left_value = component(left, key)
        local right_value = component(right, key)
        if left_value == nil or right_value == nil
            or not numeric_equal(left_value, right_value)
        then
            return false
        end
    end
    return true
end

local function value_equal(left, right)
    if left == right then
        return true
    end
    if numeric_equal(left, right) then
        return true
    end
    if left == nil or right == nil then
        return false
    end
    return shaped_equal(left, right, { "X", "Y", "Z" })
        or shaped_equal(left, right, { "Pitch", "Yaw", "Roll" })
end

local function aiming_state(value, priority)
    return {
        value = value,
        priority = tonumber(priority) or priority,
    }
end

local function aiming_state_equal(left, right)
    return type(left) == "table"
        and type(right) == "table"
        and left.value == right.value
        and numeric_equal(left.priority, right.priority)
end

function ShooterStateLease.capture(ue, actor, shooter)
    if type(ue) ~= "table" or actor == nil or shooter == nil then
        return Result.err(
            "shooter_state_lease_context_invalid",
            "actor, shooter and UE adapter are required",
            "shooter_state_lease_capture"
        )
    end

    -- State is captured lazily immediately before the first write. A mounted
    -- session which never performs a hip-fire therefore owns no shooter state
    -- and, in particular, never snapshots or restores Actor/Controller
    -- rotation.
    return Result.ok(setmetatable({
        ue = ue,
        actor = actor,
        shooter = shooter,
        changes = {},
        override_rotation_applied = false,
        aim_started = false,
        restored = false,
    }, ShooterStateLease), "shooter_state_lease_captured",
        "shooter_state_lease_capture")
end

function ShooterStateLease:apply_change(
    key,
    read_current,
    write_value,
    restore_value,
    written,
    equals
)
    local comparator = equals or value_equal
    local current = read_current()
    if type(current) ~= "table" or current.ok ~= true then
        return current
    end

    local previous = self.changes[key]
    local original = copy_value(current.value)
    if type(previous) == "table"
        and previous.owned == true
        and comparator(current.value, previous.written)
    then
        original = previous.original
    elseif type(previous) == "table" then
        previous.owned = false
    end

    local changed = write_value(written)
    if type(changed) ~= "table" or changed.ok ~= true then
        return changed
    end
    self.changes[key] = {
        key = key,
        original = original,
        written = copy_value(written),
        read_current = read_current,
        restore_value = restore_value,
        equals = comparator,
        owned = true,
    }
    return changed
end

function ShooterStateLease:set_target_direction(direction)
    return self:apply_change(
        "target_direction",
        function()
            return self.ue:method(
                self.shooter,
                "GetTargetDirection",
                non_nil
            )
        end,
        function(value)
            return self.ue:method(
                self.shooter,
                "SetTargetDirection",
                nil,
                value
            )
        end,
        function(value)
            return self.ue:method(
                self.shooter,
                "SetTargetDirection",
                nil,
                value
            )
        end,
        direction
    )
end

function ShooterStateLease:read_request_aiming()
    local value = self.ue:method(
        self.shooter,
        "IsRequestAiming",
        exact_boolean
    )
    local priority = self.ue:method(
        self.shooter,
        "GetRequestAimingPriority",
        non_nil
    )
    if not value.ok then
        return value
    end
    if not priority.ok then
        return priority
    end
    return Result.ok(
        aiming_state(value.value, priority.value),
        "request_aiming_state_read",
        "shooter_state_lease_read"
    )
end

function ShooterStateLease:set_request_aiming(priority, aiming)
    local written = aiming_state(aiming == true, priority)
    return self:apply_change(
        "request_aiming",
        function()
            return self:read_request_aiming()
        end,
        function(value)
            return self.ue:method(
                self.shooter,
                "SetRequestAiming",
                nil,
                value.priority,
                value.value
            )
        end,
        function(value)
            return self.ue:method(
                self.shooter,
                "SetRequestAiming",
                nil,
                value.priority,
                value.value
            )
        end,
        written,
        aiming_state_equal
    )
end

function ShooterStateLease:read_aiming()
    local value = self.ue:method(
        self.shooter,
        "IsAiming",
        exact_boolean
    )
    local priority = self.ue:method(
        self.shooter,
        "GetAimingPriority",
        non_nil
    )
    if not value.ok then
        return value
    end
    if not priority.ok then
        return priority
    end
    return Result.ok(
        aiming_state(value.value, priority.value),
        "aiming_state_read",
        "shooter_state_lease_read"
    )
end

function ShooterStateLease:set_aiming(priority, aiming)
    local written = aiming_state(aiming == true, priority)
    return self:apply_change(
        "aiming",
        function()
            return self:read_aiming()
        end,
        function(value)
            return self.ue:method(
                self.shooter,
                "SetAiming",
                nil,
                value.priority,
                value.value
            )
        end,
        function(value)
            return self.ue:method(
                self.shooter,
                "SetAiming",
                nil,
                value.priority,
                value.value
            )
        end,
        written,
        aiming_state_equal
    )
end

function ShooterStateLease:set_override_rotation_flags(override, update)
    local changed = self.ue:method(
        self.shooter,
        "SetOverrideRotationFlags",
        nil,
        override == true,
        update == true
    )
    if changed.ok then
        self.override_rotation_applied = true
    end
    return changed
end

function ShooterStateLease:start_aim()
    local started = self.ue:method(self.shooter, "StartAim", nil)
    if started.ok then
        self.aim_started = true
    end
    return started
end

function ShooterStateLease:restore(reason)
    if self.restored == true then
        return Result.ok(
            false,
            "shooter_state_lease_already_restored",
            "shooter_state_lease_restore"
        )
    end
    self.restored = true

    -- Read all ownership evidence before any restoration write can influence a
    -- later getter. A field is restored only while it still equals the last
    -- value successfully written by this lease.
    local ownership = {}
    local skipped = {}
    for key, change in pairs(self.changes) do
        local current = change.read_current()
        local owned = change.owned == true
            and type(current) == "table"
            and current.ok == true
            and change.equals(current.value, change.written)
        ownership[key] = owned
        if not owned then
            skipped[#skipped + 1] = key
        end
    end

    local results = {}
    local shooter_guard_count = 0
    local all_shooter_guards_owned = true
    for _, key in ipairs({
        "target_direction",
        "request_aiming",
        "aiming",
    }) do
        if self.changes[key] ~= nil then
            shooter_guard_count = shooter_guard_count + 1
            if ownership[key] ~= true then
                all_shooter_guards_owned = false
            end
        end
    end
    if self.override_rotation_applied == true
        and shooter_guard_count > 0
        and all_shooter_guards_owned
    then
        results[#results + 1] = self.ue:method(
            self.shooter,
            "ResetOverrideRotationFlags",
            nil
        )
    elseif self.override_rotation_applied == true then
        skipped[#skipped + 1] = "override_rotation_flags"
    end

    local aiming_change = self.changes.aiming
    if self.aim_started == true
        and ownership.aiming == true
        and type(aiming_change) == "table"
        and aiming_change.original.value ~= true
    then
        results[#results + 1] = self.ue:method(
            self.shooter,
            "EndAim",
            nil,
            false
        )
    elseif self.aim_started == true and ownership.aiming ~= true then
        skipped[#skipped + 1] = "aim_lifecycle"
    end

    for _, key in ipairs({
        "target_direction",
        "request_aiming",
        "aiming",
    }) do
        local change = self.changes[key]
        if type(change) == "table" and ownership[key] == true then
            results[#results + 1] = change.restore_value(change.original)
        end
    end

    if #results == 0 then
        return Result.ok(
            false,
            "shooter_state_lease_no_owned_changes",
            "shooter_state_lease_restore",
            {
                reason = reason or "unspecified",
                skipped = skipped,
            }
        )
    end
    local restored = Result.combine("shooter_state_lease_restore", results)
    restored.meta.reason = reason or "unspecified"
    restored.meta.skipped = skipped
    return restored
end

return ShooterStateLease
