package.path = "./?.lua;./?/init.lua;" .. package.path

local Bootstrap = require("zsf.bootstrap")
local Mock = require("tests.mocks.integrated_weapon_runtime_mock")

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

local api, mock = Mock.new({ mode = "grenade", distance_m = 20 })
local started = Bootstrap.start({
    api = api,
    environment = {},
    sink = function() end,
})
assert_true(started.ok, "damage startup")
local root = started.value
for _ = 1, 12 do
    local handle = mock:current_action()
    assert_true(handle ~= nil, "observer action")
    assert_true(mock:invoke(handle).ok, "observer tick")
    if root:status().discharge_action_state == "WAITING_FOR_DAMAGE" then
        break
    end
end
assert_equal(root:status().discharge_action_state, "WAITING_FOR_DAMAGE", "armed state")

local ally_info, ally = mock:invoke_damage("ALLY")
assert_equal(ally_info.NoDamage, true, "ally NoDamage")
assert_equal(ally_info.bAttackableToFriend, false, "ally friend attack")
assert_equal(ally_info.NativeDamageValue, 0, "ally native damage")
assert_equal(ally_info.BasePower, 0, "ally base power")
assert_equal(ally_info.RedirectDamageValue, 0, "ally redirected damage")

local hostile_info = mock:invoke_damage("HOSTILE")
assert_equal(hostile_info.NoDamage, false, "hostile NoDamage untouched")
assert_equal(hostile_info.NativeDamageValue, 240, "hostile damage untouched")

local neutral_info = mock:invoke_damage("NEUTRAL")
assert_equal(neutral_info.NoDamage, true, "neutral fail closed")

local unknown_utility = mock.objects.pal_utility
local original_friend = unknown_utility.IsFriend
function unknown_utility:IsFriend()
    return "UNKNOWN"
end
local unknown_info = mock:invoke_damage("UNKNOWN")
assert_equal(unknown_info.NoDamage, true, "unknown fail closed")
unknown_utility.IsFriend = original_friend

local wrong_info = mock:invoke_damage("ALLY", { weapon_type = 4 })
assert_equal(wrong_info.NoDamage, false, "unrelated weapon untouched")

local duplicate_info = {
    Attacker = mock.objects.actor,
    BasePower = 400,
    NativeDamageValue = 500,
    NoDamage = false,
    RedirectDamageValue = 50,
    WeaponType = 1,
    bAttackableToFriend = true,
}
mock:invoke_damage("ALLY", { defender = ally, info = duplicate_info })
local sets_before = mock.damage_set_calls
local duplicate_copy = {
    Attacker = mock.objects.actor,
    BasePower = 400,
    NativeDamageValue = 500,
    NoDamage = false,
    RedirectDamageValue = 50,
    WeaponType = 1,
    bAttackableToFriend = true,
}
mock:invoke_damage("ALLY", { defender = ally, info = duplicate_copy })
assert_equal(mock.damage_set_calls, sets_before, "duplicate damage event")

local status = root:status()
assert_true(status.explosive_damage_protected_event_count >= 3, "protected count")
assert_true(status.explosive_damage_hostile_passthrough_count >= 1, "hostile count")
assert_true(root:teardown("damage_test").ok, "damage teardown")
assert_equal(mock:count(mock.hooks), 0, "final hook count")

do
    local rocket_api, rocket_mock = Mock.new({
        mode = "rocket",
        distance_m = 60,
    })
    local rocket_started = Bootstrap.start({
        api = rocket_api,
        environment = {},
        sink = function() end,
    })
    assert_true(rocket_started.ok, "rocket damage startup")
    local rocket_root = rocket_started.value
    for _ = 1, 12 do
        local handle = rocket_mock:current_action()
        assert_true(rocket_mock:invoke(handle).ok, "rocket observer tick")
        if rocket_root:status().discharge_action_state == "WAITING_FOR_DAMAGE" then
            break
        end
    end
    assert_equal(
        rocket_root:status().discharge_action_state,
        "WAITING_FOR_DAMAGE",
        "rocket armed state"
    )
    local rocket_ally = rocket_mock:invoke_damage("ALLY")
    assert_equal(rocket_ally.NoDamage, true, "rocket ally NoDamage")
    assert_equal(rocket_ally.NativeDamageValue, 0, "rocket ally damage")
    local rocket_hostile = rocket_mock:invoke_damage("HOSTILE")
    assert_equal(rocket_hostile.NoDamage, false, "rocket hostile passthrough")
    assert_equal(rocket_hostile.NativeDamageValue, 240, "rocket hostile damage")
    local foreign = rocket_mock:make_defender("HOSTILE", 9898)
    local foreign_info = rocket_mock:invoke_damage("ALLY", {
        attacker = foreign,
        weapon_type = 6,
    })
    assert_equal(foreign_info.NoDamage, false, "foreign action untouched")
    assert_true(rocket_root:teardown("rocket_damage_test").ok, "rocket teardown")
end

io.write(
    "P2_EXPLOSIVE_DAMAGE_PROTECTION_TEST PASS ally_damage=0 ",
    "grenade_ally_damage=0 rocket_ally_damage=0 hostile_passthrough=true ",
    "neutral_unknown_fail_closed=true ",
    "unrelated_damage_untouched=true duplicate_noop=true world_scan=false\n"
)
