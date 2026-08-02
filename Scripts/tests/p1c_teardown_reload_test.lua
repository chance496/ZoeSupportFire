package.path = "./Scripts/?.lua;./Scripts/?/init.lua;" .. package.path

local Bootstrap = require("zsf.bootstrap")
local Runtime = require("zsf.runtime")
local RuntimeMock = require("tests.mocks.ue4ss_runtime_mock")

local function assert_equal(actual, expected, message)
    if actual ~= expected then
        error(
            (message or "values differ")
                .. ": expected=" .. tostring(expected)
                .. " actual=" .. tostring(actual)
        )
    end
end

local function assert_true(value, message)
    if value ~= true then
        error(message or "expected true")
    end
end

local function table_count(value)
    local count = 0
    for _ in pairs(value) do
        count = count + 1
    end
    return count
end

local function assert_no_audit_state(root, mock, label)
    local status = root:status()
    assert_equal(root.trigger_audit, nil, label .. " trigger_audit root field")
    assert_equal(root.fire_audit, nil, label .. " fire_audit root field")
    assert_equal(root.features.trigger_audit_enabled, nil, label .. " audit feature")
    assert_equal(status.trigger_audit_enabled, nil, label .. " audit status")
    assert_equal(status.fire_audit_state, nil, label .. " fire audit status")
    assert_equal(status.ownership_result, nil, label .. " ownership status")
    assert_equal(
        mock.hooks["/Script/Pal.PalShooterComponent:PullTrigger"],
        nil,
        label .. " pull-trigger hook"
    )
    assert_equal(
        mock.hooks["/Script/Pal.PalShooterComponent:ReleaseTrigger"],
        nil,
        label .. " release-trigger hook"
    )
    assert_equal(
        mock.hooks["/Script/Pal.PalShooterComponent:SetShootingHold"],
        nil,
        label .. " shooting-hold hook"
    )
    assert_equal(root.features.firing_enabled, false, label .. " firing owner")
    assert_equal(root.features.weapon_fire_enabled, false, label .. " weapon fire")
    assert_equal(root.features.movement_control_enabled, false, label .. " movement owner")
    assert_equal(root.features.weapon_control_enabled, false, label .. " weapon owner")
end

local final_hook_count = nil
local final_registration_count = nil

for iteration = 1, 100 do
    local environment = {}
    local api, mock = RuntimeMock.new()
    local started = Bootstrap.start({
        api = api,
        environment = environment,
        sink = function()
        end,
        weapon_preparation_enabled = false,
    })
    assert_true(started.ok, "startup failed at cycle " .. tostring(iteration))
    local root = started.value
    local label = "cycle " .. tostring(iteration)
    assert_no_audit_state(root, mock, label)
    assert_equal(mock.weapon_change_requests, 0, label .. " change request")
    assert_equal(mock.weapon_equip_requests, 0, label .. " equip request")
    assert_equal(mock.weapon_generation_requests, 0, label .. " generation request")

    local action_handle, action = mock:current_action()
    assert_true(action_handle ~= nil and action ~= nil, label .. " missing action")
    local stale_action_id = action.callback
    local cancel_result = root.actions:cancel("zoe_party_observer", "p1c_test")
    assert_true(cancel_result.ok, label .. " cancel failed")
    stale_action_id()
    assert_equal(root.observer.scan_count, 0, label .. " stale action performed work")
    assert_equal(table_count(mock.delayed), 0, label .. " stale action rescheduled")

    local reset_result = root:reset("p1c_actor_generation")
    assert_true(reset_result.ok, label .. " reset failed")
    action_handle, action = mock:current_action()
    assert_true(action_handle ~= nil and action ~= nil, label .. " reset action missing")
    local stale_actor_generation = action.callback
    root:advance_actor_generation()
    mock.delayed[action_handle] = nil
    stale_actor_generation()
    assert_equal(root.observer.scan_count, 0, label .. " stale actor performed work")
    assert_equal(table_count(mock.delayed), 0, label .. " stale actor rescheduled")

    reset_result = root:reset("p1c_runtime_generation")
    assert_true(reset_result.ok, label .. " reload reset failed")
    action_handle, action = mock:current_action()
    assert_true(action_handle ~= nil and action ~= nil, label .. " reload action missing")
    local stale_runtime_generation = action.callback
    local old_observer = root.observer
    local reloaded = Bootstrap.start({
        api = api,
        environment = environment,
        sink = function()
        end,
        weapon_preparation_enabled = false,
    })
    assert_true(reloaded.ok, label .. " reload failed")
    root = reloaded.value
    assert_true(root.runtime_generation > 1, label .. " generation did not advance")
    assert_no_audit_state(root, mock, label .. " reload")
    stale_runtime_generation()
    assert_equal(old_observer.scan_count, 0, label .. " stale runtime performed work")

    local current_hook_count = root.hooks:count("hook")
    local current_registration_count = root.hooks:count()
    if final_hook_count == nil then
        final_hook_count = current_hook_count
        final_registration_count = current_registration_count
    else
        assert_equal(current_hook_count, final_hook_count, label .. " hook count drift")
        assert_equal(
            current_registration_count,
            final_registration_count,
            label .. " registration count drift"
        )
    end

    local first_teardown = root:teardown("p1c_cycle_complete")
    local second_teardown = root:teardown("p1c_idempotence")
    assert_true(first_teardown.ok, label .. " teardown failed")
    assert_true(second_teardown.ok, label .. " idempotent teardown failed")
    assert_equal(root.actions:count(), 0, label .. " action registry leak")
    assert_equal(root.hooks:count(), 0, label .. " registration registry leak")
    assert_equal(table_count(mock.delayed), 0, label .. " delayed action leak")
    assert_equal(table_count(mock.commands), 0, label .. " command leak")
    assert_equal(table_count(mock.hooks), 0, label .. " hook leak")
    assert_equal(environment[Runtime.ROOT_NAME], root, label .. " runtime root changed")
end

io.write(
    "P1C_TEARDOWN_RELOAD_TEST PASS cycles=100 reloads=100 ",
    "stale_action_noops=100 stale_actor_noops=100 stale_runtime_noops=100 ",
    "final_hooks=0 final_timers=0 final_pending=0 audit_refs=0\n"
)
