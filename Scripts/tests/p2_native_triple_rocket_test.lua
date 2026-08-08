package.path = "./?.lua;./?/init.lua;" .. package.path

local Bootstrap = require("zsf.bootstrap")
local Mock = require("tests.mocks.native_target_runtime_mock")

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

local now = 1000
local api, mock = Mock.new({
    combat = {
        candidate_sources = { zoe_native_action = true },
        target_present = false,
    },
    distance_m = 500,
    auto_shots_per_pull = 1,
})
local started = Bootstrap.start({
    api = api,
    clock = function()
        return now
    end,
    environment = {},
    sink = function() end,
})
assert_true(started.ok, "runtime starts")
local root = started.value

local function tick()
    local handle = mock:current_action()
    assert_true(handle ~= nil, "observer action remains scheduled")
    assert_true(mock:invoke(handle).ok, "observer tick succeeds")
end

local function tick_until(maximum, predicate, message)
    for _ = 1, maximum do
        tick()
        if predicate() then
            return
        end
    end
    error(message or "condition was not observed")
end

for _ = 1, 5 do
    tick()
end
mock:set_target_present(true)
tick_until(45, function()
    return #mock.generated_weapon_types == 2
        and mock.generated_weapon_types[2] == 3
        and root:status().weapon_director_state == "EVALUATING"
end, "first rocket triple and assault restore")

local status = root:status()
assert_equal(mock.generated_weapon_types[1], 14, "single missile launcher")
assert_equal(mock.generated_weapon_types[2], 3, "single assault restore")
assert_equal(status.discharge_last_terminal_shots_observed, 3,
    "three native rocket shots observed")
assert_equal(mock.pull_requests, 3,
    "the same launcher uses one trigger per shot")
assert_equal(mock.release_requests, 3,
    "each observed rocket shot releases before the next transition")
assert_equal(mock.weapon_reload_requests, 2,
    "the same launcher reloads naturally between its three shots")
assert_equal(status.discharge_can_shoot_ready_observations, 3,
    "native CanShoot authorizes all three first-burst triggers")
assert_equal(mock.weapon_infinite_write_requests, 0,
    "the first burst never mutates launcher magazine mode")
assert_equal(status.discharge_fire_animation_completions, 3,
    "all three firing animations complete")
assert_equal(mock.aim_requests, 1,
    "the target is acquired once after the launcher switch")
assert_equal(status.weapon_director_assault_restore_animation_completions, 1,
    "assault-rifle draw animation completes before native resume")
assert_true(mock.last_target_direction ~= nil,
    "immediate follow-up fire has an explicit target direction")
assert_true(mock.last_actor_rotation ~= nil,
    "Zoe faces the target before immediate follow-up fire")
assert_equal(status.weapon_director_missile_cooldown_seconds, 10,
    "triple burst starts ten second cooldown")

for _ = 1, 3 do
    tick()
end
assert_equal(#mock.generated_weapon_types, 2,
    "cooldown blocks a second triple")

now = now + 10
for _ = 1, 45 do
    tick()
end
assert_equal(#mock.generated_weapon_types, 2,
    "cooldown expiry does not redraw a launcher for the same target presence")
assert_true(
    root:status().weapon_director_missile_completed_target_address ~= "none",
    "completed target presence remains latched"
)

mock:set_target_address_change_at(mock.target_address_reads + 1, 9202)
mock:invoke_native_target()
tick_until(45, function()
    return #mock.generated_weapon_types == 4
        and mock.generated_weapon_types[4] == 3
        and root:status().weapon_director_state == "EVALUATING"
end, "second rocket triple for a new native target")
assert_equal(mock.generated_weapon_types[3], 14,
    "second burst uses one launcher")
assert_equal(mock.generated_weapon_types[4], 3,
    "second burst restores one assault rifle")
assert_equal(root:status().discharge_last_terminal_shots_observed, 3,
    "second triple completes")
assert_equal(mock.pull_requests, 6,
    "three same-launcher triggers per completed triple")
assert_equal(mock.weapon_reload_requests, 4,
    "two completed triples contain four natural inter-shot reloads")
assert_equal(root:status().discharge_can_shoot_ready_observations, 6,
    "native CanShoot authorizes all six triggers across two bursts")
assert_equal(mock.weapon_infinite_write_requests, 0,
    "both bursts leave launcher magazine mode unchanged")
assert_equal(mock.aim_requests, 2,
    "one target acquisition per completed triple")
assert_equal(
    root:status().weapon_director_assault_restore_animation_completions,
    2,
    "each burst completes one assault-rifle restore animation"
)
assert_true(root:teardown("native_triple_rocket_test").ok,
    "runtime teardown succeeds")

io.write(
    "P2_NATIVE_TRIPLE_ROCKET_TEST PASS sequence=AR-RL-fire-fire-fire-AR ",
    "current_action_target_probe=true direct_first_shot=true ",
    "aim_once_per_burst=true same_launcher_triggers=3 ",
    "launcher_generations=1 assault_restore_animations=1 cooldown_seconds=10 ",
    "same_presence_repeat=false new_target_repeat=true\n"
)
