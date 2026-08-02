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

local function start(options)
    local api, mock = Mock.new(options)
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
    local result = mock:invoke(handle)
    assert_true(result.ok, "observer tick")
end

local function until_pull(root, mock, maximum)
    for _ = 1, maximum do
        tick(root, mock)
        if mock.pull_requests > 0 then
            return
        end
    end
    error("discharge was not requested")
end

do
    local root, mock = start({ mode = "shotgun", distance_m = 8 })
    assert_equal(
        type(mock.hooks[Mock.SHOT_PATH].before),
        "function",
        "UE4SS pre-callback bridge"
    )
    until_pull(root, mock, 12)
    local status = root:status()
    assert_equal(mock.pull_requests, 1, "single PullTrigger")
    assert_equal(mock.release_requests, 1, "single ReleaseTrigger")
    assert_equal(status.discharge_shot_events, 1, "shot boundary")
    assert_equal(status.discharge_action_owner_count, 0, "direct owner released")
    assert_equal(status.discharge_action_last_terminal, "COMPLETED", "terminal")
    mock:invoke_shot()
    assert_equal(mock.release_requests, 1, "late duplicate release")
    assert_equal(root:status().discharge_shot_events, 1, "late duplicate shot")
    assert_true(root:teardown("shotgun_complete").ok, "shotgun teardown")
end

do
    local root, mock = start({
        mode = "sniper",
        distance_m = 35,
        auto_shot = false,
    })
    until_pull(root, mock, 12)
    assert_equal(root:status().discharge_action_owner_count, 1, "pending owner")
    for _ = 1, 8 do
        tick(root, mock)
    end
    assert_equal(root:status().discharge_action_owner_count, 0, "timeout owner")
    assert_equal(root:status().discharge_action_last_terminal, "TIMED_OUT", "timeout")
    assert_equal(mock.release_requests, 1, "timeout release")
    assert_true(root:teardown("sniper_timeout").ok, "timeout teardown")
end

do
    local root, mock = start({
        mode = "shotgun",
        distance_m = 8,
        can_shoot = false,
    })
    for _ = 1, 12 do
        tick(root, mock)
    end
    assert_equal(mock.pull_requests, 0, "CanShoot false pull")
    assert_equal(root:status().discharge_action_owner_count, 0, "blocked owner")
    assert_true(root:teardown("capability_block").ok, "capability teardown")
end

do
    local root, mock = start({
        mode = "shotgun",
        distance_m = 8,
        release_throws = true,
    })
    until_pull(root, mock, 12)
    assert_equal(mock.release_requests, 1, "release recovery request")
    assert_equal(
        root:status().discharge_action_last_terminal,
        "COMPLETED",
        "release recovery terminal"
    )
    assert_true(root:teardown("release_recovery").ok, "release recovery teardown")
end

io.write(
    "P2_WEAPON_ACTION_TEST PASS pull_once=true release_once=true ",
    "shot_observed=true timeout_recovery=true stale_duplicate_noop=true ",
    "owner_max=1 capability_fail_closed=true release_fallback=true ",
    "ue4ss_pre_callback_bridge=true\n"
)
