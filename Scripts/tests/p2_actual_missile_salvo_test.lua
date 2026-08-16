package.path = "./?.lua;./?/init.lua;" .. package.path

local Bootstrap = require("zsf.bootstrap")
local Mock = require("tests.mocks.native_target_runtime_mock")

local NEXT_TRIGGER_KEY = "weapon_director:missile_next_trigger"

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
    distance_m = 500,
    weapon = {
        missile_shot_sequence = { true, true, true, true },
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

local function invoke(key)
    local entry = root.actions.entries[key]
    assert_true(entry ~= nil, "missing action: " .. tostring(key))
    assert_true(mock:invoke(entry.handle).ok, "action failed: " .. tostring(key))
end

local function invoke_next()
    local handle = mock:current_action()
    assert_true(handle ~= nil, "missing event-driven action")
    assert_true(mock:invoke(handle).ok, "event-driven action failed")
end

for _ = 1, 6 do
    invoke(root.observation_key)
    if root.zoe.state == "PARTY_ZOE_DEPLOYED" then
        break
    end
end
assert_equal(root.zoe.state, "PARTY_ZOE_DEPLOYED", "Zoe deployment")

now = now + 15
mock:set_target_present(true)
mock:invoke_native_target("otomo_controller.AttackForEnemy")
for _ = 1, 45 do
    invoke_next()
    if root:status().weapon_director_state == "MISSILE_LAUNCHER_READY"
        and root.weapon_director_service.native_salvo ~= nil
    then
        break
    end
end

assert_equal(mock.missile_pull_requests, 1,
    "one external PullTrigger starts the Blueprint-owned salvo")
assert_equal(mock.missile_actual_shots, 4,
    "the child Blueprint emits four actual OnShootBullet events")
assert_equal(root:status().weapon_director_native_missile_shots_fired, 4,
    "completion is counted from four actual shot events")
assert_equal(root:status().weapon_director_native_missile_salvo_failed, false,
    "four observed shots complete without a failure latch")
assert_equal(root.actions.entries[NEXT_TRIGGER_KEY], nil,
    "Lua never schedules an inter-shot trigger loop")
assert_equal(mock.weapon_reload_requests, 0,
    "the Blueprint-owned salvo never enters the retired reload loop")

for _ = 1, 40 do
    invoke_next()
    if #mock.generated_weapon_types >= 2
        and mock.generated_weapon_types[2] == 3
        and root:status().weapon_director_state == "EVALUATING"
    then
        break
    end
end
assert_equal(mock.generated_weapon_types[1], 14,
    "the exact Zoe salvo launcher is generated once")
assert_equal(mock.generated_weapon_types[2], 3,
    "the assault rifle returns after the four-shot terminal")

local director_source = assert(io.open(
    "zsf/combat/weapon_director.lua",
    "rb"
)):read("*a")
local action_source = assert(io.open(
    "zsf/combat/weapon_action.lua",
    "rb"
)):read("*a")
for _, retired in ipairs({
    "BP_AssaultRifleBase_C:ShootBullet",
    "BP_AssaultRifleBase_C:GetTargetPosition",
    "capture_native_missile_target",
    "target_position_parameter:set",
}) do
    assert_equal(director_source:find(retired, 1, true), nil,
        "retired direct missile hook returned: " .. retired)
end
assert_true(action_source:find(
    "record.shooter_state_lease:restore",
    1,
    true
) ~= nil, "missile terminal restores only shooter-owned aim state")
assert_true(root:teardown("actual_missile_salvo_test").ok,
    "salvo runtime teardown")

print(
    "P2_ACTUAL_MISSILE_SALVO_TEST PASS "
        .. "actual_shots=4 external_triggers=1 direct_target_hooks=0"
)
