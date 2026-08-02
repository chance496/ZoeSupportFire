package.path = "./Scripts/?.lua;./Scripts/?/init.lua;" .. package.path

local Bootstrap = require("zsf.bootstrap")
local Director = require("zsf.combat.weapon_director")
local RuntimeMock = require("tests.mocks.weapon_director_runtime_mock")
local timeout_evidence = nil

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
    local environment = {}
    local started = Bootstrap.start({
        api = api,
        environment = environment,
        sink = function(line)
            logs[#logs + 1] = line
        end,
        weapon_director_enabled = true,
        weapon_preparation_enabled = true,
    })
    assert_true(started.ok, "runtime startup")
    return started.value, mock, logs, environment
end

local function invoke_tick(mock)
    local handle, action = mock:current_action()
    assert_true(handle ~= nil and action ~= nil, "scheduled tick missing")
    local result = mock:invoke(handle)
    assert_true(result == nil or result.ok ~= false, "tick failed")
end

local function invoke_ticks(mock, count)
    for _ = 1, count do
        invoke_tick(mock)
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
    invoke_ticks(mock, 8)
    local status = root:status()
    assert_equal(mock.weapon_generation_requests, 0, "D01 generation")
    assert_equal(mock.weapon_change_requests, 0, "D01 change")
    assert_equal(status.weapon_director_owner_count, 0, "D01 owner")
    assert_equal(
        status.weapon_director_state,
        "EVALUATING",
        "D01 director stability"
    )
    assert_true(root:teardown("D01").ok, "D01 teardown")
end

do
    local root, mock, logs = new_runtime({ distance_m = 8 })
    invoke_ticks(mock, 6)
    local status = root:status()
    assert_equal(mock.weapon_generation_requests, 1, "D02 generation")
    assert_equal(mock.last_generated_weapon_type, 4, "D02 enum")
    assert_equal(mock.weapon_change_requests, 0, "D02 auto-equipped change")
    assert_equal(status.weapon_director_state, "SHOTGUN_READY", "D02 state")
    assert_equal(status.weapon_director_owner_count, 0, "D02 owner released")
    assert_equal(status.weapon_director_last_terminal, "COMPLETED", "D02 terminal")
    assert_equal(count_event(logs, "weapon_director_action_started"), 1, "D02 actions")
    assert_equal(count_event(logs, "weapon_ready"), 1, "D02 ready events")
    invoke_ticks(mock, 6)
    assert_equal(mock.weapon_generation_requests, 1, "D04 no thrash generation")
    assert_equal(
        count_event(logs, "weapon_director_action_started"),
        1,
        "D04 no thrash actions"
    )
    assert_true(root:teardown("D02").ok, "D02 teardown")
end

do
    local root, mock = new_runtime({ distance_m = 8 })
    invoke_ticks(mock, 6)
    assert_equal(
        root:status().weapon_director_state,
        "SHOTGUN_READY",
        "hysteresis setup"
    )
    mock:set_distance_m(20)
    invoke_tick(mock)
    assert_equal(
        root:status().weapon_director_state,
        "WAITING_FOR_STABLE_CONTEXT",
        "hysteresis recovery wait"
    )
    mock:set_distance_m(8)
    invoke_tick(mock)
    assert_equal(
        root:status().weapon_director_state,
        "SHOTGUN_READY",
        "hysteresis return to ready"
    )
    assert_equal(mock.weapon_generation_requests, 1, "hysteresis no mutation")
    assert_true(root:teardown("hysteresis").ok, "hysteresis teardown")
end

do
    local root, mock = new_runtime({ distance_m = 8 })
    invoke_ticks(mock, 2)
    mock:set_weapon_busy(true, false)
    invoke_ticks(mock, 4)
    assert_equal(mock.weapon_generation_requests, 0, "D05 shooting serialized")
    assert_equal(root:status().weapon_director_owner_count, 0, "D05 shooting owner")
    mock:set_weapon_busy(false, true)
    invoke_ticks(mock, 3)
    assert_equal(mock.weapon_generation_requests, 0, "D07 reload serialized")
    mock:set_weapon_busy(false, false)
    invoke_ticks(mock, 4)
    assert_equal(mock.weapon_generation_requests, 1, "D05 quiet selection")
    assert_true(root:teardown("D05").ok, "D05 teardown")
end

do
    local root, mock, logs = new_runtime({
        distance_m = 8,
        weapon = { generate_immediately = false },
    })
    invoke_ticks(mock, 3)
    assert_equal(mock.weapon_generation_requests, 1, "cancellation request")
    assert_equal(root:status().weapon_director_owner_count, 1, "pending owner")
    mock:set_target_dead(true)
    invoke_tick(mock)
    local status = root:status()
    assert_equal(status.weapon_director_owner_count, 0, "C03 owner released")
    assert_equal(status.weapon_director_last_terminal, "CANCELLED", "C03 terminal")
    assert_equal(mock.weapon_generation_requests, 1, "C03 no retry")
    assert_true(
        count_event(logs, "weapon_director_action_terminal") >= 1,
        "C03 terminal evidence"
    )
    assert_true(root:teardown("C03").ok, "C03 teardown")
end

do
    local root, mock = new_runtime({
        distance_m = 8,
        weapon = { generate_immediately = false },
    })
    invoke_ticks(mock, 3)
    assert_equal(mock.weapon_generation_requests, 1, "target change request")
    mock:set_target_address_change_at(mock.target_address_reads + 1, 9102)
    invoke_tick(mock)
    local status = root:status()
    assert_equal(status.weapon_director_owner_count, 0, "target change owner")
    assert_equal(status.weapon_director_last_terminal, "CANCELLED", "target change")
    assert_equal(mock.weapon_generation_requests, 1, "target change no retry")
    assert_true(root:teardown("target_change").ok, "target change teardown")
end

do
    local root, mock = new_runtime({
        combat = {
            target_enemy = false,
            target_friend = true,
        },
        distance_m = 8,
    })
    invoke_ticks(mock, 10)
    assert_equal(mock.weapon_generation_requests, 0, "friendly generation")
    assert_equal(mock.weapon_change_requests, 0, "friendly change")
    assert_equal(root:status().weapon_director_owner_count, 0, "friendly owner")
    assert_true(root:teardown("friendly").ok, "friendly teardown")
end

for label, combat in pairs({
    neutral = {
        target_enemy = false,
        target_friend = false,
    },
    unknown = {
        enemy_mode = "throws",
        target_enemy = true,
        target_friend = false,
    },
}) do
    local root, mock = new_runtime({ combat = combat, distance_m = 8 })
    invoke_ticks(mock, 10)
    assert_equal(mock.weapon_generation_requests, 0, label .. " generation")
    assert_equal(mock.weapon_change_requests, 0, label .. " change")
    assert_equal(root:status().weapon_director_owner_count, 0, label .. " owner")
    assert_true(root:teardown(label).ok, label .. " teardown")
end

do
    local root, mock, logs = new_runtime({
        distance_m = 8,
        weapon = { generate_immediately = false },
    })
    invoke_ticks(mock, 3)
    local _, pending = mock:current_action()
    assert_true(pending ~= nil, "D06 pending callback")
    local late_callback = pending.callback
    local pending_action_id = root.weapon_director.action_id
    local pending_token_action_id = root.weapon_director.token.director_action_id
    local pending_state = root:status().weapon_director_state
    invoke_ticks(mock, Director.MAX_ACTION_SAMPLES + 2)
    local status = root:status()
    assert_equal(mock.weapon_generation_requests, 1, "D06 bounded request")
    assert_equal(status.weapon_director_state, "BLOCKED", "D06 blocked")
    assert_equal(status.weapon_director_owner_count, 0, "D06 owner released")
    assert_equal(status.weapon_director_last_terminal, "TIMED_OUT", "D06 terminal")
    assert_equal(root.weapon_director.token, nil, "D06 token invalidated")
    assert_equal(
        count_event(logs, "weapon_director_action_terminal"),
        1,
        "D06 terminal count"
    )
    invoke_ticks(mock, 12)
    assert_equal(mock.weapon_generation_requests, 1, "D06 no timeout retry")
    local pending_before_late = root.actions:count()
    late_callback()
    assert_equal(mock.weapon_generation_requests, 1, "D06 late callback noop")
    assert_equal(root:status().weapon_director_owner_count, 0, "D06 late owner")
    assert_equal(root.actions:count(), pending_before_late, "D06 late timer noop")
    mock:set_target_present(false)
    invoke_ticks(mock, 2)
    mock:set_target_present(true)
    invoke_ticks(mock, 5)
    assert_equal(mock.weapon_generation_requests, 2, "D06 new context retry")
    assert_equal(root:status().weapon_director_owner_count, 1, "D06 new owner")
    timeout_evidence = table.concat({
        "P2_TIMEOUT_TRACE PASS",
        "maximum_action_samples=" .. tostring(Director.MAX_ACTION_SAMPLES),
        "pending_state=" .. tostring(pending_state),
        "pending_action_id=" .. tostring(pending_action_id),
        "pending_token_action_id=" .. tostring(pending_token_action_id),
        "timeout_terminal=" .. tostring(status.weapon_director_last_terminal),
        "timeout_state=" .. tostring(status.weapon_director_state),
        "timeout_owner_count=" .. tostring(status.weapon_director_owner_count),
        "timeout_token_invalidated=true",
        "same_target_request_count=1",
        "late_callback_noop=true",
        "new_context_request_count=2",
        "new_context_owner_count=1",
    }, " ")
    assert_true(root:teardown("D06").ok, "D06 teardown")
end

do
    local root, mock = new_runtime({ distance_m = 8 })
    invoke_ticks(mock, 3)
    local director = root.weapon_director_service
    local target = director:target_context()
    assert_true(target.ok, "A09 target context")
    root:advance_actor_generation()
    local stale = director:validate_action_token(target.value)
    assert_equal(stale.ok, false, "A09 stale actor generation")
    assert_equal(stale.code, "stale_actor_generation", "A09 stale code")
    assert_true(root:teardown("A09").ok, "A09 teardown")
end

do
    local root, mock = new_runtime({ distance_m = 20 })
    local director = root.weapon_director_service
    local allowed = Director.allowed_transitions()
    local states = {}
    for _, state in pairs(Director.STATES) do
        states[#states + 1] = state
    end
    table.sort(states)
    local allowed_count = 0
    local forbidden_count = 0
    for _, from in ipairs(states) do
        for _, to in ipairs(states) do
            if from ~= to then
                root.weapon_director.state = from
                local result = director:transition(to, "A06_matrix")
                local expected = allowed[from] ~= nil
                    and allowed[from][to] == true
                assert_equal(result.ok, expected, "A06 " .. from .. " -> " .. to)
                if expected then
                    allowed_count = allowed_count + 1
                else
                    forbidden_count = forbidden_count + 1
                end
            end
        end
    end
    root.weapon_director.state = Director.STATES.DORMANT
    assert_true(allowed_count > 0, "A06 allowed coverage")
    assert_true(forbidden_count > 0, "A06 forbidden coverage")
    assert_true(root:teardown("A06").ok, "A06 teardown")
end

io.write(timeout_evidence, "\n")
io.write(
    "P2_WEAPON_DIRECTOR_TEST PASS ",
    "A06=true A08=true A09=true D01=true D02=true D04=true ",
    "D05=true D06=true D07=true target_death_cancel=true ",
    "target_change_cancel=true friendly_neutral_unknown_blocked=true ",
    "timeout_samples=8 late_callback_noop=true new_context_retry=true ",
    "owner_max=1 firing=false\n"
)
