package.path = "./?.lua;./?/init.lua;" .. package.path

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
local MISSILE_COOLDOWN_WAKE_KEY =
    "weapon_director:missile_cooldown_wake"
local PAL_UTILITY_CDO = "/Script/Pal.Default__PalUtility"
local CUSTOM_MISSILE_CLASS =
    "/Game/Mods/ZoeSupportFire/Weapons/ZoeMultiGuidedMissileLauncher/"
    .. "Blueprints/BP_ZoeMultiGuidedMissileLauncher_Salvo_NPC."
    .. "BP_ZoeMultiGuidedMissileLauncher_Salvo_NPC_C"
local api, mock = Mock.new({
    combat = {
        candidate_sources = { zoe_native_action = true },
        target_present = false,
    },
    distance_m = 500,
    auto_shots_per_pull = 1,
})
local started = Bootstrap.start({
    api = api,
    clock = function()
        return now
    end,
    environment = {},
    sink = function() end,
})
assert_true(started.ok, "runtime starts")
local root = started.value

local function tick()
    local handle = mock:find_delayed_by_delay(500)
        or mock:current_action()
    assert_true(handle ~= nil, "observer action remains scheduled")
    assert_true(mock:invoke(handle).ok, "observer tick succeeds")
end

local function tick_until(maximum, predicate, message)
    for _ = 1, maximum do
        tick()
        if predicate() then
            return
        end
    end
    error(message or "condition was not observed")
end

for _ = 1, 5 do
    tick()
end
now = now + 15
mock:set_target_present(true)
mock:invoke_native_target("otomo_controller.AttackForEnemy")
tick_until(45, function()
    return #mock.generated_weapon_types == 2
        and mock.generated_weapon_types[2] == 3
        and root:status().weapon_director_state == "EVALUATING"
end, "first four-shot salvo and assault restore")

local status = root:status()
assert_equal(mock.generated_weapon_types[1], 14, "single missile launcher")
assert_equal(mock.generated_weapon_types[2], 3, "single assault restore")
assert_equal(status.weapon_director_native_missile_shots_fired, 4,
    "four actual missile shots are observed")
assert_equal(mock.missile_pull_requests, 1,
    "the same launcher receives one Blueprint burst trigger")
assert_equal(mock.missile_actual_shots, 4,
    "the actual shooter boundary fires four times")
assert_equal(mock.pull_requests, 0,
    "the generic shooter trigger owner is not used")
assert_equal(mock.release_requests, 1,
    "the completed Blueprint burst releases one trigger edge")
assert_equal(mock.weapon_reload_requests, 0,
    "the infinite launcher never reloads between shots")
assert_equal(status.discharge_can_shoot_ready_observations, 0,
    "generic CanShoot observations do not count the salvo")
assert_equal(mock.weapon_infinite_write_requests, 0,
    "the first burst never mutates launcher magazine mode")
assert_equal(status.discharge_fire_animation_completions, 0,
    "generic firing-animation ownership remains inactive")
assert_equal(mock.aim_requests, 0,
    "no competing generic aim action is started")
assert_equal(status.weapon_director_assault_restore_animation_completions, 2,
    "launcher equip and assault restore animations complete")
assert_equal(status.weapon_director_missile_cooldown_seconds, 15,
    "four-shot salvo starts the fifteen second cooldown")

for _ = 1, 3 do
    tick()
end
assert_equal(#mock.generated_weapon_types, 2,
    "cooldown blocks a second salvo")

now = now + 15
local cooldown_entry = root.actions.entries[MISSILE_COOLDOWN_WAKE_KEY]
assert_true(cooldown_entry ~= nil, "same-target cooldown deadline is scheduled")
assert_true(mock:invoke(cooldown_entry.handle).ok,
    "same-target cooldown deadline wakes the cached weapon service")
tick_until(45, function()
    return #mock.generated_weapon_types == 4
        and mock.generated_weapon_types[4] == 3
        and root:status().weapon_director_state == "EVALUATING"
end, "second salvo after cooldown for the same target")
assert_equal(mock.generated_weapon_types[3], 14,
    "cooldown expiry permits a second launcher salvo")
assert_equal(mock.generated_weapon_types[4], 3,
    "second same-target salvo restores the assault rifle")
assert_true(
    root:status().weapon_director_missile_completed_target_address ~= "none",
    "the latest completed target remains observable"
)

now = now + 15
mock:set_target_address_change_at(mock.target_address_reads + 1, 9202)
mock:invoke_native_target()
tick_until(45, function()
    return #mock.generated_weapon_types == 6
        and mock.generated_weapon_types[6] == 3
        and root:status().weapon_director_state == "EVALUATING"
end, "third four-shot salvo for a new native target")
assert_equal(mock.generated_weapon_types[5], 14,
    "new target uses one launcher")
assert_equal(mock.generated_weapon_types[6], 3,
    "new target restores one assault rifle")
assert_equal(root:status().weapon_director_native_missile_shots_fired, 4,
    "second four-shot salvo completes")
assert_equal(mock.missile_pull_requests, 3,
    "one same-launcher trigger per completed salvo")
assert_equal(mock.missile_actual_shots, 12,
    "twelve actual shots occur across three salvos")
assert_equal(mock.weapon_reload_requests, 0,
    "two completed salvos contain no reload request")
assert_equal(root:status().discharge_can_shoot_ready_observations, 0,
    "generic CanShoot never owns either salvo")
assert_equal(mock.weapon_infinite_write_requests, 0,
    "both bursts leave launcher magazine mode unchanged")
assert_equal(mock.aim_requests, 0,
    "neither salvo starts a competing generic aim action")
assert_equal(
    root:status().weapon_director_assault_restore_animation_completions,
    6,
    "each salvo completes launcher and assault weapon-change animations"
)
assert_equal(mock.static_find_counts[CUSTOM_MISSILE_CLASS], 1,
    "three salvos resolve the warmed launcher class once per world")
assert_equal(mock.static_find_counts[PAL_UTILITY_CDO], 1,
    "three salvos resolve PalUtility once per world")
assert_equal(mock.custom_static_item_probe_calls.get_item_id_manager, 1,
    "three salvos resolve the item manager once per actor generation")
assert_equal(mock.custom_static_item_probe_calls.get_static_item_data, 1,
    "three salvos resolve static item data once per actor generation")
assert_equal(mock.custom_static_item_probe_calls.has_actor_class, 1,
    "three salvos validate the launcher actor class once per actor generation")
assert_equal(mock.custom_static_item_probe_calls.max_magazine_size, 1,
    "three salvos validate magazine size once per actor generation")
assert_equal(mock.weapon_map_add_calls, 2,
    "three salvos patch each generator map only once")
assert_equal(mock.weapon_map_find_calls, 2,
    "three salvos verify each generator map only once")
root.actor_generation = root.actor_generation + 1
root.weapon_preparation.actor = root.observation_context.zoe_actor
local generation_refresh =
    root.weapon_preparation:validate_custom_static_item()
assert_true(generation_refresh.ok,
    "a new Zoe generation revalidates the static launcher row")
assert_equal(mock.custom_static_item_probe_calls.get_static_item_data, 2,
    "the static item cache is scoped to one actor generation")
assert_equal(mock.custom_static_item_probe_calls.has_actor_class, 2,
    "a new actor generation rechecks the launcher actor contract")
assert_equal(mock.custom_static_item_probe_calls.max_magazine_size, 2,
    "a new actor generation rechecks the four-round contract")
assert_equal(mock.static_find_counts[CUSTOM_MISSILE_CLASS], 1,
    "actor replacement preserves the valid world launcher class cache")
assert_equal(mock.static_find_counts[PAL_UTILITY_CDO], 1,
    "actor replacement preserves the valid world PalUtility cache")
root.weapon_preparation.generator = mock.objects.generator
root.weapon.expected_generator_address =
    tostring(mock.objects.generator.address)
local map_refresh = root.weapon_preparation:patch_generator_weapon_maps()
assert_true(map_refresh.ok,
    "a new Zoe generation reapplies the generator map lease")
assert_equal(mock.weapon_map_add_calls, 4,
    "generator maps are patched exactly once for the new actor generation")
assert_equal(mock.weapon_map_find_calls, 4,
    "generator maps are reverified exactly once for the new actor generation")
assert_true(root:teardown("native_triple_rocket_test").ok,
    "runtime teardown succeeds")

io.write(
    "P2_NATIVE_FOUR_SHOT_TEST PASS sequence=AR-RL-fire-fire-fire-fire-AR ",
    "current_action_target_probe=true direct_first_shot=true ",
    "same_launcher_triggers=1 actual_shots=4 reloads=0 ",
    "launcher_generations=1 cooldown_seconds=15 ",
    "same_presence_repeat=true new_target_repeat=true\n"
)
