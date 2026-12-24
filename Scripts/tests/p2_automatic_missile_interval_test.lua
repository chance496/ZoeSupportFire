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

local function projectile_hook_retry_scenario(visible_on_call)
    local calls = 0
    local registrations = 0
    local schedules = 0
    local pending = nil
    local retry_root = {
        actions = {},
        active = true,
        actor_generation = 1,
        deployment_serial = 1,
        runtime_generation = 1,
        zoe = {
            actor_address = "9001",
            context_authorized = true,
            deployment_active = true,
        },
    }
    local sequence = 0
    function retry_root:next_action_id()
        sequence = sequence + 1
        return sequence
    end
    function retry_root:make_actor_token(action_id)
        return {
            action_id = action_id,
            actor_generation = self.actor_generation,
            deployment_serial = self.deployment_serial,
            runtime_generation = self.runtime_generation,
        }
    end
    function retry_root.actions:schedule(_, delay_ms, _, callback)
        schedules = schedules + 1
        assert_equal(delay_ms, 200, "projectile retry cadence")
        pending = callback
        return Result.ok(true, "scheduled", "test")
    end
    local retry_ue = {}
    function retry_ue:static_find()
        calls = calls + 1
        if visible_on_call ~= nil and calls >= visible_on_call then
            return Result.ok({}, "visible", "test")
        end
        return Result.err("not_found", "not visible", "test")
    end
    local hooks = {}
    function hooks:register_hook()
        registrations = registrations + 1
        return Result.ok(true, "registered", "test")
    end
    local retry = MissileSalvo.new(
        retry_root,
        retry_ue,
        logger,
        function() return now end,
        hooks
    )
    retry.active = true
    retry:ensure_projectile_damage_hook(true)
    local fired = 0
    while pending ~= nil do
        local callback = pending
        pending = nil
        callback()
        fired = fired + 1
        assert_true(fired <= 8, "projectile retry is bounded")
    end
    return calls, registrations, schedules
end

local visible_calls, visible_registrations, visible_schedules =
    projectile_hook_retry_scenario(3)
assert_equal(visible_calls, 3,
    "projectile hook recovers after the class becomes visible")
assert_equal(visible_registrations, 1,
    "late projectile hook registers once")
assert_equal(visible_schedules, 2,
    "late projectile hook uses only the retries it needs")
local missing_calls, missing_registrations, missing_schedules =
    projectile_hook_retry_scenario(nil)
assert_equal(missing_calls, 9,
    "initial probe plus eight bounded retries are attempted")
assert_equal(missing_registrations, 0,
    "an unavailable projectile class is never hooked")
assert_equal(missing_schedules, 8,
    "projectile hook retry never becomes an unbounded loop")

io.write("P2_AUTOMATIC_MISSILE_INTERVAL_TEST PASS interval_seconds=15 ",
    "projectile_hook_retry=bounded\n")
