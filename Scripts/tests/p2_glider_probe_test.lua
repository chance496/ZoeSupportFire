package.path = "./?.lua;./?/init.lua;" .. package.path

local GliderProbe = require("zsf.glider_probe")
local Result = require("zsf.result")

local function equal(actual, expected, message)
    assert(actual == expected, (message or "values differ")
        .. ": expected=" .. tostring(expected) .. " actual=" .. tostring(actual))
end

local function object(address, values)
    values = values or {}
    values.uobject = true
    values.address = address
    values.valid = address ~= 0
    return values
end

local function fixture()
    local eagle_parameter = object(101, { character_id = "Eagle" })
    local zoe_parameter = object(102, { character_id = "GrassBoss" })
    local eagle = object(201, { parameter = eagle_parameter })
    local zoe = object(202, { parameter = zoe_parameter })
    local glider = object(301, { CurrentGliderPalID = "Eagle",
        CurrentGliderIndividualParameter = eagle_parameter, bIsGliding = false,
        CurrentGlider = object(302), CurrentGliderClass = object(303) })
    local trainer = object(401, { BP_GliderComponent = glider })
    local holder = object(501, { slots = { [0] = eagle, [1] = zoe } })
    local context = { trainer = trainer, holder = holder, zoe_party_slot = 1 }
    local calls, logs = {}, {}
    local root = { runtime_generation = 1, map_transition_serial = 0,
        active = true }
    local ue = {}
    local function called(kind, name)
        calls[#calls + 1] = kind .. ":" .. name
    end
    function ue:is_valid(value)
        called("wrapper", "IsValid")
        return value and value.valid and Result.ok(true)
            or Result.err("invalid_object")
    end
    function ue:address(value)
        called("wrapper", "GetAddress")
        return Result.ok(value.address)
    end
    function ue:member(value, member)
        called("member", member)
        if value.fail_member == member then error("reflection failure") end
        return Result.ok(value[member])
    end
    function ue:method(value, method, _validator, argument)
        called("method", method)
        if method == "GetOtomoIndividualHandle" then
            return Result.ok(value.slots[argument])
        elseif method == "TryGetIndividualParameter" then
            return Result.ok(value.parameter)
        elseif method == "GetCharacterID" then
            return Result.ok(value.character_id)
        end
        error("unexpected native method: " .. method)
    end
    function ue:text(value)
        called("wrapper", "ToString")
        return type(value) == "string" and Result.ok(value)
            or Result.err("invalid_text")
    end
    local logger = { enabled = true }
    function logger:is_enabled(level)
        equal(level, "INFO", "probe uses INFO gate")
        return self.enabled
    end
    function logger:emit(level, event, fields)
        logs[#logs + 1] = { level = level, event = event, fields = fields }
        return Result.ok(true)
    end
    return { root = root, ue = ue, logger = logger, calls = calls, logs = logs,
        context = context, glider = glider, holder = holder,
        eagle = eagle, zoe = zoe, eagle_parameter = eagle_parameter,
        probe = GliderProbe.new(root, ue, logger) }
end

local f = fixture()
equal(f.probe:sample(f.context, "before").code, "glider_probe_disabled")
equal(#f.calls, 0, "default disabled has no UObject work")
f.root.glider_probe_enabled = true
f.logger.enabled = false
equal(f.probe:sample(f.context, "before").code, "glider_probe_disabled")
equal(#f.calls, 0, "filtered INFO has no UObject work")
f.logger.enabled = true
f.root.map_loading = true
equal(f.probe:sample(f.context, "before").code, "glider_probe_disabled")
equal(#f.calls, 0, "map loading never reads retired UObject context")
f.root.map_loading = false
local snapshot = f.probe:sample(f.context, "before_prepare")
equal(snapshot.code, "glider_probe_sampled")
equal(snapshot.value.current_glider_pal_id, "Eagle")
equal(snapshot.value.current_glider_address, "302")
equal(snapshot.value.current_glider_class_address, "303")
equal(snapshot.value.current_glider_parameter_address, "101")
equal(snapshot.value.current_glider_parameter_id, "Eagle")
equal(snapshot.value.is_gliding, false)
equal(snapshot.value.party_order,
    "0:Eagle@201#101;1:GrassBoss@202#102;2:none@none#none;3:none@none#none;4:none@none#none")
equal(snapshot.value.field_errors, "none")
equal(f.probe:sample(f.context, "after_prepare").code, "glider_probe_unchanged",
    "phase changes alone do not log an unchanged snapshot")
equal(#f.logs, 1)
f.holder.slots[0], f.holder.slots[1] = f.zoe, f.eagle
f.context.zoe_party_slot = 0
f.context.glider_probe_roster = {
    { slot = 0, character_id = "GrassBoss", handle_address = "202", parameter_address = "102" },
    { slot = 1, character_id = "Eagle", handle_address = "201", parameter_address = "101" },
    { slot = 2, character_id = "none", handle_address = "none", parameter_address = "none" },
    { slot = 3, character_id = "none", handle_address = "none", parameter_address = "none" },
    { slot = 4, character_id = "none", handle_address = "none", parameter_address = "none" },
}
f.glider.CurrentGliderPalID = "None"
f.glider.CurrentGliderIndividualParameter = nil
snapshot = f.probe:sample(f.context, "after_reorder")
equal(snapshot.value.current_glider_parameter_address, "none")
equal(snapshot.value.current_glider_parameter_id, "none")
equal(snapshot.value.current_glider_pal_id, "None")
equal(snapshot.value.party_order,
    "0:GrassBoss@202#102;1:Eagle@201#101;2:none@none#none;3:none@none#none;4:none@none#none")
equal(#f.logs, 2, "actual state change is logged")
f.glider.CurrentGliderIndividualParameter = object(0)
equal(f.probe:sample(f.context, "null_wrapper").code, "glider_probe_unchanged",
    "null wrapper and nil both mean known absence")
f.glider.CurrentGliderIndividualParameter = object(999, { valid = false })
f.glider.CurrentGliderIndividualParameter.valid = false
f.glider.fail_member = "CurrentGliderPalID"
snapshot = f.probe:sample(f.context, "reflection_failure")
equal(snapshot.ok, true, "failed reads fail open")
equal(snapshot.value.current_glider_pal_id, "unknown")
equal(snapshot.value.current_glider_parameter_id, "unknown")
assert(snapshot.value.field_errors:find("current_glider_pal_id:read_exception", 1, true))
assert(snapshot.value.field_errors:find("current_glider_parameter:invalid_object", 1, true))
local invalid_getter_calls = 0
local allowed_methods = {
    ["method:GetOtomoIndividualHandle"] = true,
    ["method:TryGetIndividualParameter"] = true,
    ["method:GetCharacterID"] = true,
}
for _, call in ipairs(f.calls) do
    if call == "method:TryGetGliderIndividualHandleFromOtomoHolder" then
        invalid_getter_calls = invalid_getter_calls + 1
    end
    assert(call ~= "method:HasGliderPal",
        "HasGliderPal calls the native mutating lookup and is forbidden")
    assert(not call:find("Set", 1, true), "probe never invokes a setter")
    assert(not call:find("RequestCheck", 1, true), "probe never refreshes")
    assert(not call:find("Gliding_To", 1, true), "probe never invokes an RPC")
    if call:sub(1, 7) == "method:" then
        assert(allowed_methods[call], "native method is outside readonly allowlist: " .. call)
    end
end
equal(invalid_getter_calls, 0,
    "SDK BlueprintPure glider lookup has native delegate writes and is forbidden")

local reuse = fixture()
reuse.root.glider_probe_enabled = true
reuse.context.glider_probe_roster = {
    { slot = 0, character_id = "Eagle", handle_address = "201" },
    { slot = 1, character_id = "GrassBoss", handle_address = "202" },
}
snapshot = reuse.probe:sample(reuse.context, "reuse")
assert(snapshot.value.party_order:find("0:Eagle@201#unknown;1:GrassBoss@202#unknown", 1, true))
for _, call in ipairs(reuse.calls) do
    assert(call ~= "method:GetOtomoIndividualHandle",
        "supplied scalar roster avoids duplicate holder traversal")
end
for _ = 2, GliderProbe.SAMPLES_PER_ROSTER_CHANGE do
    reuse.probe:sample(reuse.context, "unchanged")
end
local idle_calls = #reuse.calls
for _ = 1, 100 do
    equal(reuse.probe:sample(reuse.context, "idle").code,
        "glider_probe_roster_unchanged")
end
equal(#reuse.calls, idle_calls,
    "unchanged caller roster stops all UObject work after bounded follow-up")
equal(reuse.probe.samples, GliderProbe.SAMPLES_PER_ROSTER_CHANGE,
    "idle observation does not exhaust diagnostic budget before user edits")
equal(#reuse.logs, 1, "unchanged probes produce no repeated INFO output")
for index = reuse.probe.samples + 1, GliderProbe.MAX_SAMPLES_PER_MAP do
    reuse.context.glider_probe_roster[1].handle_address = tostring(index)
    reuse.probe:sample(reuse.context, "another_roster_change")
end
local calls_at_cap = #reuse.calls
equal(reuse.probe:sample(reuse.context, "cap").code, "glider_probe_budget_spent")
equal(#reuse.calls, calls_at_cap, "hard sample cap includes unchanged snapshots")
reuse.root.map_transition_serial = 1
equal(reuse.probe:sample(reuse.context, "new_map").code, "glider_probe_sampled")
equal(reuse.probe.samples, 1, "new map gets a fresh bounded budget")
reuse.root.runtime_generation = 2
equal(reuse.probe:sample(reuse.context, "new_runtime").code, "glider_probe_sampled")
equal(reuse.probe.samples, 1, "new runtime gets a fresh bounded budget")
for key, value in pairs(reuse.probe) do
    if key ~= "root" and key ~= "ue" and key ~= "logger" then
        assert(type(value) == "string" or type(value) == "number"
            or type(value) == "boolean", "probe retained non-scalar state: " .. key)
    end
end
for _, entry in ipairs(reuse.logs) do
    for key, value in pairs(entry.fields) do
        assert(type(value) == "string" or type(value) == "number"
            or type(value) == "boolean", "log retained UObject: " .. key)
    end
end
local broken = fixture()
broken.root.glider_probe_enabled = true
function broken.logger:emit() error("sink failed") end
equal(broken.probe:sample(broken.context, "broken_sink").code,
    "glider_probe_log_failed", "logging errors cannot block gameplay")
local fallback = fixture()
fallback.root.glider_probe_enabled = true
for _ = 1, GliderProbe.SAMPLES_PER_ROSTER_CHANGE do
    fallback.probe:sample(fallback.context, "fallback")
end
local fallback_calls = #fallback.calls
equal(fallback.probe:sample(fallback.context, "fallback_idle").code,
    "glider_probe_roster_unchanged")
equal(#fallback.calls, fallback_calls,
    "missing supplied roster never becomes an unbounded holder traversal")
local missing = fixture()
missing.root.glider_probe_enabled = true
snapshot = missing.probe:sample(nil, "missing_context")
equal(snapshot.ok, true, "missing context is a fail-open diagnostic snapshot")
equal(snapshot.value.trainer_address, "none")
equal(snapshot.value.current_glider_pal_id, "unknown",
    "no component evidence does not claim no equipped glider")
equal(#missing.calls, 0, "missing context does not search or refresh the world")
local raw_fields = fixture()
raw_fields.root.glider_probe_enabled = true
raw_fields.glider.CurrentGlider = nil
raw_fields.glider.CurrentGliderClass = object(0)
snapshot = raw_fields.probe:sample(raw_fields.context, "null_raw_fields")
equal(snapshot.value.current_glider_address, "none")
equal(snapshot.value.current_glider_class_address, "none")
raw_fields.glider.fail_member = "CurrentGlider"
snapshot = raw_fields.probe:sample(raw_fields.context, "raw_read_failure")
equal(snapshot.value.current_glider_address, "unknown")
assert(snapshot.value.field_errors:find("current_glider_address:read_exception", 1, true))

local tail_change = fixture()
tail_change.root.glider_probe_enabled = true
tail_change.context.glider_probe_roster = {}
for slot = 0, 4 do
    tail_change.context.glider_probe_roster[slot + 1] = {
        slot = slot, character_id = string.rep("X", 45),
        handle_address = tostring(1000 + slot), parameter_address = tostring(2000 + slot),
    }
end
tail_change.probe:sample(tail_change.context, "long_roster")
tail_change.context.glider_probe_roster[5].parameter_address = "3004"
snapshot = tail_change.probe:sample(tail_change.context, "replaced_slot_four_parameter")
equal(snapshot.code, "glider_probe_sampled",
    "parameter-only replacement in the last slot is admission and state-change evidence")
equal(#tail_change.logs, 2, "composite signature preserves all five slots beyond 160 chars")
assert(snapshot.value.party_order:find("@1004#3004", 1, true))

print("PASS p2_glider_probe_test")
