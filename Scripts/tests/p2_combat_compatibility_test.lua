package.path = "./?.lua;./?/init.lua;" .. package.path

local MissileSalvo = require("zsf.combat.missile_salvo")
local DodgeCounter = require("zsf.combat.dodge_counter")
local UE = require("zsf.ue")
local logger = { emit = function() end }
local failures = {}

local function equal(actual, expected, label)
    assert(actual == expected, label .. ": expected=" .. tostring(expected)
        .. " actual=" .. tostring(actual))
end

local function check(label, callback)
    local ok, failure = pcall(callback)
    if not ok then failures[#failures + 1] = label .. ": " .. tostring(failure) end
end

local function live(fields)
    fields.IsValid = function() return true end
    return fields
end

check("pre-existing damage reaction belongs to its original owner", function()
    local reaction = live({ IsIgnoreDamageRolling = true })
    local controller = live({ GetComponentByClass = function() return reaction end })
    local zoe = live({ GetController = function() return controller end,
        GetCharacterMovement = function() return nil end,
        GetCharacterParameterComponent = function() return nil end })
    local ue = UE.new({ StaticFindObject = function() return live({}) end })
    local salvo = MissileSalvo.new({ zoe = {} }, ue, logger)
    salvo.zoe_component = function() return nil end
    salvo.get_shooter = function() return nil end
    salvo:acquire_protection(zoe)
    salvo:release_protection()
    equal(reaction.IsIgnoreDamageRolling, true,
        "a value we did not change must not be reclaimed as an orphan")
end)

check("a failed roll does not prove ownership of a true reaction flag", function()
    local reaction = live({ IsIgnoreDamageRolling = true })
    local controller = live({ GetComponentByClass = function() return reaction end })
    local actor = live({ GetController = function() return controller end })
    local ue = UE.new({ StaticFindObject = function() return live({}) end })
    local dodge = DodgeCounter.new({}, ue, logger)
    dodge:repair_orphaned_rolling_flag(actor)
    equal(reaction.IsIgnoreDamageRolling, true,
        "stock actions and external mods may own the pre-existing flag")
end)

for _, changed in ipairs({ false, true }) do
    check("salvo release respects later writes " .. tostring(changed), function()
        local reaction = live({ DisableLargeDown = not changed })
        local ai_reaction = live({ IsIgnoreDamageRolling = not changed })
        local parameter = live({ AdditionalEnemyReceiveDamageRate = changed and 0.8 or 0.5 })
        local resets = 0
        local shooter = live({ OverrideWeaponType = changed and 9 or 14,
            ResetOverrideWeaponType = function() resets = resets + 1 end })
        local salvo = MissileSalvo.new({}, UE.new({}), logger)
        salvo.protection = {
            large_down_owned = true, large_down_original = false, reaction = reaction,
            ignore_rolling_owned = true, ignore_rolling_original = false,
            ai_reaction = ai_reaction,
            damage_rate_owned = true, damage_rate_original = 1.0, parameter = parameter,
            pose_override_owned = true, shooter = shooter,
        }
        salvo:release_protection()
        equal(parameter.AdditionalEnemyReceiveDamageRate, changed and 0.8 or 1.0,
            "later incoming damage modifier survives our release")
        equal(resets, changed and 0 or 1,
            "later weapon pose survives while our own pose is reset")
        equal(reaction.DisableLargeDown, false, "large down restored or retained")
        equal(ai_reaction.IsIgnoreDamageRolling, false, "rolling restored or retained")
    end)
end

for _, changed in ipairs({ false, true }) do
    check("dodge collision release respects later writes " .. tostring(changed), function()
        local response = changed and 1 or 0
        local writes = 0
        local component = live({
            GetCollisionResponseToChannel = function() return response end,
            SetCollisionResponseToChannel = function(_, _, value)
                writes = writes + 1
                response = value
            end,
        })
        local dodge = DodgeCounter.new({}, UE.new({}), logger)
        dodge.bullet_collision_snapshot = { actor_address = "zoe", components = {
            { component = component, response = 2 },
        } }
        local released = dodge:restore_owned_bullet_collision("compatibility_test")
        equal(released.ok, true, "release succeeds when another owner took over")
        equal(response, changed and 1 or 2, "later collision response survives")
        equal(writes, changed and 0 or 1, "only our collision override is restored")
    end)
end

check("unreadable values do not authorize a release write", function()
    local pose_resets, collision_writes = 0, 0
    local shooter = live({ ResetOverrideWeaponType = function()
        pose_resets = pose_resets + 1
    end })
    setmetatable(shooter, { __index = function() error("property unavailable") end })
    local salvo = MissileSalvo.new({}, UE.new({}), logger)
    salvo.protection = { pose_override_owned = true, shooter = shooter }
    salvo:release_protection()
    equal(pose_resets, 0, "unreadable pose is not assumed to be ours")
    local component = live({
        GetCollisionResponseToChannel = function() error("property unavailable") end,
        SetCollisionResponseToChannel = function()
            collision_writes = collision_writes + 1
        end,
    })
    local dodge = DodgeCounter.new({}, UE.new({}), logger)
    dodge.bullet_collision_snapshot = { components = {
        { component = component, response = 2 },
    } }
    local released = dodge:restore_owned_bullet_collision("unreadable_test")
    equal(released.ok, false, "collision read failure remains observable")
    equal(collision_writes, 0, "unreadable collision is not assumed to be ours")
end)

assert(#failures == 0, table.concat(failures, "\n"))
print("PASS p2_combat_compatibility_test prior_owner=true intervening_write=true owned_restore=true")
