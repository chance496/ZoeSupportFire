package.path = "./?.lua;./?/init.lua;" .. package.path

local Result = require("zsf.result")
local WeaponDirector = require("zsf.combat.weapon_director")

local function assert_equal(actual, expected, message)
    if actual ~= expected then
        error((message or "values differ") .. ": expected="
            .. tostring(expected) .. " actual=" .. tostring(actual))
    end
end

local now = 1014
local root = {
    active = true,
    weapon_action = { owner_count = 0 },
    zoe = {
        deployment_active = true,
        deployment_baseline_committed = true,
        state = "PARTY_ZOE_DEPLOYED",
    },
}
local preparation = {}
function preparation:inspect_context()
    return Result.ok({
        current_identity = "ASSAULT_RIFLE",
        shooter = { status = "PRESENT" },
        shooting = false,
    }, "weapon_context", "test")
end
local logger = {}
function logger:emit() end
function logger:result() end

local director = WeaponDirector.new(
    root,
    {},
    logger,
    preparation,
    nil,
    function()
        return now
    end
)
director.active = true
root.weapon_director.state = WeaponDirector.STATES.EVALUATING
root.weapon_director.missile_ready_at = 1015

function director:target_context()
    return Result.ok({
        alive = true,
        friendly = false,
        hostile = true,
        neutral = false,
        stable = true,
        target = {},
        target_address = "9101",
        target_epoch = 1,
        target_presence_epoch = 1,
        target_present = true,
        target_verdict = "ALLOW",
        unknown = false,
    }, "valid_target", "test")
end

local reservations = 0
function director:reserve_automatic_missile()
    if root.weapon_director.missile_cooldown_remaining_seconds == 0 then
        reservations = reservations + 1
    end
    return Result.ok(false, "automatic_reservation_probe", "test")
end

local context = { zoe_actor = {} }
local before = director:observe(context)
assert_equal(before.ok, true, "pre-interval observation")
assert_equal(root.weapon_director.missile_cooldown_remaining_seconds, 1,
    "one second remains before automatic swap")
assert_equal(reservations, 0, "launcher reserved before interval")

now = 1015
local ready = director:observe(context)
assert_equal(ready.ok, true, "interval observation")
assert_equal(root.weapon_director.missile_cooldown_remaining_seconds, 0,
    "automatic interval did not expire")
assert_equal(reservations, 1,
    "expired interval did not reserve the missile launcher")

io.write("P2_AUTOMATIC_MISSILE_INTERVAL_TEST PASS interval_seconds=15\n")
