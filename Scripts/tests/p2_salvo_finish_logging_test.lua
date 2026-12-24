package.path = "./?.lua;./?/init.lua;" .. package.path

-- Optional baseline module is only used by the independent optimization audit.
if arg and arg[1] and arg[1] ~= "" then
    package.loaded["zsf.combat.missile_salvo"] = dofile(arg[1])
end
local inspect_baseline = arg and arg[2] == "inspect"
local Bootstrap = require("zsf.bootstrap")
local Mock = require("tests.mocks.native_target_runtime_mock")
local Result = require("zsf.result")

local function assert_equal(actual, expected, label)
    assert(actual == expected, label .. ": expected=" .. tostring(expected)
        .. " actual=" .. tostring(actual))
end

local function run_case(level, fail_cooldown, legacy_logger)
    local now, logs = 1000, {}
    local api, mock = Mock.new({
        combat = {
            candidate_sources = { zoe_native_action = true },
            target_present = false,
        },
        distance_m = 250,
        release_trigger_leaves_shooting = true,
        weapon = { generate_immediately = true, generation_native_equips = true },
    })
    local started = Bootstrap.start({
        api = api, clock = function() return now end,
        environment = {}, log_level = level,
        sink = function(line) logs[#logs + 1] = line end,
    })
    assert(started.ok, "runtime starts")
    local root, service = started.value, started.value.missile_salvo_service
    local terminal = false
    local snapshot_calls, generator_calls = 0, 0
    local original_snapshot = service.weapon_invariant_snapshot
    service.weapon_invariant_snapshot = function(self, ...)
        if terminal then snapshot_calls = snapshot_calls + 1 end
        return original_snapshot(self, ...)
    end
    local original_generator_class = service.generator_weapon_class_name
    service.generator_weapon_class_name = function(self, ...)
        if terminal then generator_calls = generator_calls + 1 end
        return original_generator_class(self, ...)
    end
    local original_end = service.restore_end
    service.restore_end = function(self, ...)
        terminal = true
        local result = original_end(self, ...)
        terminal = false
        return result
    end
    local function invoke(key)
        local entry = assert(root.actions.entries[key], "missing action " .. key)
        assert(mock:invoke(entry.handle).ok, "invoke " .. key)
    end
    for _ = 1, 6 do
        invoke(root.observation_key)
        if root.zoe.state == "PARTY_ZOE_DEPLOYED" then break end
    end
    assert_equal(root.zoe.state, "PARTY_ZOE_DEPLOYED", "deployment")
    local original_rifle_class = tostring(mock.shooter_weapon:GetClass():GetFullName())
    mock:set_target_present(true)
    mock:invoke_native_target("otomo_controller.AttackForEnemy")
    invoke("zsf_native_target_reserve")
    now = now + 6
    assert(root:observe_weapon_service(root.observation_context, "finish_log_audit").ok)
    for _ = 1, 3 do
        if root.actions.entries["missile_salvo:equip_step"] then
            invoke("missile_salvo:equip_step")
        end
    end
    for _ = 1, 3 do invoke("missile_salvo:next_pulse") end
    invoke("missile_salvo:burst_terminal")
    if fail_cooldown then
        service.start_cooldown = function()
            return Result.err("injected_cooldown_failure", "audit failure", "audit")
        end
    end
    if legacy_logger then
        local logger = service.logger
        service.logger = {
            emit = function(_, ...) return logger:emit(...) end,
            result = function(_, ...) return logger:result(...) end,
        }
    end
    local actions = mock.zoe_controller:GetAIActionComponent()
    actions.tick_enabled = false
    invoke("missile_salvo:restore_step")
    assert_equal(root.missile_salvo.state, "IDLE", "terminal state")
    assert_equal(root.missile_salvo.last_terminal, "COMPLETED", "four-shot terminal")
    assert_equal(mock.missile_actual_shots, 4, "actual shots")
    assert_equal(mock.weapon_generation_requests, 2, "paired weapon generation")
    assert_equal(service.record, nil, "terminal record retires")
    assert_equal(service:is_protection_window(), false, "protection released")
    assert_equal(actions.tick_enabled, true, "AI tick restored")
    assert_equal(tostring(mock.shooter_weapon:GetClass():GetFullName()),
        original_rifle_class, "rifle restored by original verification")
    assert(mock.native_attack_requests >= 1, "AI re-engaged")
    assert_equal(mock.objects.shooter.bIsShooting, false, "trigger latch released")
    if not fail_cooldown then
        assert(root.missile_salvo.missile_ready_at > now, "cooldown starts")
    end
    local finish_line, warning = nil, false
    for _, line in ipairs(logs) do
        if line:find("event=missile_salvo_finish|", 1, true) then finish_line = line end
        if line:find("event=missile_cooldown_start_failed|", 1, true) then warning = true end
    end
    local info_enabled = level == "INFO"
    assert_equal(finish_line ~= nil, info_enabled, "finish log visibility")
    if fail_cooldown then
        assert_equal(warning, true, "cooldown WARN survives diagnostic filtering")
    end
    local report = "FINISH_AUDIT level=" .. level
        .. " cooldown_failure=" .. tostring(fail_cooldown)
        .. " legacy_logger=" .. tostring(legacy_logger)
        .. " snapshots=" .. snapshot_calls .. " generator_class_reads=" .. generator_calls
        .. " shots=" .. mock.missile_actual_shots
        .. " generations=" .. mock.weapon_generation_requests
        .. " native_attacks=" .. mock.native_attack_requests
        .. " cooldown=" .. tostring(root.missile_salvo.missile_ready_at)
    print(report)
    if finish_line then print((finish_line:gsub("[\r\n]+$", ""))) end
    if not inspect_baseline then
        assert_equal(snapshot_calls, info_enabled and 1 or 0, "terminal diagnostic snapshots")
        assert_equal(generator_calls, info_enabled and 1 or 0, "terminal diagnostic generator reads")
    end
    -- The delayed safety repair still executes with INFO disabled.
    mock.shooter_weapon = nil
    mock.objects.shooter.bIsShooting = true
    local repairs_before = mock.change_is_shooting_requests
    invoke("missile_salvo:post_release_probe")
    assert_equal(mock.objects.shooter.bIsShooting, false, "post-release unarmed repair")
    assert(mock.change_is_shooting_requests > repairs_before, "paired trigger repair")
    assert(root:teardown("finish_logging_test").ok)
end

run_case("INFO", false, false)
run_case("WARN", false, false)
run_case("ERROR", false, false)
run_case("OFF", false, false)
run_case("WARN", true, false)
run_case("INFO", false, true)
print("PASS p2_salvo_finish_logging_test")
