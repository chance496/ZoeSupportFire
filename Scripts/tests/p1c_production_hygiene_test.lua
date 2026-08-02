package.path = "./Scripts/?.lua;./Scripts/?/init.lua;" .. package.path

local Result = require("zsf.result")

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

local function file_exists(path)
    local handle = io.open(path, "rb")
    if handle == nil then
        return false
    end
    handle:close()
    return true
end

local production_files = {
    "Scripts/zsf/bootstrap.lua",
    "Scripts/zsf/runtime.lua",
}

local removed_modules = {
    "Scripts/zsf/combat/trigger_audit.lua",
    "Scripts/zsf/combat/fire_audit_state.lua",
    "Scripts/zsf/combat/shot_evidence.lua",
}

local forbidden_production_tokens = {
    "trigger_audit",
    "fire_audit",
    "shot_evidence",
    "P1C0_TRIGGER_OWNERSHIP_AUDIT",
    "p1c0_trigger_ownership_audit",
    "PullTrigger",
    "ReleaseTrigger",
    "SetShootingHold",
    "bIsRequestPullTrigger",
}

for _, path in ipairs(removed_modules) do
    assert_equal(file_exists(path), false, "obsolete module remains: " .. path)
end

for _, path in ipairs(production_files) do
    local content = read_file(path)
    for _, token in ipairs(forbidden_production_tokens) do
        assert_equal(
            content:find(token, 1, true),
            nil,
            "obsolete production token remains: " .. path .. ":" .. token
        )
    end
    assert_equal(
        content:find("tests.", 1, true),
        nil,
        "test module is production-loadable: " .. path
    )
end

local dispatch_failure = Result.call("hygiene_dispatch_failure", function()
    error("expected safe-call failure")
end)
assert_equal(dispatch_failure.ok, false, "safe-call dispatch failure was accepted")

local validation_failure = Result.call(
    "hygiene_validation_failure",
    function()
        return false
    end,
    function(value)
        return value == true, "false result must fail closed"
    end
)
assert_equal(validation_failure.ok, false, "safe-call validation failure was accepted")

local combined = Result.combine("hygiene_combined_failure", {
    Result.ok(true, "verified", "hygiene"),
    Result.err("expected_failure", "must propagate", "hygiene"),
})
assert_equal(combined.ok, false, "combined result swallowed a failure")
assert_true(combined.verified == false, "combined failure was marked verified")

io.write(
    "P1C_PRODUCTION_HYGIENE_TEST PASS removed_modules=3 ",
    "production_files=2 safe_call_fail_closed=true fallback_firing=false\n"
)
