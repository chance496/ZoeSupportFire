local UnrealParam = {}

local function wrapper_type(value)
    return value:type()
end

local function read_parameter(value)
    return value:get()
end

-- UE4SS 2281fa31 resolves registered wrapper methods before reflected members.
-- UObject:type() returns a literal without reading the engine object. UObject
-- has no get(): probing it enters FindProperty even when its owner has expired.
-- Only synchronous Unreal parameter wrappers may enter that getter path.
-- UE4SS 4.0.0 gave UObject an __eq that reads the other userdata as an object
-- with a vtable. Parameter wrappers have none, so `inner == wrapper` is a
-- native access violation that pcall cannot catch. Compare a value with its
-- wrapper through rawequal only.
function UnrealParam.unwrap_once(value)
    local kind = type(value)
    if kind == "table" then
        -- Lua adapters/mocks expose their getter directly. Never probe a
        -- foreign __index to discover whether a value can be unwrapped.
        local getter = rawget(value, "get")
        if type(getter) ~= "function" then return false, "not_unreal_parameter" end
        return pcall(getter, value)
    end
    if kind ~= "userdata" then return false, "not_unreal_parameter" end
    local checked, name = pcall(wrapper_type, value)
    if not checked or (name ~= "RemoteUnrealParam" and name ~= "LocalUnrealParam") then
        return false, "not_unreal_parameter"
    end
    return pcall(read_parameter, value)
end

function UnrealParam.unwrap(value)
    local ok, inner = UnrealParam.unwrap_once(value)
    if ok then return inner end
    return value
end

return UnrealParam
