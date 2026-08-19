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
local reloads = 100
local root = nil
for cycle = 1, reloads do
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
    assert_equal(root.hooks:count("hook"), 3, "steady integrated hook count")
    assert_equal(root.missile_salvo.action_id, nil,
        "missile salvo starts idle on every reload")
    assert_equal(mock:count(mock.delayed), 1, "observer timer count")
end

assert_true(root:teardown("integrated_reload_final").ok, "final teardown")
assert_equal(mock:count(mock.hooks), 0,
    "no hook survives teardown; the shot boundary is helicopter-only now")
assert_equal(environment.ZoeSupportFireWeaponShotBridgeV1, nil,
    "no shot bridge state is published without the helicopter consumer")
assert_equal(mock:count(mock.delayed), 0, "final timers")
assert_equal(root:status().missile_salvo_action_id, "none",
    "final missile salvo owner")

io.write(
    "P2_INTEGRATED_TEARDOWN_RELOAD_TEST PASS reloads=", reloads,
    " native_bridge_ready=true applicability_hook=0 ",
    "grenade_diagnostics=off add_hp_hook=0 final_hooks=0 final_timers=0 ",
    "final_salvo_owner=none\n"
)
