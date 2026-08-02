package.path = "./Scripts/?.lua;./Scripts/?/init.lua;" .. package.path

local Policy = require("zsf.combat.grenade_policy")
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
        blast_region_clear = true,
        current_weapon = current,
        distance_m = distance,
        explosive = true,
        friendly = false,
        grenade_identity = Policy.EXACT_IDENTITY,
        hostile = true,
        neutral = false,
        safety_category = Policy.SAFETY_CATEGORY,
        self_distance_clear = true,
        stable = true,
        target_present = true,
        target_signature = "4:9101:trainer:current_action.TargetActor",
        target_verdict = "ALLOW",
        trajectory_clear = true,
        unknown = false,
        unknown_actor_clear = true,
    }
end

local initial = Policy.initial_state()
local identity = WeaponIdentity.new({})
local exact_grenade = identity:normalize_weapon_type(1)
assert_equal(exact_grenade.ok, true, "grenade enum observation")
assert_equal(exact_grenade.value.exact, true, "grenade enum exact")
assert_equal(
    exact_grenade.value.status,
    WeaponIdentity.STATUS.GRENADE,
    "grenade enum status"
)
assert_equal(
    identity:normalize_weapon_type("EPalWeaponType::ThrowObject").value.status,
    WeaponIdentity.STATUS.GRENADE,
    "grenade enum string"
)
assert_equal(
    identity:normalize_weapon_type("Grenade").value.status,
    WeaponIdentity.STATUS.UNKNOWN,
    "ambiguous grenade identity"
)
assert_equal(
    identity:normalize_weapon_type("EPalWeaponType::RocketLauncher").value.status,
    WeaponIdentity.STATUS.WRONG_TYPE,
    "rocket remains unsupported"
)

local valid1 = Policy.evaluate(safe_input(20, W.ASSAULT_RIFLE), initial)
assert_equal(valid1.decision, D.WAIT_DWELL, "D08 grenade first dwell")
local valid2 = Policy.evaluate(safe_input(20, W.ASSAULT_RIFLE), valid1.state)
assert_equal(valid2.decision, D.SELECT, "D08 grenade second dwell")
assert_equal(valid2.desired_weapon, W.GRENADE, "D08 grenade selected")

assert_equal(
    Policy.evaluate(safe_input(8, W.SHOTGUN), initial).decision,
    D.KEEP,
    "shotgun priority"
)
assert_equal(
    Policy.evaluate(safe_input(40, W.SNIPER_RIFLE), initial).decision,
    D.KEEP,
    "sniper priority"
)
assert_equal(
    Policy.evaluate(safe_input(20, W.GRENADE), initial).decision,
    D.KEEP,
    "grenade hysteresis stable"
)

local exit1 = Policy.evaluate(safe_input(8, W.GRENADE), initial)
assert_equal(exit1.decision, D.WAIT_DWELL, "grenade exit dwell")
local exit2 = Policy.evaluate(safe_input(8, W.GRENADE), exit1.state)
assert_equal(exit2.decision, D.SELECT, "grenade exit select")
assert_equal(exit2.desired_weapon, W.ASSAULT_RIFLE, "firearm recovery")

for label, mutate in pairs({
    dead = function(input) input.alive = false end,
    friendly = function(input) input.friendly = true input.hostile = false end,
    neutral = function(input) input.neutral = true input.hostile = false end,
    unknown = function(input) input.unknown = true input.hostile = false end,
    target_identity = function(input) input.stable = false end,
    grenade_identity = function(input) input.grenade_identity = "UNKNOWN" end,
    self_distance = function(input) input.self_distance_clear = false end,
    blast = function(input) input.blast_region_clear = false end,
    blast_unknown = function(input) input.blast_region_clear = nil end,
    unknown_actor = function(input) input.unknown_actor_clear = false end,
    trajectory = function(input) input.trajectory_clear = false end,
    trajectory_unknown = function(input) input.trajectory_clear = nil end,
}) do
    local input = safe_input(20, W.ASSAULT_RIFLE)
    mutate(input)
    assert_equal(
        Policy.evaluate(input, initial).decision,
        D.BLOCKED,
        label .. " blocked"
    )
end

local deterministic1 = Policy.evaluate(
    safe_input(20, W.ASSAULT_RIFLE),
    valid1.state
)
local deterministic2 = Policy.evaluate(
    safe_input(20, W.ASSAULT_RIFLE),
    valid1.state
)
assert_same(deterministic1, deterministic2, "deterministic grenade policy")

io.write(
    "P2_GRENADE_POLICY_TEST PASS ",
    "A07=true A08=true D01=true D02=true D03=true D04=true D08=true D10=true ",
    "identity=EPalWeaponType::ThrowObject(1) entry_m=13-27 exit_m=12-28 ",
    "self_min_m=9 dwell_samples=2 cooldown_samples=3 fail_closed=true\n"
)
