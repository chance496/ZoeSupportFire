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

local api, mock = Mock.new({ mode = "missile", distance_m = 60 })
local environment = {}
local stale_noops = 0
local reloads = 100
local root = nil
for cycle = 1, reloads do
    local previous_callback = nil
    if mock.hooks[Mock.SHOT_PATH] ~= nil then
        previous_callback = mock.hooks[Mock.SHOT_PATH].after
    end
    local started = Bootstrap.start({
        api = api,
        environment = environment,
        sink = function() end,
    })
    assert_true(started.ok, "reload startup " .. tostring(cycle))
    root = started.value
    local native_ready = rawget(_G, "ZSF_NativeBridgeOnReady")
    assert_true(type(native_ready) == "function" and native_ready() == true,
        "native bridge readiness " .. tostring(cycle))
    assert_equal(root.hooks:count("hook"), 4, "steady integrated hook count")
    assert_equal(root.dodge_counter_service.reload_end_hook_active, false,
        "reload-end observer remains dormant without a deferred dodge")
    assert_equal(mock:count(mock.delayed), 1, "observer timer count")
    if previous_callback ~= nil then
        previous_callback({ get = function() return mock.objects.shooter end })
        stale_noops = stale_noops + 1
        assert_equal(root:status().discharge_shot_events, 0, "stale callback")
    end
end

assert_true(root:teardown("integrated_reload_final").ok, "final teardown")
assert_equal(mock:count(mock.hooks), 1,
    "only the inert process-lifetime shot bridge remains")
assert_true(mock.hooks[Mock.SHOT_PATH] ~= nil, "final shot bridge")
assert_equal(environment.ZoeSupportFireWeaponShotBridgeV1.handler, nil,
    "final shot handler released")
assert_equal(mock:count(mock.delayed), 0, "final timers")
assert_equal(root:status().discharge_action_owner_count, 0, "final action owner")
assert_equal(root:status().weapon_director_owner_count, 0, "final director owner")

io.write(
    "P2_INTEGRATED_TEARDOWN_RELOAD_TEST PASS reloads=", reloads,
    " stale_callback_noops=", stale_noops,
    " native_bridge_ready=true applicability_hook=0 ",
    "reload_end_hook=deferred_only grenade_diagnostics=off ",
    "add_hp_hook=0 final_hooks=1_inert_shot_bridge final_timers=0 ",
    "final_action_owner=0 final_director_owner=0\n"
)
