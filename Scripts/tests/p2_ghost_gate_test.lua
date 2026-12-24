package.path = "./?.lua;./?/init.lua;" .. package.path

-- 유령 게이트 회귀(0.8.31): 난전 살보 침묵의 근본이던 세 결함을 고정한다.
-- ① 헤이트 신기루(hate_elsewhere)에도 현재 액션 표적이 캐시와 일치하면
--    교전 실증(engaged_by_action)으로 예약이 진행된다.
-- ② 현재 액션이 다른 적을 물면 정본 수락 경로로 재표적한다
--    (action_retarget - 직접 캐시 기입 금지).
-- ③ 전투 중 청산은 재관측 웨이크를 걸어 사슬을 잇고, 평시(Standby/
--    Follow) 청산은 걸지 않는다. 어떤 재시도도 실쿨다운(missile_ready_at)
--    을 건드리지 않는다(0.8.30 정착 단축 회귀 방지).
local Bootstrap = require("zsf.bootstrap")
local Mock = require("tests.mocks.native_target_runtime_mock")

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

local function count_log(needle)
    local count = 0
    for _, line in ipairs(logs) do
        if line:find(needle, 1, true) then
            count = count + 1
        end
    end
    return count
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

-- 표적 획득 + 정착 무장. 헤이트는 아직 전부 판독 불가(fail-open)라
-- 유령 게이트를 통과한다.
mock:set_target_present(true)
mock:invoke_native_target("otomo_controller.AttackForEnemy")
invoke("zsf_native_target_reserve")
assert_true(root.missile_salvo.missile_ready_at > now,
    "the settle delay must be armed")
local settle_ready_at = root.missile_salvo.missile_ready_at
now = now + 6

local observer = root.native_target_observer
assert_true(observer ~= nil, "native target observer must exist")
local zoe_component = mock.zoe_controller:GetAIActionComponent()
local zoe_current = zoe_component:GetCurrentAction_BP()
assert_true(zoe_current ~= nil, "the base mock current action must exist")

local third_actor = { address = 9971 }
function third_actor:IsValid() return true end
function third_actor:GetAddress() return self.address end

local function observe(reason)
    return root:observe_weapon_service(root.observation_context, reason)
end

-- [1] 평시 청산: no_active_hate + Standby 액션 -> 재시도 없이 청산.
mock.target_hate_readable = true
mock.target_most_hate = nil
mock.zoe_hate_readable = true
mock.zoe_most_hate = nil
zoe_current.TargetActor = nil
zoe_current.GetClass = function()
    return {
        IsValid = function() return true end,
        GetFullName = function()
            return "BlueprintGeneratedClass /Game/Pal/Blueprint/Controller/"
                .. "AIAction/Otomo/BP_AIAction_OtomoStandby."
                .. "BP_AIAction_OtomoStandby_C"
        end,
    }
end
observe("test_peace_clear")
assert_true(count_log("missile_salvo_ghost_target_cleared") == 1,
    "the peace ghost check must clear the target")
assert_true(count_log("retry_armed=false") >= 1,
    "the peace clear must not arm a retry")
assert_equal(count_log("probe_retry_armed"), 0,
    "no probe retry may be armed at peace")
assert_equal(root.combat.selected_target_address, nil,
    "the peace clear must empty the cache")
assert_equal(root.missile_salvo.missile_ready_at, settle_ready_at,
    "the clear must not touch the real cooldown")

-- [2] 전투 중 청산: 전투 계급 액션(무표적) -> 청산하되 재관측 웨이크.
mock:invoke_native_target("otomo_controller.AttackForEnemy")
assert_true(root.combat.selected_target_address ~= nil,
    "the hook must reseed the cache")
observer.probe_retry_streak = 0
zoe_current.GetClass = function()
    return {
        IsValid = function() return true end,
        GetFullName = function()
            return "Class /Script/Pal.PalAIActionCombat_Standard"
        end,
    }
end
zoe_current.TargetActor = nil
observe("test_in_combat_clear")
assert_true(count_log("missile_salvo_ghost_target_cleared") == 2,
    "the in-combat ghost check must still clear the stale target")
assert_true(count_log("retry_armed=true") >= 1,
    "the in-combat clear must arm the chain-keeping retry")
assert_true(count_log("probe_retry_armed") >= 1,
    "the retry wake must be armed for the probe to re-acquire")
assert_equal(root.missile_salvo.missile_ready_at, settle_ready_at,
    "the retry must be a pure wake - the real cooldown is untouched")

-- [3] 액션 재표적: 현재 액션이 다른 교전 적을 물면 정본 수락 경로로
-- 캐시를 갈아탄다.
mock:invoke_native_target("otomo_controller.AttackForEnemy")
observer.probe_retry_streak = 0
local second_enemy = { address = 9972 }
function second_enemy:IsValid() return true end
function second_enemy:GetAddress() return self.address end
-- 정본 수락(Safety)이 요구하는 생존·사망 증거 표면.
function second_enemy:GetActiveActorFlag() return true end
local second_parameter = { address = 9975 }
function second_parameter:IsValid() return true end
function second_parameter:GetAddress() return self.address end
function second_parameter:IsDead() return false end
function second_enemy:GetCharacterParameterComponent()
    return second_parameter
end
local second_hate_system = { address = 9973 }
function second_hate_system:IsValid() return true end
function second_hate_system:FindMostHateTarget() return third_actor end
local second_controller = { address = 9974 }
function second_controller:IsValid() return true end
function second_controller:GetHateSystem() return second_hate_system end
function second_enemy:GetController() return second_controller end
mock.target_most_hate = third_actor
zoe_current.TargetActor = second_enemy
local retarget_result = observe("test_action_retarget")
assert_true(retarget_result.ok, "the retarget observation must not error")
assert_true(count_log("route=action_retarget") >= 1,
    "the ghost gate must retarget to the current action's enemy")
assert_equal(root.combat.selected_target_address, tostring(9972),
    "the cache must adopt the action target through the canonical accept")
assert_equal(root.missile_salvo.missile_ready_at, settle_ready_at,
    "the retarget must not touch the real cooldown")

-- [4] 교전 실증: 현재 액션이 캐시 표적(hate_elsewhere 신기루)을 그대로
-- 물고 있으면 예약이 진행되어 살보가 무장된다.
observer.probe_retry_streak = 0
zoe_current.TargetActor = second_enemy
observe("test_action_engagement")
assert_true(count_log("missile_salvo_action_engagement") >= 1,
    "the matching action target must certify the engagement")
assert_true(root.missile_salvo.action_id ~= nil,
    "the engagement must let the reservation arm the salvo")
assert_true(count_log("event=missile_salvo_start") >= 1,
    "the salvo must actually start on the hate-mirage target")

print("P2_GHOST_GATE_TEST PASS"
    .. " peace_clear_silent=true"
    .. " combat_clear_armed=true"
    .. " action_retarget=true"
    .. " action_engagement=true"
    .. " cooldown_untouched=true")
