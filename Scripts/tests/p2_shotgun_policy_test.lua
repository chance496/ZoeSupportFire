package.path = "./Scripts/?.lua;./Scripts/?/init.lua;" .. package.path

local Policy = require("zsf.combat.shotgun_policy")

local W = Policy.WEAPONS
local D = Policy.DECISIONS

local function assert_equal(actual, expected, message)
    if actual ~= expected then
        error(
            (message or "values differ")
                .. ": expected=" .. tostring(expected)
                .. " actual=" .. tostring(actual)
        )
    end
end

local function assert_same(left, right, message)
    for key, value in pairs(left) do
        if type(value) == "table" then
            assert_same(value, right[key], message .. "." .. tostring(key))
        else
            assert_equal(right[key], value, message .. "." .. tostring(key))
        end
    end
    for key in pairs(right) do
        if left[key] == nil then
            error(message .. ": unexpected key " .. tostring(key))
        end
    end
end

local function safe_input(distance, current)
    return {
        alive = true,
        current_weapon = current,
        distance_m = distance,
        explosive = false,
        friendly = false,
        hostile = true,
        neutral = false,
        safety_category = Policy.SAFETY_CATEGORY,
        stable = true,
        target_present = true,
        target_signature = "1:9101",
        target_verdict = "ALLOW",
        unknown = false,
    }
end

local initial = Policy.initial_state()
local medium = Policy.evaluate(safe_input(20, W.ASSAULT_RIFLE), initial)
assert_equal(medium.decision, D.KEEP, "D01 medium rifle")
assert_equal(medium.desired_weapon, W.ASSAULT_RIFLE, "D01 desired")

local close1 = Policy.evaluate(safe_input(8, W.ASSAULT_RIFLE), initial)
assert_equal(close1.decision, D.WAIT_DWELL, "D02 first dwell")
local close2 = Policy.evaluate(
    safe_input(8, W.ASSAULT_RIFLE),
    close1.state
)
assert_equal(close2.decision, D.SELECT, "D02 second dwell")
assert_equal(close2.desired_weapon, W.SHOTGUN, "D02 shotgun")

local hysteresis = Policy.evaluate(safe_input(13, W.SHOTGUN), initial)
assert_equal(hysteresis.decision, D.KEEP, "D04 hysteresis keep")
local exit1 = Policy.evaluate(safe_input(16, W.SHOTGUN), hysteresis.state)
assert_equal(exit1.decision, D.WAIT_DWELL, "D04 exit dwell")
local exit2 = Policy.evaluate(safe_input(16, W.SHOTGUN), exit1.state)
assert_equal(exit2.decision, D.SELECT, "D04 stable rifle recovery")
assert_equal(exit2.desired_weapon, W.ASSAULT_RIFLE, "D04 exit weapon")

local hover = Policy.initial_state()
for index = 1, 20 do
    local distance = index % 2 == 0 and 12.1 or 11.9
    local decision = Policy.evaluate(
        safe_input(distance, W.ASSAULT_RIFLE),
        hover
    )
    assert_equal(
        decision.decision == D.SELECT,
        false,
        "D04 threshold hover selected"
    )
    hover = decision.state
end

local cooldown = Policy.after_completion(initial, W.SHOTGUN)
for index = 1, Policy.DEFAULTS.post_switch_cooldown_samples do
    local decision = Policy.evaluate(safe_input(20, W.SHOTGUN), cooldown)
    assert_equal(decision.decision, D.WAIT_COOLDOWN, "cooldown " .. index)
    cooldown = decision.state
end
local post_cooldown1 = Policy.evaluate(
    safe_input(20, W.SHOTGUN),
    cooldown
)
assert_equal(post_cooldown1.decision, D.WAIT_DWELL, "post cooldown dwell")
local post_cooldown2 = Policy.evaluate(
    safe_input(20, W.SHOTGUN),
    post_cooldown1.state
)
assert_equal(post_cooldown2.decision, D.SELECT, "post cooldown select")

local unsafe = safe_input(8, W.ASSAULT_RIFLE)
unsafe.target_verdict = "UNKNOWN"
unsafe.hostile = false
unsafe.unknown = true
assert_equal(
    Policy.evaluate(unsafe, initial).decision,
    D.BLOCKED,
    "A08 unknown relation"
)
unsafe = safe_input(8, W.ASSAULT_RIFLE)
unsafe.friendly = true
unsafe.hostile = false
assert_equal(
    Policy.evaluate(unsafe, initial).decision,
    D.BLOCKED,
    "friendly relation"
)
unsafe = safe_input(8, W.ASSAULT_RIFLE)
unsafe.explosive = true
assert_equal(
    Policy.evaluate(unsafe, initial).decision,
    D.BLOCKED,
    "A08 explosive blocked"
)

local absent = {
    current_weapon = W.NONE,
    explosive = false,
    safety_category = Policy.SAFETY_CATEGORY,
    target_present = false,
}
local absent1 = Policy.evaluate(absent, initial)
local absent2 = Policy.evaluate(absent, absent1.state)
assert_equal(absent2.decision, D.SELECT, "baseline rifle recovery")
assert_equal(absent2.desired_weapon, W.ASSAULT_RIFLE, "baseline weapon")

local deterministic1 = Policy.evaluate(
    safe_input(8, W.ASSAULT_RIFLE),
    close1.state
)
local deterministic2 = Policy.evaluate(
    safe_input(8, W.ASSAULT_RIFLE),
    close1.state
)
assert_same(deterministic1, deterministic2, "deterministic policy")

io.write(
    "P2_SHOTGUN_POLICY_TEST PASS ",
    "A07=true A08=true D01=true D02=true D04=true ",
    "threshold_m=12 exit_m=15 dwell_samples=2 cooldown_samples=3\n"
)
