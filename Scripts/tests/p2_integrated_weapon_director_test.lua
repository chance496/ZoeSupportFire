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

local function count_value(values, expected)
    local count = 0
    for _, value in ipairs(values) do
        if value == expected then
            count = count + 1
        end
    end
    return count
end

local function start(options)
    local now = 1000
    local api, mock = Mock.new(options)
    local started = Bootstrap.start({
        api = api,
        clock = function()
            return now
        end,
        environment = {},
        sink = function() end,
    })
    assert_true(started.ok, "integrated startup")
    return started.value, mock, function(seconds)
        now = now + seconds
    end
end

local function tick(root, mock)
    local handle = mock:current_action()
    assert_true(handle ~= nil, "observer action")
    assert_true(mock:invoke(handle).ok, "observer tick")
    assert_true(root:status().weapon_director_owner_count <= 1, "director owner")
    assert_true(root:status().discharge_action_owner_count <= 1, "action owner")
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
    local root, mock, advance = start({ distance_m = 500 })
    until_condition(root, mock, 24, function()
        return root:status().discharge_action_last_terminal == "COMPLETED"
            and root:status().discharge_last_terminal_shots_observed == 4
    end, "combat-opening four-missile discharge")
    assert_equal(mock.generated_weapon_types[1], 14, "missile is first generated weapon")
    assert_equal(count_value(mock.generated_weapon_types, 1), 0, "no grenade generation")
    assert_equal(mock.last_generated_weapon_type, 14, "missile type")
    assert_true(
        mock.shooter_weapon:GetFullName():find(
            "BP_MultiGuidedMissileLauncher_NPC",
            1,
            true
        ) ~= nil,
        "exact multi-guided missile class"
    )
    assert_equal(mock.pull_requests, 4, "four rapid missile trigger pulses")
    assert_equal(mock.release_requests, 4, "four observed-shot releases")

    until_condition(root, mock, 18, function()
        return mock.last_generated_weapon_type == 3
    end, "native assault restore")
    local status = root:status()
    assert_equal(status.weapon_director_missile_cooldown_seconds, 10, "missile cooldown")
    assert_equal(status.weapon_director_grenade_cooldown_seconds, 0, "grenade disabled")
    local assault = mock.shooter_weapon
    assert_equal(assault.RecoilYawRange, 4.0, "assault yaw untouched")
    assert_equal(assault.RecoilPitchTotalMax, 8.0, "assault pitch untouched")
    assert_equal(assault.RecoilPowerRate, 1.0, "assault recoil untouched")
    assert_equal(assault.IsOverrideTargetRayCastMaxDegree, false, "assault aim untouched")

    advance(9)
    tick(root, mock)
    assert_equal(root:status().weapon_director_missile_cooldown_seconds, 1, "cooldown remaining")
    assert_equal(count_value(mock.generated_weapon_types, 14), 1, "no missile before expiry")
    advance(1)
    until_condition(root, mock, 24, function()
        return count_value(mock.generated_weapon_types, 14) == 2
    end, "cooldown-expiry automatic missile")
    assert_equal(count_value(mock.generated_weapon_types, 1), 0, "grenade remains removed")
    assert_true(root:teardown("automatic_director").ok, "director teardown")
end

do
    local root, mock = start({ auto_shot = false, distance_m = 500 })
    until_condition(root, mock, 8, function()
        return root.weapon_director.action_id ~= nil
    end, "missile action approved")
    mock:set_missile_projectile_path(false)
    until_condition(root, mock, 16, function()
        return mock.pull_requests == 1
    end, "approved action ignores later safety changes")
    for shot = 1, 4 do
        mock:invoke_shot()
        if shot < 4 then
            invoke_burst_pulse(root, mock, shot + 1)
        end
    end
    assert_equal(
        root:status().discharge_action_last_terminal,
        "COMPLETED",
        "approved action completes without safety recheck"
    )
    assert_equal(mock.release_requests, 4, "approved action pulse releases")
    assert_true(root:teardown("post_approval_safety_change").ok, "safety change teardown")
end

do
    local root, mock = start({
        distance_m = 500,
        tactical = { missile_projectile_path_clear = false },
    })
    until_condition(root, mock, 24, function()
        return root:status().discharge_action_last_terminal == "COMPLETED"
    end, "path evidence does not gate missile")
    assert_equal(mock.pull_requests, 4, "path evidence ignored")
    assert_equal(count_value(mock.generated_weapon_types, 14), 1, "missile generated")
    assert_equal(mock.explosive_trace_requests, 0, "explosive trace gate deleted")
    assert_equal(count_value(mock.generated_weapon_types, 1), 0, "fallback grenade absent")
    assert_true(root:teardown("supplemental_gate_absent").ok, "gate teardown")
end

do
    local root, mock = start({
        distance_m = 500,
        weapon = { generated_identity_mode = "missile_wrong_class" },
    })
    for _ = 1, 18 do
        tick(root, mock)
    end
    assert_equal(mock.pull_requests, 0, "wrong missile class never fires")
    assert_equal(
        root.weapon_director.blocked_reason,
        "GENERATED_WEAPON_WRONG_CLASS",
        "class failure"
    )
    assert_equal(root:status().weapon_director_state, "BLOCKED", "class block")
    assert_true(root:teardown("wrong_missile_class").ok, "class teardown")
end

io.write(
    "P2_INTEGRATED_WEAPON_DIRECTOR_TEST PASS automatic_missile=true first_attack=missile ",
    "missile_volley=4 missile_cooldown=10 grenade_generation=0 ",
    "native_assault_control=true assault_properties_untouched=true ",
    "multi_guided_class_verified=true explosive_safety_gates_deleted=true ",
    "post_approval_safety_recheck=false rapid_pulse_interval_ms=450 ",
    "wrong_class_blocked=true shotgun_generation=0 sniper_generation=0 owner_max=1\n"
)
