local UE = {}

local function packed_call(callback)
    local packed = table.pack(pcall(callback))
    if packed[1] ~= true then
        return false, nil, tostring(packed[2])
    end
    return true, packed[2], nil
end

function UE.is_valid(object)
    if object == nil then
        return false
    end
    local ok, value = packed_call(function()
        return object:IsValid()
    end)
    return ok and value == true
end

function UE.method(object, method_name, ...)
    if not UE.is_valid(object) then
        return false, nil, "object is missing or invalid"
    end
    local arguments = table.pack(...)
    return packed_call(function()
        local method = object[method_name]
        if method == nil then
            error("method is unavailable: " .. method_name)
        end
        return method(object, table.unpack(arguments, 1, arguments.n))
    end)
end

function UE.member(object, member_name)
    if not UE.is_valid(object) then
        return false, nil, "object is missing or invalid"
    end
    return packed_call(function()
        return object[member_name]
    end)
end

function UE.object_method(object, method_name, ...)
    local ok, value, call_error = UE.method(object, method_name, ...)
    if not ok then
        return false, nil, call_error
    end
    if not UE.is_valid(value) then
        return false, nil, method_name .. " returned no valid UObject"
    end
    return true, value, nil
end

function UE.find_first(class_name)
    if type(FindFirstOf) ~= "function" then
        return false, nil, "FindFirstOf is unavailable"
    end
    local ok, object, find_error = packed_call(function()
        return FindFirstOf(class_name)
    end)
    if not ok or not UE.is_valid(object) then
        return false, nil, find_error or "no valid " .. class_name .. " object"
    end
    return true, object, nil
end

function UE.find_all(class_name)
    if type(FindAllOf) ~= "function" then
        return false, nil, "FindAllOf is unavailable"
    end
    local ok, objects, find_error = packed_call(function()
        return FindAllOf(class_name)
    end)
    if not ok or type(objects) ~= "table" then
        return false, nil, find_error or "no object list for " .. class_name
    end
    local valid = {}
    for _, object in pairs(objects) do
        if UE.is_valid(object) then
            valid[#valid + 1] = object
        end
    end
    if #valid == 0 then
        return false, nil, "no valid " .. class_name .. " object"
    end
    return true, valid, nil
end

function UE.static_find(path)
    if type(StaticFindObject) ~= "function" then
        return false, nil, "StaticFindObject is unavailable"
    end
    local ok, object, find_error = packed_call(function()
        return StaticFindObject(path)
    end)
    if not ok or not UE.is_valid(object) then
        return false, nil, find_error or "no valid object at " .. path
    end
    return true, object, nil
end

function UE.unwrap(value)
    if value == nil then
        return nil
    end
    local ok, unwrapped = packed_call(function()
        local getter = value.get
        if getter == nil then
            return nil
        end
        return getter(value)
    end)
    if ok and UE.is_valid(unwrapped) then
        return unwrapped
    end
    if UE.is_valid(value) then
        return value
    end
    return nil
end

function UE.scalar(value)
    local current = value
    local kind = type(current)
    if current == nil
        or kind == "string"
        or kind == "number"
        or kind == "boolean"
    then
        return true, current, nil
    end

    local ok, unwrapped = packed_call(function()
        local getter = current.get
        if getter == nil then
            return nil
        end
        return getter(current)
    end)
    if ok then
        local unwrapped_kind = type(unwrapped)
        if unwrapped == nil
            or unwrapped_kind == "string"
            or unwrapped_kind == "number"
            or unwrapped_kind == "boolean"
        then
            return true, unwrapped, nil
        end
        current = unwrapped
    end

    local text = UE.text(current)
    if text ~= nil then
        return true, text, nil
    end
    return false, nil, "value is not a supported scalar"
end

function UE.address(object)
    local ok, value = UE.method(object, "GetAddress")
    if not ok or value == nil then
        return nil
    end
    return tostring(value)
end

function UE.stable_address(object)
    if not UE.is_valid(object) then
        return nil, "object is invalid"
    end
    local first = UE.address(object)
    local second = UE.address(object)
    if first == nil or second == nil or first ~= second then
        return nil, "object address was unavailable or unstable"
    end
    return first, nil
end

function UE.text(value)
    if value == nil then
        return nil
    end
    if type(value) == "string" then
        return value
    end
    local ok, text = packed_call(function()
        local method = value.ToString
        if method == nil then
            return nil
        end
        return method(value)
    end)
    if ok and text ~= nil then
        return tostring(text)
    end
    return tostring(value)
end

function UE.describe(object)
    local description = {
        valid = UE.is_valid(object),
    }
    if not description.valid then
        return description
    end

    description.address = UE.address(object)
    local name_ok, full_name = UE.method(object, "GetFullName")
    if name_ok and full_name ~= nil then
        description.full_name = tostring(full_name)
    end
    local class_ok, class = UE.method(object, "GetClass")
    if class_ok and UE.is_valid(class) then
        local class_name_ok, class_name = UE.method(class, "GetFullName")
        if class_name_ok and class_name ~= nil then
            description.class = tostring(class_name)
        end
    end
    return description
end

return UE
