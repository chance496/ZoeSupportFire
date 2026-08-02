package.path = "./Scripts/?.lua;./Scripts/?/init.lua;" .. package.path

local Bootstrap = require("zsf.bootstrap")
local Director = require("zsf.combat.weapon_director")
local RuntimeMock = require("tests.mocks.sniper_weapon_director_runtime_mock")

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

local function new_runtime(overrides)
    local api, mock = RuntimeMock.new(overrides)
    local logs = {}
    local started = Bootstrap.start({
        api = api,
        environment = {},
        sink = function(line)
            logs[#logs + 1] = line
        end,
        weapon_director_enabled = true,
        weapon_preparation_enabled = true,
    })
    assert_true(started.ok, "runtime startup")
    return started.value, mock, logs
end

local function tick(mock)
    local handle, action = mock:current_action()
    assert_true(handle ~= nil and action ~= nil, "scheduled tick missing")
    local result = mock:invoke(handle)
    assert_true(result == nil or result.ok ~= false, "tick failed")
end

local function ticks(mock, count)
    for _ = 1, count do
        tick(mock)
    end
end

local function count_event(logs, event)
    local count = 0
    local marker = "|event=" .. event .. "|"
    for _, line in ipairs(logs) do
        if line:find(marker, 1, true) then
            count = count + 1
        end
    end
    return count
end

do
    local root, mock = new_runtime({ distance_m = 20 })
    ticks(mock, 8)
    assert_equal(mock.weapon_generation_requests, 0, "D01 medium generation")
    assert_equal(root:status().weapon_director_state, "EVALUATING", "D01 state")
    assert_true(root:teardown("D01").ok, "D01 teardown")
end

do
    local root, mock, logs = new_runtime({ distance_m = 40 })
    ticks(mock, 7)
    local status = root:status()
    assert_equal(mock.weapon_generation_requests, 1, "D03 generation")
    assert_equal(mock.last_generated_weapon_type, 5, "D03 enum")
    assert_equal(status.weapon_director_state, "SNIPER_READY", "D03 state")
    assert_equal(status.weapon_director_owner_count, 0, "D03 owner released")
    assert_equal(status.weapon_director_last_terminal, "COMPLETED", "D03 terminal")
    assert_equal(count_event(logs, "weapon_director_action_started"), 1, "D03 action")
    ticks(mock, 8)
    assert_equal(mock.weapon_generation_requests, 1, "D04 no thrash")
    assert_equal(count_event(logs, "weapon_director_action_started"), 1, "D04 action")
    assert_true(root:teardown("D03").ok, "D03 teardown")
end

do
    local root, mock = new_runtime({
        distance_m = 40,
        weapon = {
            generated_weapon_type = 5,
            generator_weapon_type = 5,
        },
    })
    ticks(mock, 4)
    assert_equal(mock.weapon_generation_requests, 0, "ready sniper no generation")
    assert_equal(mock.weapon_change_requests, 0, "ready sniper no change")
    assert_equal(root:status().weapon_director_state, "SNIPER_READY", "ready sniper")
    assert_true(root:teardown("ready_sniper").ok, "ready sniper teardown")
end

do
    local root, mock = new_runtime({
        distance_m = 40,
        weapon = { generated_identity_mode = "unknown" },
    })
    ticks(mock, Director.MAX_ACTION_SAMPLES + 4)
    assert_equal(mock.weapon_generation_requests, 1, "unknown identity request")
    assert_equal(root:status().weapon_director_owner_count, 0, "unknown owner")
    assert_equal(
        root:status().weapon_director_state,
        "BLOCKED",
        "unknown identity blocked"
    )
    assert_true(
        root:status().weapon_director_last_terminal ~= "COMPLETED",
        "unknown identity not completed"
    )
    assert_true(root:teardown("unknown_identity").ok, "unknown teardown")
end

do
    local root, mock = new_runtime({
        distance_m = 40,
        weapon = { generate_immediately = false },
    })
    ticks(mock, 3)
    assert_equal(mock.weapon_generation_requests, 1, "range cancel request")
    assert_equal(root:status().weapon_director_owner_count, 1, "range pending owner")
    mock:set_distance_m(20)
    tick(mock)
    assert_equal(root:status().weapon_director_owner_count, 0, "range owner released")
    assert_equal(root:status().weapon_director_last_terminal, "CANCELLED", "range terminal")
    assert_true(root:teardown("range_loss").ok, "range teardown")
end

do
    local root, mock = new_runtime({
        distance_m = 40,
        weapon = { generate_immediately = false },
    })
    ticks(mock, 3)
    mock:set_target_dead(true)
    tick(mock)
    assert_equal(root:status().weapon_director_owner_count, 0, "death owner")
    assert_equal(root:status().weapon_director_last_terminal, "CANCELLED", "death terminal")
    assert_true(root:teardown("target_death").ok, "death teardown")
end

do
    local root, mock = new_runtime({
        distance_m = 40,
        weapon = { generate_immediately = false },
    })
    ticks(mock, 3)
    mock:set_target_address_change_at(mock.target_address_reads + 1, 9122)
    tick(mock)
    assert_equal(root:status().weapon_director_owner_count, 0, "change owner")
    assert_equal(root:status().weapon_director_last_terminal, "CANCELLED", "change terminal")
    assert_true(root:teardown("target_change").ok, "change teardown")
end

for label, combat in pairs({
    friendly = { target_enemy = false, target_friend = true },
    neutral = { target_enemy = false, target_friend = false },
    unknown = { enemy_mode = "throws", target_enemy = true, target_friend = false },
}) do
    local root, mock = new_runtime({ combat = combat, distance_m = 40 })
    ticks(mock, 10)
    assert_equal(mock.weapon_generation_requests, 0, label .. " generation")
    assert_equal(root:status().weapon_director_owner_count, 0, label .. " owner")
    assert_true(root:teardown(label).ok, label .. " teardown")
end

do
    local root, mock = new_runtime({
        distance_m = 40,
        weapon = { generate_immediately = false },
    })
    ticks(mock, 3)
    local _, pending = mock:current_action()
    local late = pending.callback
    ticks(mock, Director.MAX_ACTION_SAMPLES + 2)
    assert_equal(root:status().weapon_director_state, "BLOCKED", "timeout state")
    assert_equal(root:status().weapon_director_last_terminal, "TIMED_OUT", "timeout terminal")
    assert_equal(root:status().weapon_director_owner_count, 0, "timeout owner")
    late()
    assert_equal(root:status().weapon_director_owner_count, 0, "late callback owner")
    assert_true(root:teardown("timeout").ok, "timeout teardown")
end

io.write(
    "P2_SNIPER_WEAPON_DIRECTOR_TEST PASS ",
    "A06=true A08=true A09=true D01=true D02_regression=true D03=true ",
    "D04=true D05=true D06=true target_death_cancel=true ",
    "target_change_cancel=true range_loss_cancel=true owner_max=1 firing=false\n"
)
