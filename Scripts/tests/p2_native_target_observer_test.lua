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
        candidate_sources = {},
        target_present = false,
    },
    distance_m = 500,
})
local started = Bootstrap.start({
    api = api,
    clock = function()
        return now
    end,
    environment = {},
    sink = function() end,
})
assert_true(started.ok, "native target startup")
local root = started.value

local function tick()
    local handle = mock:current_action()
    assert_true(handle ~= nil, "pending action")
    assert_true(mock:invoke(handle).ok, "pending action callback")
end

for _ = 1, 6 do
    tick()
    if root.zoe.state == "PARTY_ZOE_DEPLOYED" then
        break
    end
end
assert_equal(root.zoe.state, "PARTY_ZOE_DEPLOYED", "Zoe deployed")
for _, boundary in ipairs(Mock.BOUNDARIES) do
    assert_true(
        mock.hooks[boundary.path] ~= nil,
        "native target hook registered: " .. boundary.route
    )
end

mock:invoke_native_target(
    "otomo_default.FindTrainerBattleEnemy",
    mock.objects.foreign_target_action
)
assert_equal(
    root.combat.selected_target_address,
    nil,
    "non-Zoe native action ignored"
)
mock:invoke_native_target(
    "otomo_controller.AttackForEnemy",
    mock.objects.active_party_controller
)
assert_equal(
    root.combat.selected_target_address,
    nil,
    "non-Zoe native controller ignored"
)

mock.target_friend = true
mock.target_enemy = false
mock:invoke_native_target("npc_otomo.FindTrainerKillEnemy")
assert_equal(root.combat.selected_target_address, nil, "friendly target rejected")

mock.target_friend = false
mock.target_enemy = true
mock:set_weapon_busy(true, false)
mock:invoke_native_target("otomo_controller.AttackForEnemy")
assert_equal(
    root.combat.selected_target_route,
    "otomo_controller.AttackForEnemy",
    "native target route selected"
)
assert_equal(
    root.combat.selected_target_address,
    tostring(mock.target_address),
    "native hostile target selected"
)
assert_equal(
    mock.release_requests,
    1,
    "opening native assault trigger preempted"
)
assert_equal(
    mock.generated_weapon_types[1],
    14,
    "missile swap begins in attack-command handoff"
)

tick()
local first_shot_released_target = false
for _ = 1, 30 do
    tick()
    if root:status().discharge_shots_observed >= 1
        and first_shot_released_target ~= true
    then
        assert_equal(
            root.combat.selected_target_object,
            nil,
            "first missile releases selected target UObject"
        )
        assert_equal(
            root.combat_observer.native_candidate,
            nil,
            "first missile releases native hook target evidence"
        )
        first_shot_released_target = true
    end
    if root:status().discharge_action_last_terminal == "COMPLETED" then
        break
    end
end
assert_equal(mock.generated_weapon_types[1], 14, "missile is first weapon")
assert_equal(mock.pull_requests, 4, "four missile trigger pulses")
assert_equal(
    root:status().discharge_last_terminal_shots_observed,
    4,
    "four missiles observed"
)
assert_equal(
    root:status().weapon_director_missile_cooldown_seconds,
    10,
    "ten second missile cooldown"
)
assert_true(first_shot_released_target, "first shot target release observed")
mock:set_target_dead(true)
tick()
assert_equal(
    root.combat.selected_target_address,
    nil,
    "dead native target cleared"
)
assert_equal(
    root.combat.selected_target_object,
    nil,
    "dead native target UObject released"
)
assert_equal(
    root.combat_observer.native_candidate,
    nil,
    "native hook candidate does not survive the failed verdict"
)
mock.objects.target.valid = false
tick()
assert_equal(
    root.combat_observer.native_candidate,
    nil,
    "later ticks do not retain the stale target UObject"
)

assert_true(root:teardown("native_target_test").ok, "teardown")
assert_equal(mock:count(mock.hooks), 0, "all hooks removed")
assert_equal(mock:count(mock.delayed), 0, "all delayed actions removed")

local lazy_api, lazy_mock = Mock.new({
    native_target_boundary_loaded = false,
})
local lazy_started = Bootstrap.start({
    api = lazy_api,
    environment = {},
    sink = function() end,
})
assert_true(lazy_started.ok, "lazy boundary startup")
for _, boundary in ipairs(Mock.BOUNDARIES) do
    assert_equal(
        lazy_mock.hooks[boundary.path],
        nil,
        "boundary initially absent: " .. boundary.route
    )
end
lazy_mock.native_target_boundary_loaded = true
local lazy_handle = lazy_mock:current_action()
assert_true(lazy_handle ~= nil, "lazy observer action")
assert_true(lazy_mock:invoke(lazy_handle).ok, "lazy observer tick")
for _, boundary in ipairs(Mock.BOUNDARIES) do
    assert_true(
        lazy_mock.hooks[boundary.path] ~= nil,
        "boundary registered later: " .. boundary.route
    )
end
assert_true(lazy_started.value:teardown("lazy_boundary_test").ok,
    "lazy teardown")
assert_equal(lazy_mock:count(lazy_mock.hooks), 0, "lazy hooks removed")
assert_equal(lazy_mock:count(lazy_mock.delayed), 0, "lazy timers removed")

io.write(
    "P2_NATIVE_TARGET_OBSERVER_TEST PASS action_owner_filter=true ",
    "controller_owner_filter=true friendly_filter=true boundaries=3 ",
    "opening_assault_preempted=true direct_handoff=true missile_first=true ",
    "missile_volley=4 missile_cooldown=10 ",
    "assault_and_missile_only=true first_shot_target_released=true ",
    "lazy_registration=true ",
    "final_hooks=0 final_timers=0\n"
)
