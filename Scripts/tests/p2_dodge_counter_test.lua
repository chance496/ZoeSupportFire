package.path = "./?.lua;./?/init.lua;" .. package.path

local Bootstrap = require("zsf.bootstrap")
local Mock = require("tests.mocks.integrated_weapon_runtime_mock")

local function assert_equal(actual, expected, message)
    if actual ~= expected then
        error((message or "values differ") .. ": expected="
            .. tostring(expected) .. " actual=" .. tostring(actual))
    end
end

local function assert_true(value, message)
    if value ~= true then
        error(message or "expected true")
    end
end

local samples = { 0.75, 0.25, 0.1 }
local sample_index = 0
local api, mock = Mock.new({ mode = "shotgun", distance_m = 8 })
local environment = {}
local started = Bootstrap.start({
    api = api,
    dodge_random = function()
        sample_index = sample_index + 1
        return samples[sample_index]
    end,
    environment = environment,
    sink = function() end,
})
assert_true(started.ok, "dodge startup")
local root = started.value
for _ = 1, 3 do
    local observer_handle = mock:current_action()
    assert_true(observer_handle ~= nil, "initial observer action")
    assert_true(mock:invoke(observer_handle).ok, "initial observer tick")
    if root.zoe.deployment_active == true then
        break
    end
end
assert_equal(root.zoe.deployment_active, true, "Zoe deployed")

local normal_hit = mock:invoke_damage("HOSTILE")
assert_equal(normal_hit.NoDamage, false, "non-selected hit remains damageable")
assert_equal(mock.roll_play_requests, 0, "non-selected hit does not roll")

local dodged_hit = mock:invoke_damage("HOSTILE")
assert_equal(dodged_hit.NoDamage, true, "selected hit NoDamage")
assert_equal(dodged_hit.NativeDamageValue, 0, "selected native damage")
assert_equal(dodged_hit.BasePower, 0, "selected base damage")
assert_equal(dodged_hit.RedirectDamageValue, 0, "selected redirect damage")
assert_equal(mock.roll_play_requests, 1, "native rolling action dispatched")
assert_equal(mock.roll_active, true, "rolling action observed active")
assert_equal(#mock.spawned_bullets, 1, "one grenade spawned")

local bullet = mock.spawned_bullets[1]
assert_equal(bullet.owner, mock.objects.actor, "grenade owner is Zoe")
assert_equal(bullet.instigator, mock.objects.actor, "grenade instigator is Zoe")
assert_equal(bullet.ignored_actor, mock.objects.actor, "grenade ignores spawn owner")
assert_equal(bullet.weapon_damage, 120, "grenade damage initialized")
assert_equal(bullet.ProjectileMovement.Velocity.X, 2200.0, "grenade launched")
assert_equal(bullet.ProjectileMovement.activated, true, "movement activated")
assert_true(bullet.spawn_transform.Translation.Z > 300.0, "spawned above Zoe")
assert_true(bullet.rotation.Yaw > 0.0, "grenade faces attacker")

local status = root:status()
assert_equal(status.dodge_counter_owner_count, 1, "roll owner active")
assert_equal(status.dodge_counter_damage_ignored, 1, "ignored count")
assert_equal(status.dodge_counter_grenades_spawned, 1, "grenade count")
local observer_handle = mock:find_delayed_by_delay(1000)
assert_true(observer_handle ~= nil, "main observer remains scheduled")
assert_true(mock:invoke(observer_handle).ok, "observer tick while rolling")
status = root:status()
assert_equal(status.weapon_director_owner_count, 0, "roll blocks director owner")
assert_equal(status.discharge_action_owner_count, 0, "roll blocks firing owner")

local busy_hit = mock:invoke_damage("HOSTILE")
assert_equal(busy_hit.NoDamage, true, "active roll keeps 50 percent behavior")
assert_equal(#mock.spawned_bullets, 2, "active roll can counter another hit")
assert_equal(mock.roll_play_requests, 1, "active roll is not restarted")

mock:finish_roll()
local roll_handle = mock:find_delayed_by_delay(50)
assert_true(roll_handle ~= nil, "roll observer action")
assert_true(mock:invoke(roll_handle).ok, "roll completion observation")
status = root:status()
assert_equal(status.dodge_counter_owner_count, 0, "roll owner released")
assert_equal(status.dodge_counter_state, "DORMANT", "counter dormant")
assert_equal(status.dodge_counter_last_terminal, "COMPLETED", "roll terminal")

assert_true(root:teardown("dodge_counter_test").ok, "dodge teardown")
assert_equal(mock:count(mock.hooks), 0, "all hooks removed")
assert_equal(mock:count(mock.delayed), 0, "all delayed actions removed")

io.write(
    "P2_DODGE_COUNTER_TEST PASS chance_sequence=true prehit_zero=true ",
    "rolling_action=14 grenade_spawn_near_zoe=true launched_at_attacker=true ",
    "active_roll_retrigger=true exclusive_owner=true owner_max=1 ",
    "teardown_clean=true\n"
)
