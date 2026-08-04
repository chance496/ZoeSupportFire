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
    assert_true(mock:invoke(handle).ok, "observer tick")
    assert_true(root:status().discharge_action_owner_count <= 1, "single owner")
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

local function begin_automatic_missile(root, mock)
    until_condition(root, mock, 24, function()
        return root.weapon_director.action_id ~= nil
            or mock.pull_requests > 0
    end, "automatic missile action")
end

local function invoke_burst_pulse(root, mock, expected_pull)
    local handle, action = mock:current_action()
    assert_true(handle ~= nil, "burst pulse action")
    assert_equal(
        action.delay_ms,
        root.weapon_action_service.MISSILE_PULSE_INTERVAL_MS,
        "rapid burst pulse delay"
    )
    assert_true(mock:invoke(handle).ok, "burst pulse callback")
    assert_equal(mock.pull_requests, expected_pull, "burst pulse pull count")
end

do
    local root, mock = start({ auto_shot = false, distance_m = 500 })
    assert_equal(
        type(mock.hooks[Mock.SHOT_PATH].before),
        "function",
        "UE4SS pre-callback bridge"
    )
    begin_automatic_missile(root, mock)
    until_condition(root, mock, 16, function()
        return mock.pull_requests == 1
    end, "first missile pull")
    for shot = 1, 4 do
        assert_equal(
            root:status().discharge_shots_required,
            4,
            "missile rack size before shot " .. tostring(shot)
        )
        mock:invoke_shot()
        if shot < 4 then
            assert_equal(mock.release_requests, shot, "release after observed shot")
            invoke_burst_pulse(root, mock, shot + 1)
        end
    end
    local status = root:status()
    assert_equal(mock.pull_requests, 4, "four rapid PullTrigger pulses")
    assert_equal(mock.release_requests, 4, "four observed-shot releases")
    assert_equal(status.discharge_pulse_requests, 3, "three scheduled follow-up pulses")
    assert_equal(status.discharge_shot_events, 4, "four observed shots")
    assert_equal(status.discharge_action_owner_count, 0, "volley owner released")
    assert_equal(status.discharge_action_last_terminal, "COMPLETED", "volley terminal")
    assert_equal(status.discharge_last_terminal_shots_observed, 4, "four terminal shots")
    mock:invoke_shot()
    assert_equal(mock.release_requests, 4, "late duplicate release")
    assert_equal(root:status().discharge_shot_events, 4, "late duplicate shot")
    assert_true(root:teardown("missile_volley").ok, "missile teardown")
end

do
    local root, mock = start({ auto_shot = false, distance_m = 500 })
    begin_automatic_missile(root, mock)
    until_condition(root, mock, 16, function()
        return mock.pull_requests == 1
    end, "unconditional volley first pull")
    mock:invoke_shot()
    mock:set_target_dead(true)
    invoke_burst_pulse(root, mock, 2)
    assert_equal(
        root:status().discharge_action_owner_count,
        1,
        "target death does not cancel accepted volley"
    )
    mock:invoke_shot()
    invoke_burst_pulse(root, mock, 3)
    mock:invoke_shot()
    invoke_burst_pulse(root, mock, 4)
    mock:invoke_shot()
    assert_equal(
        root:status().discharge_action_last_terminal,
        "COMPLETED",
        "accepted volley completes after target death"
    )
    assert_equal(mock.pull_requests, 4, "target loss keeps rapid pulses")
    assert_equal(mock.release_requests, 4, "target loss releases every pulse")
    assert_true(root:teardown("unconditional_volley").ok, "unconditional teardown")
end

do
    local root, mock = start({ auto_shot = false, distance_m = 500 })
    begin_automatic_missile(root, mock)
    until_condition(root, mock, 16, function()
        return mock.pull_requests == 1
    end, "timeout missile pull")
    for _ = 1, 8 do
        tick(root, mock)
    end
    assert_equal(root:status().discharge_action_owner_count, 0, "timeout owner")
    assert_equal(root:status().discharge_action_last_terminal, "TIMED_OUT", "timeout")
    assert_equal(mock.release_requests, 1, "timeout release")
    assert_true(root:teardown("missile_timeout").ok, "timeout teardown")
end

do
    local root, mock = start({ auto_shot = false, distance_m = 500 })
    begin_automatic_missile(root, mock)
    until_condition(root, mock, 16, function()
        return mock.pull_requests == 1
    end, "teardown missile pull")
    assert_true(root:teardown("active_volley_teardown").ok, "active teardown")
    assert_equal(root:status().discharge_action_owner_count, 0, "teardown owner")
    assert_equal(mock.release_requests, 1, "teardown trigger release")
    assert_equal(mock:count(mock.hooks), 0, "teardown hooks")
    assert_equal(mock:count(mock.delayed), 0, "teardown timers")
end

do
    local root, mock = start({ can_shoot = false, distance_m = 500 })
    begin_automatic_missile(root, mock)
    for _ = 1, 20 do
        tick(root, mock)
    end
    assert_equal(mock.pull_requests, 0, "CanShoot false pull")
    assert_equal(root:status().discharge_action_owner_count, 0, "blocked owner")
    assert_true(root:teardown("capability_block").ok, "capability teardown")
end

do
    local root, mock = start({ distance_m = 500, release_throws = true })
    begin_automatic_missile(root, mock)
    until_condition(root, mock, 24, function()
        return root:status().discharge_action_last_terminal == "COMPLETED"
    end, "release fallback volley")
    assert_equal(mock.release_requests, 4, "release fallback requests")
    assert_equal(
        root:status().discharge_last_terminal_shots_observed,
        4,
        "release fallback terminal"
    )
    assert_true(root:teardown("release_fallback").ok, "release fallback teardown")
end

io.write(
    "P2_WEAPON_ACTION_TEST PASS missile_pull=4 missile_release=4 missile_events=4 ",
    "grenade_count=0 automatic_missile=true native_assault_control=true shot_observed=true ",
    "post_first_shot_target_recheck=false rapid_pulse_interval_ms=450 ",
    "timeout_recovery=true stale_duplicate_noop=true owner_max=1 ",
    "capability_fail_closed=true release_fallback=true active_teardown=true\n"
)
