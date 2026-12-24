local Contract = {}

local function equal(actual, expected, label)
    if actual ~= expected then
        error((label or "value") .. ": expected=" .. tostring(expected)
            .. " actual=" .. tostring(actual))
    end
end

function Contract.run(Result, Logger)
    local cases = {
        { n = 0 },
        { n = 1 },
        { n = 1, false },
        { n = 4, "first", nil, false },
        { n = 5, nil, "second", 0, {}, "last" },
    }
    local many = { n = 64 }
    for index = 1, many.n do
        if index % 3 ~= 0 then many[index] = index end
    end
    cases[#cases + 1] = many
    for _, values in ipairs(cases) do
        local function callable()
            return table.unpack(values, 1, values.n)
        end
        local validator_calls = 0
        local function validator(...)
            validator_calls = validator_calls + 1
            equal(select("#", ...), values.n, "validator arity")
            for index = 1, values.n do
                equal(select(index, ...), values[index], "validator value")
            end
            return true, "ignored reason", "ignored extra", nil
        end
        local results = {
            Result.call("without_validator", callable),
            Result.call("with_validator", callable, validator),
        }
        equal(validator_calls, 1, "validator count")
        for index, result in ipairs(results) do
            equal(result.ok, true, "successful dispatch")
            equal(result.verified, index == 2, "verification state")
            equal(result.operation,
                index == 1 and "without_validator" or "with_validator",
                "operation")
            equal(result.code, index == 1 and "dispatch_only" or "verified",
                "code")
            equal(result.values.n, values.n, "result arity")
            equal(result.value, values[1], "first value")
            equal(result.values[values.n + 1], nil, "no trailing status")
            for value_index = 1, values.n do
                equal(result.values[value_index], values[value_index],
                    "returned value")
            end
        end
        equal(results[1].values == results[2].values, false,
            "independent result arrays")
        equal(results[1].meta == results[2].meta, false,
            "independent result metadata")
    end

    local failures = {
        { "invalid_callable", function() return Result.call("x", {}) end },
        { "dispatch_failed", function()
            return Result.call("x", function() error("dispatch", 0) end)
        end, "dispatch" },
        { "invalid_validator", function()
            return Result.call("x", function() return 1 end, {})
        end },
        { "validator_failed", function()
            return Result.call("x", function() return nil end,
                function() error("validator", 0) end)
        end, "validator" },
        { "verification_failed", function()
            return Result.call("x", function() return true end,
                function() return false, "rejected", "ignored" end)
        end, "rejected" },
        { "verification_failed", function()
            return Result.call("x", function() end,
                function() return 1 end)
        end, "validator rejected the result" },
    }
    for _, failure in ipairs(failures) do
        local result = failure[2]()
        equal(result.ok, false, "failed result")
        equal(result.verified, false, "failed verification")
        equal(result.code, failure[1], "error code")
        equal(result.operation, "x", "error operation")
        if failure[3] then equal(result.message, failure[3], "error reason") end
    end

    local pack_calls, previous_pack = 0, table.pack
    table.pack = function(...)
        pack_calls = pack_calls + 1
        return previous_pack(...)
    end
    local dispatched, result = pcall(Result.call, "allocation_contract",
        function() return 1, nil, 3 end, function() return true end)
    table.pack = previous_pack
    equal(dispatched, true, "allocation probe dispatch")
    equal(result.ok, true, "allocation probe result")
    equal(pack_calls, 1, "one private pack, no validator array")

    local records, context_calls = {}, 0
    local logger = Logger.new(function(line) records[#records + 1] = line end,
        "WARN")
    logger:set_context_provider(function()
        context_calls = context_calls + 1
        return { generation = 7 }
    end)
    local upper_calls, previous_upper = 0, string.upper
    string.upper = function(value)
        upper_calls = upper_calls + 1
        return previous_upper(value)
    end
    local checked, check_error = pcall(function()
        equal(logger:is_enabled("DEBUG"), false, "DEBUG filtered")
        equal(logger:is_enabled("INFO"), false, "INFO filtered")
        equal(logger:is_enabled("WARN"), true, "WARN enabled")
        equal(logger:emit("INFO", "discarded").code, "log_filtered",
            "INFO result")
        equal(logger:emit("WARN", "warning", { value = "a|b\nc" }).ok,
            true, "WARN record")
    end)
    string.upper = previous_upper
    equal(checked, true, check_error)
    equal(upper_calls, 0, "uppercase levels need no normalization")
    equal(context_calls, 1, "filtered events skip context")
    equal(#records, 1, "enabled events only")
    equal(records[1]:find("value=a%7Cb%0Ac", 1, true) ~= nil, true,
        "log encoding preserved")

    equal(logger:is_enabled("warn"), true, "lowercase compatibility")
    equal(logger:is_enabled(setmetatable({}, {
        __tostring = function() return "error" end,
    })), true, "custom tostring compatibility")
    equal(logger:is_enabled(nil), false, "nil remains INFO")
    equal(logger:is_enabled(false), false, "false remains INFO")
    equal(logger:is_enabled(42), false, "unknown remains INFO")
    logger.minimum_level = "DEBUG"
    equal(logger:is_enabled("DEBUG"), true, "live threshold update")
    logger.minimum_level = "OFF"
    local untouched = {}
    equal(logger:result("ERROR", "disabled", Result.err("test"), untouched)
        .code, "log_filtered", "OFF result")
    equal(next(untouched), nil, "OFF leaves caller fields alone")
    equal(context_calls, 1, "OFF skips context")
    return true
end

return Contract
