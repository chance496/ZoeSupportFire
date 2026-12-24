package.path = "Scripts/?.lua;Scripts/?/init.lua;TestModes/GliderCauseTrace/Scripts/?.lua;" .. package.path
local Probe = require("zsf_test.glider_cause_profile")
local Result = require("zsf.result")
local production
package.loaded["zsf.deferred_bootstrap"] = { start = function(options) production = options end }
dofile("Scripts/main.lua")
local options = Probe.options("baseline")
for k, v in pairs(production) do assert(options[k] == v, "baseline differs: " .. k) end
for k, v in pairs(options) do assert(production[k] == v, "unexpected baseline option: " .. k) end
local function fixture(mode, bad_sink, recovery_class)
    local calls, output = {}, {}
    local root = { runtime_generation=1, map_transition_serial=1, actor_generation=1,
        deployment_serial=1, helicopter={partner_restriction_overrides=0} }
    local function operation(name)
        return function(self, value)
            calls[name] = (calls[name] or 0) + 1
            if value == "throw" then error("expected_failure", 0) end
            return false, nil, value, nil
        end
    end
    local H, W, K, R = {}, {}, {}, recovery_class or {}
    for _, name in ipairs({"ensure_partner_component", "prepare_partner_component_before_deploy",
        "ensure_single_zoe_partner_component"}) do H[name] = operation(name) end
    W.load_helper_class, W.spawn = operation("load_helper_class"), operation("spawn")
    H.on_partner_restriction_query = function(self, override)
        if override then root.helicopter.partner_restriction_overrides = root.helicopter.partner_restriction_overrides + 1 end
        return false, nil
    end
    K.register_hook = function(self, key, path, before, after)
        calls[key] = (calls[key] or 0) + 1
        return Result.ok({1,2}, "registered")
    end
    if not recovery_class then R.accept_census = function(self, roster, pending, tag)
        calls.census = (calls.census or 0) + 1
        if pending == "throw" then error("census_failure", 0) end
        return pending == 0, nil, tag, nil
    end end
    local deps = {Helicopter=H,Warmup=W,Hooks=K,Recovery=R,Result=Result,
        sink=function(line) if bad_sink then error("sink_fail") end output[#output+1]=line end}
    local state = Probe.install(mode, deps)
    return state, H, W, K, {root=root}, calls, output, deps
end
local state, H, W, K, self, calls, lines, deps = fixture("baseline")
local result = table.pack(H.ensure_partner_component(self, 7))
assert(result.n == 4 and result[1] == false and result[2] == nil and result[3] == 7 and result[4] == nil)
local ok, err = pcall(H.ensure_partner_component, self, "throw")
assert(not ok and err == "expected_failure")
assert(lines[2]:find("phase=begin",1,true) and lines[3]:find("phase=end",1,true))
assert(lines[5]:find("phase=error",1,true))
H.on_partner_restriction_query(self, false); local before = #lines
H.on_partner_restriction_query(self, true); assert(#lines == before+1 and lines[#lines]:find("RESTRICTION_OVERRIDDEN",1,true))
assert(Probe.install("baseline", deps) == state, "must not double wrap retries")
assert(not pcall(Probe.install, "no_restriction", deps), "hot mode swap must fail")
local limit_before = #lines
for i=1,100 do H.ensure_partner_component(self, i) end
assert(#lines <= limit_before+4, "cached-epoch markers must be bounded")
state.remaining = 0; local count_before = calls.ensure_partner_component
H.ensure_partner_component(self, 8); assert(calls.ensure_partner_component == count_before+1, "cap must never suppress production call")
state, H, W, K, self, calls, lines = fixture("no_restriction")
local omitted = K.register_hook(self,"zsf_helicopter_partner_restriction",
    "/Script/Pal.PalPartnerSkillParameterComponent:IsRestrictedByItems",nil,function() end)
assert(omitted.ok and omitted.value == false and calls.zsf_helicopter_partner_restriction == nil)
K.register_hook(self,"unrelated","/unrelated",nil,nil); assert(calls.unrelated == 1)
state, H, W, K, self, calls = fixture("no_partner_setup")
assert(H.ensure_partner_component(self).value == false and H.prepare_partner_component_before_deploy(self).value == false)
assert(calls.ensure_partner_component == nil and calls.prepare_partner_component_before_deploy == nil)
H.ensure_single_zoe_partner_component(self); assert(calls.ensure_single_zoe_partner_component == 1, "diagnostic scope alone does not suppress calls")
state, H, W, K, self, calls = fixture("baseline", true)
assert(pcall(H.ensure_partner_component, self, 9), "sink failure must not fail gameplay")
for mode, changed in pairs({no_warmup="asset_warmup_enabled", no_helicopter="helicopter_enabled"}) do
    local compared = Probe.options(mode)
    for key, value in pairs(production) do assert(compared[key] == (key ~= changed and value or false), key) end
end
print("GLIDER_CAUSE_PROFILE PASS baseline=identical markers=bounded no_uobject_reads=true values=preserved errors=preserved hook_omission=real setup_omission=explicit restart_required=true")

state, H, W, K, self, calls, lines, deps = fixture("no_warmup")
local forbidden = { __index=function() error("unexpected object read") end,
    __tostring=function() error("unexpected object conversion") end }
local roster = {
    setmetatable({slot=0,character_id="CatMage",handle_address="100",parameter_address="200"}, forbidden),
    setmetatable({slot=1,character_id="Eagle",handle_address="101",parameter_address="201"}, forbidden),
}
local function census(pending, tag)
    return table.pack(deps.Recovery.accept_census(self, roster, pending, tag))
end
result = census(0, 19)
assert(result.n == 4 and result[1] == true and result[2] == nil and result[3] == 19 and result[4] == nil)
assert(lines[#lines]:find("has_zoe=false|party_order=0:CatMage@100#200;1:Eagle@101#201",1,true))
local roster_lines = #lines
census(0); assert(#lines == roster_lines, "unchanged census must not log repeatedly")
roster[1].character_id = "GrassBoss"
census(1); census(nil); assert(#lines == roster_lines, "pending/unknown census must not claim a settled roster")
census(0); assert(lines[#lines]:find("has_zoe=true",1,true))
roster[1].character_id = setmetatable({}, forbidden)
assert(census(0)[1] == true, "malformed diagnostic fields must not alter scan result")
roster[1].character_id = "GrassBoss"
ok, err = pcall(census, "throw")
assert(not ok and err == "census_failure", "original census error must propagate")
local before_cap = calls.census
for i=1,100 do roster[1].parameter_address=tostring(300+i); census(0) end
assert(calls.census == before_cap+100, "logging cap must not suppress census calls")
assert(state.roster_sequence == 32 and state.roster_remaining == 0, "roster log must have a separate fixed cap")
assert(state.sequence == 1 and state.remaining == 511, "roster log must not consume existing scope budget")
state, H, W, K, self, calls, lines, deps = fixture("no_warmup", true)
assert(pcall(deps.Recovery.accept_census, self, roster, 0), "sink failure must not fail census")
print("GLIDER_CAUSE_ROSTER PASS absence_observed=true scalar_only=true settled_only=true unchanged_silent=true cap=32 values_errors_preserved=true")

local RealRecovery = require("zsf.party_recovery")
state, H, W, K, self, calls, lines, deps = fixture("no_warmup", false, RealRecovery)
local real = RealRecovery.new(self.root, setmetatable({}, forbidden), setmetatable({}, forbidden))
roster[1].character_id = "CatMage"
assert(real:accept_census(roster, 0) == true)
assert(lines[#lines]:find("has_zoe=false",1,true))
local first_signature, first_count = real.signature, #lines
roster[1].parameter_address = "999"
assert(real:accept_census(roster, 0) == true and real.signature ~= first_signature)
assert(#lines == first_count+1, "real Zoe-free scan must emit its changed roster")
assert(real.remaining == 0 and real.attempts == 0 and self.root.party_transition_pending == false,
    "diagnostic must not arm recovery for a Zoe-free party")
print("GLIDER_CAUSE_ROSTER_REAL PASS zoe_absent=true changed_census_logged=true recovery_unarmed=true no_ue_calls=true")
