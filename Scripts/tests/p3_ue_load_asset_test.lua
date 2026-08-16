package.path = "./?.lua;./?/init.lua;" .. package.path

local UE = require("zsf.ue")

local function assert_equal(actual, expected, message)
    if actual ~= expected then
        error((message or "values differ") .. ": expected="
            .. tostring(expected) .. " actual=" .. tostring(actual))
    end
end

local loaded_class = {
    IsValid = function() return true end,
}
local modern = UE.new({
    LoadAsset = function(path)
        assert_equal(path, "/Game/Test/BP_Test.BP_Test_C", "asset path")
        return loaded_class, true, true
    end,
})
local result = modern:load_asset("/Game/Test/BP_Test.BP_Test_C")
assert_equal(result.ok, true, "modern load succeeds")
assert_equal(result.value, loaded_class, "modern load returns UObject")
assert_equal(result.values[2], true, "found flag is retained")
assert_equal(result.values[3], true, "loaded flag is retained")

local missing = UE.new({
    LoadAsset = function()
        return nil, false, false
    end,
})
assert_equal(missing:load_asset("/Game/Test/Missing").ok, false,
    "missing asset fails verification")

local legacy = UE.new({
    LoadAsset = function() return nil end,
})
assert_equal(legacy:load_asset("/Game/Test/Legacy").ok, true,
    "legacy void LoadAsset remains dispatch-compatible")

local helpers = {
    IsValid = function() return true end,
    GetAsset = function(_, asset_data)
        if asset_data.PackageName == "/Game/Test/BP_Test" then
            assert_equal(asset_data.AssetName, "BP_Test_C",
                "AssetData generated class name")
        else
            assert_equal(asset_data.PackageName, "/Game/Test/T_Test",
                "packaged object AssetData package name")
            assert_equal(asset_data.AssetName, "T_Test",
                "packaged object AssetData asset name")
        end
        return loaded_class
    end,
}
local blueprint_api = UE.new({
    StaticFindObject = function(path)
        if path == "/Script/AssetRegistry.Default__AssetRegistryHelpers" then
            return helpers
        end
        return nil
    end,
    FindOrAddFName = function(value) return value end,
})
local class_result = blueprint_api:load_blueprint_class(
    "/Game/Test/BP_Test",
    "BP_Test_C"
)
assert_equal(class_result.ok, true, "read-only Blueprint class load succeeds")
assert_equal(class_result.value, loaded_class,
    "read-only Blueprint class load returns UClass")

local texture_result = blueprint_api:load_packaged_object(
    "/Game/Test/T_Test",
    "T_Test"
)
assert_equal(texture_result.ok, true,
    "read-only packaged object load succeeds")
assert_equal(texture_result.value, loaded_class,
    "read-only packaged object load returns UObject")

print("PASS p3_ue_load_asset_test")
