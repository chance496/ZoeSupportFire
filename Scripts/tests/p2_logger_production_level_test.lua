package.path = "./Scripts/?.lua;./Scripts/?/init.lua;" .. package.path

local Logger = require("zsf.logger")

local function assert_equal(actual, expected, message)
    if actual ~= expected then
        error(
            (message or "values differ")
                .. ": expected=" .. tostring(expected)
                .. " actual=" .. tostring(actual)
        )
    end
end

local function assert_true(value, message)
    if value ~= true then
        error(message or "expected true")
    end
end

local function read_file(path)
    local handle = assert(io.open(path, "rb"))
    local content = handle:read("*a")
    handle:close()
    return content
end

local production_main = read_file("Scripts/main.lua")
assert_true(
    production_main:find('log_level = "WARN"', 1, true) ~= nil,
    "production entrypoint must retain WARN/ERROR diagnostics"
)
assert_equal(
    production_main:find('log_level = "OFF"', 1, true),
    nil,
    "production entrypoint suppresses actionable diagnostics"
)

local records = {}
local context_calls = 0
local logger = Logger.new(function(line)
    records[#records + 1] = line
end, "WARN")
logger:set_context_provider(function()
    context_calls = context_calls + 1
    return {
        actor_generation = 2,
        deployment_serial = 7,
        runtime_generation = 1,
    }
end)

local debug_result = logger:emit("DEBUG", "debug_filtered", {
    value = "unused",
})
local info_result = logger:emit("INFO", "info_filtered", {
    value = "unused",
})
assert_equal(debug_result.code, "log_filtered", "DEBUG was not filtered")
assert_equal(info_result.code, "log_filtered", "INFO was not filtered")
assert_equal(context_calls, 0, "filtered logs built runtime context")

local warning = logger:emit("WARN", "recovery_degraded", {
    attempts = 3,
    retry_exhausted = true,
})
local failure = logger:emit("ERROR", "recovery_failed", {
    reason = "identity_unavailable",
})
assert_true(warning.ok, "WARN emission failed")
assert_true(failure.ok, "ERROR emission failed")
assert_equal(context_calls, 2, "enabled logs did not build scalar context once")
assert_equal(#records, 2, "unexpected production log volume")
assert_true(
    records[1]:find("level=WARN", 1, true) ~= nil
        and records[1]:find("event=recovery_degraded", 1, true) ~= nil,
    "WARN record is malformed"
)
assert_true(
    records[2]:find("level=ERROR", 1, true) ~= nil
        and records[2]:find("event=recovery_failed", 1, true) ~= nil,
    "ERROR record is malformed"
)

for _, record in ipairs(records) do
    assert_equal(
        select(2, record:gsub("\n", "")),
        1,
        "structured record is not exactly one physical line"
    )
    assert_true(
        record:find("actor_generation=2", 1, true) ~= nil
            and record:find("deployment_serial=7", 1, true) ~= nil
            and record:find("runtime_generation=1", 1, true) ~= nil,
        "structured record omitted scalar lifetime context"
    )
end

io.write(
    "P2_LOGGER_PRODUCTION_LEVEL_TEST PASS level=WARN ",
    "info_debug_filtered=true warn_error_visible=true context_calls=2\n"
)
