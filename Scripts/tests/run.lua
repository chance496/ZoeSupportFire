package.path = "./?.lua;./?/init.lua;" .. package.path

local Bootstrap = require("zsf.bootstrap")
local LifecycleDispatcher = require("zsf.lifecycle_dispatcher")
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

local function invoke_party_observer(root, mock)
    local entry = root.actions.entries[root.observation_key]
    assert_true(type(entry) == "table", "party observer action is missing")
    return mock:invoke(entry.handle)
end

local function wake_party_observer(root, scan_budget)
    local wake = root:wake_party_recovery(
        "observer_probe_test",
        scan_budget or 1
    )
    assert_true(wake.ok, "party observer wake failed")
end

local function commit_deployed_observation(root, mock)
    invoke_party_observer(root, mock)
    invoke_party_observer(root, mock)
    assert_equal(root.zoe.deployment_active, true,
        "deployed observer baseline was not committed")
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
    assert_equal(started.value.hooks:count(), 0, "commands registered without removal API")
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

function tests.observer_discovers_zoe_in_every_party_slot()
    for slot_index = 0, 4 do
        local root, _, _, mock, logs = new_runtime({
            active_flag = true,
            party_zoe_slot = slot_index,
            combat = {
                include_active_party_pal = slot_index > 0,
                active_party_pal_slot = 0,
            },
        })
        commit_deployed_observation(root, mock)

        local context = root.observation_context
        assert_equal(root.zoe.handle_count, 1,
            "slot " .. slot_index .. " changed the Zoe handle census")
        assert_equal(root.zoe.primary_slot, slot_index,
            "slot " .. slot_index .. " was not retained as Zoe's primary slot")
        assert_true(type(context) == "table",
            "slot " .. slot_index .. " did not authorize deployed Zoe context")
        assert_equal(context.zoe_party_slot, slot_index,
            "slot " .. slot_index .. " was not published in Zoe context")
        assert_true(context.zoe_handle == mock.objects.handle,
            "slot " .. slot_index .. " selected the wrong party handle")
        assert_true(context.zoe_actor == mock.objects.actor,
            "slot " .. slot_index .. " selected the wrong Zoe actor")
        assert_true(context.zoe_parameter == mock.objects.parameter,
            "slot " .. slot_index .. " selected the wrong Zoe parameter")
        assert_equal(count_event(logs, "zoe_party_probe_inconclusive"), 0,
            "slot " .. slot_index .. " was classified as inconclusive")
        root:teardown("test")
    end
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

function tests.observer_recall_accepts_one_zoe_plus_four_native_null_slots()
    local root, _, _, mock, logs = new_runtime({
        active_flag = true,
        empty_party_slots_native_null = true,
    })
    commit_deployed_observation(root, mock)
    local serial_before = root.deployment_serial
    local null_wrappers_before = mock.party_slot_null_wrapper_count

    mock:set_active_flag(false)
    wake_party_observer(root)
    invoke_party_observer(root, mock)

    assert_equal(mock.party_slot_null_wrapper_count,
        null_wrappers_before + 4,
        "recall scan did not model four native-null party slots")
    assert_equal(root.zoe.handle_count, 1,
        "native-null party slots changed the decoded Zoe census")
    assert_equal(root.deployment_serial, serial_before + 1,
        "native-null party slots prevented the confirmed recall lifetime")
    assert_equal(root.zoe.deployment_active, false,
        "native-null party slots prevented the confirmed recall")
    assert_equal(root.zoe.state, "PARTY_ZOE_RECALLED",
        "native-null party slots changed the recall state")
    assert_equal(root.zoe.probe_retry_pending, false,
        "native-null party slots were classified UNKNOWN")
    assert_equal(count_event(logs, "zoe_party_probe_inconclusive"), 0,
        "native-null party slots emitted an inconclusive warning")
    assert_equal(root.observation_context, nil,
        "confirmed recall retained a raw observation context")

    collectgarbage("collect")
    collectgarbage("collect")
    local retained_wrappers = 0
    for _, wrapper in pairs(mock.party_slot_null_wrappers) do
        if wrapper ~= nil then
            retained_wrappers = retained_wrappers + 1
        end
    end
    assert_equal(retained_wrappers, 0,
        "native-null party wrappers escaped the scan boundary")
    root:teardown("test")
end

function tests.observer_non_null_handle_failures_remain_inconclusive()
    local function assert_unknown(configure, label)
        local root, _, _, mock, logs = new_runtime({ active_flag = true })
        commit_deployed_observation(root, mock)
        root.party_watchdog_degraded = false
        local serial_before = root.deployment_serial

        mock:set_active_flag(false)
        configure(mock)
        wake_party_observer(root)
        invoke_party_observer(root, mock)

        assert_equal(root.deployment_serial, serial_before,
            label .. " advanced the recall lifetime")
        assert_equal(root.zoe.deployment_active, true,
            label .. " cleared committed deployment state")
        assert_equal(root.observation_context, nil,
            label .. " retained a raw context during quarantine")
        assert_equal(root.zoe.context_quarantined, true,
            label .. " did not quarantine context-bound work")
        assert_equal(root.zoe.probe_retry_pending, true,
            label .. " was not classified UNKNOWN")
        assert_equal(count_event(logs, "zoe_party_probe_inconclusive"), 1,
            label .. " did not emit one rate-limited warning")
        root:teardown("test")
    end

    assert_unknown(function(mock)
        mock:set_party_slot_unwrap_failure(true)
    end, "party handle unwrap failure")
    assert_unknown(function(mock)
        mock:set_handle_identity_failure(true)
    end, "party handle identity failure")
end

function tests.observer_single_slot_probe_failure_preserves_committed_deployment()
    local root, _, _, mock = new_runtime({ active_flag = true })
    commit_deployed_observation(root, mock)
    root.party_watchdog_degraded = false
    local context_before = root.observation_context
    local serial_before = root.deployment_serial

    mock:set_slot_probe_failure(true)
    wake_party_observer(root)
    invoke_party_observer(root, mock)

    assert_equal(root.deployment_serial, serial_before,
        "one failed slot census advanced the deployment lifetime")
    assert_equal(root.zoe.deployment_active, true,
        "one failed slot census cleared committed active state")
    assert_true(root.observation_context == nil,
        "one failed slot census retained a raw context during quarantine")
    assert_equal(root.zoe.context_quarantined, true,
        "one failed slot census did not quarantine context-bound work")
    assert_equal(root.zoe.probe_retry_pending, true,
        "one failed slot census did not request a bounded retry")
    local retry = root.actions.entries[root.observation_key]
    assert_true(type(retry) == "table", "probe retry was not scheduled")
    assert_equal(retry.delay_ms, root.party_recovery_interval_ms,
        "the first inconclusive probe skipped the normal recovery cadence")

    mock:set_slot_probe_failure(false)
    invoke_party_observer(root, mock)
    assert_equal(root.deployment_serial, serial_before,
        "probe recovery invented a lifecycle transition")
    assert_equal(root.zoe.probe_retry_pending, false,
        "a conclusive retry did not clear the retry marker")
    assert_equal(root.zoe.context_quarantined, false,
        "probe recovery did not release the context quarantine")
    assert_true(type(root.observation_context) == "table"
            and root.observation_context ~= context_before,
        "probe recovery did not authorize a fresh context")
    assert_equal(root.zoe.probe_recoveries, 1,
        "probe recovery metric was not recorded")
    root:teardown("test")
end

function tests.observer_recalled_active_flag_failure_preserves_false_baseline()
    local root, _, _, mock = new_runtime({ active_flag = false })
    invoke_party_observer(root, mock)
    invoke_party_observer(root, mock)
    assert_equal(root.zoe.deployment_active, false,
        "recalled observer baseline was not committed")
    root.party_watchdog_degraded = false
    local serial_before = root.deployment_serial
    mock:set_active_flag(nil)
    wake_party_observer(root, 1)
    invoke_party_observer(root, mock)

    assert_equal(root.deployment_serial, serial_before,
        "a recalled active-flag failure advanced the lifetime")
    assert_equal(root.zoe.deployment_active, false,
        "a recalled active-flag failure republished the actor as available")
    assert_equal(root.zoe.deployment_baseline_committed, true,
        "a recalled active-flag failure erased the committed baseline")
    assert_equal(root.zoe.state, "PARTY_ZOE_RECALLED",
        "a recalled active-flag failure changed the public lifecycle state")
    assert_equal(root.observation_context, nil,
        "a recalled active-flag failure cached a partial actor context")
    assert_equal(root.zoe.probe_retry_pending, true,
        "a recalled active-flag failure did not request a retry")
    local retry = root.actions.entries[root.observation_key]
    assert_true(type(retry) == "table", "recalled probe retry is missing")
    assert_equal(retry.delay_ms, root.party_recovery_interval_ms,
        "a one-scan lifecycle wake skipped its first 500 ms retry")

    mock:set_active_flag(false)
    invoke_party_observer(root, mock)
    assert_equal(root.zoe.probe_retry_pending, false,
        "recalled active-flag recovery did not clear the retry marker")
    assert_equal(root.zoe.deployment_active, false,
        "recalled active-flag recovery changed the false baseline")
    root:teardown("test")
end

function tests.observer_continuous_slot_probe_failure_uses_bounded_backoff()
    local root, _, _, mock, logs = new_runtime({ active_flag = true })
    commit_deployed_observation(root, mock)
    root.party_watchdog_degraded = false
    local serial_before = root.deployment_serial
    mock:set_slot_probe_failure(true)
    wake_party_observer(root)

    for _ = 1, root.party_recovery_limit + 2 do
        invoke_party_observer(root, mock)
    end

    assert_equal(root.deployment_serial, serial_before,
        "continuous unknown probes invented a recall")
    assert_equal(root.zoe.deployment_active, true,
        "continuous unknown probes cleared committed active state")
    assert_equal(root.party_watchdog_halted, false,
        "an inconclusive probe incorrectly halted recovery")
    local retry = root.actions.entries[root.observation_key]
    assert_true(type(retry) == "table", "degraded probe retry is missing")
    assert_equal(retry.delay_ms, root.party_watchdog_degraded_interval_ms,
        "continuous failures did not enter the bounded degraded cadence")
    assert_true(root.zoe.probe_inconclusive_streak
        >= root.party_recovery_limit,
        "continuous failure streak metric was not retained")
    assert_equal(count_event(logs, "zoe_party_probe_inconclusive"), 1,
        "continuous identical failures were not log-rate-limited")
    root:teardown("test")
end

function tests.observer_complete_empty_census_advances_recall_lifetime()
    local root, _, _, mock = new_runtime({ active_flag = true })
    commit_deployed_observation(root, mock)
    local serial_before = root.deployment_serial
    local scan_events_before = root.lifecycle.scan_events
    mock:set_party_zoe_available(false)
    wake_party_observer(root)
    invoke_party_observer(root, mock)

    assert_equal(root.deployment_serial, serial_before + 1,
        "a complete empty census did not advance the recall lifetime")
    assert_equal(root.zoe.deployment_active, false,
        "a complete empty census did not publish inactive state")
    assert_equal(root.observation_context, nil,
        "a complete empty census retained the deployed context")
    assert_equal(root.zoe.probe_retry_pending, false,
        "complete empty evidence was mislabeled inconclusive")
    assert_equal(root.lifecycle.scan_events, scan_events_before + 1,
        "complete empty evidence did not fan out scan recall cleanup")
    root:teardown("test")
end

function tests.observer_transient_actor_unwrap_failure_preserves_context()
    local root, _, _, mock = new_runtime({ active_flag = true })
    commit_deployed_observation(root, mock)
    root.party_watchdog_degraded = false
    local context_before = root.observation_context
    local serial_before = root.deployment_serial
    mock:set_actor_unwrap_failure(true)
    wake_party_observer(root)
    invoke_party_observer(root, mock)

    assert_equal(root.deployment_serial, serial_before,
        "a failed actor unwrap advanced the recall lifetime")
    assert_equal(root.zoe.deployment_active, true,
        "a failed actor unwrap cleared committed active state")
    assert_true(root.observation_context == nil,
        "a failed actor unwrap retained a raw context during quarantine")
    assert_equal(root.zoe.context_quarantined, true,
        "a failed actor unwrap did not quarantine context-bound work")
    assert_equal(root.zoe.probe_last_inconclusive_reason,
        "zoe_actor_probe_failed",
        "actor unwrap failure metric lost its reason")

    mock:set_actor_unwrap_failure(false)
    invoke_party_observer(root, mock)
    assert_equal(root.zoe.probe_retry_pending, false,
        "actor unwrap recovery did not clear the retry marker")
    assert_equal(root.zoe.context_quarantined, false,
        "actor unwrap recovery did not release the context quarantine")
    assert_true(type(root.observation_context) == "table"
            and root.observation_context ~= context_before,
        "actor unwrap recovery did not authorize a fresh context")
    assert_equal(root.deployment_serial, serial_before,
        "actor unwrap recovery invented a lifecycle transition")
    root:teardown("test")
end

function tests.observer_deployed_actor_disappearance_advances_lifetime()
    local root, _, _, mock = new_runtime({ active_flag = true })
    commit_deployed_observation(root, mock)
    local serial_before = root.deployment_serial
    local scan_events_before = root.lifecycle.scan_events
    mock:set_actor_available(false)
    wake_party_observer(root)
    invoke_party_observer(root, mock)
    assert_equal(root.deployment_serial, serial_before + 1,
        "a vanished deployed actor advances the recall lifetime")
    assert_equal(root.zoe.deployment_active, false,
        "a vanished deployed actor did not publish inactive state")
    assert_equal(root.zoe.probe_retry_pending, false,
        "a confirmed missing actor was mislabeled inconclusive")
    assert_equal(root.lifecycle.scan_events, scan_events_before + 1,
        "actor disappearance dispatches scalar scan lifecycle cleanup")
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

function tests.observer_roster_wake_finishes_recalled_ui_predeployment()
    local root, _, _, mock = new_runtime({
        active_flag = false,
        lifecycle_hook_loaded = true,
        party_zoe = false,
        party_zoe_slot = 2,
    })
    local service = root.helicopter_service
    assert_true(type(service) == "table",
        "helicopter service is unavailable")
    local initial_status = root:status()
    assert_equal(initial_status.lifecycle_deployment_hook_registered, true,
        "status lost the deployment lifecycle hook")
    assert_equal(initial_status.lifecycle_roster_hook_registered, true,
        "status lost the party-roster lifecycle hook")
    root.features.helicopter_enabled = true
    local prime_calls = 0
    local prime_context = nil
    function service:prepare_partner_component_before_deploy(context)
        if prime_context ~= nil then
            return Result.ok(false, "partner_predeployment_current", "test")
        end
        prime_calls = prime_calls + 1
        prime_context = context
        return Result.ok(true, "partner_component_predeployed", "test")
    end

    -- Reach the production bounded-idle state first. A later party edit must
    -- be recovered entirely by the slot-update wake, not by a standing poll.
    local scans = 0
    while root.party_watchdog_halted ~= true and scans < 12 do
        invoke_party_observer(root, mock)
        scans = scans + 1
    end
    assert_equal(root.party_watchdog_halted, true,
        "no-Zoe party did not enter bounded idle")
    assert_equal(root.zoe.state, "NO_PARTY_ZOE",
        "initial no-Zoe party did not settle")
    -- This edit occurs after a real idle interval, not in the same instant as
    -- the preceding synthetic scan. Closely spaced events have a separate
    -- 500 ms floor regression below.
    root.party_recovery_clock = function()
        return root.party_last_scan_at + 1
    end

    prime_calls = 0
    prime_context = nil
    mock:set_party_zoe_available(true)
    mock:set_actor_available(false)
    mock:invoke_hook(
        LifecycleDispatcher.ROSTER_HOOK_PATH,
        "after",
        mock.objects.holder,
        {},
        {}
    )
    local first_wake = root.actions.entries[root.observation_key]
    assert_true(type(first_wake) == "table",
        "party slot update did not schedule immediate recovery")
    assert_equal(first_wake.delay_ms, 0,
        "party slot recovery was not immediate")

    -- A party edit can emit a burst of slot notifications. The callback may
    -- refresh the scalar budget, but it must retain one native delayed action.
    for _ = 1, 2 do
        mock:invoke_hook(
            LifecycleDispatcher.ROSTER_HOOK_PATH,
            "after",
            mock.objects.holder,
            {},
            {}
        )
    end
    assert_equal(root.lifecycle.roster_events, 3,
        "party slot update burst did not reach the roster recovery hook")
    assert_equal(root:status().lifecycle_roster_events, 3,
        "status did not expose the party-roster wake burst")
    assert_true(root.actions.entries[root.observation_key] == first_wake,
        "same-frame party slot wakes were not coalesced")

    -- OnUpdateSlot can precede TryGetIndividualActor publication by one tick.
    -- The first bounded sample must preserve enough budget for two later stable
    -- identity samples instead of entering the ten-second cadence.
    invoke_party_observer(root, mock)
    assert_equal(root.zoe.state, "WAITING_FOR_ACTOR",
        "pre-publication sample invented a Zoe actor")
    assert_equal(root.party_recovery_attempts,
        root.party_recovery_limit - 2,
        "pre-publication sample consumed the identity baseline budget")
    assert_equal(root.party_watchdog_discovery_degraded, false,
        "pre-publication sample entered degraded discovery")
    local publication_retry = root.actions.entries[root.observation_key]
    assert_true(type(publication_retry) == "table",
        "actor publication retry was not scheduled")
    assert_equal(publication_retry.delay_ms, root.party_recovery_interval_ms,
        "actor publication retry used degraded cadence")

    mock:set_actor_available(true)
    invoke_party_observer(root, mock)

    assert_equal(root.zoe.state,
        "WAITING_FOR_INITIAL_DEPLOYMENT_BASELINE",
        "replacement actor skipped its first stable sample")
    assert_equal(root.zoe.deployment_baseline_committed, false,
        "replacement actor committed from one sample")
    assert_equal(root.party_recovery_attempts,
        root.party_recovery_limit - 1,
        "first replacement sample consumed the full recovery budget")
    assert_equal(root.party_watchdog_discovery_degraded, false,
        "first replacement sample entered degraded discovery")
    local retry = root.actions.entries[root.observation_key]
    assert_true(type(retry) == "table",
        "second replacement baseline sample was not scheduled")
    assert_equal(retry.delay_ms, root.party_recovery_interval_ms,
        "second replacement sample was delayed to degraded cadence")
    assert_equal(prime_calls, 0,
        "one-sample replacement context crossed the UI mutation gate")

    invoke_party_observer(root, mock)
    assert_equal(root.zoe.state, "PARTY_ZOE_RECALLED",
        "replacement recalled baseline did not settle")
    assert_equal(root.zoe.deployment_baseline_committed, true,
        "replacement recalled baseline was not committed")
    assert_equal(prime_calls, 1,
        "settled replacement did not predeploy its UI component once")
    assert_true(type(prime_context) == "table",
        "settled replacement predeployment lost its context")
    assert_equal(prime_context.zoe_party_slot, 2,
        "replacement predeployment lost the non-leading party slot")
    assert_equal(prime_calls, 1,
        "settled roster recovery repeated UI component mutation")
    assert_equal(root.party_watchdog_halted, true,
        "successful replacement predeployment did not return to idle")
    root:teardown("test")
end

function tests.observer_roster_burst_keeps_budget_and_scan_rate_bounded()
    local root, _, _, mock = new_runtime({
        active_flag = false,
        lifecycle_hook_loaded = true,
        party_zoe = false,
    })
    local now = 0
    root.party_recovery_clock = function() return now end
    while root.party_watchdog_halted ~= true do
        invoke_party_observer(root, mock)
    end
    local function roster()
        mock:invoke_hook(LifecycleDispatcher.ROSTER_HOOK_PATH, "after",
            mock.objects.holder, {}, {})
    end
    now = 1
    roster()
    assert_equal(root.actions.entries[root.observation_key].delay_ms, 0,
        "first idle roster wake remains immediate")
    invoke_party_observer(root, mock)
    local pending = root.actions.entries[root.observation_key]
    local attempts = root.party_recovery_attempts
    for index = 1, 100 do
        now = 1 + index / 1000
        roster()
    end
    assert_true(root.actions.entries[root.observation_key] == pending,
        "cross-frame slot events replaced the existing 500 ms scan")
    assert_equal(root.party_recovery_attempts, attempts,
        "cross-frame slot events replenished the recovery budget")
    assert_equal(pending.delay_ms, 500,
        "slot burst pulled the retry to zero delay")
    now = 1.5
    invoke_party_observer(root, mock)
    now = 2
    invoke_party_observer(root, mock)
    assert_equal(root.party_watchdog_halted, true,
        "unchanged roster burst failed to exhaust its three-scan budget")
    now = 2.125
    roster()
    pending = root.actions.entries[root.observation_key]
    assert_equal(pending.delay_ms, 375,
        "new post-halt roster event ignored the last actual scan time")
    for _ = 1, 100 do roster() end
    assert_true(root.actions.entries[root.observation_key] == pending,
        "post-halt event storm registered repeated delayed actions")
    assert_equal(root.party_recovery_attempts, root.party_recovery_limit - 3,
        "post-halt event storm changed the admitted burst budget")
    root:teardown("test")
end

function tests.observer_late_roster_identity_retains_stable_sample()
    local root, _, _, mock = new_runtime({
        active_flag = false,
        lifecycle_hook_loaded = true,
        party_zoe = false,
        party_zoe_slot = 2,
    })
    local now = 0
    root.party_recovery_clock = function() return now end
    while root.party_watchdog_halted ~= true do
        invoke_party_observer(root, mock)
    end
    local function roster()
        mock:invoke_hook(LifecycleDispatcher.ROSTER_HOOK_PATH, "after",
            mock.objects.holder, {}, {})
    end
    now = 1
    roster()
    invoke_party_observer(root, mock)
    now = 1.5
    invoke_party_observer(root, mock)
    assert_equal(root.party_recovery_attempts, root.party_recovery_limit - 1,
        "late-roster setup did not reach the last budgeted sample")
    mock:set_party_zoe_available(true)
    roster()
    assert_equal(root.party_recovery_attempts, root.party_recovery_limit - 1,
        "late event reset the whole three-scan burst")
    now = 2
    invoke_party_observer(root, mock)
    assert_equal(root.zoe.state, "WAITING_FOR_INITIAL_DEPLOYMENT_BASELINE",
        "late identity bypassed its first stability sample")
    assert_equal(root.actions.entries[root.observation_key].delay_ms, 500,
        "late identity lost its second stability sample to 10-second backoff")
    now = 2.5
    invoke_party_observer(root, mock)
    assert_equal(root.zoe.state, "PARTY_ZOE_RECALLED",
        "late roster identity did not converge")
    assert_equal(root.party_watchdog_halted, true,
        "settled late identity did not return to bounded idle")
    root:teardown("test")
end

function tests.observer_roster_event_inside_scan_is_deferred_without_reentry()
    local root, _, _, mock = new_runtime({
        active_flag = false,
        lifecycle_hook_loaded = true,
        party_zoe = false,
    })
    local now = 0
    root.party_recovery_clock = function() return now end
    while root.party_watchdog_halted ~= true do
        invoke_party_observer(root, mock)
    end
    local function roster()
        mock:invoke_hook(LifecycleDispatcher.ROSTER_HOOK_PATH, "after",
            mock.objects.holder, {}, {})
    end
    now = 1
    roster()
    invoke_party_observer(root, mock)
    now = 1.5
    invoke_party_observer(root, mock)
    local original_scan = root.observer.scan
    function root.observer:scan()
        local result = original_scan(self)
        self.scan = original_scan
        mock:set_party_zoe_available(true)
        for _ = 1, 100 do roster() end
        assert_equal(root.actions.entries[root.observation_key], nil,
            "native slot callback scheduled recursively inside the active scan")
        return result
    end
    now = 2
    invoke_party_observer(root, mock)
    assert_equal(root.party_observation_in_progress, false,
        "scan completion retained its in-progress latch")
    assert_equal(root.actions.entries[root.observation_key].delay_ms, 500,
        "in-scan roster change bypassed the normal retry interval")
    now = 2.5
    invoke_party_observer(root, mock)
    now = 3
    invoke_party_observer(root, mock)
    assert_equal(root.zoe.state, "PARTY_ZOE_RECALLED",
        "roster change published after a census was lost")
    root:teardown("test")
end

function tests.observer_dirty_roster_during_exhausted_discovery_stays_fast()
    local root, _, _, mock = new_runtime({
        active_flag = false,
        actor_available = false,
        lifecycle_hook_loaded = true,
    })
    local now = 0
    root.party_recovery_clock = function() return now end
    for _ = 1, root.party_recovery_limit do
        invoke_party_observer(root, mock)
    end
    assert_equal(root.zoe.state, "WAITING_FOR_ACTOR",
        "dirty-discovery setup did not retain the unpublished actor")
    local original_scan = root.observer.scan
    function root.observer:scan()
        local result = original_scan(self)
        self.scan = original_scan
        mock:set_actor_available(true)
        mock:invoke_hook(LifecycleDispatcher.ROSTER_HOOK_PATH, "after",
            mock.objects.holder, {}, {})
        return result
    end
    now = 1
    invoke_party_observer(root, mock)
    assert_equal(root.actions.entries[root.observation_key].delay_ms, 500,
        "dirty roster after exhausted discovery fell back to ten seconds")
    assert_equal(root.party_watchdog_discovery_degraded, false,
        "dirty roster fast follow-up was mislabeled degraded")
    now = 1.5
    invoke_party_observer(root, mock)
    now = 2
    invoke_party_observer(root, mock)
    assert_equal(root.zoe.state, "PARTY_ZOE_RECALLED",
        "dirty exhausted discovery did not converge to the published actor")
    root:teardown("test")
end

function tests.observer_roster_clock_failure_is_conservative_and_map_scoped()
    local root, _, _, mock = new_runtime({
        active_flag = false,
        lifecycle_hook_loaded = true,
        party_zoe = false,
    })
    root.party_recovery_clock = function() return 10 end
    while root.party_watchdog_halted ~= true do
        invoke_party_observer(root, mock)
    end
    root.party_recovery_clock = function() error("clock unavailable") end
    local called, result = pcall(root.wake_party_roster_recovery,
        root, "clock_failure", 3)
    assert_true(called and result.ok,
        "clock failure escaped the scalar roster admission boundary")
    assert_equal(root.actions.entries[root.observation_key].delay_ms, 500,
        "clock failure removed the conservative roster rate limit")
    root.actions:cancel(root.observation_key, "test_clock_rewind")
    root.party_recovery_clock = function() return 9 end
    assert_true(root:wake_party_roster_recovery("clock_rewind", 3).ok,
        "rewound clock rejected bounded roster recovery")
    assert_equal(root.actions.entries[root.observation_key].delay_ms, 500,
        "rewound clock produced an early or unbounded delayed action")
    -- Map retirement discards old-world timing, dirty intent and pending work.
    mock:invoke_load_map_pre()
    assert_equal(root.party_last_scan_at, nil,
        "map retirement retained the previous world's scan timestamp")
    assert_equal(root.party_roster_dirty, false,
        "map retirement retained pending roster intent")
    assert_equal(root.party_roster_recovery_active, false,
        "map retirement retained the old roster recovery owner")
    assert_equal(root.party_observation_in_progress, false,
        "map retirement retained an in-progress observation")
    root:teardown("test")
end

function tests.observer_roster_dirty_survives_scan_exception_only_in_same_world()
    for _, retire_map in ipairs({ false, true }) do
        local root, _, _, mock = new_runtime({
            active_flag = false,
            lifecycle_hook_loaded = true,
            party_zoe = false,
        })
        local now = 0
        root.party_recovery_clock = function() return now end
        while root.party_watchdog_halted ~= true do
            invoke_party_observer(root, mock)
        end
        local function roster()
            mock:invoke_hook(LifecycleDispatcher.ROSTER_HOOK_PATH, "after",
                mock.objects.holder, {}, {})
        end
        now = 1
        roster()
        local original_scan = root.observer.scan
        function root.observer:scan()
            self.scan = original_scan
            mock:set_party_zoe_available(true)
            roster()
            if retire_map then
                mock:invoke_load_map_pre()
                -- Even a late stale scalar write cannot cross the world fence.
                root.party_roster_dirty = true
            else
                -- Legitimate census progress can advance the actor token before
                -- a later reflected call throws. Do not fence out its recovery.
                original_scan(self)
            end
            error("expected post-roster scan failure")
        end
        invoke_party_observer(root, mock)
        assert_equal(root.party_observation_in_progress, false,
            "exception left the observation latch held")
        local pending = root.actions.entries[root.observation_key]
        if retire_map then
            assert_equal(pending, nil,
                "failed old-world observation scheduled work into map retirement")
        else
            assert_true(type(pending) == "table",
                "failed observation lost its only coalesced roster wake")
            assert_equal(pending.delay_ms, 500,
                "failed observation recovery did not preserve the scan-rate floor")
            now = 1.5
            invoke_party_observer(root, mock)
            assert_equal(root.zoe.state, "PARTY_ZOE_RECALLED",
                "exception recovery failed to finish the new actor's baseline")
        end
        root:teardown("test")
    end
end

function tests.observer_lifecycle_wake_retains_second_identity_sample()
    local root, _, _, mock = new_runtime({
        active_flag = false,
        lifecycle_hook_loaded = true,
    })
    local scans = 0
    while root.party_watchdog_halted ~= true and scans < 12 do
        invoke_party_observer(root, mock)
        scans = scans + 1
    end
    assert_equal(root.party_watchdog_halted, true,
        "initial recalled baseline did not enter bounded idle")

    mock:replace_actor(9002)
    wake_party_observer(root, 2)
    invoke_party_observer(root, mock)
    assert_equal(root.zoe.state,
        "WAITING_FOR_INITIAL_DEPLOYMENT_BASELINE",
        "lifecycle replacement skipped its first stable sample")
    assert_equal(root.party_watchdog_discovery_degraded, false,
        "lifecycle replacement entered degraded discovery after one sample")
    local retry = root.actions.entries[root.observation_key]
    assert_true(type(retry) == "table",
        "lifecycle replacement lost its second stable sample")
    assert_equal(retry.delay_ms, root.party_recovery_interval_ms,
        "lifecycle replacement delayed its second sample to 10 seconds")
    invoke_party_observer(root, mock)
    assert_equal(root.zoe.state, "PARTY_ZOE_RECALLED",
        "lifecycle replacement did not commit two stable samples")
    assert_equal(root.zoe.deployment_baseline_committed, true,
        "lifecycle replacement baseline was not committed")
    root:teardown("test")
end

function tests.observer_post_recalled_baseline_transitions_immediately()
    local root, _, _, mock, logs = new_runtime({ active_flag = false })
    invoke_observer(mock)
    invoke_observer(mock)
    local stable_generation = root.actor_generation
    local stable_deployment_serial = root.deployment_serial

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
        root.deployment_serial,
        stable_deployment_serial + 2,
        "recall/deploy lifetime changed without a deployment fence"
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
    local stable_deployment_serial = root.deployment_serial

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
    assert_equal(root.deployment_serial, stable_deployment_serial + 2,
        "deploy/recall lifetime did not advance twice")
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
    assert_equal(root.zoe.state, "PARTY_ZOE_RECALLED",
        "invalid recalled actor changed the committed false state")
    assert_equal(
        mock.active_flag_calls,
        2,
        "invalid actor was used for deployment evidence"
    )
    mock.world_ready = false
    invoke_observer(mock)

    assert_equal(root.zoe.state, "PARTY_ZOE_RECALLED",
        "world teardown changed committed lifecycle state without evidence")
    assert_equal(root.zoe.context_quarantined, true,
        "world teardown did not quarantine context-bound work")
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

    root:reset("prepare_deployment_change")
    action_handle, action = mock:current_action()
    local stale_deployment = action.callback
    root:advance_deployment_serial(false, "test_recall")
    mock.delayed[action_handle] = nil
    stale_deployment()
    assert_equal(root.observer.scan_count, 0,
        "stale deployment callback performed work")
    assert_equal(root.actions.stale_deployment_callback_noops, 1,
        "stale deployment callback was not counted")
    assert_equal(root:status().stale_deployment_callback_noops, 1,
        "runtime status did not expose the deployment fence")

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

function tests.cancelled_native_guards_release_user_callback_upvalues()
    local root, _, _, mock = new_runtime()
    local weak_payloads = setmetatable({}, { __mode = "v" })
    local function callback_with_payload(slot)
        local payload = { slot = slot }
        weak_payloads[slot] = payload
        return function()
            return payload
        end
    end
    local function collect()
        collectgarbage("collect")
        collectgarbage("collect")
    end

    do
        local callback = callback_with_payload("once")
        local token = root:make_actor_token(root:next_action_id())
        assert_true(root.actions:schedule(
            "raw_upvalue_once", 60000, token, callback
        ).ok, "raw-upvalue one-shot schedules")
        callback = nil
    end
    collect()
    assert_true(weak_payloads.once ~= nil,
        "live one-shot keeps its user callback payload")
    assert_true(root.actions:cancel(
        "raw_upvalue_once", "recall_test"
    ).ok, "raw-upvalue one-shot cancels")
    collect()
    assert_equal(weak_payloads.once, nil,
        "retired one-shot guard releases user callback upvalues")

    do
        local callback = callback_with_payload("loop")
        local token = root:make_actor_token(root:next_action_id())
        assert_true(root.actions:schedule_loop(
            "raw_upvalue_loop", 100, token, callback
        ).ok, "raw-upvalue loop schedules")
        callback = nil
    end
    collect()
    assert_true(weak_payloads.loop ~= nil,
        "live loop keeps its user callback payload")
    assert_true(root.actions:cancel(
        "raw_upvalue_loop", "recall_test"
    ).ok, "raw-upvalue loop cancels")
    collect()
    assert_equal(weak_payloads.loop, nil,
        "retired loop guard releases user callback upvalues")

    local stale_handle = nil
    do
        local callback = callback_with_payload("stale_deployment")
        local token = root:make_actor_token(root:next_action_id())
        assert_true(root.actions:schedule(
            "raw_upvalue_stale_deployment", 60000, token, callback
        ).ok, "deployment-owned raw callback schedules")
        stale_handle = root.actions.entries
            .raw_upvalue_stale_deployment.handle
        callback = nil
    end
    collect()
    assert_true(weak_payloads.stale_deployment ~= nil,
        "current deployment keeps its callback payload")
    local releases_before_advance =
        root.actions.deployment_callback_releases
    root:advance_deployment_serial(false, "raw_upvalue_recall_test")
    collect()
    assert_equal(weak_payloads.stale_deployment, nil,
        "deployment advance releases raw callback without native cancellation")
    assert_true(root.actions.deployment_callback_releases
        >= releases_before_advance + 1,
        "deployment callback release is counted")
    assert_true(mock:invoke(stale_handle).ok,
        "retired native guard remains safely callable")

    local stale_actor_handle = nil
    do
        local callback = callback_with_payload("stale_actor")
        local token = root:make_actor_token(root:next_action_id())
        assert_true(root.actions:schedule(
            "raw_upvalue_stale_actor", 60000, token, callback
        ).ok, "actor-owned raw callback schedules")
        stale_actor_handle = root.actions.entries
            .raw_upvalue_stale_actor.handle
        callback = nil
    end
    collect()
    assert_true(weak_payloads.stale_actor ~= nil,
        "current actor keeps its callback payload")
    root:advance_actor_generation()
    collect()
    assert_equal(weak_payloads.stale_actor, nil,
        "actor replacement releases raw callback without native cancellation")
    assert_true(root.actions.actor_callback_releases >= 1,
        "actor callback release is counted")
    assert_true(mock:invoke(stale_actor_handle).ok,
        "retired actor guard remains safely callable")
    root:teardown("test_complete")
end

function tests.looping_callbacks_reuse_one_native_action()
    local root, _, _, mock = new_runtime()
    local iterations = 0
    local retired_before = root.actions:retired_count()
    local token = root:make_actor_token(root:next_action_id())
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

    root:advance_deployment_serial(false, "test_loop_recall")
    assert_true(mock:invoke(handle).ok,
        "stale deployment loop callback failed to retire")
    assert_equal(iterations, 2,
        "stale deployment loop performed another iteration")
    assert_equal(root.actions.entries.test_native_loop, nil,
        "stale deployment loop retained its registry entry")
    assert_equal(mock.delayed[handle], nil,
        "stale deployment loop retained its native action")
    assert_equal(root.actions.stale_deployment_callback_noops, 1,
        "stale deployment loop was not counted")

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

function tests.cancelled_callback_guard_is_short_and_bounded()
    local root = new_runtime()
    local actions = root.actions
    local token = root:make_runtime_token(root:next_action_id())
    assert_true(actions:schedule(
        "long_delay_cancel_guard",
        60000,
        token,
        function() end
    ).ok, "long-delay callback did not schedule")
    local before = os.time()
    assert_true(actions:cancel(
        "long_delay_cancel_guard",
        "guard_window_test"
    ).ok, "long-delay callback did not cancel")
    local retired = actions.retired_callbacks[
        "long_delay_cancel_guard:" .. tostring(token.action_id)
    ]
    assert_true(type(retired) == "table",
        "cancelled callback guard was not retained")
    assert_true(retired.expires_at - before <= 3,
        "cancelled callback mirrored its original long delay")

    for index = 1, 400 do
        actions:retire_callback(
            "bounded_guard_" .. tostring(index),
            {
                action_id = index,
                callback = function() end,
            },
            60
        )
    end
    assert_equal(actions:retired_count(), 256,
        "retired callback hard cap was not enforced")
    assert_true(actions.retired_cap_evictions >= 145,
        "retired callback cap evictions were not counted")
    assert_equal(actions.retired_callbacks["bounded_guard_1:1"], nil,
        "oldest retired callback survived hard-cap eviction")
    assert_true(type(actions.retired_callbacks["bounded_guard_400:400"])
        == "table", "newest retired callback was evicted")
    root:teardown("test_complete")
end

function tests.production_entrypoint_preserves_slot_safe_party_observation()
    local original = package.loaded["zsf.deferred_bootstrap"]
    local captured, starts = nil, 0
    package.loaded["zsf.deferred_bootstrap"] = { start = function(options)
        captured, starts = options, starts + 1
    end }
    local loaded, failure = pcall(dofile, "main.lua")
    package.loaded["zsf.deferred_bootstrap"] = original
    assert_true(loaded, tostring(failure))
    assert_equal(starts, 1, "production must start exactly once")
    assert_equal(captured.party_roster_hook_enabled, false,
        "production must not wrap the native party-slot function")
    assert_equal(captured.party_watchdog_profile, "CONTROL",
        "production must retain the tested 500ms observation route")
    assert_equal(captured.glider_probe_enabled, false,
        "production must not keep temporary glider diagnostics")
    assert_equal(captured.diagnostics_enabled, false, "diagnostics must be off")
    assert_equal(captured.performance_profiler_enabled, false, "profiler must be off")
    assert_equal(captured.log_level, "WARN", "production must retain safety logs")
    for _, feature in ipairs({ "helicopter_enabled", "dodge_counter_enabled",
        "missile_salvo_enabled", "voice_enabled", "asset_warmup_enabled" }) do
        assert_equal(captured[feature], true, "production disabled " .. feature)
    end

    local api, mock = MockUE4SS.new({
        active_flag = false, party_zoe = false, party_zoe_slot = 2,
        lifecycle_hook_loaded = true,
    })
    captured.api, captured.environment = api, {}
    captured.sink = function() end
    local started = Bootstrap.start(captured)
    assert_true(started.ok, "actual production options must start")
    local root = started.value
    assert_equal(root.lifecycle_dispatcher.roster_registered, false,
        "production registered the roster hook")
    assert_equal(mock.hooks[LifecycleDispatcher.ROSTER_HOOK_PATH], nil,
        "native slot wrapper was registered despite production options")
    assert_equal(root.glider_probe, nil, "production constructed the probe")
    local probe_calls = 0
    root.glider_probe = { sample = function()
        probe_calls = probe_calls + 1
        error("production must not read the diagnostic glider fields")
    end }
    for _ = 1, 40 do invoke_party_observer(root, mock) end
    assert_equal(root.party_watchdog_halted, false,
        "production observer stopped before a later party change")
    assert_equal(root.actions.entries[root.observation_key].delay_ms, 500,
        "production party-change detection slowed down")

    local primes = 0
    root.helicopter_service.prepare_partner_component_before_deploy = function(_, context)
        primes = primes + 1
        assert_equal(context.zoe_party_slot, 2, "production lost nonleading Zoe")
        return Result.ok(true, "partner_component_predeployed")
    end
    mock:set_party_zoe_available(true)
    invoke_party_observer(root, mock)
    invoke_party_observer(root, mock)
    assert_true(primes > 0, "production defaults broke later party UI preparation")
    assert_equal(probe_calls, 0, "disabled diagnostics still sampled")
    root:teardown("test")
end

function tests.glider_isolation_keeps_party_ui_without_native_roster_hook()
    local api, mock = MockUE4SS.new({
        active_flag = false, party_zoe = false, party_zoe_slot = 2,
        lifecycle_hook_loaded = true,
    })
    local started = Bootstrap.start({
        api = api, environment = {}, sink = function() end,
        missile_salvo_enabled = false, glider_probe_enabled = true,
        party_roster_hook_enabled = false,
        party_watchdog_profile = Runtime.PARTY_WATCHDOG_PROFILES.CONTROL,
    })
    assert_true(started.ok, "glider isolation starts")
    local root = started.value
    assert_equal(root.lifecycle_dispatcher.roster_registered, false,
        "isolation installed the native roster wrapper")
    assert_equal(mock.hooks[LifecycleDispatcher.ROSTER_HOOK_PATH], nil,
        "isolation must skip registration, not merely noop its callback")
    local phases, snapshots = {}, {}
    root.glider_probe = { sample = function(_, context, phase)
        phases[#phases + 1] = phase
        snapshots[#snapshots + 1] = context.glider_probe_roster
        if #phases == 1 then error("diagnostic read failure") end
        return Result.ok(false, "test_snapshot")
    end }
    invoke_party_observer(root, mock)
    assert_equal(root.party_watchdog_halted, false,
        "isolation lost the non-hook party-change fallback")
    assert_equal(root.actions.entries[root.observation_key].delay_ms, 500,
        "isolation fallback must remain at 500 ms")
    assert_equal(phases[1], "before_zoe_prepare", "first probe phase")
    assert_equal(phases[2], "after_zoe_dispatch", "failed probe blocked dispatch")
    assert_equal(#snapshots[1], 5, "probe did not reuse all five scalar slots")

    local primes = 0
    root.features.helicopter_enabled = true
    root.helicopter_service.prepare_partner_component_before_deploy = function(_, context)
        primes = primes + 1
        assert_equal(context.zoe_party_slot, 2, "UI prep lost nonleading Zoe")
        return Result.ok(true, "partner_component_predeployed")
    end
    mock:set_party_zoe_available(true)
    invoke_party_observer(root, mock)
    invoke_party_observer(root, mock)
    assert_true(primes > 0, "roster hook isolation broke recalled UI preparation")
    local roster = snapshots[#snapshots]
    assert_equal(roster[3].character_id, "GrassBoss", "reused census lost Zoe ID")
    assert_equal(roster[3].slot, 2, "reused census lost zero-based slot")
    local previous = #phases
    root.glider_probe_enabled = false
    invoke_party_observer(root, mock)
    assert_equal(#phases, previous, "disabled diagnostic still sampled")
    root:teardown("test")
end

function tests.glider_probe_census_preserves_non_zoe_species()
    local api, mock = MockUE4SS.new({ character_id = "Eagle", active_flag = false })
    local started = Bootstrap.start({
        api = api, environment = {}, sink = function() end,
        missile_salvo_enabled = false, glider_probe_enabled = true,
    })
    assert_true(started.ok, "Eagle census starts")
    local root, snapshot = started.value, nil
    root.glider_probe = { sample = function(_, context)
        snapshot = context.glider_probe_roster
        return Result.ok(false, "test_snapshot")
    end }
    invoke_party_observer(root, mock)
    assert_equal(snapshot[1].character_id, "Eagle", "non-Zoe ID was discarded")
    assert_equal(root.zoe.state, "NO_PARTY_ZOE", "diagnostic changed Zoe eligibility")
    root:teardown("test")
end

function tests.hot_path_result_and_logger_contract()
    assert_true(require("tests.hot_path_contract").run(Result, Logger),
        "result/logger optimization changed the contract")
end

function tests.party_preset_recovery_regression()
    dofile("tests/p2_party_recovery_test.lua")
end

function tests.helicopter_teleport_regression()
    dofile("tests/p3_helicopter_teleport_test.lua")
end

function tests.helicopter_map_reentry_regression()
    dofile("tests/p3_helicopter_map_reentry_test.lua")
end

function tests.review_combat_regression()
    dofile("tests/p2_combat_review_regression_test.lua")
end

function tests.review_lifecycle_recovery_regression()
    dofile("tests/p3_review_lifecycle_recovery_test.lua")
end

function tests.optional_release_diagnostics_regression()
    dofile("tests/p2_optional_diagnostics_test.lua")
end

function tests.voice_subsecond_clock_regression()
    dofile("tests/p2_voice_clock_test.lua")
end

function tests.self_review_combat_regression()
    dofile("tests/p2_self_review_combat_test.lua")
end

function tests.self_review_infra_regression()
    dofile("tests/p2_self_review_infra_test.lua")
end

function tests.self_review_lifetime_regression()
    dofile("tests/p3_self_review_lifetime_test.lua")
end

function tests.combat_compatibility_regression()
    dofile("tests/p2_combat_compatibility_test.lua")
end

function tests.voice_compatibility_regression()
    dofile("tests/p2_compat_infra_test.lua")
end

function tests.helicopter_compatibility_regression()
    dofile("tests/p3_compat_helicopter_test.lua")
end

function tests.party_probe_backoff_regression()
    dofile("tests/p2_party_probe_backoff_test.lua")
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
