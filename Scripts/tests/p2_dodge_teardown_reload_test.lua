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

local function bind_enemy_target(root, mock)
    local target = mock.objects.target
    root.combat.target_verdict = "ALLOW"
    root.combat.selected_target_object = target
    root.combat.selected_target_address = tostring(target:GetAddress())
    root.combat.target_runtime_generation = root.runtime_generation
    root.combat.target_actor_generation = root.actor_generation
end

local cycles = 100
local api, mock = Mock.new({ mode = "shotgun", distance_m = 29 })
local environment = {}
local root = nil
local stale_callback_noops = 0

for cycle = 1, cycles do
    local started = Bootstrap.start({
        api = api,
        dodge_random = function() return 0.1 end,
        environment = environment,
        sink = function() end,
    })
    assert_true(started.ok, "reload startup " .. tostring(cycle))
    root = started.value
    for _ = 1, 3 do
        local handle = mock:current_action()
        assert_true(handle ~= nil, "observer action " .. tostring(cycle))
        assert_true(mock:invoke(handle).ok, "observer tick " .. tostring(cycle))
        if root.zoe.deployment_active == true then
            break
        end
    end
    local observed = mock:invoke_damage()
    assert_equal(observed.Value, -240000,
        "probe preserves AddHP delta " .. tostring(cycle))
    assert_equal(root:status().damage_process_probe_exact_zoe, 1,
        "probe exact Zoe count " .. tostring(cycle))
    assert_equal(root:status().dodge_counter_owner_count, 0,
        "probe owner remains free " .. tostring(cycle))
    bind_enemy_target(root, mock)
    local delta = mock:invoke_damage()
    assert_equal(delta.Value, 0, "dodge damage " .. tostring(cycle))
    assert_equal(root:status().dodge_counter_owner_count, 1, "owner active")
    local _, action = mock:find_delayed_by_delay(50)
    assert_true(action ~= nil, "roll observer " .. tostring(cycle))
    local stale = action.callback
    if cycle < cycles then
        local next_started = Bootstrap.start({
            api = api,
            dodge_random = function() return 0.1 end,
            environment = environment,
            sink = function() end,
        })
        assert_true(next_started.ok, "replacement startup " .. tostring(cycle))
        root = next_started.value
        local stale_result = stale()
        assert_true(stale_result.ok, "stale callback result")
        assert_equal(stale_result.value, false, "stale callback noop")
        stale_callback_noops = stale_callback_noops + 1
        assert_true(root:teardown("replacement_cycle").ok, "replacement teardown")
    end
end

assert_true(root:teardown("dodge_reload_final").ok, "final teardown")
assert_true(root:teardown("dodge_reload_idempotent").ok, "idempotent teardown")
assert_equal(mock:count(mock.hooks), 0, "final hooks")
assert_equal(mock:count(mock.delayed), 0, "final timers")
assert_equal(root:status().dodge_counter_owner_count, 0, "final owner")
assert_equal(stale_callback_noops, cycles - 1, "stale callback count")

io.write(
    "P2_DODGE_TEARDOWN_RELOAD_TEST PASS cycles=", tostring(cycles),
    " stale_callback_noops=", tostring(stale_callback_noops),
    " add_hp_hook=1 final_hooks=0 final_timers=0 final_owner=0\n"
)
