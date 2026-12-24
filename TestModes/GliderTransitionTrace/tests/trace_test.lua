package.path = "./TestModes/GliderTransitionTrace/Scripts/?.lua;./Scripts/?.lua;"
    .. package.path
local Trace = require("zsf_test.glider_transition_trace")
local Result = require("zsf.result")
local HookRegistry = require("zsf.hook_registry")
local function equal(a, b, message)
    assert(a == b, (message or "mismatch") .. " got=" .. tostring(a)
        .. " expected=" .. tostring(b))
end
local function fixture(options)
    local calls, logs, callbacks = {}, {}, {}
    local root = { active = true, runtime_generation = 1, map_transition_serial = 1 }
    local function object(id, values)
        values = values or {}; values.id = id; return values
    end
    local eagle = object(1, { name = "BlueprintGeneratedClass /Game/Test/Eagle_C" })
    local item = object(2, { name = "BlueprintGeneratedClass /Game/Test/Good_C" })
    local actor = object(3, { class = eagle })
    local component = object(4, { CurrentGlider = actor, CurrentGliderClass = eagle,
        CurrentGliderIndividualParameter = object(6), CurrentGliderPalID = "Eagle",
        bIsGliding = false })
    local trainer = object(5, { BP_GliderComponent = component })
    local ue = {}
    local function count(name) calls[#calls + 1] = name end
    function ue:is_valid(value) count("valid"); return value and value.id
        and Result.ok(true) or Result.err("invalid") end
    function ue:address(value) count("address"); return Result.ok(value.id) end
    function ue:member(value, name)
        count(name); if value.fail == name then error("read failed") end
        return Result.ok(value[name])
    end
    function ue:method(value, name)
        count(name)
        if name == "GetClass" then return Result.ok(value.class) end
        if name == "GetFullName" then return Result.ok(value.name) end
        error("forbidden native method: " .. name)
    end
    function ue:text(value) count("text"); return Result.ok(value) end
    function ue:unwrap_once(context) count("unwrap"); return Result.ok(context.object) end
    function ue:static_find(path) count("find")
        return self.missing and Result.err("missing") or Result.ok(object(7)) end
    local logger = {}
    function logger:is_enabled() return false end
    function logger:emit(_, event, fields) logs[#logs + 1] = { event = event, fields = fields }
        return Result.ok(true) end
    function logger:result() return Result.ok(true) end
    local api = {}
    function api.RegisterHook(path, before, after)
        callbacks[path] = { before = before, after = after }; return 1, 2
    end
    function api.UnregisterHook() return true end
    local hooks = HookRegistry.new(root, api, logger)
    local trace = Trace.new(root, ue, hooks, logger, options)
    local context = { trainer = trainer, glider_probe_roster = {
        { slot = 0, character_id = "Eagle", handle_address = "8", parameter_address = "6" },
    } }
    return { trace = trace, ue = ue, root = root, logs = logs, calls = calls,
        context = context, component = component, actor = actor, item = item,
        hooks = hooks, callbacks = callbacks, logger = logger }
end

local off = fixture()
off.trace:sample(off.context, "before")
equal(#off.calls, 0, "off must do no UObject work")
equal(off.hooks:count(), 0, "off installs nothing")

local f = fixture({ enabled = true })
equal(f.trace:sample(f.context, "before_zoe_prepare").code, "glider_trace_sampled")
equal(f.hooks:count(), 1, "default leaves all native glider entries alone")
local callback = f.callbacks[Trace.VISIBILITY_PATH]
equal(callback.after, nil, "script hook has no imaginary post-hook")
local before = f.logs[#f.logs].fields
equal(before.current_pal_id, "Eagle")
equal(before.current_actor_class, "BlueprintGeneratedClass /Game/Test/Eagle_C")
equal(before.is_gliding, "false", "false booleans must survive the reader")
f.actor.class = f.item
f.component.CurrentGliderClass = f.item
equal(callback.before({ object = f.component }), nil, "must never override return")
local after = f.logs[#f.logs].fields
equal(after.current_actor_class, "BlueprintGeneratedClass /Game/Test/Good_C")
equal(after.current_pal_id, "Eagle", "captures the actual failure mismatch")
equal(after.soft_class_path, "not_observed", "does not invent requested class")
local logs_before = #f.logs
callback.before({ object = { id = 999 } })
equal(#f.logs, logs_before, "foreign player component is not sampled")
local calls_before = #f.calls
f.root.map_loading = true
callback.before({ object = f.component })
equal(#f.calls, calls_before, "map transition gates before dereference")
f.root.map_loading = false
f.root.map_transition_serial = 2
callback.before({ object = f.component })
equal(#f.calls, calls_before, "old identity cannot authorize a new map")
f.trace:sample(f.context, "new_map")
equal(f.trace.events, 1, "new confirmed map resets finite budget")

for _ = 1, Trace.MAX_EVENTS + 10 do callback.before({ object = f.component }) end
equal(f.trace.events, Trace.MAX_EVENTS, "hard cap")
calls_before = #f.calls
callback.before({ object = f.component })
equal(#f.calls, calls_before, "no more UObject calls after cap")
local retained_callback = callback.before
f.hooks:clear("test teardown")
retained_callback({ object = f.component })
equal(#f.calls, calls_before, "registry retires stale closures")

local native = fixture({ enabled = true, selection_hooks = true })
native.trace:sample(native.context, "before")
equal(native.hooks:count(), 7, "selection hooks require separate explicit opt-in")
local path = "/Script/Pal.PalGliderComponent:OnUpdateOtomoHolderSlot"
local nh = native.callbacks[path]
equal(nh.before({ object = native.component }), nil)
equal(nh.after({ object = native.component }), nil)
equal(native.logs[#native.logs].fields.source, path .. ":post")
for _ = 1, 100 do native.trace:sample(native.context, "unchanged") end
calls_before = #native.calls
native.trace:sample(native.context, "unchanged")
equal(#native.calls, calls_before, "unchanged roster has no infinite poll work")

local missing = fixture({ enabled = true })
missing.ue.missing = true
for _ = 1, 5 do missing.trace:sample(missing.context, "before") end
equal(missing.hooks:count(), 0)
equal(missing.trace.attempts["glider_trace:visibility"], Trace.MAX_INSTALL_ATTEMPTS)
local broken = fixture({ enabled = true })
broken.component.fail = "CurrentGlider"
equal(broken.trace:sample(broken.context, "before").code, "glider_trace_read_failed")
broken.component.fail = nil
function broken.logger:emit() error("sink failed") end
equal(broken.trace:sample(broken.context, "before").ok, true, "logger must fail open")

for _, entry in ipairs(f.logs) do
    for key, value in pairs(entry.fields) do
        assert(type(value) == "string" or type(value) == "number"
            or type(value) == "boolean", "retained object in log: " .. key)
    end
end
for key, value in pairs(f.trace) do
    if type(value) == "table" then
        assert(key == "root" or key == "ue" or key == "hooks" or key == "logger"
            or key == "attempts", "retained object graph: " .. key)
    end
end

-- Keep gameplay settings identical to the shipping entry point. The overlay
-- may enable scalar census delivery, but must not disable the working repair.
local function read_options(path)
    local options
    local env = setmetatable({ require = function(name)
        equal(name, "zsf.deferred_bootstrap", "no eager diagnostic/native loading")
        return { start = function(value) options = value end }
    end }, { __index = _G })
    assert(loadfile(path, "t", env))()
    return options
end
local production = read_options("Scripts/main.lua")
local profile = read_options("TestModes/GliderTransitionTrace/Scripts/main.lua")
for key, value in pairs(production) do
    equal(profile[key], key == "glider_probe_enabled" and true or value,
        "profile changes unrelated gameplay setting: " .. key)
end
for key in pairs(profile) do assert(production[key] ~= nil, "extra setting: " .. key) end
print("GLIDER_TRANSITION_TRACE_TEST PASS")
