local Profiler = require("zsf.profiler")

local Result = {}

local function copy_values(packed, first)
    local values = { n = packed.n - first + 1 }
    for index = first, packed.n do
        values[index - first + 1] = packed[index]
    end
    return values
end

function Result.ok(value, code, operation, meta)
    if Profiler.enabled then
        Profiler.tally("result_ok")
    end
    return {
        ok = true,
        verified = true,
        value = value,
        values = { n = 1, value },
        code = code or "ok",
        operation = operation,
        meta = meta or {},
    }
end

function Result.err(code, message, operation, meta)
    if Profiler.enabled then
        Profiler.tally("result_err")
    end
    return {
        ok = false,
        verified = false,
        code = code or "error",
        message = tostring(message or "unknown error"),
        operation = operation,
        meta = meta or {},
    }
end

function Result.call(operation, callable, validator)
    if Profiler.enabled then
        Profiler.tally("result_call")
    end
    if type(callable) ~= "function" then
        return Result.err("invalid_callable", "callable is not a function", operation)
    end

    local dispatched = table.pack(pcall(callable))
    if dispatched[1] ~= true then
        return Result.err(
            "dispatch_failed",
            dispatched[2],
            operation
        )
    end

    local values = copy_values(dispatched, 2)
    if validator == nil then
        return {
            ok = true,
            verified = false,
            value = values[1],
            values = values,
            code = "dispatch_only",
            operation = operation,
            meta = {},
        }
    end
    if type(validator) ~= "function" then
        return Result.err(
            "invalid_validator",
            "validator is not a function",
            operation
        )
    end

    local checked = table.pack(
        pcall(validator, table.unpack(values, 1, values.n))
    )
    if checked[1] ~= true then
        return Result.err(
            "validator_failed",
            checked[2],
            operation
        )
    end
    if checked[2] ~= true then
        return Result.err(
            "verification_failed",
            checked[3] or "validator rejected the result",
            operation
        )
    end

    return {
        ok = true,
        verified = true,
        value = values[1],
        values = values,
        code = "verified",
        operation = operation,
        meta = {},
    }
end

function Result.combine(operation, results)
    local failures = {}
    local all_verified = true
    for _, result in ipairs(results) do
        if type(result) ~= "table" or result.ok ~= true then
            failures[#failures + 1] = result
        elseif result.verified ~= true then
            all_verified = false
        end
    end
    if #failures > 0 then
        return Result.err(
            "partial_failure",
            tostring(#failures) .. " operation(s) failed",
            operation,
            { failures = failures }
        )
    end
    if not all_verified then
        return {
            ok = true,
            verified = false,
            value = #results,
            values = { n = 1, #results },
            code = "complete_unverified",
            operation = operation,
            meta = {},
        }
    end
    return Result.ok(#results, "complete_verified", operation)
end

return Result
