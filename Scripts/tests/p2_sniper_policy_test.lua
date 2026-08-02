package.path = "./Scripts/?.lua;./Scripts/?/init.lua;" .. package.path

local Policy = require("zsf.combat.sniper_policy")
local WeaponIdentity = require("zsf.combat.weapon_identity")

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
        direct_fire_context_clear = true,
        distance_m = distance,
        explosive = false,
        friendly = false,
        hostile = true,
        neutral = false,
        protected_region_clear = true,
        safety_category = Policy.SAFETY_CATEGORY,
        stable = true,
        target_present = true,
        target_signature = "3:9101:trainer:current_action.TargetActor",
        target_verdict = "ALLOW",
        unknown = false,
    }
end

local initial = Policy.initial_state()
local identity = WeaponIdentity.new({})
local exact_sniper = identity:normalize_weapon_type(5)
assert_equal(exact_sniper.ok, true, "sniper enum observation")
assert_equal(exact_sniper.value.exact, true, "sniper enum exact")
assert_equal(
    exact_sniper.value.status,
    WeaponIdentity.STATUS.SNIPER_RIFLE,
    "sniper enum status"
)
assert_equal(
    identity:normalize_weapon_type(nil).value.status,
    WeaponIdentity.STATUS.UNKNOWN,
    "missing sniper identity"
)
assert_equal(
    identity:normalize_weapon_type("Sniper").value.status,
    WeaponIdentity.STATUS.UNKNOWN,
    "ambiguous sniper identity"
)
local medium = Policy.evaluate(safe_input(20, W.ASSAULT_RIFLE), initial)
assert_equal(medium.decision, D.KEEP, "D01 medium rifle")

local long1 = Policy.evaluate(safe_input(40, W.ASSAULT_RIFLE), initial)
assert_equal(long1.decision, D.WAIT_DWELL, "D03 first dwell")
local long2 = Policy.evaluate(safe_input(40, W.ASSAULT_RIFLE), long1.state)
assert_equal(long2.decision, D.SELECT, "D03 second dwell")
assert_equal(long2.desired_weapon, W.SNIPER_RIFLE, "D03 sniper")

local stable = Policy.evaluate(safe_input(40, W.SNIPER_RIFLE), initial)
assert_equal(stable.decision, D.KEEP, "sniper stable")
local exit1 = Policy.evaluate(safe_input(20, W.SNIPER_RIFLE), initial)
assert_equal(exit1.decision, D.WAIT_DWELL, "sniper exit first dwell")
local exit2 = Policy.evaluate(safe_input(20, W.SNIPER_RIFLE), exit1.state)
assert_equal(exit2.decision, D.SELECT, "sniper exit second dwell")
assert_equal(exit2.desired_weapon, W.ASSAULT_RIFLE, "sniper recovery")

local gap = Policy.evaluate(safe_input(28, W.ASSAULT_RIFLE), initial)
assert_equal(gap.decision, D.BLOCKED, "ambiguous hysteresis gap")
assert_equal(gap.reason, "BLOCKED_AMBIGUOUS_RANGE", "gap reason")
local bad_config = Policy.evaluate(
    safe_input(40, W.ASSAULT_RIFLE),
    initial,
    {
        entry_range_m = 25,
        exit_range_m = 25,
        minimum_dwell_samples = 2,
        post_switch_cooldown_samples = 3,
    }
)
assert_equal(bad_config.decision, D.BLOCKED, "ambiguous config")

for label, mutate in pairs({
    dead = function(input) input.alive = false end,
    friendly = function(input) input.friendly = true input.hostile = false end,
    neutral = function(input) input.neutral = true input.hostile = false end,
    unknown = function(input) input.unknown = true input.hostile = false end,
    identity = function(input) input.stable = false end,
    line = function(input) input.direct_fire_context_clear = false end,
    protected = function(input) input.protected_region_clear = false end,
    explosive = function(input) input.explosive = true end,
}) do
    local input = safe_input(40, W.ASSAULT_RIFLE)
    mutate(input)
    assert_equal(
        Policy.evaluate(input, initial).decision,
        D.BLOCKED,
        label .. " blocked"
    )
end

local missing_distance = safe_input(40, W.ASSAULT_RIFLE)
missing_distance.distance_m = nil
assert_equal(
    Policy.evaluate(missing_distance, initial).decision,
    D.BLOCKED,
    "missing distance"
)

local deterministic1 = Policy.evaluate(
    safe_input(40, W.ASSAULT_RIFLE),
    long1.state
)
local deterministic2 = Policy.evaluate(
    safe_input(40, W.ASSAULT_RIFLE),
    long1.state
)
assert_same(deterministic1, deterministic2, "deterministic sniper policy")

io.write(
    "P2_SNIPER_POLICY_TEST PASS ",
    "A07=true A08=true D01=true D02_regression=true D03=true D04=true ",
    "entry_m=30 exit_m=26 dwell_samples=2 cooldown_samples=3 ",
    "direct_fire_fail_closed=true explosive_blocked=true\n"
)
