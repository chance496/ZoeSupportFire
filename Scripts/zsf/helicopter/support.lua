-- Small helpers without state, shared by several parts of the helicopter.
local UnrealParam = require("zsf.unreal_param")
local Support = {}

local function log_enabled(logger, level)
    return type(logger) == "table"
        and (type(logger.is_enabled) ~= "function"
            or logger:is_enabled(level))
end

local function partner_predeployment_actor_key(root)
    local zoe = type(root) == "table" and root.zoe or nil
    if type(zoe) ~= "table"
        or root.runtime_generation == nil
        or root.actor_generation == nil
        or zoe.actor_address == nil
        or zoe.primary_handle == nil
    then
        return nil
    end
    return table.concat({
        tostring(root.runtime_generation),
        tostring(root.actor_generation),
        tostring(zoe.actor_address),
        tostring(zoe.primary_handle),
    }, ":")
end

local function non_nil(value)
    return value ~= nil, "expected a non-nil value"
end

local function copy_vector(value)
    if value == nil then
        return nil
    end
    return { X = value.X, Y = value.Y, Z = value.Z }
end

local function same_vector(left, right, tolerance)
    if type(left) ~= "table" or type(right) ~= "table" then
        return false
    end
    local limit = tonumber(tolerance) or 0.001
    local lx, ly, lz = tonumber(left.X), tonumber(left.Y), tonumber(left.Z)
    local rx, ry, rz = tonumber(right.X), tonumber(right.Y), tonumber(right.Z)
    if lx == nil or ly == nil or lz == nil
        or rx == nil or ry == nil or rz == nil
    then
        return false
    end
    return math.abs(lx - rx) <= limit
        and math.abs(ly - ry) <= limit
        and math.abs(lz - rz) <= limit
end

local function add(left, right)
    return {
        X = left.X + right.X,
        Y = left.Y + right.Y,
        Z = left.Z + right.Z,
    }
end

local function subtract(left, right)
    return {
        X = left.X - right.X,
        Y = left.Y - right.Y,
        Z = left.Z - right.Z,
    }
end

local function length(value)
    return math.sqrt(
        value.X * value.X
            + value.Y * value.Y
            + value.Z * value.Z
    )
end

local function distance(left, right)
    return length(subtract(left, right))
end

local function spawn_transform(location, rotation)
    -- Helicopter spawn rotation only uses yaw. Supplying the equivalent FQuat
    -- keeps the deferred spawn transform native and avoids a zero/default
    -- transform before Construction Script and BeginPlay run.
    local half_yaw = math.rad(((rotation or {}).Yaw or 0.0) * 0.5)
    return {
        Rotation = {
            X = 0.0,
            Y = 0.0,
            Z = math.sin(half_yaw),
            W = math.cos(half_yaw),
        },
        Translation = copy_vector(location),
        Scale3D = { X = 1.0, Y = 1.0, Z = 1.0 },
    }
end

local function direction_transform(location, direction)
    local horizontal = math.sqrt(
        direction.X * direction.X + direction.Y * direction.Y
    )
    local pitch = math.atan(direction.Z, horizontal)
    local yaw = math.atan(direction.Y, direction.X)
    local half_pitch = pitch * 0.5
    local half_yaw = yaw * 0.5
    local sp = math.sin(half_pitch)
    local cp = math.cos(half_pitch)
    local sy = math.sin(half_yaw)
    local cy = math.cos(half_yaw)
    return {
        Rotation = {
            X = sp * sy,
            Y = -sp * cy,
            Z = cp * sy,
            W = cp * cy,
        },
        Translation = copy_vector(location),
        Scale3D = { X = 1.0, Y = 1.0, Z = 1.0 },
    }
end

local function scaled(value, multiplier)
    return {
        X = value.X * multiplier,
        Y = value.Y * multiplier,
        Z = value.Z * multiplier,
    }
end

local function normalized_direction(value)
    if value == nil
        or type(value.X) ~= "number"
        or type(value.Y) ~= "number"
        or type(value.Z) ~= "number"
    then
        return nil
    end
    local magnitude = math.sqrt(
        value.X * value.X + value.Y * value.Y + value.Z * value.Z
    )
    if magnitude <= 0.001 then
        return nil
    end
    return {
        X = value.X / magnitude,
        Y = value.Y / magnitude,
        Z = value.Z / magnitude,
    }
end

local unwrap = UnrealParam.unwrap

local function reflected_value_text(value)
    local current = unwrap(value)
    if current == nil then
        current = value
    end
    if current == nil then
        return "<nil>"
    end
    local converted, text = pcall(function()
        return current:ToString()
    end)
    if converted and text ~= nil then
        return tostring(text)
    end
    local stringified, fallback = pcall(tostring, current)
    return stringified and fallback or "<unprintable>"
end

-- 신원 비교용 평문 판독. 래퍼 문자열(RemoteUnrealParam·유저데이터
-- 주소·FString 래퍼)은 비교 불능이므로 nil 로 강등한다 - 0.7.4
-- 실게임에서 PlayerName 판독이 래퍼 문자열로 나와 로컬 지도 아이콘을
-- 원격으로 오판했다(outcome=remote_icon 실증, TMap Find 의 ToString
-- 결함과 동족).
local function comparable_text(value)
    local text = reflected_value_text(value)
    if type(text) ~= "string"
        or text == ""
        or text == "<nil>"
        or text == "<unprintable>"
        or text:find("RemoteUnrealParam", 1, true) ~= nil
        or text:find("userdata", 1, true) ~= nil
        or text:find("FString", 1, true) ~= nil
    then
        return nil
    end
    return text
end

local function read_reflected_validity(object)
    return object:IsValid()
end

local function invoke_reflected_method(object, method_name, ...)
    return object[method_name](object, ...)
end

local function reflected_call(object, method_name, ...)
    -- This compact route bypasses UE:method. Its callers use UObject game
    -- functions, not FName/RemoteUnrealParam operations; validate before the
    -- __index lookup, including diagnostic snapshots and delayed readbacks.
    if type(object) == "userdata"
        or (type(object) == "table" and rawget(object, "IsValid") ~= nil)
    then
        local checked, live = pcall(read_reflected_validity, object)
        if not checked or live ~= true then
            return false, nil, "reflection owner is not verified live"
        end
    end
    -- This helper exposes only the first return value. Forward varargs through
    -- pcall directly; do not allocate two packs and capture closures per read.
    local dispatched, value = pcall(invoke_reflected_method, object, method_name, ...)
    if dispatched ~= true then
        return false, nil, reflected_value_text(value)
    end
    return true, value, nil
end

Support.log_enabled = log_enabled
Support.partner_predeployment_actor_key = partner_predeployment_actor_key
Support.non_nil = non_nil
Support.copy_vector = copy_vector
Support.same_vector = same_vector
Support.add = add
Support.subtract = subtract
Support.length = length
Support.distance = distance
Support.spawn_transform = spawn_transform
Support.direction_transform = direction_transform
Support.scaled = scaled
Support.normalized_direction = normalized_direction
Support.unwrap = unwrap
Support.reflected_value_text = reflected_value_text
Support.comparable_text = comparable_text
Support.reflected_call = reflected_call

return Support
