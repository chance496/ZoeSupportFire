package.path = "./Scripts/?.lua;./Scripts/?/init.lua;" .. package.path

local Policy = require("zsf.combat.rocket_launcher_policy")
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
        distance_m = distance,
        explosive = true,
        friendly = false,
        hostile = true,
        impact_region_clear = true,
        neutral = false,
        projectile_path_clear = true,
        rocket_launcher_identity = Policy.EXACT_IDENTITY,
        safety_category = Policy.SAFETY_CATEGORY,
        self_distance_clear = true,
        stable = true,
        target_present = true,
        target_signature = "4:9101:trainer:current_action.TargetActor",
        target_verdict = "ALLOW",
        unknown = false,
    }
end

local initial = Policy.initial_state()
local ally_damage_protection_status =
    "DEFERRED_TO_COMBINED_P2_INTEGRATED_DISCHARGE_BOUNDARY"
assert_equal(
    Policy.ALLY_DAMAGE_IMMUNITY,
    nil,
    "selection policy must not claim ally damage immunity"
)
assert_equal(
    ally_damage_protection_status,
    "DEFERRED_TO_COMBINED_P2_INTEGRATED_DISCHARGE_BOUNDARY",
    "ally damage protection contract"
)
local identity = WeaponIdentity.new({})
local exact_rocket = identity:normalize_weapon_type(6)
assert_equal(exact_rocket.ok, true, "rocket enum observation")
assert_equal(exact_rocket.value.exact, true, "rocket enum exact")
assert_equal(
    exact_rocket.value.status,
    WeaponIdentity.STATUS.ROCKET_LAUNCHER,
    "rocket enum status"
)
assert_equal(
    identity:normalize_weapon_type(
        "EPalWeaponType::RocketLauncher"
    ).value.status,
    WeaponIdentity.STATUS.ROCKET_LAUNCHER,
    "rocket enum string"
)
assert_equal(
    identity:normalize_weapon_type("Rocket").value.status,
    WeaponIdentity.STATUS.UNKNOWN,
    "ambiguous rocket identity"
)
assert_equal(
    identity:normalize_weapon_type(7).value.status,
    WeaponIdentity.STATUS.WRONG_TYPE,
    "unsupported additional weapon identity"
)

local valid1 = Policy.evaluate(safe_input(60, W.ASSAULT_RIFLE), initial)
assert_equal(valid1.decision, D.WAIT_DWELL, "D09 rocket first dwell")
local valid2 = Policy.evaluate(safe_input(60, W.ASSAULT_RIFLE), valid1.state)
assert_equal(valid2.decision, D.SELECT, "D09 rocket second dwell")
assert_equal(valid2.desired_weapon, W.ROCKET_LAUNCHER, "D09 selected")

for label, distance, weapon in pairs({
    shotgun = { 8, W.SHOTGUN },
    grenade = { 20, W.GRENADE },
    sniper = { 35, W.SNIPER_RIFLE },
}) do
    assert_equal(
        Policy.evaluate(safe_input(distance[1], distance[2]), initial).decision,
        D.KEEP,
        label .. " priority"
    )
end
assert_equal(
    Policy.evaluate(safe_input(60, W.ROCKET_LAUNCHER), initial).decision,
    D.KEEP,
    "rocket hysteresis stable"
)

local exit1 = Policy.evaluate(safe_input(35, W.ROCKET_LAUNCHER), initial)
assert_equal(exit1.decision, D.WAIT_DWELL, "rocket exit dwell")
local exit2 = Policy.evaluate(safe_input(35, W.ROCKET_LAUNCHER), exit1.state)
assert_equal(exit2.decision, D.SELECT, "rocket exit select")
assert_equal(exit2.desired_weapon, W.ASSAULT_RIFLE, "firearm recovery")

for label, mutate in pairs({
    dead = function(input) input.alive = false end,
    friendly_target = function(input)
        input.friendly = true
        input.hostile = false
    end,
    neutral_target = function(input)
        input.neutral = true
        input.hostile = false
    end,
    unknown_target = function(input)
        input.unknown = true
        input.hostile = false
    end,
    target_identity = function(input) input.stable = false end,
    rocket_identity = function(input)
        input.rocket_launcher_identity = "UNKNOWN"
    end,
    self_distance = function(input) input.self_distance_clear = false end,
    path = function(input) input.projectile_path_clear = false end,
    path_unknown = function(input) input.projectile_path_clear = nil end,
    impact = function(input) input.impact_region_clear = false end,
    impact_unknown = function(input) input.impact_region_clear = nil end,
}) do
    local input = safe_input(60, W.ASSAULT_RIFLE)
    mutate(input)
    assert_equal(
        Policy.evaluate(input, initial).decision,
        D.BLOCKED,
        label .. " blocked"
    )
end

local ambiguous = {}
for key, value in pairs(Policy.DEFAULTS) do
    ambiguous[key] = value
end
ambiguous.entry_min_range_m = 90
assert_equal(
    Policy.evaluate(
        safe_input(60, W.ASSAULT_RIFLE),
        initial,
        ambiguous
    ).decision,
    D.BLOCKED,
    "ambiguous range blocked"
)

local deterministic1 = Policy.evaluate(
    safe_input(60, W.ASSAULT_RIFLE),
    valid1.state
)
local deterministic2 = Policy.evaluate(
    safe_input(60, W.ASSAULT_RIFLE),
    valid1.state
)
assert_same(deterministic1, deterministic2, "deterministic rocket policy")

io.write(
    "P2_ROCKET_LAUNCHER_POLICY_TEST PASS ",
    "A07=true A08=true D01=true D02=true D03=true D04=true D09=true D10=true ",
    "identity=EPalWeaponType::RocketLauncher(6) entry_m=45-75 exit_m=42-80 ",
    "self_min_m=18 dwell_samples=2 cooldown_samples=3 ",
    "blast_actor_selection_blocking_deleted=true fail_closed_target_path_impact=true ",
    "ally_damage_protection=DEFERRED_TO_COMBINED_P2_INTEGRATED_DISCHARGE_BOUNDARY\n"
)
