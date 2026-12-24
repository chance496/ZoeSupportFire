package.path = "./?.lua;./?/init.lua;" .. package.path

-- StaticFindObject walks every object in the game when the name is not found:
-- 22-39 ms per miss on 1.1.1, in the middle of a fight. Content that is not in
-- memory must be recognised without that walk.
local UE = require("zsf.ue")

local HELPERS = "/Script/AssetRegistry.Default__AssetRegistryHelpers"
local BLUEPRINT = "/Game/Pal/Blueprint/Weapon/BP_Launcher"
local CLASS = BLUEPRINT .. ".BP_Launcher_C"

local function live(name)
    return { name = name, IsValid = function() return true end }
end

local function fixture(loaded)
    local seen = { searched = {}, asked = {} }
    local objects = {
        [CLASS] = live("class"),
        [CLASS .. ":ReceiveBeginPlay"] = live("function"),
        ["/Script/Pal.PalUtility"] = live("native"),
    }
    local helpers = live("helpers")
    objects[HELPERS] = helpers
    function helpers.IsAssetLoaded(_, data)
        seen.asked[#seen.asked + 1] = data.PackageName .. "|" .. data.AssetName
        if loaded == "broken" then error("binding failure") end
        return loaded
    end
    local api = {
        FindOrAddFName = function(value) return value end,
        StaticFindObject = function(path)
            if path ~= HELPERS then
                seen.searched[#seen.searched + 1] = path
            end
            return objects[path]
        end,
    }
    return UE.new(api), seen, objects, helpers
end

-- Not in memory: answered by the asset registry, no walk through all objects.
do
    local ue, seen = fixture(false)
    for _, path in ipairs({ CLASS, CLASS .. ":ReceiveBeginPlay" }) do
        local found = ue:static_find(path)
        assert(found.ok == false and found.value == nil, "missing asset was reported as found")
        assert(found.code == "object_invalid", "missing asset changed its result code: " .. tostring(found.code))
    end
    assert(#seen.searched == 0, "a missing asset still searched every object")
    assert(seen.asked[1] == BLUEPRINT .. "|BP_Launcher_C", "wrong asset asked: " .. tostring(seen.asked[1]))
    assert(seen.asked[2] == seen.asked[1], "a function is looked up through its class")
end

-- In memory: the ordinary lookup returns the object itself.
do
    local ue, seen, objects = fixture(true)
    assert(ue:static_find(CLASS).value == objects[CLASS])
    assert(ue:static_find(CLASS .. ":ReceiveBeginPlay").value == objects[CLASS .. ":ReceiveBeginPlay"])
    assert(#seen.searched == 2)
end

-- Native classes are always in memory and are not asked for.
do
    local ue, seen, objects = fixture(false)
    assert(ue:static_find("/Script/Pal.PalUtility").value == objects["/Script/Pal.PalUtility"])
    assert(#seen.asked == 0, "a native class was asked for in the asset registry")
end

-- Without a usable answer from the registry the old lookup still decides.
do
    local ue, seen, objects, helpers = fixture("broken")
    assert(ue:static_find(CLASS).value == objects[CLASS], "a failing registry hid a loaded asset")
    helpers.IsAssetLoaded = nil
    assert(ue:static_find(CLASS).value == objects[CLASS])
    objects[HELPERS] = nil
    assert(ue:static_find(CLASS).value == objects[CLASS])
    assert(#seen.searched == 3)
end

print("PASS p2_asset_lookup_test")
