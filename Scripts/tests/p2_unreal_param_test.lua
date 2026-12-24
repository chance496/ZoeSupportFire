package.path = "./?.lua;./?/init.lua;" .. package.path

local Param = require("zsf.unreal_param")
local cases = 0

local function test(name, callback)
    local ok, failure = pcall(callback)
    assert(ok, name .. ": " .. tostring(failure))
    cases = cases + 1
end

local function equal(actual, expected, message)
    assert(actual == expected, message or "values differ")
end

test("expired_object_never_enters_reflection", function()
    local lookups = 0
    local expired = setmetatable({
        IsValid = function() return false end,
    }, {
        __index = function(_, key)
            lookups = lookups + 1
            error("expired UObject reflection would access " .. tostring(key))
        end,
    })
    local unwrapped = Param.unwrap_once(expired)
    equal(unwrapped, false, "an ordinary UObject is not a parameter wrapper")
    equal(Param.unwrap(expired), expired, "a direct object retains its identity")
    equal(lookups, 0, "no get/type member lookup may enter UObject reflection")
end)

test("live_object_identity_and_metatable_get_are_preserved", function()
    local lookups, getter_calls = 0, 0
    local live = setmetatable({
        IsValid = function() return true end,
    }, {
        __index = function(_, key)
            lookups = lookups + 1
            if key == "get" then
                return function() getter_calls = getter_calls + 1; return "wrong" end
            end
            error("unexpected member lookup: " .. tostring(key))
        end,
    })
    equal(Param.unwrap(live), live, "ordinary UObject tables are passed through")
    equal(lookups, 0, "a metatable get is not proof of parameter ownership")
    equal(getter_calls, 0, "reflected get must never execute")
end)

test("plain_values_do_not_require_unwrapping", function()
    local fn = function() end
    local thread = coroutine.create(fn)
    for _, value in ipairs({ false, true, 0, 42, "text", fn, thread, {} }) do
        equal(Param.unwrap(value), value, "plain values retain identity and value")
        equal(Param.unwrap_once(value), false, "plain values are not wrappers")
    end
    equal(Param.unwrap(nil), nil, "nil remains nil")
    equal(Param.unwrap_once(nil), false, "nil is not a wrapper")
end)

test("own_table_get_function_unwraps_exactly_once", function()
    local calls = 0
    local inner = { get = function() error("recursive unwrap is forbidden") end }
    local wrapper = {}
    wrapper.get = function(self)
        equal(self, wrapper, "the getter receives its own wrapper")
        calls = calls + 1
        return inner
    end
    local ok, value = Param.unwrap_once(wrapper)
    equal(ok, true, "an own getter is supported by plain Lua adapters")
    equal(value, inner, "one unwrap does not recurse into a returned value")
    equal(calls, 1, "the getter runs exactly once")
    equal(Param.unwrap(wrapper), inner, "convenience unwrap uses the same contract")
    equal(calls, 2, "each request runs one getter")
end)

test("successful_false_and_nil_are_not_fallback_values", function()
    local false_wrapper = { get = function() return false end }
    local ok_false, value_false = Param.unwrap_once(false_wrapper)
    equal(ok_false, true, "false is a successful unwrapped value")
    equal(value_false, false, "false must not be replaced with the wrapper")
    equal(Param.unwrap(false_wrapper), false, "convenience unwrap preserves false")

    local nil_wrapper = { get = function() return nil end }
    local ok_nil, value_nil = Param.unwrap_once(nil_wrapper)
    equal(ok_nil, true, "nil is a successful unwrapped value")
    equal(value_nil, nil, "a successfully unwrapped nil remains nil")
    equal(Param.unwrap(nil_wrapper), nil, "convenience unwrap preserves nil")
end)

test("getter_failure_preserves_the_original_value", function()
    local calls = 0
    local wrapper = { get = function()
        calls = calls + 1
        error("retired parameter")
    end }
    local ok = Param.unwrap_once(wrapper)
    equal(ok, false, "getter exceptions are contained")
    equal(Param.unwrap(wrapper), wrapper, "failure falls back to the original wrapper")
    equal(calls, 2, "there is no implicit retry")
end)

test("nonfunction_get_is_not_called_or_reflected", function()
    local lookups = 0
    local value = setmetatable({ get = "ordinary field" }, {
        __index = function() lookups = lookups + 1; error("unexpected reflection") end,
    })
    equal(Param.unwrap_once(value), false, "a nonfunction get is not a wrapper")
    equal(Param.unwrap(value), value, "ordinary get fields are preserved")
    equal(lookups, 0, "no alternate method is searched")
end)

test("unrelated_native_userdata_is_passed_through", function()
    local opened, handle = pcall(io.tmpfile)
    if not opened or handle == nil then return end
    local ok, failure = pcall(function()
        equal(type(handle), "userdata", "the control value is native userdata")
        equal(Param.unwrap_once(handle), false, "file userdata is not an Unreal parameter")
        equal(Param.unwrap(handle), handle, "unrecognized userdata keeps its identity")
    end)
    handle:close()
    assert(ok, failure)
end)

-- A file provides real Lua userdata so these tests exercise the userdata
-- branch. Only this handle's metatable is replaced, then restored before its
-- captured close method runs, including when an assertion fails.
local function with_userdata(metatable, callback)
    local handle = assert(io.tmpfile(), "native userdata fixture unavailable")
    local original_metatable = debug.getmetatable(handle)
    local close = handle.close
    debug.setmetatable(handle, metatable)
    local ok, failure = pcall(callback, handle)
    debug.setmetatable(handle, original_metatable)
    close(handle)
    assert(ok, failure)
end

test("typed_userdata_preserves_false_nil_zero_and_object", function()
    local object = { IsValid = function() return true end }
    local values = {
        { label = "false", value = false },
        { label = "nil", value = nil },
        { label = "zero", value = 0 },
        { label = "object", value = object },
    }
    for _, wrapper_type in ipairs({ "RemoteUnrealParam", "LocalUnrealParam" }) do
        for _, sample in ipairs(values) do
            local gets = 0
            local methods = {
                type = function() return wrapper_type end,
                get = function()
                    gets = gets + 1
                    return sample.value
                end,
            }
            with_userdata({ __index = methods }, function(wrapper)
                local ok, value = Param.unwrap_once(wrapper)
                equal(ok, true, wrapper_type .. " is a recognized parameter")
                equal(value, sample.value, sample.label .. " survives userdata unwrap")
                equal(Param.unwrap(wrapper), sample.value,
                    sample.label .. " survives convenience unwrap")
                equal(gets, 2, "each explicit unwrap calls one getter")
            end)
        end
    end
end)

test("userdata_object_type_never_reads_get_or_damaged_class", function()
    local get_lookups, other_lookups = 0, 0
    with_userdata({ __index = function(_, key)
        if key == "type" then return function() return "UObject" end end
        if key == "get" then get_lookups = get_lookups + 1 end
        other_lookups = other_lookups + 1
        error("damaged UObject class would be read for " .. tostring(key))
    end }, function(object)
        equal(Param.unwrap_once(object), false, "a UObject is not a parameter")
        equal(Param.unwrap(object), object, "a direct native UObject keeps identity")
    end)
    equal(get_lookups, 0, "a corrupt native UObject never enters get reflection")
    equal(other_lookups, 0, "only the native wrapper type method is consulted")
end)

test("userdata_type_failure_and_unknown_type_do_not_probe_get", function()
    for _, route in ipairs({ "type_lookup_error", "type_call_error", "unknown_type" }) do
        local gets = 0
        with_userdata({ __index = function(_, key)
            if key == "type" then
                if route == "type_lookup_error" then error("type unavailable") end
                return function()
                    if route == "type_call_error" then error("type retired") end
                    return "UnrecognizedWrapper"
                end
            end
            if key == "get" then gets = gets + 1 end
            error("unexpected native member lookup")
        end }, function(value)
            equal(Param.unwrap_once(value), false, "unproven types fail safely")
            equal(Param.unwrap(value), value, "type failure preserves the original")
        end)
        equal(gets, 0, route .. " cannot authorize a get call")
    end
end)

test("userdata_parameter_get_failure_preserves_original", function()
    local gets = 0
    with_userdata({ __index = {
        type = function() return "RemoteUnrealParam" end,
        get = function() gets = gets + 1; error("parameter access failed") end,
    } }, function(wrapper)
        equal(Param.unwrap_once(wrapper), false, "native getter errors are contained")
        equal(Param.unwrap(wrapper), wrapper, "failure retains the original wrapper")
    end)
    equal(gets, 2, "failed access has no hidden retry")
end)

test("ue_get_routes_reject_expired_direct_objects_without_lookup", function()
    local UE = require("zsf.ue")
    local ue = UE.new({})
    local lookups = 0
    local expired = setmetatable({ IsValid = function() return false end }, {
        __index = function(_, key)
            lookups = lookups + 1
            error("expired reflection: " .. tostring(key))
        end,
    })
    equal(ue:unwrap_once(expired).ok, false, "UE unwrap rejects a direct object")
    equal(ue:method(expired, "get", nil).ok, false, "generic get uses the same fence")
    equal(lookups, 0, "both UE entry points reject before reflected get lookup")
end)

test("ue_parameter_nil_validator_contract_is_preserved", function()
    local UE = require("zsf.ue")
    local ue = UE.new({})
    local function non_nil(value) return value ~= nil, "value is nil" end
    with_userdata({ __index = {
        type = function() return "LocalUnrealParam" end,
        get = function() return nil end,
    } }, function(wrapper)
        local ok, value = Param.unwrap_once(wrapper)
        equal(ok, true, "the general unwrap reports successful nil")
        equal(value, nil, "nil is the underlying parameter value")
        equal(ue:unwrap_once(wrapper).ok, false, "UE object-oriented unwrap still rejects nil")
        equal(ue:method(wrapper, "get", non_nil).ok, false,
            "generic get honors the caller's non-nil validator")
        equal(ue:method(wrapper, "get", nil).ok, true,
            "generic get with no validator still permits a nil result")
    end)
end)

test("production_generator_gate_does_not_unwrap_an_expired_child", function()
    local MissileSalvo = require("zsf.combat.missile_salvo")
    local lookups = 0
    local expired_generator = setmetatable({ IsValid = function() return false end }, {
        __index = function(_, key)
            lookups = lookups + 1
            error("expired child reflection: " .. tostring(key))
        end,
    })
    local zoe = { IsValid = function() return true end }
    local ue = {}
    function ue:is_valid(object) return { ok = object:IsValid() } end
    function ue:member() return { ok = true, value = expired_generator } end
    local service = setmetatable({ ue = ue }, MissileSalvo)
    equal(service:get_generator(zoe), nil, "a dead generator remains unavailable")
    equal(lookups, 0, "the child is validated without a preceding get reflection")
end)

print("PASS p2_unreal_param_test cases=" .. tostring(cases)
    .. " expired_object_lookup=0 direct_identity=true false_nil=true")
