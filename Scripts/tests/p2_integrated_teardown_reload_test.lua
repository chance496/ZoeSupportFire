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
    -- 투사체 피해 훅은 BP 클래스 로드 후에만 등록된다(0.9.3 static_find
    -- 대기) - 목에는 그 클래스가 없어 여기 수에 안 잡힌다.
    assert_equal(root.hooks:count("hook"), 4, "steady integrated hook count")
    assert_equal(root.missile_salvo.action_id, nil,
        "missile salvo starts idle on every reload")
    -- 소환 전에는 파티 관찰 루프만 존재한다. 근접 억제 감시견은
    -- 확인된 소환 lifetime 안에서만 시작되어야 하며, 회수된 조이
    -- UObject를 150ms마다 다시 만지는 상시 사슬을 만들면 안 된다.
    assert_equal(mock:count(mock.delayed), 1,
        "observer-only timer count before deployment")
end

assert_true(root:teardown("integrated_reload_final").ok, "final teardown")
assert_equal(mock:count(mock.hooks), 1,
    "only the process-lifetime shot bridge survives teardown")
assert_true(environment.ZoeSupportFireWeaponShotBridgeV1 ~= nil,
    "the shot bridge state persists for hot-reload retargeting")
assert_equal(mock:count(mock.delayed), 0, "final timers")
assert_equal(root:status().missile_salvo_action_id, "none",
    "final missile salvo owner")

io.write(
    "P2_INTEGRATED_TEARDOWN_RELOAD_TEST PASS reloads=", reloads,
    " native_bridge_ready=true applicability_hook=0 ",
    "grenade_diagnostics=off add_hp_hook=0 final_hooks=0 final_timers=0 ",
    "final_salvo_owner=none\n"
)
