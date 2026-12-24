package.path = "./?.lua;./?/init.lua;" .. package.path

local UE = require("zsf.ue")
local ue = UE.new({})

-- A poisoned __index counts entry into native reflection. Throwing is only
-- the test stand-in: the submitted native AV crossed three Lua pcalls.
local function poisoned(validity)
    local calls = { reads = 0, writes = 0, checks = 0 }
    local object = { IsValid = function()
        calls.checks = calls.checks + 1
        if validity == "throw" then error("validity unavailable") end
        return validity
    end }
    return setmetatable(object, {
        __index = function()
            calls.reads = calls.reads + 1
            error("native reflection would touch an expired object")
        end,
        __newindex = function()
            calls.writes = calls.writes + 1
            error("native reflection would write an expired object")
        end,
    }), calls
end

for _, validity in ipairs({ false, "throw", "unknown" }) do
    for _, operation in ipairs({ "member", "set_member", "method", "method_object",
        "describe_object", "describe_member" }) do
        local object, calls = poisoned(validity)
        local result
        if operation == "member" then
            result = ue:member(object, "TargetActor", nil)
        elseif operation == "set_member" then
            result = ue:set_member(object, "Enabled", true)
        elseif operation == "method_object" then
            result = ue:method_object(object, "GetController")
        elseif operation == "method" then
            result = ue:method(object, "SetActorHiddenInGame", nil, false)
        elseif operation == "describe_object" then
            result = ue:describe_object(object)
        else
            result = ue:describe_member(object, "TargetActor")
        end
        assert(calls.reads == 0 and calls.writes == 0,
            operation .. " accessed a non-live reflection owner")
        assert(calls.checks == 1, operation .. " must check current validity")
        if operation:sub(1, 8) ~= "describe" then
            assert(result.ok == false, operation .. " accepted invalid owner")
        end
    end
end

-- Never cache validity across delayed executions, even for the same wrapper.
local alive = true
local accesses = 0
local changing = setmetatable({ IsValid = function() return alive end }, {
    __index = function(_, key)
        accesses = accesses + 1
        assert(alive, "object expired since the previous callback")
        if key == "Value" then return false end
    end,
})
local first = ue:member(changing, "Value", function(value) return value == false end)
assert(first.ok and first.value == false and accesses == 1)
alive = false
assert(not ue:member(changing, "Value", nil).ok and accesses == 1)

-- A synchronous setter can invalidate the owner before the readback.
local setter_alive, setter_reads = true, 0
local invalidating_setter = setmetatable({
    IsValid = function() return setter_alive end,
}, {
    __newindex = function() setter_alive = false end,
    __index = function() setter_reads = setter_reads + 1; error('expired readback') end,
})
assert(not ue:set_member(invalidating_setter, 'Enabled', true).ok)
assert(setter_reads == 0, 'setter invalidation was ignored before readback')

-- Diagnostics must validate a returned class before asking for its name.
local bad_class, class_calls = poisoned(false)
local owner = {
    IsValid = function() return true end,
    GetFullName = function() return "Object /Test.Owner" end,
    GetClass = function() return bad_class end,
    GetAddress = function() return 1234 end,
}
local description = ue:describe_object(owner)
assert(description.valid == true and description.full_name == "Object /Test.Owner")
assert(description.class == "unavailable" and class_calls.reads == 0)

-- Plain Lua value tables and normal callable methods remain supported.
local value = { Value = 42 }
assert(ue:member(value, "Value", nil).value == 42)
assert(ue:set_member(value, "Value", 43).ok and value.Value == 43)
local child = { IsValid = function() return true end }
local proxy = setmetatable({}, { __call = function() return child end })
assert(ue:method_object({ GetController = proxy }, "GetController").value == child)
assert(ue:method({ ToString = function() return "value" end }, "ToString").value == "value")

-- Helicopter's compact reflection route must obey the same owner fence.
local Helicopter = require('zsf.helicopter.service')
local helicopter = Helicopter.new({}, ue, { emit = function() end }, {}, {})
local invalid_partner, partner_calls = poisoned(false)
local partner = helicopter:partner_component_snapshot(invalid_partner, nil, 'verify')
assert(partner_calls.reads == 0, 'helicopter snapshot reflected an expired component')
assert(partner.skill_name == '<unavailable>')

print("PASS p2_ue_reflection_lifetime_test invalid_owner=true no_native_lookup=true no_validity_cache=true class_guard=true value_compatibility=true")
