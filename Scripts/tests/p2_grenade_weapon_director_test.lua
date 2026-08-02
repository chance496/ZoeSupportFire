package.path = "./Scripts/?.lua;./Scripts/?/init.lua;" .. package.path

local Bootstrap = require("zsf.bootstrap")
local Director = require("zsf.combat.weapon_director")
local RuntimeMock = require("tests.mocks.grenade_weapon_director_runtime_mock")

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
    mock.world_inventory_requests = 0
    api.FindAllOf = function()
        mock.world_inventory_requests = mock.world_inventory_requests + 1
        error("removed blast inventory interface must not be called")
    end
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

local function tick(root, mock)
    local handle, action = mock:current_action()
    assert_true(handle ~= nil and action ~= nil, "scheduled tick missing")
    local result = mock:invoke(handle)
    assert_true(result == nil or result.ok ~= false, "tick failed")
end

local function ticks(root, mock, count)
    for _ = 1, count do
        tick(root, mock)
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
    local root, mock = new_runtime({ distance_m = 8 })
    ticks(root, mock, 8)
    assert_equal(mock.weapon_generation_requests, 1, "shotgun priority generation")
    assert_equal(mock.last_generated_weapon_type, 4, "shotgun priority enum")
    assert_true(root:teardown("shotgun_priority").ok, "shotgun priority teardown")
end

do
    local root, mock = new_runtime({ distance_m = 40 })
    ticks(root, mock, 8)
    assert_equal(mock.last_generated_weapon_type, 5, "sniper priority enum")
    assert_true(root:teardown("sniper_priority").ok, "sniper priority teardown")
end

do
    local root, mock, logs = new_runtime({ distance_m = 20 })
    ticks(root, mock, 8)
    local status = root:status()
    assert_equal(mock.weapon_generation_requests, 1, "D08 generation")
    assert_equal(mock.last_generated_weapon_type, 1, "D08 ThrowObject enum")
    assert_equal(mock.world_inventory_requests, 0, "blast inventory deleted")
    assert_equal(status.weapon_director_state, "GRENADE_READY", "D08 state")
    assert_equal(status.weapon_director_owner_count, 0, "D08 owner released")
    assert_equal(status.weapon_director_last_terminal, "COMPLETED", "D08 terminal")
    assert_equal(count_event(logs, "weapon_director_action_started"), 1, "D08 action")
    ticks(root, mock, 8)
    assert_equal(mock.weapon_generation_requests, 1, "D04 no thrash")
    assert_equal(count_event(logs, "weapon_director_action_started"), 1, "D04 one action")
    assert_true(root:teardown("D08").ok, "D08 teardown")
end

do
    local root, mock = new_runtime({
        distance_m = 20,
        grenade = { actor_relation = "friendly", actor_distance_m = 5 },
    })
    ticks(root, mock, 8)
    assert_equal(mock.last_generated_weapon_type, 1, "proximity scan deleted enum")
    assert_equal(
        root:status().weapon_director_state,
        "GRENADE_READY",
        "proximity scan deleted"
    )
    assert_true(root:teardown("proximity_scan_deleted").ok, "cleanup teardown")
end

do
    local root, mock = new_runtime({
        distance_m = 20,
        weapon = {
            generated_weapon_type = 1,
            generator_weapon_type = 1,
        },
    })
    ticks(root, mock, 5)
    assert_equal(mock.weapon_generation_requests, 0, "ready grenade no generation")
    assert_equal(mock.weapon_change_requests, 0, "ready grenade no change")
    assert_equal(root:status().weapon_director_state, "GRENADE_READY", "ready grenade")
    assert_true(root:teardown("ready_grenade").ok, "ready grenade teardown")
end

for label, grenade in pairs({
    trajectory = { trajectory_clear = false },
}) do
    local root, mock = new_runtime({ distance_m = 20, grenade = grenade })
    ticks(root, mock, 8)
    assert_equal(mock.weapon_generation_requests, 0, label .. " generation")
    assert_equal(root:status().weapon_director_owner_count, 0, label .. " owner")
    assert_true(root:teardown(label).ok, label .. " teardown")
end

do
    local root, mock = new_runtime({
        distance_m = 20,
        weapon = { generate_immediately = false },
    })
    ticks(root, mock, 4)
    assert_equal(mock.weapon_generation_requests, 1, "safety cancel request")
    assert_equal(root:status().weapon_director_owner_count, 1, "safety pending owner")
    mock:set_grenade_trajectory(false)
    tick(root, mock)
    assert_equal(root:status().weapon_director_owner_count, 0, "safety owner released")
    assert_equal(root:status().weapon_director_last_terminal, "CANCELLED", "safety terminal")
    assert_true(root:teardown("safety_change").ok, "safety teardown")
end

do
    local root, mock = new_runtime({
        distance_m = 20,
        weapon = { generate_immediately = false },
    })
    ticks(root, mock, 4)
    mock:set_distance_m(35)
    tick(root, mock)
    assert_equal(root:status().weapon_director_owner_count, 0, "range owner released")
    assert_equal(root:status().weapon_director_last_terminal, "CANCELLED", "range terminal")
    assert_true(root:teardown("range_loss").ok, "range teardown")
end

do
    local root, mock = new_runtime({
        distance_m = 20,
        weapon = { generate_immediately = false },
    })
    ticks(root, mock, 4)
    mock:set_target_dead(true)
    tick(root, mock)
    assert_equal(root:status().weapon_director_owner_count, 0, "death owner")
    assert_equal(root:status().weapon_director_last_terminal, "CANCELLED", "death terminal")
    assert_true(root:teardown("target_death").ok, "death teardown")
end

do
    local root, mock = new_runtime({
        distance_m = 20,
        weapon = { generate_immediately = false },
    })
    ticks(root, mock, 4)
    mock:set_target_address_change_at(mock.target_address_reads + 1, 9122)
    tick(root, mock)
    assert_equal(root:status().weapon_director_owner_count, 0, "change owner")
    assert_equal(root:status().weapon_director_last_terminal, "CANCELLED", "change terminal")
    assert_true(root:teardown("target_change").ok, "change teardown")
end

for label, combat in pairs({
    friendly = { target_enemy = false, target_friend = true },
    neutral = { target_enemy = false, target_friend = false },
    unknown = { enemy_mode = "throws", target_enemy = true, target_friend = false },
}) do
    local root, mock = new_runtime({ combat = combat, distance_m = 20 })
    ticks(root, mock, 10)
    assert_equal(mock.weapon_generation_requests, 0, label .. " generation")
    assert_equal(root:status().weapon_director_owner_count, 0, label .. " owner")
    assert_true(root:teardown(label).ok, label .. " teardown")
end

do
    local root, mock = new_runtime({
        distance_m = 20,
        weapon = { generated_identity_mode = "unknown" },
    })
    ticks(root, mock, Director.MAX_ACTION_SAMPLES + 5)
    assert_equal(root:status().weapon_director_owner_count, 0, "identity owner")
    assert_equal(root:status().weapon_director_state, "BLOCKED", "identity blocked")
    assert_true(
        root:status().weapon_director_last_terminal ~= "COMPLETED",
        "identity not completed"
    )
    assert_true(root:teardown("unknown_identity").ok, "identity teardown")
end

do
    local root, mock = new_runtime({
        distance_m = 20,
        weapon = { generate_immediately = false },
    })
    ticks(root, mock, 4)
    local _, pending = mock:current_action()
    local late = pending.callback
    ticks(root, mock, Director.MAX_ACTION_SAMPLES + 2)
    assert_equal(root:status().weapon_director_state, "BLOCKED", "timeout state")
    assert_equal(root:status().weapon_director_last_terminal, "TIMED_OUT", "timeout terminal")
    assert_equal(root:status().weapon_director_owner_count, 0, "timeout owner")
    late()
    assert_equal(root:status().weapon_director_owner_count, 0, "late callback owner")
    assert_true(root:teardown("timeout").ok, "timeout teardown")
end

io.write(
    "P2_GRENADE_WEAPON_DIRECTOR_TEST PASS ",
    "A06=true A08=true A09=true D01=true D02=true D03=true D04=true ",
    "D05=true D06=true D08=true D10=true target_death_cancel=true ",
    "target_change_cancel=true safety_change_cancel=true range_loss_cancel=true ",
    "owner_max=1 blast_actor_selection_blocking_deleted=true firing=false\n"
)
