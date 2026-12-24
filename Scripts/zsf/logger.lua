local Result = require("zsf.result")

local Logger = {}
Logger.__index = Logger

local LEVELS = {
    DEBUG = 10,
    INFO = 20,
    WARN = 30,
    ERROR = 40,
    OFF = 50,
}

local FILTERED_RESULT = Result.ok(false, "log_filtered", "structured_log")

local function normalize_level(level)
    -- Production hot paths already pass these uppercase constants. Keep the
    -- permissive conversion for other callers without repeating it for each
    -- filtered event. The minimum level stays live, not cached.
    if LEVELS[level] ~= nil then
        return level
    end
    return tostring(level or "INFO"):upper()
end

local function encode(value)
    local encoded = tostring(value)
    encoded = encoded:gsub("%%", "%%25")
    encoded = encoded:gsub("|", "%%7C")
    encoded = encoded:gsub("=", "%%3D")
    encoded = encoded:gsub("\r", "%%0D")
    encoded = encoded:gsub("\n", "%%0A")
    return encoded
end

function Logger.new(sink, minimum_level)
    local configured_level = tostring(minimum_level or "INFO"):upper()
    if LEVELS[configured_level] == nil then
        configured_level = "INFO"
    end
    return setmetatable({
        sink = sink,
        minimum_level = configured_level,
        context_provider = nil,
        emitted = 0,
        failure_count = 0,
        last_error = nil,
    }, Logger)
end

function Logger:set_context_provider(provider)
    self.context_provider = provider
end

function Logger:is_enabled(level)
    if self.minimum_level == "OFF" then
        return false
    end
    local normalized_level = normalize_level(level)
    local event_level = LEVELS[normalized_level] or LEVELS.INFO
    local minimum_level = LEVELS[self.minimum_level] or LEVELS.INFO
    return event_level >= minimum_level
end

function Logger:emit(level, event, fields)
    if self.minimum_level == "OFF" then
        return FILTERED_RESULT
    end
    local normalized_level = normalize_level(level)
    if not self:is_enabled(normalized_level) then
        return FILTERED_RESULT
    end

    local merged = {}
    if type(self.context_provider) == "function" then
        local context_result = Result.call(
            "logger_context",
            self.context_provider,
            function(value)
                return type(value) == "table", "context must be a table"
            end
        )
        if context_result.ok then
            for key, value in pairs(context_result.value) do
                merged[key] = value
            end
        else
            self.failure_count = self.failure_count + 1
            self.last_error = context_result
        end
    end
    for key, value in pairs(fields or {}) do
        merged[key] = value
    end

    local keys = {}
    for key in pairs(merged) do
        keys[#keys + 1] = tostring(key)
    end
    table.sort(keys)

    local parts = {
        "ZSF",
        "level=" .. encode(normalized_level),
        "event=" .. encode(event or "unknown"),
    }
    for _, key in ipairs(keys) do
        parts[#parts + 1] = encode(key) .. "=" .. encode(merged[key])
    end
    local line = table.concat(parts, "|"):gsub("[\r\n]+$", "") .. "\n"

    local sink_result = Result.call(
        "structured_log_sink",
        function()
            self.sink(line)
            return true
        end,
        function(value)
            return value == true, "log sink did not complete"
        end
    )
    if sink_result.ok then
        self.emitted = self.emitted + 1
    else
        self.failure_count = self.failure_count + 1
        self.last_error = sink_result
    end
    return sink_result
end

function Logger:result(level, event, result, fields)
    if not self:is_enabled(level) then
        return FILTERED_RESULT
    end
    local details = fields or {}
    details.result_code = result and result.code or "missing_result"
    details.result_ok = result and result.ok == true or false
    details.result_verified = result and result.verified == true or false
    if result and result.operation then
        details.operation = result.operation
    end
    if result and result.message then
        details.message = result.message
    end
    return self:emit(level, event, details)
end

return Logger
