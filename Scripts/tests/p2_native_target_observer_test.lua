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
local api, mock = Mock.new({
    combat = {
        candidate_sources = {},
        target_present = false,
    },
    auto_shot = true,
    auto_shots_per_pull = 1,
    distance_m = 250,
})
local started = Bootstrap.start({
    api = api,
    clock = function()
        return now
    end,
    environment = {},
    performance_metrics_enabled = true,
    sink = function() end,
})
assert_true(started.ok, "native target startup")
local root = started.value

local recalled_observation = root.native_target_observer:observe({
    zoe_actor = mock.objects.actor,
})
assert_true(recalled_observation.ok,
    "recalled Zoe is a benign no-target observation")
assert_equal(root.native_target_observer.context, nil,
    "recalled Zoe is never cached as an active hook context")

local function tick()
    local handle = mock:current_action()
    assert_true(handle ~= nil, "pending action")
    assert_true(mock:invoke(handle).ok, "pending action callback")
end

local function observer_tick()
    local entry = root.actions.entries[root.observation_key]
    assert_true(entry ~= nil, "pending observer action")
    assert_true(mock:invoke(entry.handle).ok, "observer action callback")
end

for _ = 1, 6 do
    tick()
    if root.zoe.state == "PARTY_ZOE_DEPLOYED" then
        break
    end
end
assert_equal(root.zoe.state, "PARTY_ZOE_DEPLOYED", "Zoe deployed")
for _, boundary in ipairs(Mock.BOUNDARIES) do
    assert_true(
        mock.hooks[boundary.path] ~= nil,
        "native target hook registered: " .. boundary.route
    )
end

mock:invoke_native_target(
    "otomo_default.FindTrainerBattleEnemy",
    mock.objects.foreign_target_action
)
assert_equal(
    root.combat.selected_target_address,
    nil,
    "non-Zoe native action ignored"
)
mock:invoke_native_target(
    "otomo_controller.AttackForEnemy",
    mock.objects.active_party_controller
)
assert_equal(
    root.combat.selected_target_address,
    nil,
    "non-Zoe native controller ignored"
)

mock.target_friend = true
mock.target_enemy = false
mock:invoke_native_target("npc_otomo.FindTrainerKillEnemy")
assert_equal(root.combat.selected_target_address, nil, "friendly target rejected")

mock.target_friend = false
mock.target_enemy = true
now = now + 15
mock:set_weapon_busy(true, false)
mock:set_fire_state(true, true, true, true)
local native_attack_body_calls_before = mock.native_attack_body_calls
mock:invoke_native_target("otomo_controller.AttackForEnemy")
assert_equal(
    root.combat.selected_target_route,
    "otomo_controller.AttackForEnemy",
    "native target route selected"
)
assert_equal(
    root.combat.selected_target_address,
    tostring(mock.target_address),
    "native hostile target selected"
)
assert_equal(
    mock.release_requests,
    0,
    "attack pre-hook does not release the native trigger"
)
assert_equal(
    #mock.generated_weapon_types,
    0,
    "attack pre-hook does not mutate the weapon"
)
assert_true(root.weapon_director.action_id ~= nil, "missile reserved in pre-hook")
assert_equal(
    mock.native_attack_body_calls,
    native_attack_body_calls_before + 1,
    "native attack body remains reachable"
)
local first_target_status = root:status()
assert_equal(first_target_status.native_target_events_validated, 1,
    "the first target event performs one full validation")
local initial_wake = root.actions.entries[root.transition_key]
assert_true(initial_wake ~= nil, "the first target event schedules one wake")
local initial_wake_handle = initial_wake.handle
for _ = 1, 99 do
    mock:invoke_native_target("otomo_controller.AttackForEnemy")
end
local merged_target_status = root:status()
assert_equal(merged_target_status.native_target_events_validated, 1,
    "one hundred identical target events validate only once")
assert_equal(merged_target_status.native_target_events_merged, 99,
    "the remaining ninety-nine target events are merged")
assert_equal(
    root.actions.entries[root.transition_key].handle,
    initial_wake_handle,
    "merged target events do not cancel and re-register the wake"
)
local immediate_handle = root.actions.entries[root.transition_key].handle
local immediate_action = mock.delayed[immediate_handle]
assert_true(immediate_handle ~= nil, "immediate post-hook observation")
assert_equal(immediate_action.delay_ms, 0, "post-hook observation delay")

local scans_before_transition = root:status().party_scan_count
local transitions_before = root:status().transition_tick_count
assert_true(mock:invoke(immediate_handle).ok,
    "immediate transition service callback")
assert_equal(root:status().party_scan_count, scans_before_transition,
    "weapon transition service performs no full party scan")
assert_equal(root:status().transition_tick_count, transitions_before + 1,
    "the cached transition service runs once")
assert_equal(mock.release_requests, 1,
    "immediate post-hook tick releases native assault fire once")
assert_equal(#mock.generated_weapon_types, 0,
    "launcher mutation waits for a later quiet observation")
assert_equal(
    root:status().weapon_director_native_quiet_release_requests,
    1,
    "director owns exactly one pre-missile native release"
)
tick()
local fast_handle, fast_action = mock:current_action()
assert_true(fast_handle ~= nil, "fast preparation observation")
assert_equal(
    fast_action.delay_ms,
    root.combat_action_interval_ms,
    "active weapon preparation cadence"
)
for _ = 1, 45 do
    local salvo_handle = mock:find_delayed_by_delay(500)
    if salvo_handle ~= nil then
        assert_true(mock:invoke(salvo_handle).ok,
            "next actual missile trigger callback")
    else
        tick()
    end
    if #mock.generated_weapon_types == 2
        and mock.generated_weapon_types[2] == 3
        and root:status().weapon_director_state == "EVALUATING"
    then
        break
    end
end
assert_equal(mock.release_requests, 2,
    "native assault and the one Blueprint burst edge are released")
assert_equal(root:status().weapon_director_native_quiet_completions, 1,
    "native quiet is observed before the opening launcher transition")
assert_true(
    root.combat.selected_target_object ~= nil,
    "first missile keeps ordinary combat evidence for assault resume"
)
assert_true(
    root.combat_observer.native_candidate ~= nil,
    "first missile keeps the native attack candidate"
)
assert_equal(mock.generated_weapon_types[1], 14, "missile launcher is first weapon")
assert_equal(mock.generated_weapon_types[2], 3, "assault rifle restored")
assert_equal(mock.missile_pull_requests, 1,
    "the same launcher receives exactly one four-shot burst trigger")
assert_equal(mock.missile_actual_shots, 4,
    "four actual shooter-boundary shots are observed")
assert_equal(mock.pull_requests, 0,
    "the generic shooter trigger owner is not used for the salvo")
assert_equal(mock.weapon_reload_requests, 0,
    "the infinite launcher never requests a reload")
assert_equal(root:status().discharge_can_shoot_ready_observations, 0,
    "the generic weapon-action pipeline does not count the salvo")
assert_equal(mock.weapon_infinite_write_requests, 0,
    "the launcher magazine mode is never mutated")
assert_equal(mock.aim_requests, 0,
    "the launcher does not start a competing generic aim action")
assert_equal(
    root:status().weapon_director_assault_restore_animation_completions,
    2,
    "launcher equip and assault restore animations both complete"
)
assert_equal(
    root:status().weapon_director_native_missile_shots_fired,
    4,
    "four actual missile shots are recorded"
)
assert_equal(
    root:status().weapon_director_missile_cooldown_seconds,
    15,
    "fifteen second missile cooldown"
)
assert_equal(mock.last_generated_weapon_type, 3, "assault rifle restored")
assert_equal(
    mock.native_attack_body_calls,
    native_attack_body_calls_before + 100,
    "native attack command preserved"
)
mock:set_target_dead(true)
assert_true(root:wake_target_probe("test_dead_target").ok,
    "dead target requests one fallback probe")
assert_true(root:observe_target_probe_tick({}).ok,
    "dead target fallback probe executes")
assert_equal(
    root.combat.selected_target_address,
    nil,
    "dead native target cleared"
)
assert_equal(
    root.combat.selected_target_object,
    nil,
    "dead native target UObject released"
)
assert_equal(
    root.combat_observer.native_candidate,
    nil,
    "native hook candidate does not survive the failed verdict"
)
mock.objects.target.valid = false
assert_true(root:observe_target_probe_tick({}).ok,
    "invalid target fallback probe executes")
assert_equal(
    root.combat_observer.native_candidate,
    nil,
    "later ticks do not retain the stale target UObject"
)
now = now + 10
assert_true(root:observe_target_probe_tick({}).ok,
    "expired cooldown fallback probe executes")
assert_equal(
    root.combat.selected_target_address,
    nil,
    "expired cooldown treats an invalid current-action target as absent"
)

assert_true(root:teardown("native_target_test").ok, "teardown")
assert_equal(mock:count(mock.hooks), 1,
    "only the inert process-lifetime shot bridge remains")
assert_true(mock.hooks[Mock.SHOT_PATH] ~= nil, "inert shot bridge")
assert_equal(mock:count(mock.delayed), 0, "all delayed actions removed")

local lazy_api, lazy_mock = Mock.new({
    native_target_boundary_loaded = false,
})
local lazy_started = Bootstrap.start({
    api = lazy_api,
    environment = {},
    sink = function() end,
})
assert_true(lazy_started.ok, "lazy boundary startup")
for _, boundary in ipairs(Mock.BOUNDARIES) do
    assert_equal(
        lazy_mock.hooks[boundary.path],
        nil,
        "boundary initially absent: " .. boundary.route
    )
end
lazy_mock.native_target_boundary_loaded = true
local lazy_handle = lazy_mock:current_action()
assert_true(lazy_handle ~= nil, "lazy observer action")
assert_true(lazy_mock:invoke(lazy_handle).ok, "lazy observer tick")
for _, boundary in ipairs(Mock.BOUNDARIES) do
    assert_true(
        lazy_mock.hooks[boundary.path] ~= nil,
        "boundary registered later: " .. boundary.route
    )
end
assert_true(lazy_started.value:teardown("lazy_boundary_test").ok,
    "lazy teardown")
assert_equal(lazy_mock:count(lazy_mock.hooks), 1,
    "lazy runtime leaves only its inert shot bridge")
assert_true(lazy_mock.hooks[Mock.SHOT_PATH] ~= nil,
    "lazy runtime inert shot bridge")
assert_equal(lazy_mock:count(lazy_mock.delayed), 0, "lazy timers removed")

local transient_api, transient_mock = Mock.new({
    native_target_hook_failures_remaining = 3,
})
local transient_started = Bootstrap.start({
    api = transient_api,
    environment = {},
    sink = function() end,
})
assert_true(
    transient_started.ok,
    "transient UFunction Func=0 does not abort startup"
)
for _, boundary in ipairs(Mock.BOUNDARIES) do
    assert_equal(
        transient_mock.hooks[boundary.path],
        nil,
        "transient boundary initially waits: " .. boundary.route
    )
end
local transient_handle = transient_mock:current_action()
assert_true(transient_handle ~= nil, "transient retry observer action")
assert_true(
    transient_mock:invoke(transient_handle).ok,
    "transient retry observer tick"
)
for _, boundary in ipairs(Mock.BOUNDARIES) do
    assert_true(
        transient_mock.hooks[boundary.path] ~= nil,
        "transient boundary registered later: " .. boundary.route
    )
end
assert_true(transient_started.value:teardown("transient_boundary_test").ok,
    "transient teardown")
assert_equal(transient_mock:count(transient_mock.hooks), 1,
    "transient runtime leaves only its inert shot bridge")
assert_true(transient_mock.hooks[Mock.SHOT_PATH] ~= nil,
    "transient runtime inert shot bridge")
assert_equal(transient_mock:count(transient_mock.delayed), 0,
    "transient timers removed")

io.write(
    "P2_NATIVE_TARGET_OBSERVER_TEST PASS action_owner_filter=true ",
    "controller_owner_filter=true friendly_filter=true boundaries=3 ",
    "opening_target_reserved_before_weapon_mutation=true deferred_handoff=true native_quiet_before_swap=true missile_first=true ",
    "direct_first_shot=true aimed_direct_triggers=3 launcher_generations=1 missile_cooldown=10 ",
    "assault_and_missile_only=true first_shot_target_retained=true ",
    "lazy_registration=true transient_func_zero_retry=true ",
    "final_hooks=1_inert_shot_bridge_per_runtime final_timers=0\n"
)
