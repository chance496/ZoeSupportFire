package.path = "./?.lua;./?/init.lua;" .. package.path

-- 등록 실패 회귀(0.7.1): 2026-08-21 라이브에서 생성기 무기 맵 패치가
-- maps_patched=0 으로 죽었을 때, 취소 경로가 변이 0회인데도 살아있는
-- 소총을 파괴 재생성하고 4.3초 맨손 폴링 창을 만들었다. 이 테스트는
-- 세 가지를 고정한다: ① 변이 게이트 - 등록 실패 취소는 무기 변이
-- 0회 + 폴링 0회로 즉시 종료(restore_mode=no_mutation), ② 등록
-- 진단 - Add 예외 문자열이 이벤트에 남는다, ③ verify-first - 맵이
-- 이미 정답을 담고 있으면(쿡드 CDO 오버라이드) Add 없이 통과한다.
local Bootstrap = require("zsf.bootstrap")
local Mock = require("tests.mocks.native_target_runtime_mock")

local EQUIP_STEP_KEY = "missile_salvo:equip_step"
local NEXT_PULSE_KEY = "missile_salvo:next_pulse"
local SHOT_TIMEOUT_KEY = "missile_salvo:shot_timeout"
local BURST_TERMINAL_KEY = "missile_salvo:burst_terminal"
local BURST_WATCHDOG_KEY = "missile_salvo:burst_watchdog"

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

local function complete_confirmed_salvo(root_value, mock_value, invoke_value,
        label)
    local first_pulse = root_value.actions.entries[NEXT_PULSE_KEY]
    assert_true(first_pulse ~= nil and first_pulse.delay_ms == 450,
        label .. ": the raised launcher is seen before its first missile")
    invoke_value(NEXT_PULSE_KEY)
    for shot = 2, 4 do
        assert_true(root_value.actions.entries[SHOT_TIMEOUT_KEY] == nil,
            label .. ": confirmed shot " .. tostring(shot - 1)
                .. " cancels its 450ms timeout")
        local next_pulse = root_value.actions.entries[NEXT_PULSE_KEY]
        assert_true(next_pulse ~= nil,
            label .. ": pulse " .. tostring(shot) .. " is scheduled")
        assert_equal(next_pulse.delay_ms, 500,
            label .. ": confirmed shots use the 500ms interval")
        invoke_value(NEXT_PULSE_KEY)
    end
    local terminal = root_value.actions.entries[BURST_TERMINAL_KEY]
    assert_true(terminal ~= nil and terminal.delay_ms == 0,
        label .. ": the fourth shot defers terminal weapon mutation")
    assert_true(root_value.actions.entries["missile_salvo:restore_step"] == nil,
        label .. ": restore is absent while still inside the shot boundary")
    invoke_value(BURST_TERMINAL_KEY)
    assert_equal(mock_value.missile_pull_requests, 4,
        label .. ": four independent pulses are requested")
    assert_equal(mock_value.missile_actual_shots, 4,
        label .. ": all four pulses are actually confirmed")
    assert_equal(mock_value.missile_cooldown_reset_requests, 4,
        label .. ": every pulse resets inherited cooldown")
end

-- 1부: Add 가 던지는 세계(라이브 실패 모사).
local now = 1000
local logs = {}
local api, mock = Mock.new({
    combat = {
        candidate_sources = { zoe_native_action = true },
        target_present = false,
    },
    distance_m = 250,
    weapon = {
        generate_immediately = true,
        generation_native_equips = true,
        weapon_map_add_throws = true,
        weapon_map_find_throws_on_absent = true,
    },
})
local started = Bootstrap.start({
    api = api,
    clock = function() return now end,
    environment = {},
    sink = function(line) logs[#logs + 1] = line end,
})
assert_true(started.ok, "runtime starts")
local root = started.value

local function contains_log(needle)
    for _, line in ipairs(logs) do
        if line:find(needle, 1, true) then
            return true
        end
    end
    return false
end

local function invoke(key)
    local entry = root.actions.entries[key]
    assert_true(entry ~= nil, "missing action: " .. tostring(key))
    assert_true(mock:invoke(entry.handle).ok, "action failed: " .. tostring(key))
end

for _ = 1, 6 do
    invoke(root.observation_key)
    if root.zoe.state == "PARTY_ZOE_DEPLOYED" then
        break
    end
end
assert_equal(root.zoe.state, "PARTY_ZOE_DEPLOYED", "Zoe deployment")

mock:set_target_present(true)
mock:invoke_native_target("otomo_controller.AttackForEnemy")
-- 예약은 훅 밖 0ms 액션으로 이관되었다 - 정착 시작은 여기서 펌프한다.
invoke("zsf_native_target_reserve")
now = now + 6
local reserved = root:observe_weapon_service(
    root.observation_context,
    "test_settle_elapsed"
)
assert_true(reserved.ok, "salvo reservation observation")
assert_true(root.missile_salvo.action_id ~= nil, "salvo reservation")

local generations_before = mock.weapon_generation_requests
invoke(EQUIP_STEP_KEY)

-- ① 변이 게이트: 등록 실패 취소는 무기 시스템 무접촉으로 끝난다.
assert_equal(root.missile_salvo.last_terminal, "CANCELLED",
    "the registration failure cancels the salvo")
assert_equal(root.missile_salvo.last_failure_reason,
    "weapon_map_patch_failed", "the cancel reason names the map patch")
assert_equal(mock.weapon_generation_requests, generations_before,
    "a no-mutation cancel must never regenerate the rifle")
assert_equal(mock.missile_pull_requests, 0, "no trigger pull")
assert_equal(root.missile_salvo.record, nil,
    "the record retires synchronously - no restore polling window")
assert_true(root.actions.entries["missile_salvo:restore_step"] == nil,
    "no restore polling is scheduled for a no-mutation cancel")
assert_true(contains_log("restore_mode=no_mutation"),
    "the finish log must declare the no-mutation restore mode")
assert_true(contains_log("weapon_mutated=false"),
    "the finish log must certify zero weapon mutation")
assert_true(contains_log("rifle_class_stable=true"),
    "the untouched rifle counts as stable")
assert_equal(root.missile_salvo_service:is_protection_window(), false,
    "the protection window closes with the immediate finish")
assert_equal(mock.zoe_controller:GetAIActionComponent().tick_enabled, true,
    "her AI is awake again")
assert_true(root.missile_salvo.missile_ready_at > now,
    "the cancel starts the cooldown")

-- ② 등록 진단: 실패 문자열이 이벤트에 남는다.
assert_true(contains_log("event=missile_salvo_registration"),
    "the registration event is logged")
assert_true(contains_log("maps_patched=0"), "the patch count is logged")
assert_true(contains_log("normal_route=patch_failed"),
    "the per-map route verdict is logged")
assert_true(contains_log("mock TMap Add rejected"),
    "the Add exception string is preserved in the event")
assert_true(contains_log("Map key not found."),
    "the Find exception string is preserved in the event")
assert_true(contains_log("generator_class="),
    "the generator class identity is logged")

assert_true(root:teardown("registration_failure_part1").ok, "teardown 1")

-- 2부: 맵이 이미 정답을 담고 태어나는 세계(쿡드 CDO 오버라이드 모사).
-- Add 가 여전히 던져도 verify-first 가 선판독으로 통과해야 한다.
now = 1000
logs = {}
local api2, mock2 = Mock.new({
    combat = {
        candidate_sources = { zoe_native_action = true },
        target_present = false,
    },
    distance_m = 250,
    weapon = {
        generate_immediately = true,
        generation_native_equips = true,
        weapon_map_add_throws = true,
        weapon_map_prepatched = true,
    },
})
local started2 = Bootstrap.start({
    api = api2,
    clock = function() return now end,
    environment = {},
    sink = function(line) logs[#logs + 1] = line end,
})
assert_true(started2.ok, "runtime 2 starts")
local root2 = started2.value

local function invoke2(key)
    local entry = root2.actions.entries[key]
    assert_true(entry ~= nil, "missing action: " .. tostring(key))
    assert_true(mock2:invoke(entry.handle).ok,
        "action failed: " .. tostring(key))
end

for _ = 1, 6 do
    invoke2(root2.observation_key)
    if root2.zoe.state == "PARTY_ZOE_DEPLOYED" then
        break
    end
end
assert_equal(root2.zoe.state, "PARTY_ZOE_DEPLOYED", "Zoe deployment 2")

mock2:set_target_present(true)
mock2:invoke_native_target("otomo_controller.AttackForEnemy")
invoke2("zsf_native_target_reserve")
now = now + 6
assert_true(root2:observe_weapon_service(
    root2.observation_context,
    "test_settle_elapsed"
).ok, "salvo reservation 2")
assert_true(root2.missile_salvo.action_id ~= nil, "salvo reservation 2")

invoke2(EQUIP_STEP_KEY)
complete_confirmed_salvo(root2, mock2, invoke2, "prepatched map")

-- ③ verify-first: Add 없이 선판독으로 등록이 통과하고 살보가 완주한다.
assert_equal(mock2.weapon_map_add_calls, 0,
    "a prepatched map must never be written")
assert_true(contains_log("normal_route=preexisting"),
    "the preexisting route verdict is logged")
assert_equal(mock2.missile_pull_requests, 4,
    "the salvo fires four confirmed pulses through preexisting registration")
assert_equal(root2.missile_salvo.shots_fired_total, 4,
    "the four-confirmation salvo completes")
invoke2("missile_salvo:restore_step")
assert_equal(root2.missile_salvo.last_terminal, "COMPLETED",
    "the salvo completes end to end")
assert_true(contains_log("restore_mode=verified"),
    "the mutated salvo still verifies its restore")
assert_true(contains_log("weapon_mutated=true"),
    "the completed salvo declares its mutation")

assert_true(root2:teardown("registration_failure_part2").ok, "teardown 2")

-- 공용 러너: 3부/4부는 맵 값 형태만 다르고 절차가 같다.
local function run_shape_leg(name, weapon_overrides, checks)
    now = 1000
    logs = {}
    local api_n, mock_n = Mock.new({
        combat = {
            candidate_sources = { zoe_native_action = true },
            target_present = false,
        },
        distance_m = 250,
        weapon = weapon_overrides,
    })
    local started_n = Bootstrap.start({
        api = api_n,
        clock = function() return now end,
        environment = {},
        sink = function(line) logs[#logs + 1] = line end,
    })
    assert_true(started_n.ok, name .. ": runtime starts")
    local root_n = started_n.value
    local function invoke_n(key)
        local entry = root_n.actions.entries[key]
        assert_true(entry ~= nil, name .. ": missing action: " .. tostring(key))
        assert_true(mock_n:invoke(entry.handle).ok,
            name .. ": action failed: " .. tostring(key))
    end
    for _ = 1, 6 do
        invoke_n(root_n.observation_key)
        if root_n.zoe.state == "PARTY_ZOE_DEPLOYED" then
            break
        end
    end
    assert_equal(root_n.zoe.state, "PARTY_ZOE_DEPLOYED",
        name .. ": Zoe deployment")
    mock_n:set_target_present(true)
    mock_n:invoke_native_target("otomo_controller.AttackForEnemy")
    invoke_n("zsf_native_target_reserve")
    now = now + 6
    assert_true(root_n:observe_weapon_service(
        root_n.observation_context,
        "test_settle_elapsed"
    ).ok, name .. ": salvo reservation")
    invoke_n(EQUIP_STEP_KEY)
    checks(root_n, mock_n, invoke_n)
    assert_true(root_n:teardown("registration_shape_" .. name).ok,
        name .. ": teardown")
end

-- 3부: 라이브 빌드 거울 - Find 가 평문 문자열을 돌려주고(2026-08-22
-- 06:03 실증) 쿡드 CDO 가 이미 정답을 담고 있다. Add 없이 preexisting
-- 으로 통과해 발사까지 완주해야 한다.
run_shape_leg("live_mirror", {
    generate_immediately = true,
    generation_native_equips = true,
    weapon_map_add_throws = true,
    weapon_map_find_throws_on_absent = true,
    weapon_map_prepatched = true,
    weapon_map_value_shape = "plain_string",
}, function(root_n, mock_n, invoke_n)
    assert_equal(mock_n.weapon_map_add_calls, 0,
        "live mirror: the prepatched plain-string map is never written")
    assert_true(contains_log("normal_route=preexisting"),
        "live mirror: the plain-string readback resolves preexisting")
    complete_confirmed_salvo(root_n, mock_n, invoke_n, "live mirror")
    assert_equal(mock_n.missile_pull_requests, 4,
        "live mirror: the salvo fires four confirmed pulses")
    assert_equal(root_n.missile_salvo.shots_fired_total, 4,
        "live mirror: the packaged burst completes")
    invoke_n("missile_salvo:restore_step")
    assert_equal(root_n.missile_salvo.last_terminal, "COMPLETED",
        "live mirror: end-to-end completion")
end)

-- 4부: 값 문자열 복원이 불가능한 형태(ToString 없는 불투명 값). Add 가
-- 성공하고 키가 존재하면 관용 통과(patched_unverified_text) - 오항목
-- 방어는 하류 생성 검증이 담당한다.
run_shape_leg("opaque_value", {
    generate_immediately = true,
    generation_native_equips = true,
    weapon_map_value_shape = "no_tostring_userdata",
}, function(root_n, mock_n, invoke_n)
    assert_true(contains_log("normal_route=patched_unverified_text"),
        "opaque value: the tolerant route verdict is logged")
    complete_confirmed_salvo(root_n, mock_n, invoke_n, "opaque value")
    assert_equal(mock_n.missile_pull_requests, 4,
        "opaque value: four pulses fire through tolerant registration")
    assert_equal(root_n.missile_salvo.shots_fired_total, 4,
        "opaque value: the packaged burst completes")
    invoke_n("missile_salvo:restore_step")
    assert_equal(root_n.missile_salvo.last_terminal, "COMPLETED",
        "opaque value: end-to-end completion")
end)

-- 5부: 4번째 실제 발사가 끝내 확인되지 않는 세계. 3발은 절대로
-- 성공이 아니며, 4번째 펄스의 최초 시도 + 최대 3회 재시도를 모두
-- 450ms 확인 타임아웃으로 소진한 뒤 실패 복귀해야 한다.
run_shape_leg("fourth_shot_timeout", {
    generate_immediately = true,
    generation_native_equips = true,
    missile_pull_shot_sequence = {
        true, true, true,
        false, false, false, false,
    },
}, function(root_n, mock_n, invoke_n)
    local launcher = mock_n.shooter_weapon
    invoke_n(NEXT_PULSE_KEY)
    for shot = 2, 3 do
        local next_pulse = root_n.actions.entries[NEXT_PULSE_KEY]
        assert_true(next_pulse ~= nil,
            "fourth timeout: confirmed shot schedules pulse "
                .. tostring(shot))
        assert_equal(next_pulse.delay_ms, 500,
            "fourth timeout: confirmed shots use the 500ms interval")
        invoke_n(NEXT_PULSE_KEY)
    end
    assert_equal(root_n.missile_salvo.shots_fired_total, 3,
        "fourth timeout: only three actual shots are observed")
    assert_equal(root_n.missile_salvo.last_terminal, "NONE",
        "fourth timeout: three shots can never close as success")
    local fourth_pulse = root_n.actions.entries[NEXT_PULSE_KEY]
    assert_true(fourth_pulse ~= nil,
        "fourth timeout: the fourth pulse is scheduled")
    invoke_n(NEXT_PULSE_KEY)
    assert_equal(mock_n.missile_pull_requests, 4,
        "fourth timeout: the initial fourth-shot attempt is made")
    assert_equal(root_n.missile_salvo.shots_fired_total, 3,
        "fourth timeout: a no-shot pull adds no confirmation")
    local active_record = root_n.missile_salvo_service.record
    assert_equal(mock_n.objects.zoe_movement:IsMoveDisabled(), true,
        "fourth timeout: movement remains held while a shot is retried")
    assert_equal(root_n.missile_salvo_service:on_burst_shot(
        active_record,
        {},
        nil
    ), false, "fourth timeout: addressless foreign shot fails closed")
    assert_equal(root_n.missile_salvo.shots_fired_total, 3,
        "fourth timeout: addressless foreign shot is never counted")
    local whole_deadline = root_n.actions.entries[BURST_WATCHDOG_KEY]
    assert_true(whole_deadline ~= nil,
        "fourth timeout: the five-second whole-salvo deadline remains armed")
    assert_equal(whole_deadline.delay_ms, 5000,
        "fourth timeout: whole-salvo deadline is not a partial-success timer")

    local timeout_callbacks = 0
    local previous_timeout_action_id = nil
    while root_n.missile_salvo.last_terminal == "NONE"
        and timeout_callbacks < 5
    do
        local timeout = root_n.actions.entries[SHOT_TIMEOUT_KEY]
        assert_true(timeout ~= nil,
            "fourth timeout: a missing confirmation arms the 450ms timeout")
        assert_equal(timeout.delay_ms, 450,
            "fourth timeout: every confirmation timeout is 450ms")
        assert_true(timeout.action_id ~= previous_timeout_action_id,
            "fourth timeout: every replacement has a unique callback token")
        previous_timeout_action_id = timeout.action_id
        invoke_n(SHOT_TIMEOUT_KEY)
        timeout_callbacks = timeout_callbacks + 1
    end
    assert_equal(timeout_callbacks, 4,
        "fourth timeout: initial attempt plus three retries exhaust cleanly")
    assert_equal(mock_n.missile_pull_requests, 7,
        "fourth timeout: at most three retry pulls are issued")
    assert_equal(mock_n.missile_actual_shots, 3,
        "fourth timeout: retries do not fabricate actual shots")
    assert_equal(root_n.missile_salvo.shots_fired_total, 3,
        "fourth timeout: partial confirmations remain three")
    assert_equal(root_n.missile_salvo.last_terminal, "CANCELLED",
        "fourth timeout: a partial salvo terminates as failure")
    assert_equal(root_n.missile_salvo.last_failure_reason,
        "shot_4_confirmation_timeout",
        "fourth timeout: the failed shot is named")
    assert_equal(launcher.bSalvoFailed_Zoe, true,
        "fourth timeout: launcher telemetry marks the salvo failed")
    assert_equal(launcher.SalvoShotsFired_Zoe, 3,
        "fourth timeout: telemetry never rounds three shots up to four")
    assert_true(root_n.actions.entries[NEXT_PULSE_KEY] == nil,
        "fourth timeout: no future pulse survives failure")
    assert_true(root_n.actions.entries[SHOT_TIMEOUT_KEY] == nil,
        "fourth timeout: no per-shot timeout survives failure")
    assert_true(root_n.actions.entries[BURST_WATCHDOG_KEY] == nil,
        "fourth timeout: whole deadline is cancelled at failure")
    assert_true(not contains_log("status=COMPLETED"),
        "fourth timeout: partial fire is never logged as completed")
    invoke_n("missile_salvo:restore_step")
    assert_true(contains_log("reason=shot_4_confirmation_timeout"),
        "fourth timeout: the finish names the failed confirmation")
    assert_equal(mock_n.objects.zoe_movement:IsMoveDisabled(), false,
        "fourth timeout: failed salvo restoration releases movement")
    assert_true(contains_log("restore_route=regenerated"),
        "fourth timeout: the restore regenerates the rifle")
    assert_equal(mock_n.zoe_controller.ActionsComp.tick_enabled, true,
        "fourth timeout: her AI is awake again")
    local restored = mock_n.shooter_weapon:GetClass():GetFullName()
    assert_true(tostring(restored):find("AssaultRifle", 1, true) ~= nil,
        "fourth timeout: the rifle is back in the shooter slot")
    assert_true(contains_log("restore_mode=verified"),
        "fourth timeout: the restore verifies")
end)

print(
    "P2_SALVO_REGISTRATION_FAILURE_TEST PASS "
        .. "no_mutation_cancel=zero_weapon_touch "
        .. "registration_diagnostics=error_strings_preserved "
        .. "verify_first=preexisting_map_passes_without_add "
        .. "value_shapes=plain_string+opaque_tolerated "
        .. "partial_salvo=fails_after_three_retries"
)
