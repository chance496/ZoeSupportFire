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

local api, mock = Mock.new({
    combat = {
        candidate_sources = {},
        target_active = true,
        target_dead = false,
        target_enemy = true,
        target_friend = false,
        target_present = true,
    },
})
local started = Bootstrap.start({
    api = api,
    environment = {},
    sink = function() end,
})
assert_true(started.ok, "redeploy target wake startup")
local root = started.value

local first_context = {
    controller = mock.objects.controller,
    holder = mock.objects.holder,
    trainer = mock.objects.trainer,
    zoe_actor = mock.objects.actor,
}
assert_true(
    root.observer:accept_lifecycle_context(first_context, true).ok,
    "first Zoe deploy lifecycle"
)
assert_equal(root.combat.state, "DORMANT", "first deploy race baseline")

local first_target = root.combat_observer:accept_native_target(
    mock.objects.target,
    "otomo_controller.AttackForEnemy",
    first_context
)
assert_true(first_target.ok, "first hostile target accepted from dormant")
assert_equal(root.combat.state, "MOVE_OR_AIM", "first Zoe combat wake")
assert_equal(
    root.combat.selected_target_address,
    tostring(mock.target_address),
    "first Zoe target retained"
)

assert_true(
    root.observer:accept_lifecycle_context(first_context, false).ok,
    "first Zoe recall lifecycle"
)
assert_true(
    root.combat_observer.state:dormant("test_first_zoe_recalled").ok,
    "combat returns dormant after recall"
)

local first_generation = root.actor_generation
local second_actor = mock:replace_actor(9002)
local second_context = {
    controller = mock.objects.controller,
    holder = mock.objects.holder,
    trainer = mock.objects.trainer,
    zoe_actor = second_actor,
}
assert_true(
    root.observer:accept_lifecycle_context(second_context, true).ok,
    "second Zoe deploy lifecycle"
)
assert_equal(
    root.actor_generation,
    first_generation + 1,
    "second Zoe advances actor generation"
)
assert_equal(root.combat.state, "DORMANT", "second deploy race baseline")

local second_target = root.combat_observer:accept_native_target(
    mock.objects.target,
    "otomo_controller.AttackForEnemy",
    second_context
)
assert_true(second_target.ok, "second hostile target accepted from dormant")
assert_equal(root.combat.state, "MOVE_OR_AIM", "second Zoe combat wake")
assert_equal(
    root.combat.target_actor_generation,
    root.actor_generation,
    "target binds to the active second Zoe generation"
)

assert_true(root:teardown("redeploy_target_wake_test").ok, "teardown")
assert_equal(mock:count(mock.hooks), 1,
    "only the inert process-lifetime shot bridge remains")
assert_true(mock.hooks[Mock.SHOT_PATH] ~= nil, "inert shot bridge")
assert_equal(mock:count(mock.delayed), 0, "all timers removed")

io.write(
    "P2_REDEPLOY_TARGET_WAKE_TEST PASS dormant_target_wake=true ",
    "second_zoe_generation=true final_hooks=1_inert_shot_bridge final_timers=0\n"
)
