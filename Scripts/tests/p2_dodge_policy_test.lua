package.path = "./?.lua;./?/init.lua;" .. package.path

local Policy = require("zsf.combat.dodge_policy")

local function assert_equal(actual, expected, message)
    if actual ~= expected then
        error((message or "values differ") .. ": expected="
            .. tostring(expected) .. " actual=" .. tostring(actual))
    end
end

assert_equal(Policy.evaluate(0.0).dodge, true, "zero selects")
assert_equal(Policy.evaluate(0.19).dodge, true, "0.19 selects")
assert_equal(Policy.evaluate(0.199999).dodge, true, "below one fifth selects")
assert_equal(Policy.evaluate(0.2).dodge, false, "one fifth does not select")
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

local selected = 0
for index = 0, 99 do
    if Policy.evaluate(index / 100).dodge == true then
        selected = selected + 1
    end
end
assert_equal(selected, 20, "100 evenly spaced samples select exactly one fifth")

io.write(
    "P2_DODGE_POLICY_TEST PASS chance=0.2 boundary_exclusive=true ",
    "invalid_samples_blocked=true deterministic_100_samples=20\n"
)
