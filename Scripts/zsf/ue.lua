local Profiler = require("zsf.profiler")
local Result = require("zsf.result")
local UnrealParam = require("zsf.unreal_param")
local ue_helpers_loaded, UEHelpers = pcall(require, "UEHelpers")

local UE = {}
UE.__index = UE

local ASSET_REGISTRY_HELPERS =
    "/Script/AssetRegistry.Default__AssetRegistryHelpers"

local function non_nil(value)
    return value ~= nil, "UE call returned nil"
end

function UE.new(api)
    return setmetatable({ api = api }, UE)
end

local function read_validity(object)
    return object:IsValid()
end

local function verified_live(value)
    return type(value) == "boolean" and value == true, "object is invalid"
end

function UE:is_valid(object)
    if Profiler.enabled then
        Profiler.tally("ue_is_valid")
    end
    if object == nil then
        return Result.err("object_missing", "object is nil", "object_is_valid")
    end
    return Result.call(
        "object_is_valid",
        read_validity,
        verified_live,
        object
    )
end

function UE:find_all(class_name)
    if type(self.api.FindAllOf) ~= "function" then
        return Result.err("find_api_unavailable", class_name, "find_all")
    end
    local found = Result.call(
        "find_all:" .. class_name,
        function()
            return self.api.FindAllOf(class_name)
        end,
        nil
    )
    if not found.ok then
        return found
    end
    if found.value == nil then
        return Result.ok({}, "find_all_empty", "find_all")
    end
    return found
end

function UE:find_first(class_name)
    if type(self.api.FindFirstOf) ~= "function" then
        return Result.err("find_api_unavailable", class_name, "find_first")
    end
    local found = Result.call(
        "find_first:" .. class_name,
        function()
            return self.api.FindFirstOf(class_name)
        end,
        non_nil
    )
    if not found.ok then
        return found
    end
    local valid = self:is_valid(found.value)
    if not valid.ok then
        if valid.code ~= "verification_failed" then
            return valid
        end
        return Result.err("object_invalid", class_name, found.operation)
    end
    return found
end

-- Read-only FAssetData for one object of a content package.
function UE:asset_data(package_name, asset_name)
    local package_fname = self:fname(package_name)
    if not package_fname.ok then
        return package_fname
    end
    local asset_fname = self:fname(asset_name)
    if not asset_fname.ok then
        return asset_fname
    end
    return Result.ok({
        PackageName = package_fname.value,
        AssetName = asset_fname.value,
    }, "asset_data", "asset_data")
end

-- StaticFindObject walks every object in the game when a name is not found
-- (22-39 ms on 1.1.1). The asset registry knows at once whether a content
-- package is in memory, so only a loaded asset goes on to the real lookup.
-- True means positively absent; any doubt leaves the answer to the lookup.
function UE:is_asset_absent(path)
    if path:sub(1, 8) == "/Script/" then
        return false
    end
    local package_name, asset_name = path:match("^(/[^.:]+)%.([^.:]+)")
    if package_name == nil then
        return false
    end
    local helpers = self:static_find(ASSET_REGISTRY_HELPERS)
    local data = helpers.ok and self:asset_data(package_name, asset_name)
        or helpers
    if not data.ok then
        return false
    end
    local loaded = self:method(
        helpers.value,
        "IsAssetLoaded",
        nil,
        data.value
    )
    return loaded.ok and loaded.value == false
end

function UE:static_find(path)
    if type(self.api.StaticFindObject) ~= "function" then
        return Result.err("static_find_unavailable", path, "static_find")
    end
    if self:is_asset_absent(path) then
        return Result.err("object_invalid", path, "static_find:" .. path)
    end
    local found = Result.call(
        "static_find:" .. path,
        function()
            return self.api.StaticFindObject(path)
        end,
        non_nil
    )
    if not found.ok then
        return found
    end
    local valid = self:is_valid(found.value)
    if not valid.ok then
        if valid.code ~= "verification_failed" then
            return valid
        end
        return Result.err("object_invalid", path, found.operation)
    end
    return found
end

function UE:load_asset(path)
    if type(self.api.LoadAsset) ~= "function" then
        return Result.err("load_asset_unavailable", path, "load_asset")
    end
    return Result.call(
        "load_asset:" .. path,
        function()
            return self.api.LoadAsset(path)
        end,
        function(loaded, was_found, did_load)
            -- UE4SS 3.x returns (UObject, was_found, did_load). Older builds
            -- returned void. Preserve that compatibility, but when the
            -- shipping runtime supplies status flags require both to be true.
            if was_found ~= nil or did_load ~= nil then
                return loaded ~= nil and was_found == true and did_load == true,
                    "asset was not found and loaded"
            end
            return loaded ~= false, "asset load dispatch failed"
        end
    )
end

function UE:fname(value)
    if type(self.api.FindOrAddFName) == "function" then
        return Result.call(
            "fname:" .. tostring(value),
            function()
                return self.api.FindOrAddFName(value)
            end,
            non_nil
        )
    end
    if not ue_helpers_loaded
        or type(UEHelpers) ~= "table"
        or type(UEHelpers.FindOrAddFName) ~= "function"
    then
        return Result.err("ue_helpers_unavailable", value, "fname")
    end
    return Result.call(
        "fname:" .. tostring(value),
        function()
            return UEHelpers.FindOrAddFName(value)
        end,
        non_nil
    )
end

function UE:load_registry_asset(package_name, asset_name)
    local helpers = self:static_find(ASSET_REGISTRY_HELPERS)
    if not helpers.ok then
        return helpers
    end
    local data = self:asset_data(package_name, asset_name)
    if not data.ok then
        return data
    end
    return self:method_object(helpers.value, "GetAsset", data.value)
end

function UE:load_blueprint_class(package_name, generated_class_name)
    if package_name:match("([^/]+)$") == nil then
        return Result.err(
            "invalid_blueprint_package",
            package_name,
            "load_blueprint_class"
        )
    end

    -- This mirrors the shipping BPModLoaderMod UE5.1 path that is already
    -- proven to load this mod's ModActor. GetAsset receives temporary
    -- read-only FAssetData (PackageName + generated AssetName); it does not
    -- mutate AssetRegistry and never touches a Blueprint CDO.
    return self:load_registry_asset(package_name, generated_class_name)
end

function UE:load_packaged_object(package_name, asset_name)
    if type(package_name) ~= "string" or package_name:match("([^/]+)$") == nil
        or type(asset_name) ~= "string" or asset_name == ""
    then
        return Result.err(
            "invalid_packaged_object",
            tostring(package_name),
            "load_packaged_object"
        )
    end
    return self:load_registry_asset(package_name, asset_name)
end

local reflection_owner_error
-- These are UE4SS wrapper operations, not reflected game functions. FName,
-- FText and RemoteUnrealParam do not share UObject's IsValid contract.
local WRAPPER_METHODS = {
    get = true, type = true, ToString = true, GetAddress = true, IsValid = true,
}

-- Keep lookup inside the protected call: UFunctions may be callable proxies,
-- and even a missing member lookup can throw. Lua's own argument stack is
-- reentrant; no shared scratch buffer or cached UFunction is introduced.
local function invoke_method(object, method_name, ...)
    local method = object[method_name]
    if method == nil then
        error("method is unavailable: " .. method_name)
    end
    return method(object, ...)
end

local function read_member(object, member_name)
    return object[member_name]
end

local function read_parameter(value)
    local ok, inner = UnrealParam.unwrap_once(value)
    if not ok then error(inner, 0) end
    return inner
end

function UE:method(object, method_name, validator, ...)
    if Profiler.enabled then
        Profiler.tally("ue_method")
    end
    if object == nil then
        return Result.err("object_missing", method_name, "ue_method")
    end
    if method_name == "get" then
        return Result.call("ue_method:get", read_parameter, validator, object)
    end
    if not WRAPPER_METHODS[method_name] then
        local rejected = reflection_owner_error(object, method_name, "ue_method")
        if rejected ~= nil then return rejected end
    end
    return Result.call(
        "ue_method:" .. method_name,
        invoke_method,
        validator,
        object,
        method_name,
        ...
    )
end

-- A Lua pcall cannot contain a native access violation in UE4SS __index.
-- Check the current owner before entering reflection, not only the returned
-- value afterward. Do not cache a previous callback's validity verdict.
-- Plain Lua value tables (e.g. GetHP().Value in adapters) remain supported;
-- native userdata must implement the UE4SS IsValid contract.
reflection_owner_error = function(object, member_name, operation)
    if type(object) ~= "userdata"
        and (type(object) ~= "table" or rawget(object, "IsValid") == nil)
    then
        return nil
    end
    if Profiler.enabled then
        Profiler.tally("ue_is_valid")
    end
    -- Successful owner checks are internal gates, not public Result values.
    -- Keep the same fresh strict-true check without allocating a success
    -- Result, values array, metadata or per-call validation closure. Failure
    -- still carries the public IsValid diagnosis, without probing twice.
    local checked, live = pcall(read_validity, object)
    if checked and live == true then
        return nil
    end
    local valid = Result.err(
        checked and "verification_failed" or "dispatch_failed",
        checked and "object is invalid" or live,
        "object_is_valid"
    )
    return Result.err(
        "object_invalid",
        "reflection owner is not verified live: " .. member_name,
        operation,
        { validation = valid }
    )
end

function UE:member(object, member_name, validator)
    if Profiler.enabled then
        Profiler.tally("ue_member")
    end
    if object == nil then
        return Result.err("object_missing", member_name, "ue_member")
    end
    local rejected = reflection_owner_error(object, member_name, "ue_member")
    if rejected ~= nil then return rejected end
    return Result.call(
        "ue_member:" .. member_name,
        read_member,
        validator,
        object,
        member_name
    )
end

function UE:set_member(object, member_name, value, validator)
    if Profiler.enabled then
        Profiler.tally("ue_set_member")
    end
    if object == nil then
        return Result.err("object_missing", member_name, "ue_set_member")
    end
    local rejected = reflection_owner_error(object, member_name, "ue_set_member")
    if rejected ~= nil then return rejected end
    return Result.call(
        "ue_set_member:" .. member_name,
        function()
            object[member_name] = value
            -- A reflected setter may invoke engine callbacks synchronously.
            -- Do not read back through an owner invalidated by that setter.
            local lost = reflection_owner_error(object, member_name, "ue_set_member")
            if lost ~= nil then error(lost.message) end
            return object[member_name]
        end,
        validator or function(observed)
            return observed == value,
                "member readback differs from the requested value"
        end
    )
end

function UE:method_object(object, method_name, ...)
    local dispatched = self:method(object, method_name, nil, ...)
    if not dispatched.ok then
        return dispatched
    end
    if dispatched.value == nil then
        return Result.err(
            "verification_failed",
            method_name .. " returned nil instead of a UObject",
            dispatched.operation,
            { dispatch = dispatched }
        )
    end

    local valid = self:is_valid(dispatched.value)
    if not valid.ok then
        return Result.err(
            "verification_failed",
            method_name .. " returned an invalid UObject: "
                .. tostring(valid.message or valid.code),
            dispatched.operation,
            { dispatch = dispatched, validation = valid }
        )
    end
    return Result.ok(
        dispatched.value,
        "verified_object",
        dispatched.operation,
        { dispatch = dispatched, validation = valid }
    )
end

function UE:address(object)
    return self:method(object, "GetAddress", non_nil)
end

function UE:unwrap_once(value)
    if value == nil then
        return Result.err("object_missing", "value is nil", "ue_unwrap_once")
    end
    return self:method(value, "get", non_nil)
end

function UE:text(value)
    if value == nil then
        return Result.err("text_missing", "value is nil", "ue_text")
    end
    if type(value) == "string" then
        return Result.ok(value, "text_string", "ue_text")
    end

    local converted = self:method(value, "ToString", non_nil)
    if converted.ok then
        converted.value = tostring(converted.value)
        converted.values[1] = converted.value
    end
    return converted
end

function UE:describe_object(object)
    local description = {
        address = "unavailable",
        class = "unavailable",
        full_name = "unavailable",
        lua_type = type(object),
        valid = "UNKNOWN",
    }
    if object == nil then
        description.valid = false
        return description
    end

    local valid = self:is_valid(object)
    if valid.ok then
        description.valid = true
    elseif valid.code == "verification_failed" then
        description.valid = false
    end
    if not valid.ok then
        return description
    end

    local full_name = self:method(object, "GetFullName", non_nil)
    if full_name.ok then
        description.full_name = tostring(full_name.value)
    end

    local class = self:method(object, "GetClass", non_nil)
    if class.ok and self:is_valid(class.value).ok then
        local class_name = self:method(class.value, "GetFullName", non_nil)
        if class_name.ok then
            description.class = tostring(class_name.value)
        end
    end

    local address = self:address(object)
    if address.ok then
        description.address = tostring(address.value)
    end
    return description
end

function UE:describe_member(object, member_name)
    local description = {
        lua_type = "nil",
        name = member_name,
        present = false,
        ue_type = "unavailable",
        valid = "UNKNOWN",
    }
    if object == nil then
        return description
    end
    -- A diagnostic lookup is still native reflection. Never use it to
    -- investigate an object after its own validity check has failed.
    if not self:is_valid(object).ok then
        return description
    end

    local lookup = Result.call(
        "ue_member_lookup:" .. member_name,
        function()
            return object[member_name]
        end
    )
    if not lookup.ok or lookup.value == nil then
        return description
    end

    local member = lookup.value
    description.present = true
    description.lua_type = type(member)

    local ue_type = self:method(member, "type", non_nil)
    if ue_type.ok then
        description.ue_type = tostring(ue_type.value)
    end

    local valid = self:is_valid(member)
    if valid.ok then
        description.valid = true
    elseif valid.code == "verification_failed" then
        description.valid = false
    end
    return description
end

return UE
