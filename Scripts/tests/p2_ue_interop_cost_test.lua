package.path = "./?.lua;./?/init.lua;" .. package.path

local Result = require("zsf.result")
local UE = require("zsf.ue")
local Profiler = require("zsf.profiler")
local ue = UE.new({})

local function equal(actual, expected, label)
    assert(actual == expected, label .. ": expected=" .. tostring(expected)
        .. " actual=" .. tostring(actual))
end

local function check_values(expected, ...)
    equal(select("#", ...), expected.n, "argument/return arity")
    for index = 1, expected.n do
        equal(select(index, ...), expected[index], "argument/return " .. index)
    end
end

local argument_cases = {
    { n = 0 }, { n = 1 }, { n = 1, false },
    { n = 5, "first", nil, false, 0, nil },
}
local many = { n = 64 }
for index = 1, many.n do
    if index % 3 ~= 0 then many[index] = index end
end
argument_cases[#argument_cases + 1] = many
for _, expected in ipairs(argument_cases) do
    local function echo(...)
        check_values(expected, ...)
        return ...
    end
    local function accepted(...)
        check_values(expected, ...)
        return true
    end
    for _, verified in ipairs({ false, true }) do
        local result = Result.call("forwarded_arguments", echo,
            verified and accepted or nil, table.unpack(expected, 1, expected.n))
        equal(result.ok, true, "argument forwarding succeeded")
        equal(result.verified, verified, "verification contract")
        check_values(expected, table.unpack(result.values, 1, result.values.n))
        local owner = { IsValid = function() return true end }
        owner.Echo = setmetatable({}, { __call = function(_, observed_owner, ...)
            equal(observed_owner, owner, "callable UFunction owner")
            return echo(...)
        end })
        result = ue:method(owner, "Echo", verified and accepted or nil,
            table.unpack(expected, 1, expected.n))
        equal(result.ok, true, "UFunction dispatch succeeded")
        check_values(expected, table.unpack(result.values, 1, result.values.n))
    end
end

-- Reentrant engine callbacks must not share mutable argument or result buffers.
local child = { Value = "child", IsValid = function() return true end }
child.Read = function(self, ...) return self.Value, ... end
local parent = { IsValid = child.IsValid }
parent.Read = function(self, ...)
    equal(self, parent, "outer owner")
    local nested = ue:method(child, "Read", nil, nil, "nested", nil)
    equal(nested.ok, true, "nested dispatch")
    equal(nested.values.n, 4, "nested return arity")
    return ..., nested
end
local outer = ue:method(parent, "Read", nil, "outer")
equal(outer.ok, true, "outer dispatch")
equal(outer.value, "outer", "outer arguments unchanged")
equal(outer.values[2].value, "child", "independent inner result")
local later = ue:method(parent, "Read", nil, false)
equal(later.value, false, "subsequent false value")
equal(outer.value, "outer", "subsequent call does not mutate old result")
equal(outer.meta == later.meta, false, "independent metadata")

-- The lighter owner fence keeps the public failure diagnosis, exactly one
-- current IsValid call and zero reflected lookups after any failed verdict.
for _, verdict in ipairs({ false, "unknown", 1, "throw" }) do
    local checks, lookups = 0, 0
    local invalid = setmetatable({ IsValid = function()
        checks = checks + 1
        if verdict == "throw" then error("owner validation failed", 0) end
        return verdict
    end }, { __index = function() lookups = lookups + 1; error("expired access") end })
    local public = ue:is_valid(invalid)
    checks = 0
    local guarded = ue:method(invalid, "GameFunction", nil)
    equal(guarded.code, "object_invalid", "owner error code")
    equal(guarded.meta.validation.code, public.code, "validation diagnosis")
    equal(guarded.meta.validation.message, public.message, "validation message")
    equal(guarded.meta.validation.operation, public.operation, "validation operation")
    equal(checks, 1, "current validity checked once")
    equal(lookups, 0, "invalid owner not reflected")
end

local checks, alive = 0, true
local owner = { Value = 7, IsValid = function()
    checks = checks + 1
    return alive
end }
owner.Echo = function(self, ...) equal(self, owner, "hot owner"); return ... end
local real_pack, packs = table.pack, 0
table.pack = function(...)
    packs = packs + 1
    return real_pack(...)
end
local ok, failure = pcall(function()
    for _ = 1, 1000 do
        equal(ue:method(owner, "Echo", nil, 1, nil, false).ok, true, "hot method")
        equal(ue:member(owner, "Value").value, 7, "hot member")
    end
end)
table.pack = real_pack
assert(ok, failure)
equal(checks, 2000, "no cached lifetime verdict")
equal(packs, 2000, "only one returned-values pack per reflected call")
alive = false
equal(ue:member(owner, "Value").ok, false, "next call sees expiration")

-- Public IsValid still returns the full Result contract and all return values.
local extra = ue:is_valid({ IsValid = function() return true, nil, "extra", nil end })
equal(extra.code, "verified", "public validity code")
equal(extra.values.n, 4, "public validity return arity")
equal(extra.values[3], "extra", "public validity extra value")
equal(ue:is_valid(nil).code, "object_missing", "missing validity owner")
equal(ue:method(owner, "GetAddress").code, "dispatch_failed", "missing wrapper method")
equal(ue:method({ Bad = 42 }, "Bad").code, "dispatch_failed", "noncallable member")
equal(ue:method({ Fail = function() error("method failed", 0) end }, "Fail")
    .message, "method failed", "method exception")
equal(ue:method({ Echo = function() return 1 end }, "Echo", {})
    .code, "invalid_validator", "invalid validator")
equal(ue:method({ Echo = function() return 1 end }, "Echo",
    function() error("validator failed", 0) end).code,
    "validator_failed", "validator exception")

Profiler.configure({ enabled = true, report_seconds = 999999, sink = function() end })
alive = true
ue:member(owner, "Value")
ue:method(owner, "Echo", nil)
ue:is_valid(owner)
local tallies = Profiler.snapshot().tallies
Profiler.configure({ enabled = false })
equal(tallies.ue_is_valid, 3, "all fresh lifetime probes remain counted")

print("PASS p2_ue_interop_cost_test varargs=true callable_proxy=true reentrant=true lifetime=true packs=2000/2000")
