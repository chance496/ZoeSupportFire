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

local function start(options)
    local settings = options or {}
    settings.combat = settings.combat or {
        candidate_sources = { zoe_native_action = true },
        target_present = false,
    }
    local api, mock = Mock.new(settings)
    local started = Bootstrap.start({
        api = api,
        environment = {},
        sink = function() end,
    })
    assert_true(started.ok, "integrated startup")
    return started.value, mock
end

local function tick(root, mock)
    local handle = mock:current_action()
    assert_true(handle ~= nil, "observer action")
    assert_true(mock:invoke(handle).ok, "observer tick")
    assert_true(root:status().discharge_action_owner_count <= 1,
        "single action owner")
end

local function until_condition(root, mock, maximum, predicate, label)
    for _ = 1, maximum do
        tick(root, mock)
        if predicate() then
            return
        end
    end
    error(label or "condition was not observed")
end

local function activate_target(root, mock)
    for _ = 1, 5 do
        tick(root, mock)
    end
    mock:set_target_present(true)
end

do
    local root, mock = start({
        auto_shots_per_pull = 4,
        distance_m = 500,
    })
    activate_target(root, mock)
    until_condition(root, mock, 40, function()
        return root:status().discharge_action_last_terminal == "COMPLETED"
    end, "four-round full-trigger discharge")
    local status = root:status()
    assert_equal(status.discharge_last_terminal_shots_observed, 4,
        "all four loaded rounds are observed")
    assert_equal(mock.pull_requests, 1,
        "the trigger is pulled exactly once")
    assert_equal(mock.release_requests, 1,
        "the trigger is released only after the magazine is empty")
    assert_equal(mock.weapon_reload_requests, 0,
        "no reload occurs during the full-trigger discharge")
    assert_equal(status.discharge_can_shoot_ready_observations, 1,
        "CanShoot is required only before the initial trigger pull")
    assert_equal(status.discharge_fire_animation_completions, 1,
        "the final firing animation is observed before release")
    assert_true(root:teardown("full_trigger_complete").ok,
        "full-trigger teardown")
end

do
    local root, mock = start({ auto_shot = false, distance_m = 500 })
    activate_target(root, mock)
    until_condition(root, mock, 30, function()
        return mock.pull_requests == 1
    end, "initial full-trigger pull")
    local launcher = mock.shooter_weapon
    assert_equal(launcher:GetRemainBulletCount(), 4,
        "the custom launcher begins with four rounds")
    for expected_remaining = 3, 1, -1 do
        mock:invoke_shot()
        assert_equal(launcher:GetRemainBulletCount(), expected_remaining,
            "each observed shot consumes one round")
        assert_equal(mock.pull_requests, 1,
            "the held trigger is not pulled again")
        assert_equal(mock.release_requests, 0,
            "the trigger stays held while rounds remain")
    end
    mock:invoke_shot()
    assert_equal(launcher:GetRemainBulletCount(), 0,
        "the fourth shot empties the magazine")
    until_condition(root, mock, 20, function()
        return root:status().discharge_action_last_terminal == "COMPLETED"
    end, "empty-magazine completion")
    assert_equal(mock.pull_requests, 1, "one full-trigger pull")
    assert_equal(mock.release_requests, 1,
        "one release after the empty-magazine observation")
    assert_equal(mock.weapon_reload_requests, 0,
        "manual shot observation never requests a reload")
    assert_true(root:teardown("manual_full_trigger").ok,
        "manual full-trigger teardown")
end

do
    local root, mock = start({ auto_shot = false, distance_m = 500 })
    activate_target(root, mock)
    until_condition(root, mock, 30, function()
        return mock.pull_requests == 1
    end, "held trigger timeout setup")
    mock:invoke_shot()
    until_condition(root, mock, 30, function()
        return root:status().discharge_action_last_terminal == "TIMED_OUT"
    end, "missing continuation shot timeout")
    assert_equal(mock.weapon_reload_requests, 0,
        "a stalled full trigger never starts a reload")
    assert_true(mock.release_requests >= 1,
        "a stalled full trigger is released on timeout")
    assert_true(root:teardown("full_trigger_timeout").ok,
        "timeout teardown")
end

io.write(
    "P2_WEAPON_ACTION_TEST PASS magazine_rounds=4 full_trigger_pulls=1 ",
    "release_after_empty=1 reload_requests=0 completion_rule=remaining_zero\n"
)
