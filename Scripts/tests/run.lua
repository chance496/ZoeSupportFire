package.path = "./?.lua;./?/init.lua;" .. package.path

local Bootstrap = require("zsf.bootstrap")
local Logger = require("zsf.logger")
local MockUE4SS = require("tests.mock_ue4ss")
local Result = require("zsf.result")
local Runtime = require("zsf.runtime")
local UE = require("zsf.ue")

local tests = {}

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

local function new_runtime(options)
    local environment = {}
    local api, mock = MockUE4SS.new(options)
    local logs = {}
    local started = Bootstrap.start({
        api = api,
        environment = environment,
        missile_salvo_enabled = false,
        sink = function(line)
            logs[#logs + 1] = line
        end,
    })
    assert_true(started.ok, "mock startup failed")
    return started.value, environment, api, mock, logs
end

local function contains_event(logs, event)
    local needle = "|event=" .. event .. "|"
    for _, line in ipairs(logs) do
        if line:find(needle, 1, true) then
            return true
        end
    end
    return false
end

local function count_event(logs, event)
    local count = 0
    local needle = "|event=" .. event .. "|"
    for _, line in ipairs(logs) do
        if line:find(needle, 1, true) then
            count = count + 1
        end
    end
    return count
end

local function contains_text(logs, text)
    for _, line in ipairs(logs) do
        if line:find(text, 1, true) then
            return true
        end
    end
    return false
end

local function event_field_sequence(logs, event, field)
    local values = {}
    local event_needle = "|event=" .. event .. "|"
    local field_pattern = "|" .. field .. "=([^|\n]+)"
    for _, line in ipairs(logs) do
        if line:find(event_needle, 1, true) then
            local value = line:match(field_pattern)
            if value ~= nil then
                values[#values + 1] = value
            end
        end
    end
    return values
end

local function deployment_state_sequence(logs)
    local states = event_field_sequence(logs, "zoe_observer_state", "to")
    local deployment_states = {}
    for _, state in ipairs(states) do
        if state == "PARTY_ZOE_DEPLOYED"
            or state == "PARTY_ZOE_RECALLED"
        then
            deployment_states[#deployment_states + 1] = state
        end
    end
    return deployment_states
end

local function invoke_observer(mock)
    local action_handle = mock:current_action()
    assert_true(action_handle ~= nil, "observer action is missing")
    return mock:invoke(action_handle)
end

local function valid_object(valid)
    local value = { valid = valid ~= false }
    function value:IsValid()
        return self.valid == true
    end
    return value
end

function tests.safe_result_distinguishes_dispatch_and_verification()
    local dispatch_failure = Result.call("throws", function()
        error("expected test error")
    end)
    assert_equal(dispatch_failure.ok, false, "throw must fail")
    assert_equal(dispatch_failure.code, "dispatch_failed", "wrong failure code")

    local unverified = Result.call("dispatch", function()
        return true
    end)
    assert_true(unverified.ok, "dispatch should be represented")
    assert_equal(unverified.verified, false, "dispatch must not imply verification")

    local rejected = Result.call(
        "verify",
        function()
            return false
        end,
        function(value)
            return value == true, "functional result was false"
        end
    )
    assert_equal(rejected.ok, false, "validator rejection must fail")
end

function tests.ue_dispatch_accepts_function_and_callable_proxy()
    local ue = UE.new({})
    local ordinary = {
        Echo = function(_, value)
            return value
        end,
    }
    local ordinary_result = ue:method(
        ordinary,
        "Echo",
        function(value)
            return value == "ordinary", "ordinary function returned wrong value"
        end,
        "ordinary"
    )
    assert_true(ordinary_result.ok, "ordinary Lua function was rejected")

    local proxy = setmetatable({}, {
        __call = function(_, object, value)
            assert_equal(object.kind, "owner", "callable proxy owner")
            return value
        end,
    })
    local owner = { Dynamic = proxy, kind = "owner" }
    local proxy_result = ue:method(
        owner,
        "Dynamic",
        function(value)
            return value == "proxy", "callable proxy returned wrong value"
        end,
        "proxy"
    )
    assert_true(proxy_result.ok, "callable non-function member was rejected")
end

function tests.ue_dispatch_structures_missing_and_noncallable_failures()
    local ue = UE.new({})
    local missing = ue:method({}, "Missing", nil)
    assert_equal(missing.ok, false, "missing member must fail")
    assert_equal(missing.code, "dispatch_failed", "missing member failure code")

    local noncallable = ue:method({ Present = {} }, "Present", nil)
    assert_equal(noncallable.ok, false, "non-callable member must fail")
    assert_equal(
        noncallable.code,
        "dispatch_failed",
        "non-callable member failure code"
    )
end

function tests.ue_object_return_requires_valid_uobject()
    local ue = UE.new({})
    local nil_result = ue:method_object({ GetController = function() end }, "GetController")
    assert_equal(nil_result.ok, false, "nil controller must fail")
    assert_equal(nil_result.code, "verification_failed", "nil controller failure code")

    local invalid = valid_object(false)
    local invalid_result = ue:method_object({
        GetController = function()
            return invalid
        end,
    }, "GetController")
    assert_equal(invalid_result.ok, false, "invalid controller must fail")
    assert_equal(
        invalid_result.code,
        "verification_failed",
        "invalid controller failure code"
    )

    local valid = valid_object(true)
    local valid_result = ue:method_object({
        GetController = function()
            return valid
        end,
    }, "GetController")
    assert_true(valid_result.ok, "valid controller was rejected")
    assert_true(valid_result.verified, "valid controller was not verified")
end

function tests.logger_enforces_physical_line_contract()
    local records = {}
    local logger = Logger.new(function(record)
        records[#records + 1] = record
    end)
    logger:emit("INFO", "first", { value = "line1\r\nline2" })
    logger:emit("INFO", "second", { value = "ok" })
    logger:emit("DEBUG", "action_scheduled", { key = "poll" })

    assert_equal(#records, 2, "default INFO logger must suppress DEBUG")
    for _, record in ipairs(records) do
        assert_true(record:sub(-1) == "\n", "record is missing terminator")
        assert_true(record:sub(-2) ~= "\n\n", "record has two terminators")
        local without_terminator = record:sub(1, -2)
        assert_true(
            without_terminator:find("\r", 1, true) == nil
                and without_terminator:find("\n", 1, true) == nil,
            "field value created a physical record"
        )
        assert_equal(
            select(2, record:gsub("ZSF|", "")),
            1,
            "physical record has multiple ZSF prefixes"
        )
    end

    local combined = table.concat(records)
    assert_equal(
        select(2, combined:gsub("\n", "")),
        2,
        "two events must create two physical records"
    )
    assert_true(combined:find("%%0D%%0A", 1, false) ~= nil, "CR/LF was not escaped")
end

function tests.mock_startup_and_runtime_root()
    local root, environment, _, mock, logs = new_runtime()
    assert_equal(root.active, true, "runtime should be active")
    assert_equal(root.actions:count(), 1, "observer action count")
    local _, observer_entry = next(root.actions.entries)
    assert_true(type(observer_entry.callback) == "function",
        "delayed callback must remain strongly referenced")
    assert_equal(root.hooks:count(), 6, "diagnostic registration count")
    assert_equal(mock:count(mock.commands), 6, "mock console command count")
    assert_true(contains_event(logs, "capability_report"), "capability report missing")
    assert_true(contains_event(logs, "runtime_started"), "startup log missing")

    assert_true(mock.commands["zsf.status"](), "canonical status command failed")
    assert_true(mock.commands["zsf.dumpcaps"](), "canonical dumpcaps command failed")
    assert_true(mock.commands["zsf.reset"](), "canonical reset command failed")
    assert_true(mock.commands.zsf_status(), "status alias failed")
    assert_true(mock.commands.zsf_dumpcaps(), "dumpcaps alias failed")
    assert_true(mock.commands.zsf_reset(), "reset alias failed")
    assert_equal(root.actions:count(), 1, "reset must leave one observer action")
    assert_equal(root.hooks:count(), 6, "reset must preserve commands")
    assert_true(contains_event(logs, "runtime_reset"), "reset log missing")

    local keys = {}
    for key in pairs(environment) do
        keys[#keys + 1] = key
    end
    assert_equal(#keys, 2, "unexpected project global count")
    assert_true(environment[Runtime.ROOT_NAME] == root,
        "runtime root global is missing")
    assert_true(type(environment[Runtime.MAP_BRIDGE_NAME]) == "table",
        "process-lifetime map bridge global is missing")
    root:teardown("test")
end

function tests.commands_require_both_console_apis()
    local environment = {}
    local api, mock = MockUE4SS.new()
    local logs = {}
    api.UnregisterConsoleCommandHandler = nil
    local started = Bootstrap.start({
        api = api,
        environment = environment,
        missile_salvo_enabled = false,
        sink = function(line)
            logs[#logs + 1] = line
        end,
    })
    assert_true(started.ok, "startup without console unregistration failed")
    -- 채팅 명령 훅(0.9.0)은 콘솔 등록 API 와 무관하게 상주한다.
    assert_equal(started.value.hooks:count(), 1, "commands registered without removal API")
    assert_equal(mock:count(mock.commands), 0, "mock commands should remain empty")
    assert_equal(
        started.value.capabilities.console_commands.status,
        "UNKNOWN",
        "console capability should be unknown"
    )
    assert_true(
        contains_event(logs, "diagnostic_commands_unavailable"),
        "unavailable-command log missing"
    )
    started.value:teardown("test")
end

function tests.observer_is_read_only_and_reschedules()
    local root, _, _, mock, logs = new_runtime()
    local action_handle = mock:current_action()
    mock:invoke(action_handle)
    invoke_observer(mock)
    assert_equal(root.observer.scan_count, 2, "observer scan count")
    assert_equal(root.zoe.handle_count, 1, "Zoe handle count")
    assert_equal(root.zoe.state, "PARTY_ZOE_DEPLOYED", "Zoe observer state")
    assert_equal(root.actions:count(), 1, "observer must reschedule once")
    assert_true(
        contains_event(logs, "zoe_party_handle_observed"),
        "Zoe observation log missing"
    )
    assert_equal(
        count_event(logs, "zoe_controller_probe"),
        1,
        "controller probe count"
    )
    assert_equal(
        count_event(logs, "zoe_controller_discovery"),
        1,
        "controller route count"
    )
    assert_equal(
        count_event(logs, "action_scheduled"),
        0,
        "polling DEBUG event escaped INFO filter"
    )
    root:teardown("test")
end

function tests.observer_accepts_callable_ufunction_proxy()
    local root, _, _, mock, logs = new_runtime({
        controller_member = "callable_table",
    })
    local action_handle = mock:current_action()
    mock:invoke(action_handle)
    invoke_observer(mock)
    assert_equal(root.zoe.handle_count, 1, "callable proxy Zoe handle count")
    assert_equal(root.zoe.state, "PARTY_ZOE_DEPLOYED", "callable proxy observer state")
    assert_equal(count_event(logs, "zoe_controller_probe"), 1, "proxy probe count")
    assert_equal(count_event(logs, "zoe_controller_discovery"), 1, "proxy route count")
    root:teardown("test")
end

function tests.observer_failure_is_fail_closed_rate_limited_and_rescheduled()
    local root, _, _, mock, logs = new_runtime({
        controller_member = "noncallable",
    })
    for _ = 1, 2 do
        local action_handle = mock:current_action()
        mock:invoke(action_handle)
    end
    assert_equal(root.observer.scan_count, 2, "failed observer did not retry")
    assert_equal(root.actions:count(), 1, "failed observer did not reschedule")
    assert_equal(root.zoe.handle_count, 0, "failed observer invented a Zoe handle")
    assert_equal(
        root.zoe.state,
        "WAITING_FOR_CONTROLLER",
        "failed observer did not remain fail-closed"
    )
    assert_equal(
        count_event(logs, "zoe_observation_call_failed"),
        1,
        "repeated controller error was not rate-limited"
    )
    assert_equal(count_event(logs, "zoe_party_handle_observed"), 0, "false Zoe handle")
    assert_equal(count_event(logs, "zoe_controller_discovery"), 0, "false route")
    root:teardown("test")
end

function tests.observer_initial_baseline_false_false_commits_recalled()
    local root, _, _, mock, logs = new_runtime({
        active_flag = false,
        active_flag_member = "callable_table",
    })
    invoke_observer(mock)

    assert_equal(
        root.zoe.state,
        "WAITING_FOR_INITIAL_DEPLOYMENT_BASELINE",
        "first false sample was published"
    )
    assert_equal(#deployment_state_sequence(logs), 0, "premature lifecycle state")

    invoke_observer(mock)

    assert_equal(root.zoe.state, "PARTY_ZOE_RECALLED", "initial recalled state")
    assert_equal(root.zoe.actor_address, "9001", "initial actor identity")
    assert_equal(root.actor_generation, 1, "initial actor generation")
    assert_equal(root.zoe.deployment_active, false, "initial active flag")
    assert_equal(
        root:status().zoe_deployment_active,
        false,
        "status lost false deployment evidence"
    )
    assert_equal(
        count_event(logs, "zoe_deployment_evidence"),
        1,
        "initial deployment evidence count"
    )
    -- 후보 라인은 DEBUG 로 강등되었다(1단계 로그 다이어트) - 기본 INFO
    -- 로거에서 0 이어야 한다. 판정 자체는 baseline_committed 가 검증한다.
    assert_equal(
        count_event(logs, "zoe_initial_deployment_candidate"),
        0,
        "initial candidate event escaped the INFO filter"
    )
    assert_equal(
        count_event(logs, "zoe_initial_deployment_baseline_committed"),
        1,
        "initial baseline commit count"
    )
    local states = deployment_state_sequence(logs)
    assert_equal(#states, 1, "initial recalled lifecycle count")
    assert_equal(states[1], "PARTY_ZOE_RECALLED", "first public lifecycle state")
    assert_true(
        contains_text(logs, "|route=active_actor_flag|"),
        "active actor route was not logged"
    )
    root:teardown("test")
end

function tests.observer_initial_baseline_true_true_commits_deployed()
    local root, _, _, mock, logs = new_runtime({ active_flag = true })
    invoke_observer(mock)
    assert_equal(
        root.zoe.state,
        "WAITING_FOR_INITIAL_DEPLOYMENT_BASELINE",
        "first true sample was published"
    )
    invoke_observer(mock)

    local states = deployment_state_sequence(logs)
    assert_equal(#states, 1, "initial deployed lifecycle count")
    assert_equal(states[1], "PARTY_ZOE_DEPLOYED", "initial deployed state")
    assert_equal(
        count_event(logs, "zoe_initial_deployment_baseline_committed"),
        1,
        "deployed baseline commit count"
    )
    assert_equal(root.actor_generation, 1, "baseline changed actor generation")
    root:teardown("test")
end

function tests.logger_off_skips_all_runtime_work()
    local sink_calls = 0
    local context_calls = 0
    local logger = Logger.new(function()
        sink_calls = sink_calls + 1
    end, "OFF")
    logger:set_context_provider(function()
        context_calls = context_calls + 1
        return { runtime_generation = 1 }
    end)
    local details = { retained = true }
    local filtered = logger:result(
        "ERROR",
        "must_not_emit",
        Result.err("expected", "test", "logger_off"),
        details
    )
    assert_true(filtered.ok, "OFF logger must return a successful no-op result")
    assert_equal(filtered.code, "log_filtered", "OFF logger result code")
    assert_equal(sink_calls, 0, "OFF logger called its sink")
    assert_equal(context_calls, 0, "OFF logger built runtime context")
    assert_equal(details.result_code, nil, "OFF logger mutated caller fields")
end

function tests.observer_prefers_spawned_handle_when_actor_flag_is_stale()
    local root, _, _, mock, logs = new_runtime({
        active_flag = false,
        spawned_handle_route = true,
    })
    invoke_observer(mock)
    invoke_observer(mock)

    assert_equal(
        root.zoe.state,
        "PARTY_ZOE_DEPLOYED",
        "spawned Zoe handle did not override stale actor flag"
    )
    assert_equal(root.zoe.deployment_active, true, "spawned handle evidence")
    assert_true(
        contains_text(
            logs,
            "|route=PalOtomoHolderComponentBase.TryGetSpawnedOtomoHandle|"
        ),
        "spawned handle route was not logged"
    )
    root:teardown("test")
end

function tests.observer_prefers_spawned_actor_when_actor_flag_is_stale()
    local root, _, _, mock, logs = new_runtime({
        active_flag = false,
        spawned_actor_route = true,
        spawned_actor_wrapped = true,
    })
    invoke_observer(mock)
    invoke_observer(mock)

    assert_equal(
        root.zoe.state,
        "PARTY_ZOE_DEPLOYED",
        "spawned Zoe actor did not override stale actor flag"
    )
    assert_equal(root.zoe.deployment_active, true, "spawned actor evidence")
    assert_true(
        contains_text(
            logs,
            "|route=PalOtomoHolderComponentBase.TryGetSpawnedOtomo|"
        ),
        "spawned actor route was not logged"
    )
    root:teardown("test")
end

function tests.observer_non_zoe_spawned_actor_proves_zoe_recalled()
    local root, _, _, mock = new_runtime({
        active_flag = true,
        spawned_actor_route = true,
    })
    mock.spawned_actor = "other"
    invoke_observer(mock)
    invoke_observer(mock)

    assert_equal(
        root.zoe.state,
        "PARTY_ZOE_RECALLED",
        "different spawned actor did not prove Zoe recall"
    )
    assert_equal(root.zoe.deployment_active, false, "non-Zoe actor evidence")
    root:teardown("test")
end

function tests.observer_spawned_actor_nil_overrides_stale_true_flag()
    local root, _, _, mock = new_runtime({
        active_flag = true,
        spawned_actor_route = true,
        spawned_actor_wrapped = true,
    })
    mock.spawned_actor_available = false
    invoke_observer(mock)
    invoke_observer(mock)

    assert_equal(
        root.zoe.state,
        "PARTY_ZOE_RECALLED",
        "missing spawned actor did not prove recall"
    )
    assert_equal(root.zoe.deployment_active, false, "recalled actor evidence")
    root:teardown("test")
end

function tests.observer_spawned_actor_null_uobject_proves_recalled()
    local root, _, _, mock, logs = new_runtime({
        active_flag = true,
        spawned_actor_route = true,
        spawned_actor_null_uobject = true,
    })
    mock.spawned_actor_available = false
    invoke_observer(mock)
    invoke_observer(mock)

    assert_equal(
        root.zoe.state,
        "PARTY_ZOE_RECALLED",
        "native null UObject did not prove recall"
    )
    assert_equal(root.zoe.deployment_active, false, "null UObject evidence")
    assert_true(
        contains_text(
            logs,
            "|route=PalOtomoHolderComponentBase.TryGetSpawnedOtomo|"
        ),
        "null UObject did not preserve the spawned actor route"
    )
    assert_equal(
        count_event(logs, "zoe_deployment_evidence_unavailable"),
        0,
        "native null UObject was logged as a deployment failure"
    )
    root:teardown("test")
end

function tests.observer_spawned_handle_nil_overrides_stale_true_flag()
    local root, _, _, mock = new_runtime({
        active_flag = true,
        spawned_handle_route = true,
    })
    mock.spawned_handle_available = false
    invoke_observer(mock)
    invoke_observer(mock)

    assert_equal(
        root.zoe.state,
        "PARTY_ZOE_RECALLED",
        "missing spawned handle did not prove recall"
    )
    assert_equal(root.zoe.deployment_active, false, "recalled handle evidence")
    root:teardown("test")
end

function tests.observer_initial_true_false_false_suppresses_transient_deployed()
    local root, _, _, mock, logs = new_runtime({ active_flag = true })
    invoke_observer(mock)
    mock:set_active_flag(false)
    invoke_observer(mock)
    invoke_observer(mock)

    local states = deployment_state_sequence(logs)
    assert_equal(#states, 1, "transient true published a lifecycle state")
    assert_equal(states[1], "PARTY_ZOE_RECALLED", "stable baseline state")
    assert_equal(root.zoe.state, "PARTY_ZOE_RECALLED", "stable recalled state")
    assert_equal(root.actor_generation, 1, "initial stabilization changed generation")
    root:teardown("test")
end

function tests.observer_alternating_initial_samples_commit_nothing()
    local root, _, _, mock, logs = new_runtime({ active_flag = true })
    for _, value in ipairs({ true, false, true, false }) do
        mock:set_active_flag(value)
        invoke_observer(mock)
    end

    assert_equal(
        root.zoe.state,
        "WAITING_FOR_INITIAL_DEPLOYMENT_BASELINE",
        "alternating evidence escaped fail-closed state"
    )
    assert_equal(#deployment_state_sequence(logs), 0, "alternating lifecycle state")
    assert_equal(
        count_event(logs, "zoe_initial_deployment_baseline_committed"),
        0,
        "alternating evidence committed a baseline"
    )
    root:teardown("test")
end

function tests.observer_unknown_resets_initial_candidate()
    local root, _, _, mock, logs = new_runtime({ active_flag = false })
    invoke_observer(mock)
    mock:set_active_flag(nil)
    invoke_observer(mock)
    mock:set_active_flag(false)
    invoke_observer(mock)

    assert_equal(#deployment_state_sequence(logs), 0, "non-consecutive evidence committed")
    assert_equal(
        root.zoe.state,
        "WAITING_FOR_INITIAL_DEPLOYMENT_BASELINE",
        "candidate did not restart after UNKNOWN"
    )
    invoke_observer(mock)
    assert_equal(root.zoe.state, "PARTY_ZOE_RECALLED", "restarted baseline failed")
    assert_equal(
        count_event(logs, "zoe_initial_deployment_baseline_committed"),
        1,
        "UNKNOWN reset commit count"
    )
    root:teardown("test")
end

function tests.observer_nonboolean_resets_initial_candidate()
    local root, _, _, mock, logs = new_runtime({ active_flag = false })
    invoke_observer(mock)
    mock:set_active_flag("not-a-boolean")
    invoke_observer(mock)
    mock:set_active_flag(false)
    invoke_observer(mock)

    assert_equal(#deployment_state_sequence(logs), 0, "non-boolean sample counted")
    invoke_observer(mock)
    assert_equal(root.zoe.state, "PARTY_ZOE_RECALLED", "non-boolean reset failed")
    assert_equal(
        count_event(logs, "zoe_initial_deployment_baseline_committed"),
        1,
        "non-boolean reset commit count"
    )
    root:teardown("test")
end

function tests.observer_invalid_controller_resets_initial_candidate()
    local root, _, _, mock, logs = new_runtime({ active_flag = false })
    invoke_observer(mock)
    mock:set_controller_valid(false)
    invoke_observer(mock)
    mock:set_controller_valid(true)
    invoke_observer(mock)

    assert_equal(#deployment_state_sequence(logs), 0, "controller reset reused sample")
    invoke_observer(mock)
    assert_equal(root.zoe.state, "PARTY_ZOE_RECALLED", "controller reset baseline")
    assert_equal(
        count_event(logs, "zoe_initial_deployment_baseline_committed"),
        1,
        "controller reset commit count"
    )
    root:teardown("test")
end

function tests.observer_unstable_baseline_warning_is_rate_limited()
    local root, _, _, mock, logs = new_runtime({ active_flag = true })
    for index = 1, 14 do
        mock:set_active_flag(index % 2 == 0)
        invoke_observer(mock)
    end

    assert_equal(#deployment_state_sequence(logs), 0, "unstable baseline committed")
    assert_equal(
        count_event(logs, "zoe_initial_deployment_baseline_unstable"),
        1,
        "unstable warning rate limit"
    )
    assert_equal(
        root.zoe.state,
        "WAITING_FOR_INITIAL_DEPLOYMENT_BASELINE",
        "unstable baseline state"
    )
    root:teardown("test")
end

function tests.observer_actor_replacement_resets_initial_candidate()
    local root, _, _, mock, logs = new_runtime({ active_flag = false })
    invoke_observer(mock)
    mock:replace_actor(9002)
    invoke_observer(mock)

    assert_equal(#deployment_state_sequence(logs), 0, "replacement reused old sample")
    assert_equal(root.actor_generation, 2, "replacement actor generation")
    invoke_observer(mock)
    assert_equal(root.zoe.state, "PARTY_ZOE_RECALLED", "replacement baseline failed")
    assert_equal(
        count_event(logs, "zoe_initial_deployment_baseline_committed"),
        1,
        "replacement baseline commit count"
    )
    root:teardown("test")
end

function tests.observer_post_recalled_baseline_transitions_immediately()
    local root, _, _, mock, logs = new_runtime({ active_flag = false })
    invoke_observer(mock)
    invoke_observer(mock)
    local stable_generation = root.actor_generation

    mock:set_active_flag(true)
    invoke_observer(mock)
    mock:set_active_flag(false)
    invoke_observer(mock)

    local states = deployment_state_sequence(logs)
    assert_equal(#states, 3, "deployment transition count")
    assert_equal(states[1], "PARTY_ZOE_RECALLED", "initial deployment state")
    assert_equal(states[2], "PARTY_ZOE_DEPLOYED", "summon deployment state")
    assert_equal(states[3], "PARTY_ZOE_RECALLED", "recall deployment state")
    assert_equal(
        root.actor_generation,
        stable_generation,
        "deployment transitions changed actor generation"
    )
    assert_equal(
        count_event(logs, "zoe_actor_generation_changed"),
        1,
        "stable actor emitted generation churn"
    )
    assert_equal(
        count_event(logs, "zoe_deployment_evidence"),
        3,
        "change-only evidence sequence count"
    )
    root:teardown("test")
end

function tests.observer_post_deployed_baseline_transitions_immediately()
    local root, _, _, mock, logs = new_runtime({ active_flag = true })
    invoke_observer(mock)
    invoke_observer(mock)
    local stable_generation = root.actor_generation

    mock:set_active_flag(false)
    invoke_observer(mock)
    mock:set_active_flag(true)
    invoke_observer(mock)

    local states = deployment_state_sequence(logs)
    assert_equal(#states, 3, "deployed baseline transition count")
    assert_equal(states[1], "PARTY_ZOE_DEPLOYED", "deployed baseline state")
    assert_equal(states[2], "PARTY_ZOE_RECALLED", "immediate recall state")
    assert_equal(states[3], "PARTY_ZOE_DEPLOYED", "immediate summon state")
    assert_equal(root.actor_generation, stable_generation, "transition generation churn")
    root:teardown("test")
end

function tests.observer_active_flag_repeated_samples_are_change_only()
    for _, sample in ipairs({ true, false }) do
        local root, _, _, mock, logs = new_runtime({ active_flag = sample })
        invoke_observer(mock)
        invoke_observer(mock)
        invoke_observer(mock)

        local expected_state = sample
            and "PARTY_ZOE_DEPLOYED" or "PARTY_ZOE_RECALLED"
        assert_equal(root.zoe.state, expected_state, "repeated sample state")
        assert_equal(
            #deployment_state_sequence(logs),
            1,
            "repeated sample duplicated state transition"
        )
        assert_equal(
            count_event(logs, "zoe_deployment_evidence"),
            1,
            "repeated sample duplicated deployment evidence"
        )
        assert_equal(root.actor_generation, 1, "repeated sample generation churn")
        root:teardown("test")
    end
end

function tests.observer_active_flag_missing_and_dispatch_failure_are_unknown()
    for _, member_mode in ipairs({ "missing", "throws" }) do
        local root, _, _, mock, logs = new_runtime({
            active_flag_member = member_mode,
        })
        invoke_observer(mock)
        invoke_observer(mock)

        assert_equal(
            root.zoe.state,
            "WAITING_FOR_DEPLOYMENT_EVIDENCE",
            member_mode .. " active flag state"
        )
        assert_equal(
            count_event(logs, "zoe_deployment_evidence"),
            0,
            member_mode .. " fabricated deployment evidence"
        )
        assert_equal(
            count_event(logs, "zoe_deployment_evidence_unavailable"),
            1,
            member_mode .. " failure was not rate-limited"
        )
        assert_equal(root.actions:count(), 1, member_mode .. " did not reschedule")
        root:teardown("test")
    end
end

function tests.observer_active_flag_invalid_returns_fail_verification()
    for _, member_mode in ipairs({ "nil_return", "nonboolean" }) do
        local root, _, _, mock, logs = new_runtime({
            active_flag_member = member_mode,
        })
        invoke_observer(mock)

        assert_equal(
            root.zoe.state,
            "WAITING_FOR_DEPLOYMENT_EVIDENCE",
            member_mode .. " active flag state"
        )
        assert_equal(
            count_event(logs, "zoe_deployment_evidence"),
            0,
            member_mode .. " fabricated deployment evidence"
        )
        assert_true(
            contains_text(logs, "|result_code=verification_failed|"),
            member_mode .. " was not a verification failure"
        )
        assert_equal(root.actions:count(), 1, member_mode .. " did not reschedule")
        root:teardown("test")
    end
end

function tests.observer_world_teardown_is_not_recall()
    local root, _, _, mock, logs = new_runtime({ active_flag = false })
    invoke_observer(mock)
    invoke_observer(mock)
    assert_equal(root.zoe.state, "PARTY_ZOE_RECALLED", "initial recalled state")
    assert_equal(mock.active_flag_calls, 2, "initial active flag call count")

    mock.objects.actor.valid = false
    invoke_observer(mock)
    assert_equal(root.zoe.state, "WAITING_FOR_ACTOR", "invalid actor state")
    assert_equal(
        mock.active_flag_calls,
        2,
        "invalid actor was used for deployment evidence"
    )
    mock.world_ready = false
    invoke_observer(mock)

    assert_equal(root.zoe.state, "WAITING_FOR_WORLD", "world teardown state")
    local states = deployment_state_sequence(logs)
    assert_equal(#states, 1, "world teardown fabricated lifecycle state")
    assert_equal(states[1], "PARTY_ZOE_RECALLED", "initial lifecycle state")
    assert_equal(
        count_event(logs, "zoe_deployment_evidence"),
        1,
        "world teardown fabricated deployment evidence"
    )
    root:teardown("test")
end

function tests.observer_actor_replacement_advances_generation_once()
    local root, _, _, mock, logs = new_runtime({ active_flag = true })
    invoke_observer(mock)
    invoke_observer(mock)
    local generation_before = root.actor_generation

    mock:replace_actor(9002)
    invoke_observer(mock)
    assert_equal(
        root.zoe.state,
        "WAITING_FOR_INITIAL_DEPLOYMENT_BASELINE",
        "replacement skipped its baseline"
    )
    invoke_observer(mock)

    assert_equal(
        root.actor_generation,
        generation_before + 1,
        "actor replacement generation increment"
    )
    assert_equal(root.zoe.actor_address, "9002", "replacement actor address")
    assert_equal(
        count_event(logs, "zoe_actor_generation_changed"),
        2,
        "actor replacement generation event count"
    )
    assert_equal(
        #deployment_state_sequence(logs),
        2,
        "replacement lifecycle commit count"
    )
    root:teardown("test")
end

function tests.reload_registration_counts_are_stable()
    local environment = {}
    local api, mock = MockUE4SS.new()
    local logs = {}
    local expected = nil

    for iteration = 1, 3 do
        local started = Bootstrap.start({
            api = api,
            environment = environment,
            missile_salvo_enabled = false,
            sink = function(line)
                logs[#logs + 1] = line
            end,
        })
        assert_true(started.ok, "reload startup failed")
        local root = started.value
        local counts = table.concat({
            root.actions:count(),
            root.hooks:count(),
            mock:count(mock.delayed),
            mock:count(mock.commands),
            mock:count(mock.hooks),
        }, ":")
        if expected == nil then
            expected = counts
        else
            assert_equal(counts, expected, "reload registration counts changed")
        end
        if iteration < 3 then
            local stopped = root:teardown("reload_test")
            assert_true(stopped.ok, "intermediate teardown failed")
            assert_equal(mock:count(mock.delayed), 0, "mock actions leaked")
            assert_equal(mock:count(mock.commands), 0, "mock commands leaked")
        end
    end
    environment[Runtime.ROOT_NAME]:teardown("test_complete")
end

function tests.teardown_is_idempotent_and_clears_registrations()
    local root, _, _, mock = new_runtime()
    local hook_work = 0
    local hook_result = root.hooks:register_hook(
        "test_hook",
        "/Script/Test.Object:Function",
        function()
            hook_work = hook_work + 1
        end,
        function()
        end
    )
    assert_true(hook_result.ok, "mock hook registration failed")
    assert_equal(root.hooks:count("hook"), 1, "hook not tracked")
    assert_equal(mock:count(mock.hooks), 1, "mock hook not installed")
    local stale_hook = mock.hooks["/Script/Test.Object:Function"].before

    local first = root:teardown("first")
    local second = root:teardown("second")
    assert_true(first.ok, "first teardown failed")
    assert_true(second.ok, "second teardown failed")
    assert_equal(root.actions:count(), 0, "actions remain after teardown")
    assert_equal(root.hooks:count(), 0, "registrations remain after teardown")
    assert_equal(mock:count(mock.delayed), 0, "mock actions remain")
    assert_equal(mock:count(mock.commands), 0, "mock commands remain")
    assert_equal(mock:count(mock.hooks), 0, "mock hooks remain")
    stale_hook()
    assert_equal(hook_work, 0, "stale hook callback performed work")
end

function tests.stale_callbacks_are_noops()
    local root, environment, api, mock = new_runtime()
    local action_handle, action = mock:current_action()
    local stale_after_cancel = action.callback
    local cancel_result = root.actions:cancel("zoe_party_observer", "test")
    assert_true(cancel_result.ok, "action cancellation failed")
    assert_equal(root.actions:retired_count(), 1,
        "cancelled callback lost its native-cleanup retention")
    local _, retired = next(root.actions.retired_callbacks)
    assert_equal(retired.callback, stale_after_cancel,
        "cancelled Lua callback is not strongly referenced")
    stale_after_cancel()
    assert_equal(root.observer.scan_count, 0, "cancelled action performed work")

    local reset_result = root:reset("test")
    assert_true(reset_result.ok, "runtime reset failed")
    action_handle, action = mock:current_action()
    local stale_actor_generation = action.callback
    root:advance_actor_generation()
    mock.delayed[action_handle] = nil
    stale_actor_generation()
    assert_equal(root.observer.scan_count, 0, "stale actor callback performed work")

    root:reset("prepare_reload")
    action_handle, action = mock:current_action()
    local stale_runtime_generation = action.callback
    local old_observer = root.observer
    local started = Bootstrap.start({
        api = api,
        environment = environment,
        missile_salvo_enabled = false,
        sink = function()
        end,
    })
    assert_true(started.ok, "replacement startup failed")
    stale_runtime_generation()
    assert_equal(old_observer.scan_count, 0, "stale runtime callback performed work")
    started.value:teardown("test_complete")
end

function tests.looping_callbacks_reuse_one_native_action()
    local root, _, _, mock = new_runtime()
    local iterations = 0
    local retired_before = root.actions:retired_count()
    local token = root:make_runtime_token(root:next_action_id())
    local scheduled = root.actions:schedule_loop(
        "test_native_loop",
        25,
        token,
        function()
            iterations = iterations + 1
            return Result.ok(true, "loop_iteration", "test_native_loop")
        end
    )
    assert_true(scheduled.ok, "native loop did not schedule")
    local entry = root.actions.entries.test_native_loop
    assert_true(entry ~= nil and entry.looping == true,
        "loop entry is not tracked as a native loop")
    local handle = entry.handle
    local native_action = mock.delayed[handle]
    assert_true(native_action ~= nil and native_action.looping == true,
        "mock native loop is missing")

    assert_true(mock:invoke(handle).ok, "first loop iteration failed")
    assert_true(mock:invoke(handle).ok, "second loop iteration failed")
    assert_equal(iterations, 2, "native loop did not execute twice")
    assert_equal(root.actions.entries.test_native_loop, entry,
        "loop iteration replaced its registry entry")
    assert_equal(mock.delayed[handle], native_action,
        "loop iteration replaced its native action")
    assert_equal(root.actions:retired_count(), retired_before,
        "loop iterations accumulated retired callbacks")

    local cancelled = root.actions:cancel("test_native_loop", "test_complete")
    assert_true(cancelled.ok, "native loop cancellation failed")
    assert_equal(mock.delayed[handle], nil,
        "cancelled native loop remained registered")
    root:teardown("test_complete")
end

function tests.completed_callbacks_remain_rooted_through_native_cleanup()
    local root, _, _, mock = new_runtime()
    local action_handle, action = mock:current_action()
    mock:invoke(action_handle)

    local retained = false
    for _, entry in pairs(root.actions.retired_callbacks) do
        if entry.callback == action.callback then
            retained = true
            break
        end
    end
    assert_true(retained,
        "completed callback was released before EngineTick cleanup")
    assert_equal(root.actions:count(), 1,
        "completed observer did not schedule its single successor")
    root:teardown("test_complete")
end

function tests.retired_callbacks_prune_only_expired_buckets()
    local root = new_runtime()
    local actions = root.actions
    for index = 1, 100 do
        actions:retire_callback(
            "bucket_test_" .. tostring(index),
            {
                action_id = index,
                callback = function() end,
            },
            60
        )
    end
    assert_equal(actions:retired_count(), 100,
        "test callbacks were not retained")

    local expired_id = "bucket_test_1:1"
    local expired = actions.retired_callbacks[expired_id]
    assert_true(type(expired) == "table", "expired callback is missing")
    actions:set_retired_expiry(expired_id, expired, 0)
    local entries_before = actions.retired_prune_entries
    assert_equal(actions:prune_retired_callbacks(true), 1,
        "one expired callback was not pruned")
    assert_equal(actions.retired_prune_entries - entries_before, 1,
        "future callbacks were scanned while pruning one expired bucket")
    assert_equal(actions:retired_count(), 99,
        "future callback retention changed")

    entries_before = actions.retired_prune_entries
    assert_equal(actions:prune_retired_callbacks(true), 0,
        "a future expiry bucket was removed early")
    assert_equal(actions.retired_prune_entries, entries_before,
        "a future expiry bucket was scanned early")
    root:teardown("test_complete")
end

local names = {}
for name in pairs(tests) do
    names[#names + 1] = name
end
table.sort(names)

for _, name in ipairs(names) do
    tests[name]()
    io.write("MOCK_TEST PASS ", name, "\n")
end
io.write("MOCK_TEST_SUMMARY PASS count=", tostring(#names), "\n")
