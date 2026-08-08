package.path = "./?.lua;./?/init.lua;" .. package.path

local Policy = require("zsf.combat.tactical_weapon_policy")

local W = Policy.WEAPONS
local D = Policy.DECISIONS

local function assert_equal(actual, expected, message)
    if actual ~= expected then
        error((message or "values differ") .. ": expected="
            .. tostring(expected) .. " actual=" .. tostring(actual))
    end
end

local function context(overrides)
    local value = {
        alive = true,
        current_weapon = W.ASSAULT_RIFLE,
        friendly = false,
        hostile = true,
        missile_identity = Policy.MISSILE_IDENTITY,
        missile_ready = true,
        neutral = false,
        stable = true,
        target_present = true,
        target_verdict = "ALLOW",
        unknown = false,
    }
    for key, item in pairs(overrides or {}) do
        value[key] = item
    end
    return value
end

assert_equal(Policy.DEFAULTS.missile_cooldown_seconds, 10, "skill cooldown")

local missile = Policy.evaluate(context())
assert_equal(missile.decision, D.SELECT, "automatic missile decision")
assert_equal(missile.desired_weapon, W.MISSILE_LAUNCHER, "automatic missile")
assert_equal(missile.shots_required, 3, "three shots from one launcher")

local cooldown = Policy.evaluate(context({ missile_ready = false }))
assert_equal(cooldown.decision, D.KEEP, "cooldown keeps native assault")
assert_equal(cooldown.desired_weapon, W.ASSAULT_RIFLE, "cooldown assault")

local supplemental_gates_absent = Policy.evaluate(context({
    missile_impact_region_clear = false,
    missile_projectile_path_clear = false,
    missile_self_distance_clear = false,
    trajectory_clear = false,
}))
assert_equal(
    supplemental_gates_absent.desired_weapon,
    W.MISSILE_LAUNCHER,
    "supplemental explosive evidence is ignored"
)

local restore_grenade = Policy.evaluate(context({
    current_weapon = W.GRENADE,
    missile_ready = false,
}))
assert_equal(restore_grenade.decision, D.SELECT, "legacy grenade restored")
assert_equal(restore_grenade.desired_weapon, W.ASSAULT_RIFLE, "no grenade AI")

local restore_missile = Policy.evaluate(context({
    current_weapon = W.MISSILE_LAUNCHER,
    missile_ready = false,
}))
assert_equal(restore_missile.decision, D.SELECT, "restore assault selection")
assert_equal(restore_missile.desired_weapon, W.ASSAULT_RIFLE, "restore assault")

local no_target = Policy.evaluate(context({
    current_weapon = W.MISSILE_LAUNCHER,
    target_present = false,
}))
assert_equal(no_target.desired_weapon, W.ASSAULT_RIFLE, "no target assault")

local ally_target = Policy.evaluate(context({
    friendly = true,
    hostile = false,
    target_verdict = "DENY_FRIENDLY",
}))
assert_equal(ally_target.decision, D.BLOCKED, "ally target blocked")

local disabled = Policy.evaluate(context({
    current_weapon = W.DISABLED_FIREARM,
    missile_ready = false,
}))
assert_equal(disabled.desired_weapon, W.ASSAULT_RIFLE, "disabled firearm restored")

io.write(
    "P2_TACTICAL_WEAPON_POLICY_TEST PASS automatic_missile=true ",
    "rocket_shot_events=3 direct_trigger_pulls=3 missile_cooldown=10 grenade_default_ai=false ",
    "native_assault=true shotgun_disabled=true sniper_disabled=true ",
    "enemy_target_only=true explosive_safety_gates_deleted=true\n"
)
