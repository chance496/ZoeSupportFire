package.path = "./?.lua;./?/init.lua;" .. package.path

-- 자동 살보 간격: 쿨다운이 남아 있으면 observe 는 예약하지 않고,
-- 만료 시점의 observe 가 즉시 예약한다 (지속 교전의 15초 주기).
local MissileSalvo = require("zsf.combat.missile_salvo")
local Result = require("zsf.result")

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

local now = 1014
local next_action = 0
local root = {
    active = true,
    actor_generation = 1,
    deployment_serial = 1,
    runtime_generation = 1,
    zoe = {
        actor_address = "9001",
        deployment_active = true,
        deployment_baseline_committed = true,
        state = "PARTY_ZOE_DEPLOYED",
    },
}
function root:next_action_id()
    next_action = next_action + 1
    return next_action
end
function root:make_actor_token(action_id)
    return {
        action_id = action_id,
        actor_generation = self.actor_generation,
        deployment_serial = self.deployment_serial,
        runtime_generation = self.runtime_generation,
    }
end
local logger = {}
function logger:emit() end
function logger:result() end

local salvo = MissileSalvo.new(root, {}, logger, function()
    return now
end)
salvo.active = true
root.missile_salvo.missile_ready_at = 1015
-- 이 단위 테스트는 쿨다운-예약 페이싱만 본다. 시각 부착은 전체 스택
-- 테스트(p2_actual_missile_salvo_test)가 검증한다.
function salvo:ensure_launcher_visual()
    return nil
end

function salvo:target_context()
    return Result.ok({
        distance_m = 40,
        hostile = true,
        target = {},
        target_address = "9101",
        target_presence_epoch = 1,
        target_present = true,
        target_verdict = "ALLOW",
    }, "valid_target", "test")
end

local reservations = 0
function salvo:arm_salvo()
    reservations = reservations + 1
    return Result.ok(true, "test_reserved", "test")
end

local context = { zoe_actor = {} }
local before = salvo:observe(context)
assert_equal(before.ok, true, "pre-interval observation")
assert_equal(root.missile_salvo.missile_cooldown_remaining_seconds, 1,
    "one second remains before the automatic salvo")
assert_equal(reservations, 0, "salvo reserved before the interval expired")

now = 1015
local ready = salvo:observe(context)
assert_equal(ready.ok, true, "interval observation")
assert_equal(root.missile_salvo.missile_cooldown_remaining_seconds, 0,
    "automatic interval did not expire")
assert_equal(reservations, 1,
    "expired interval did not reserve the missile salvo")

-- The damage option goes onto the missiles in the air (tests/p2_actual_missile_salvo_test.lua plays it).
do
    local warnings = {}
    local searches = 0
    local salvo = MissileSalvo.new(
        { actor_generation = 1 },
        require("zsf.ue").new({
            FindAllOf = function() searches = searches + 1 end,
        }),
        setmetatable({
            emit = function(_, level, event, fields)
                warnings[#warnings + 1] = level .. " " .. event .. " " .. tostring(fields.damage)
            end,
        }, { __index = logger }),
        function() return now end
    )
    salvo:apply_missile_damage()
    assert_equal(searches, 0, "without the option the missiles are left alone")
    assert_equal(salvo:set_missile_damage("much"), false, "the option is a number")
    assert_equal(salvo:set_missile_damage(3200.4), true, "a number is accepted")
    salvo:apply_missile_damage()
    assert_equal(warnings[1], "WARN missile_damage_not_applied 3200",
        "an option that reaches no missile is reported")
end

io.write("P2_AUTOMATIC_MISSILE_INTERVAL_TEST PASS interval_seconds=15 ",
    "missile_damage=on_missiles\n")
