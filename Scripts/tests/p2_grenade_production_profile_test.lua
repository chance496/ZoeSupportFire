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

local now = 1.0
local api, mock = Mock.new({
    combat = { target_present = false },
    component_query_empty = true,
    distance_m = 8,
    mode = "shotgun",
})
local started = Bootstrap.start({
    api = api,
    clock = function() return now end,
    dodge_random = function() return 0.1 end,
    environment = {},
    log_level = "OFF",
    sink = function() end,
})
assert_true(started.ok, "production-profile startup")
local root = started.value
local fallback = root.actions.entries.p2_dodge_counter_native_fallback
assert_true(fallback ~= nil and mock:invoke(fallback.handle).ok,
    "damage fallback activation")
-- 관찰 키를 직접 겨눈다(150ms 근접 억제 사슬이 최소 지연을 독점).
for _ = 1, 3 do
    local entry = root.actions.entries[root.observation_key]
    assert_true(entry ~= nil and mock:invoke(entry.handle).ok,
        "deployment scan")
    if root.zoe.deployment_active == true then
        break
    end
end
assert_equal(root.zoe.deployment_active, true, "Zoe deployment")
root.combat.target_verdict = "ALLOW"
root.combat.selected_target_object = mock.objects.target
root.combat.selected_target_address = tostring(mock.objects.target:GetAddress())
root.combat.target_runtime_generation = root.runtime_generation
root.combat.target_actor_generation = root.actor_generation

assert_equal(root:status().dodge_counter_grenade_diagnostics_enabled, false,
    "production profile must disable grenade diagnostics")
local hit = mock:invoke_damage()
assert_equal(hit.applicable, false, "selected hit rejection")
local grenade_handle = mock:find_delayed_by_delay(80)
assert_true(grenade_handle ~= nil and mock:invoke(grenade_handle).ok,
    "functional grenade spawn")
local flight = next(root.dodge_counter_service.grenade_flights)
flight = flight and root.dodge_counter_service.grenade_flights[flight]
assert_true(type(flight) == "table", "tracked functional grenade")

local grenade_path = Mock.GRENADE_PROJECTILE_CLASS
assert_equal(mock.hooks[grenade_path .. ":ReceiveBeginPlay"], nil,
    "production has no grenade BeginPlay evidence hook")
assert_equal(mock.hooks[grenade_path .. ":GetExplosionClass"], nil,
    "production has no grenade fuse evidence hook")
local impact_handle = mock:find_delayed_by_delay(flight.impact_delay_ms)
assert_true(impact_handle ~= nil and mock:invoke(impact_handle).ok,
    "functional predicted-impact explosion")
assert_equal(#mock.spawned_explosions, 1, "one functional explosion")
assert_equal(
    root.actions.entries[
        "p2_dodge_counter_grenade_damage_check:" .. tostring(flight.action_id)
    ],
    nil,
    "production has no delayed HP proof"
)
assert_equal(
    root.actions.entries[
        "p2_dodge_counter_grenade_lifecycle_check:"
            .. tostring(flight.action_id)
    ],
    nil,
    "production has no delayed lifecycle proof"
)
assert_equal(root.dodge_counter_service.grenade_flights[flight.address], nil,
    "production releases grenade tracking at detonation")
assert_true(root:teardown("production_profile_complete").ok,
    "production-profile teardown")

io.write(
    "P2_GRENADE_PRODUCTION_PROFILE_TEST PASS ",
    "begin_play_hook=0 fuse_hook=0 post_damage_callback=0 ",
    "post_lifecycle_callback=0 predicted_impact=true safety_fuse=true\n"
)
