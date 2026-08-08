package.path = "./?.lua;./?/init.lua;./tests/?.lua;" .. package.path

local Bootstrap = require("zsf.bootstrap")
local MockUE4SS = require("tests.mock_ue4ss")
local WeaponState = require("zsf.combat.weapon_state")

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

local api, mock = MockUE4SS.new({
    active_flag = true,
    combat = {
        candidate_sources = {},
        target_present = false,
    },
    weapon = {
        change_updates_reference = true,
        equip_updates_reference = true,
        generate_immediately = true,
        generated_weapon_type = 3,
        generation_auto_equips = true,
        shooter_member_unavailable = true,
        shooter_route = "throws_when_absent",
    },
})

local started = Bootstrap.start({
    api = api,
    environment = {},
    sink = function() end,
    trigger_audit_enabled = false,
    weapon_preparation_enabled = true,
})
assert_true(started.ok, "bootstrap starts")

for _ = 1, 5 do
    local handle = mock:current_action()
    assert_true(handle ~= nil, "weapon observer remains registered")
    mock:invoke(handle)
end

local root = started.value
assert_equal(mock.weapon_generation_requests, 1,
    "assault rifle is generated once")
assert_equal(mock.last_generated_default_equip, false,
    "generation must not bypass native weapon swap")
assert_equal(mock.weapon_change_requests, 1,
    "native ChangeWeapon is dispatched once")
assert_equal(mock.last_change_skip_check, true,
    "Zoe NPC change keeps the local-control bypass")
assert_equal(mock.weapon_equip_requests, 1,
    "generator EquipWeapon is dispatched once")
assert_equal(root.weapon.state, WeaponState.STATES.READY,
    "explicit native swap reaches ready")
assert_equal(root.weapon.readiness_path, "GENERATED_AND_EQUIPPED",
    "generated weapon records the explicit equip path")

root:teardown("test")
io.write("P2_NATIVE_WEAPON_SWAP_ROUTE_TEST PASS\n")
