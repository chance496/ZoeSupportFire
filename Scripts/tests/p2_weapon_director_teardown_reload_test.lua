package.path = "./Scripts/?.lua;./Scripts/?/init.lua;" .. package.path

local Bootstrap = require("zsf.bootstrap")
local Runtime = require("zsf.runtime")
local RuntimeMock = require("tests.mocks.weapon_director_runtime_mock")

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

local function count(value)
    local total = 0
    for _ in pairs(value) do
        total = total + 1
    end
    return total
end

local function start(api, environment)
    local result = Bootstrap.start({
        api = api,
        environment = environment,
        sink = function()
        end,
        weapon_director_enabled = true,
        weapon_preparation_enabled = true,
    })
    assert_true(result.ok, "startup")
    return result.value
end

for iteration = 1, 100 do
    local api, mock = RuntimeMock.new({ distance_m = 20 })
    local environment = {}
    local root = start(api, environment)
    local handle, action = mock:current_action()
    assert_true(handle ~= nil and action ~= nil, "initial action")
    local stale_callback = action.callback
    local old_observer = root.observer

    local reloaded = start(api, environment)
    assert_true(reloaded.runtime_generation > 1, "runtime generation")
    assert_equal(root.active, false, "old runtime active")
    stale_callback()
    assert_equal(old_observer.scan_count, 0, "stale callback work")
    assert_equal(reloaded.weapon_director.owner_count, 0, "reload owner")
    assert_equal(
        reloaded.weapon_director.action_id,
        nil,
        "reload director action"
    )

    local first = reloaded:teardown("p2_cycle")
    local second = reloaded:teardown("p2_idempotent")
    assert_true(first.ok, "first teardown " .. iteration)
    assert_true(second.ok, "second teardown " .. iteration)
    assert_equal(reloaded.actions:count(), 0, "action registry " .. iteration)
    assert_equal(reloaded.hooks:count(), 0, "hook registry " .. iteration)
    assert_equal(count(mock.delayed), 0, "delayed " .. iteration)
    assert_equal(count(mock.commands), 0, "commands " .. iteration)
    assert_equal(count(mock.hooks), 0, "hooks " .. iteration)
    assert_equal(reloaded.weapon_director.owner_count, 0, "owner " .. iteration)
    assert_equal(reloaded.weapon_director.action_id, nil, "action " .. iteration)
    assert_equal(
        environment[Runtime.ROOT_NAME],
        reloaded,
        "runtime root " .. iteration
    )
end

io.write(
    "P2_WEAPON_DIRECTOR_TEARDOWN_RELOAD_TEST PASS ",
    "cycles=100 reloads=100 stale_callback_noops=100 ",
    "final_hooks=0 final_timers=0 final_pending=0 ",
    "final_active_actions=0 final_director_owners=0\n"
)
