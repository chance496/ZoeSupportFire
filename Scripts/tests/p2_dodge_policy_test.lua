package.path = "./?.lua;./?/init.lua;" .. package.path

local Policy = require("zsf.combat.dodge_policy")

local function assert_equal(actual, expected, message)
    if actual ~= expected then
        error((message or "values differ") .. ": expected="
            .. tostring(expected) .. " actual=" .. tostring(actual))
    end
end

assert_equal(Policy.evaluate(0.0).dodge, true, "zero selects")
assert_equal(Policy.evaluate(0.499999).dodge, true, "below half selects")
assert_equal(Policy.evaluate(0.5).dodge, false, "half does not select")
assert_equal(Policy.evaluate(0.999999).dodge, false, "upper sample")
assert_equal(
    Policy.evaluate(-0.1, false).reason,
    "RANDOM_SAMPLE_INVALID",
    "negative sample"
)
assert_equal(
    Policy.evaluate(1.0, false).reason,
    "RANDOM_SAMPLE_INVALID",
    "one is outside sample range"
)

io.write(
    "P2_DODGE_POLICY_TEST PASS chance=0.5 boundary_exclusive=true ",
    "invalid_samples_blocked=true\n"
)
