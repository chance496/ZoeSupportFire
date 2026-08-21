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
assert_true(mock.native_attack_requests >= 1,
    "the finish tail still re-engages the native attack chain")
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
now = now + 6
assert_true(root2:observe_weapon_service(
    root2.observation_context,
    "test_settle_elapsed"
).ok, "salvo reservation 2")
assert_true(root2.missile_salvo.action_id ~= nil, "salvo reservation 2")

invoke2(EQUIP_STEP_KEY)

-- ③ verify-first: Add 없이 선판독으로 등록이 통과하고 살보가 완주한다.
assert_equal(mock2.weapon_map_add_calls, 0,
    "a prepatched map must never be written")
assert_true(contains_log("normal_route=preexisting"),
    "the preexisting route verdict is logged")
assert_equal(mock2.missile_pull_requests, 1,
    "the salvo fires through the preexisting registration")
assert_equal(root2.missile_salvo.shots_fired_total, 4,
    "the packaged burst completes")
invoke2("missile_salvo:restore_step")
assert_equal(root2.missile_salvo.last_terminal, "COMPLETED",
    "the salvo completes end to end")
assert_true(contains_log("restore_mode=verified"),
    "the mutated salvo still verifies its restore")
assert_true(contains_log("weapon_mutated=true"),
    "the completed salvo declares its mutation")

assert_true(root2:teardown("registration_failure_part2").ok, "teardown 2")

print(
    "P2_SALVO_REGISTRATION_FAILURE_TEST PASS "
        .. "no_mutation_cancel=zero_weapon_touch "
        .. "registration_diagnostics=error_strings_preserved "
        .. "verify_first=preexisting_map_passes_without_add"
)
