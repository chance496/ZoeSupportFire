local Result = require("zsf.result")
local ue_helpers_loaded, UEHelpers = pcall(require, "UEHelpers")

local UE = {}
UE.__index = UE

local function non_nil(value)
    return value ~= nil, "UE call returned nil"
end

local ASSET_REGISTRY_HELPERS =
    "/Script/AssetRegistry.Default__AssetRegistryHelpers"

function UE.new(api)
    return setmetatable({ api = api }, UE)
end

function UE:is_valid(object)
    if object == nil then
        return Result.err("object_missing", "object is nil", "object_is_valid")
    end
    return Result.call(
        "object_is_valid",
        function()
            return object:IsValid()
        end,
        function(value)
            return type(value) == "boolean" and value == true,
                "object is invalid"
        end
    )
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

function UE:static_find(path)
    if type(self.api.StaticFindObject) ~= "function" then
        return Result.err("static_find_unavailable", path, "static_find")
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
            local loaded = self.api.LoadAsset(path)
            if loaded == nil then
                return true
            end
            return loaded
        end,
        function(value)
            return value ~= nil and value ~= false,
                "asset load dispatch failed"
        end
    )
end

function UE:fname(value)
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

function UE:load_blueprint_class(package_name, generated_class_name)
    local helpers = self:static_find(ASSET_REGISTRY_HELPERS)
    if not helpers.ok then
        return Result.err(
            "asset_registry_helpers_unavailable",
            helpers.message or helpers.code,
            "load_blueprint_class"
        )
    end
    local package_fname = self:fname(package_name)
    local class_fname = self:fname(generated_class_name)
    if not package_fname.ok or not class_fname.ok then
        return Result.err(
            "blueprint_asset_name_invalid",
            (package_fname.message or package_fname.code)
                .. "|" .. (class_fname.message or class_fname.code),
            "load_blueprint_class"
        )
    end
    return self:method_object(
        helpers.value,
        "GetAsset",
        {
            PackageName = package_fname.value,
            AssetName = class_fname.value,
        }
    )
end

function UE:method(object, method_name, validator, ...)
    if object == nil then
        return Result.err("object_missing", method_name, "ue_method")
    end
    local arguments = table.pack(...)
    return Result.call(
        "ue_method:" .. method_name,
        function()
            local method = object[method_name]
            if method == nil then
                error("method is unavailable: " .. method_name)
            end
            return method(object, table.unpack(arguments, 1, arguments.n))
        end,
        validator
    )
end

function UE:member(object, member_name, validator)
    if object == nil then
        return Result.err("object_missing", member_name, "ue_member")
    end
    return Result.call(
        "ue_member:" .. member_name,
        function()
            return object[member_name]
        end,
        validator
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

    local full_name = self:method(object, "GetFullName", non_nil)
    if full_name.ok then
        description.full_name = tostring(full_name.value)
    end

    local class = self:method(object, "GetClass", non_nil)
    if class.ok then
        local class_name = self:method(class.value, "GetFullName", non_nil)
        if class_name.ok then
            description.class = tostring(class_name.value)
        else
            description.class = tostring(class.value)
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
