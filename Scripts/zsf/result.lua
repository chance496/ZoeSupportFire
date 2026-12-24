local Profiler = require("zsf.profiler")

local Result = {}

local function remove_dispatch_status(packed)
    -- pcall's private packed return is not shared with the callable. Reuse it
    -- for the public values array, preserving zero returns and trailing nils.
    local count = packed.n - 1
    for index = 1, count do
        packed[index] = packed[index + 1]
    end
    packed[packed.n] = nil
    packed.n = count
    return packed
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

function Result.call(operation, callable, validator, ...)
    if Profiler.enabled then
        Profiler.tally("result_call")
    end
    if type(callable) ~= "function" then
        return Result.err("invalid_callable", "callable is not a function", operation)
    end

    -- Forward arguments on Lua's stack. Callers can reuse a module-local
    -- function instead of allocating a closure and a private argument array.
    local dispatched = table.pack(pcall(callable, ...))
    if dispatched[1] ~= true then
        return Result.err(
            "dispatch_failed",
            dispatched[2],
            operation
        )
    end

    local values = remove_dispatch_status(dispatched)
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

    -- Only the validator's verdict and reason belong to this contract; do
    -- not allocate a second packed array for ignored extra return values.
    local checked, accepted, message = pcall(
        validator, table.unpack(values, 1, values.n)
    )
    if checked ~= true then
        return Result.err(
            "validator_failed",
            accepted,
            operation
        )
    end
    if accepted ~= true then
        return Result.err(
            "verification_failed",
            message or "validator rejected the result",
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
