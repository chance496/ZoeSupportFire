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
        clock = settings.clock,
        environment = {},
        performance_metrics_enabled = true,
        sink = function() end,
    })
    assert_true(started.ok, "integrated startup")
    return started.value, mock
end

local function tick(root, mock)
    local handle = mock:find_delayed_by_delay(500)
        or mock:current_action()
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
    mock:invoke_native_target("otomo_controller.AttackForEnemy")
end

do
    local now = 1000
    local root, mock = start({
        clock = function()
            return now
        end,
        distance_m = 500,
        weapon = {
            missile_auto_shot = true,
        },
    })
    activate_target(root, mock)
    now = now + 15
    until_condition(root, mock, 40, function()
        return #mock.generated_weapon_types == 2
            and mock.generated_weapon_types[2] == 3
            and root:status().weapon_director_state == "EVALUATING"
    end, "four-actual-shot launcher discharge")
    local status = root:status()
    assert_equal(status.weapon_director_native_missile_shots_fired, 4,
        "all four actual shooter-boundary shots are observed")
    assert_equal(mock.missile_pull_requests, 1,
        "the launcher receives one bounded Blueprint burst trigger")
    assert_equal(mock.missile_actual_shots, 4,
        "each pulse reaches the native actual-shot boundary")
    assert_equal(mock.pull_requests, 0,
        "the generic held-trigger action no longer owns the salvo")
    assert_equal(mock.release_requests, 1,
        "the completed Blueprint burst releases one trigger edge")
    assert_equal(mock.weapon_reload_requests, 0,
        "no reload occurs during the four-shot salvo")
    assert_equal(status.discharge_action_owner_count, 0,
        "the legacy weapon action remains a hook observer only")
    assert_equal(status.discharge_shot_hook_entries, 4,
        "the four missile boundaries enter the global hook")
    assert_equal(status.discharge_shot_observer_dispatches, 4,
        "only the active missile observer receives those boundaries")

    mock:invoke_hook(
        "/Script/Pal.PalShooterComponent:OnShootBullet",
        "after",
        { address = 999999, valid = true }
    )
    status = root:status()
    assert_equal(status.discharge_shot_hook_entries, 5,
        "an unrelated world shot still reaches the inert native boundary")
    assert_equal(status.discharge_shot_hot_path_skips, 1,
        "an unrelated world shot exits before UObject processing")
    assert_equal(status.discharge_shot_observer_dispatches, 4,
        "an unrelated world shot dispatches no Lua observer")
    assert_true(root:teardown("actual_shot_boundary_complete").ok,
        "actual-shot boundary teardown")
end

io.write(
    "P2_WEAPON_ACTION_TEST PASS actual_shot_boundary=4 ",
    "launcher_triggers=1 generic_owner=0 reload_requests=0\n"
)
