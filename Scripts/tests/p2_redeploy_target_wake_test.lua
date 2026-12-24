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
root:advance_deployment_serial(true, "test_first_deploy")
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
root:advance_deployment_serial(false, "test_first_recall")
assert_true(
    root.combat_observer.state:dormant("test_first_zoe_recalled").ok,
    "combat returns dormant after recall"
)

-- Palworld may reuse the same Zoe address across recall/deploy. Actor
-- generation alone must not merge target evidence from the retired deployment.
local same_actor_generation = root.actor_generation
assert_true(
    root.observer:accept_lifecycle_context(first_context, true).ok,
    "same-address Zoe redeploy lifecycle"
)
root:advance_deployment_serial(true, "test_same_actor_redeploy")
assert_equal(root.actor_generation, same_actor_generation,
    "same-address redeploy keeps actor generation")
local merged_before_same_actor = root.combat.native_target_events_merged
local same_actor_target = root.combat_observer:accept_native_target(
    mock.objects.target,
    "otomo_controller.AttackForEnemy",
    first_context
)
assert_true(same_actor_target.ok,
    "same-address redeploy accepts fresh hostile evidence")
assert_equal(root.combat.native_target_events_merged,
    merged_before_same_actor,
    "retired deployment target evidence is never merged")
assert_equal(root.combat.target_deployment_serial, root.deployment_serial,
    "target binds to the current deployment serial")
assert_true(
    root.observer:accept_lifecycle_context(first_context, false).ok,
    "same-address Zoe second recall lifecycle"
)
root:advance_deployment_serial(false, "test_same_actor_second_recall")
assert_true(
    root.combat_observer.state:dormant("test_same_actor_recalled").ok,
    "same-address redeploy returns dormant after recall"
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
root:advance_deployment_serial(true, "test_second_actor_deploy")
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

-- Recall acceptance runs inside OnChangeOtomoActive's native pre-hook.  The
-- dispatcher already proved Zoe identity, so the observer must publish the
-- scalar boundary without probing or retaining the soon-to-be-destroyed actor.
local poison_reads = 0
local poison_actor = setmetatable({}, {
    __index = function(_, member)
        poison_reads = poison_reads + 1
        error("recall observer read poison actor: " .. tostring(member))
    end,
})
local generation_before_poison_recall = root.actor_generation
local poison_recall = root.observer:accept_lifecycle_context({
    zoe_actor = poison_actor,
}, false)
assert_true(poison_recall.ok,
    "recall accepts dispatcher-proven identity without UObject reflection")
assert_equal(poison_reads, 0,
    "recall observer never dereferences the retiring actor")
assert_equal(root.observation_context, nil,
    "recall observer never caches the retiring actor context")
assert_equal(root.actor_generation, generation_before_poison_recall,
    "recall does not need a native address probe to change actor generation")
root:advance_deployment_serial(false, "test_poison_actor_recall")

assert_true(root:teardown("redeploy_target_wake_test").ok, "teardown")
assert_equal(mock:count(mock.hooks), 1,
    "only the process-lifetime shot bridge survives teardown")
assert_equal(mock:count(mock.delayed), 0, "all timers removed")

io.write(
    "P2_REDEPLOY_TARGET_WAKE_TEST PASS dormant_target_wake=true ",
    "second_zoe_generation=true final_hooks=0 final_timers=0\n"
)
