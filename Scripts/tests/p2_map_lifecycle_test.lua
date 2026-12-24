package.path = "./?.lua;./?/init.lua;" .. package.path

local Bootstrap = require("zsf.bootstrap")
local AssetWarmup = require("zsf.asset_warmup")
local LifecycleDispatcher = require("zsf.lifecycle_dispatcher")
local Result = require("zsf.result")
local Runtime = require("zsf.runtime")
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

local function poison_uobject(stats, label)
    local function touched(member, mode)
        stats.accesses = stats.accesses + 1
        stats.last_access = label .. "." .. tostring(member) .. ":" .. mode
        error("stale UObject touched: " .. stats.last_access)
    end
    return setmetatable({}, {
        __index = function(_, member)
            return touched(member, "read")
        end,
        __newindex = function(_, member)
            return touched(member, "write")
        end,
    })
end

local function seed_stale_service_uobjects(root, label)
    local stats = { accesses = 0, last_access = nil }
    local function poison(name)
        return poison_uobject(stats, label .. ":" .. name)
    end

    local dodge = root.dodge_counter_service
    dodge.bullet_collision_snapshot = {
        actor_address = label .. ":dodge_actor",
        components = {
            {
                address = label .. ":dodge_component",
                component = poison("dodge_component"),
                response = 2,
            },
        },
    }
    dodge.bullet_collision_dirty_lease = {
        actor_address = label .. ":old_dodge_lease",
        components = {},
    }
    dodge.bullet_class = poison("dodge_bullet_class")
    dodge.bullet_creator = poison("dodge_bullet_creator")
    dodge.grenade_explosion_class = poison("grenade_explosion_class")
    dodge.grenade_material = poison("grenade_material")
    dodge.grenade_mesh = poison("grenade_mesh")
    dodge.grenade_weapon = poison("grenade_weapon")
    dodge.gameplay_statics = poison("gameplay_statics")
    dodge.primitive_component_class = poison("primitive_component_class")
    dodge.record = {
        actor = poison("dodge_actor"),
        action = poison("dodge_action"),
        action_component = poison("dodge_action_component"),
        pending_grenade_keys = {},
    }
    dodge.pending_start_context = { zoe_actor = poison("dodge_pending") }
    dodge.last_start_result = { value = poison("dodge_start_result") }
    dodge.pending_grenade_keys = {
        [label .. ":grenade_pending"] = dodge.record,
    }
    dodge.grenade_flights = {
        [label .. ":grenade_flight"] = {
            action_id = label .. ":grenade_action",
            projectile = poison("grenade_projectile"),
        },
    }
    dodge.grenade_blueprint_events = {
        [label .. ":grenade_event"] = poison("grenade_event"),
    }

    local missile = root.missile_salvo_service
    missile.record = {
        awaiting_shot = true,
        generator = poison("missile_generator"),
        shooter = poison("missile_shooter"),
        triggered = true,
        weapon = poison("missile_weapon"),
        weapon_mutated = true,
        zoe_actor = poison("missile_zoe"),
    }
    missile.protection = {
        ai_reaction = poison("missile_ai_reaction"),
        damage_rate_owned = true,
        flag = poison("missile_flag"),
        ignore_rolling_owned = true,
        large_down_owned = true,
        lean_owned = true,
        movement = poison("missile_movement"),
        parameter = poison("missile_parameter"),
        pose_override_owned = true,
        reaction = poison("missile_reaction"),
        shooter = poison("missile_protection_shooter"),
        stillness = { actions_comp = poison("missile_actions_comp") },
    }
    missile.protection_dirty_lease = {
        actor_address = label .. ":old_missile_lease",
    }
    missile.registration = { actor = poison("missile_registration") }
    root.missile_salvo_actor = poison("missile_salvo_actor")
    local observer_owner = poison("missile_shot_observer_owner")
    assert_true(root.shot_observer_service:add_shot_observer(
        "missile_salvo_burst",
        function()
            return observer_owner:IsValid()
        end,
        function()
            return true
        end
    ).ok, label .. " seeds the stale shot observer")
    return stats
end

local function assert_stale_service_uobjects_discarded(root, stats, label)
    assert_equal(stats.accesses, 0,
        label .. " performs no stale UObject access; last="
            .. tostring(stats.last_access))
    local dodge = root.dodge_counter_service
    assert_equal(dodge.bullet_collision_snapshot, nil,
        label .. " drops the collision snapshot")
    assert_equal(dodge.bullet_collision_dirty_lease, nil,
        label .. " drops the collision dirty lease")
    assert_equal(dodge.record, nil, label .. " drops the dodge record")
    assert_equal(dodge.bullet_creator, nil,
        label .. " drops cached dodge UObjects")
    assert_equal(dodge.grenade_material, nil,
        label .. " drops cached grenade assets")
    assert_equal(dodge.grenade_mesh, nil,
        label .. " drops cached grenade mesh")
    assert_equal(dodge.pending_start_context, nil,
        label .. " drops the pending dodge context")
    assert_equal(next(dodge.pending_grenade_keys), nil,
        label .. " drops pending grenade references")
    assert_equal(next(dodge.grenade_flights), nil,
        label .. " drops grenade flight references")
    assert_equal(next(dodge.grenade_blueprint_events), nil,
        label .. " drops grenade event references")

    local missile = root.missile_salvo_service
    assert_equal(missile.record, nil, label .. " drops the missile record")
    assert_equal(missile.protection, nil,
        label .. " drops live missile protection")
    assert_equal(missile.protection_dirty_lease, nil,
        label .. " drops the missile dirty lease")
    assert_equal(missile.registration, nil,
        label .. " drops missile registration context")
    assert_equal(root.missile_salvo_actor, nil,
        label .. " drops the cached missile actor")
    assert_equal(
        root.shot_observer_service.shot_observers.missile_salvo_burst,
        nil,
        label .. " unroots the stale missile shot callback"
    )
end

local function start_runtime(api, environment)
    local started = Bootstrap.start({
        api = api,
        asset_warmup_enabled = true,
        diagnostics_enabled = false,
        environment = environment,
        sink = function() end,
    })
    assert_true(started.ok, "runtime starts")
    return started.value
end

local function invoke_observer(root, mock)
    for _ = 1, 3 do
        local entry = root.actions.entries[root.observation_key]
        assert_true(entry ~= nil, "observer action is scheduled")
        assert_true(mock:invoke(entry.handle).ok, "observer action succeeds")
        if root.observation_context ~= nil then
            return
        end
    end
end

local environment = {}
local api, mock = Mock.new({
    lifecycle_hook_loaded = true,
    combat = {
        candidate_sources = { zoe_native_action = true },
        target_present = false,
    },
})

local first = start_runtime(api, environment)
local startup_warmup = first.actions.entries[AssetWarmup.START_KEY]
assert_true(startup_warmup ~= nil,
    "startup schedules warmup independently of party recovery")
assert_equal(startup_warmup.delay_ms, 0,
    "startup yields before warmup world discovery")
assert_equal(first.asset_warmup.spawn_count, 0,
    "startup hook frame does not spawn the warmup actor")
assert_equal(first.asset_warmup.helper_class_loads, 0,
    "startup hook frame does not load the warmup class")
local lifecycle_path = LifecycleDispatcher.HOOK_PATH
local roster_path = LifecycleDispatcher.ROSTER_HOOK_PATH
local shot_path = Mock.SHOT_PATH
assert_equal(#mock.load_map_pre_hooks, 1, "one pre-load hook")
assert_equal(#mock.load_map_post_hooks, 1, "one post-load hook")
assert_equal(mock.hook_registration_counts[lifecycle_path], 1,
    "the Zoe lifecycle boundary is registered exactly once")
assert_equal(mock.hook_unregistration_counts[lifecycle_path] or 0, 0,
    "startup has not removed the Zoe lifecycle boundary")
assert_true(mock.hooks[lifecycle_path] ~= nil,
    "the Zoe lifecycle callback is live before travel")
assert_equal(mock.hook_registration_counts[roster_path], 1,
    "the party-roster boundary is registered exactly once")
assert_equal(mock.hook_unregistration_counts[roster_path] or 0, 0,
    "startup has not removed the party-roster boundary")
assert_true(mock.hooks[roster_path] ~= nil,
    "the party-roster callback is live before travel")
assert_equal(mock.hook_registration_counts[shot_path], 1,
    "the salvo burst consumer installs the shot boundary exactly once")
assert_equal(mock.hooks["/Script/Pal.PalActiveSkillSlot:CanUse"], nil,
    "helicopter startup never hooks or blocks native active skills")
local warmup_observe_calls = 0
local original_warmup_observe = first.asset_warmup_service.observe
function first.asset_warmup_service:observe(context)
    warmup_observe_calls = warmup_observe_calls + 1
    return original_warmup_observe(self, context)
end
invoke_observer(first, mock)
assert_equal(warmup_observe_calls, 0,
    "party observer never drives asset warmup")
assert_true(first.observation_context ~= nil,
    "the live world context is cached before travel")
local first_generation = first.actor_generation

-- A long-lived non-game map may have put warmup into timer-free dormancy.
-- Map-pre must discard that scalar state and map-post must create a fresh
-- budget without carrying the old attempt cap into the new world.
first.asset_warmup.discovery_dormant = true
first.asset_warmup.pre_world_retry_count =
    AssetWarmup.MAX_PRE_WORLD_ATTEMPTS
first.asset_warmup.start_attempt_count =
    AssetWarmup.MAX_PRE_WORLD_ATTEMPTS
first.asset_warmup.start_retry_count =
    AssetWarmup.MAX_PRE_WORLD_ATTEMPTS

-- Dormancy is a fail-open terminal state for combat. It cannot leave missiles
-- blocked merely because a non-game map exhausted discovery before travel.
local missile_feature_enabled = first.features.missile_salvo_enabled
first.features.missile_salvo_enabled = false
local dormant_weapon = first:observe_weapon_service(
    first.observation_context,
    "dormant_warmup_test"
)
assert_equal(dormant_weapon.code, "missile_salvo_disabled",
    "warmup dormancy releases the missile readiness gate")
first.features.missile_salvo_enabled = missile_feature_enabled

local map_pre_poison = seed_stale_service_uobjects(first, "map_pre")
local map_pre_deployment_before = first.deployment_serial
local map_pre_helicopter_deployment = nil
local map_pre_exact_capability = false
local original_map_pre_helicopter_clear = first.helicopter_service.clear
function first.helicopter_service:clear(reason)
    if reason == "load_map_pre" then
        map_pre_helicopter_deployment = first.deployment_serial
        map_pre_exact_capability = first.map_loading == true
            and first.map_cleanup_complete ~= true
            and first.map_retirement_active == true
            and first.map_retirement_epoch == first.map_transition_serial
    end
    return original_map_pre_helicopter_clear(self, reason)
end
mock:invoke_load_map_pre()
assert_equal(map_pre_helicopter_deployment, map_pre_deployment_before + 1,
    "exact LoadMapPre invalidates deployment identity before helicopter retirement")
assert_true(map_pre_exact_capability,
    "helicopter retirement runs only inside the exact synchronous map epoch")
assert_stale_service_uobjects_discarded(
    first,
    map_pre_poison,
    "map-pre discard"
)
assert_true(first.map_loading, "runtime enters map-loading state")
assert_equal(first.map_retirement_active, false,
    "LoadMapPre closes the scalar retirement transaction")
assert_equal(first.map_retirement_epoch, nil,
    "LoadMapPre clears the retirement epoch")
assert_equal(first.actions:count(), 0,
    "pre-load clears every delayed callback")
local loads_after_map_pre = mock.load_asset_requests
startup_warmup.callback()
assert_equal(mock.load_asset_requests, loads_after_map_pre,
    "retired pre-map warmup callback never loads old-world assets")
assert_equal(first.asset_warmup.start_attempt_count, 0,
    "retired pre-map warmup callback never performs discovery")
assert_equal(first.asset_warmup.start_retry_count, 0,
    "map-pre resets the retired discovery retry budget")
assert_equal(first.asset_warmup.pre_world_retry_count, 0,
    "map-pre resets the retired pre-world retry budget")
assert_equal(first.asset_warmup.discovery_dormant, false,
    "map-pre clears the retired title dormancy state")
assert_equal(first.observation_context, nil,
    "pre-load releases the cached player and Zoe context")
assert_equal(first.zoe.actor_address, nil,
    "pre-load releases the cached Zoe address")
assert_equal(first.actor_generation, first_generation + 1,
    "pre-load invalidates the actor generation")
assert_equal(first.dodge_counter.active, false,
    "native damage callback is inactive while loading")
assert_equal(first.missile_salvo_service.active, false,
    "missile salvo is inactive while loading")
assert_equal(mock.hook_registration_counts[shot_path], 1,
    "map-pre never re-installs the process-lifetime shot boundary")
assert_equal(mock.hook_registration_counts[lifecycle_path], 1,
    "map-pre preserves the one Zoe lifecycle registration")
assert_equal(mock.hook_unregistration_counts[lifecycle_path] or 0, 0,
    "map-pre never asks UE4SS to remove the Zoe lifecycle hook")
assert_true(mock.hooks[lifecycle_path] ~= nil,
    "the preserved lifecycle callback remains installed during travel")
assert_equal(mock.hook_registration_counts[roster_path], 1,
    "map-pre preserves the one party-roster registration")
assert_equal(mock.hook_unregistration_counts[roster_path] or 0, 0,
    "map-pre never asks UE4SS to remove the party-roster hook")
assert_true(mock.hooks[roster_path] ~= nil,
    "the preserved party-roster callback remains installed during travel")
local loading_unwraps = first.lifecycle.object_unwraps
local loading_roster_events = first.lifecycle.roster_events
mock:invoke_hook(
    lifecycle_path,
    "before",
    mock.objects.holder,
    mock.objects.actor,
    true
)
mock:invoke_hook(
    lifecycle_path,
    "after",
    mock.objects.holder,
    mock.objects.actor,
    true
)
assert_equal(first.lifecycle.object_unwraps, loading_unwraps,
    "the preserved callback is inert while the world is loading")
mock:invoke_hook(
    roster_path,
    "after",
    mock.objects.holder,
    {},
    {}
)
assert_equal(first.lifecycle.roster_events, loading_roster_events,
    "the preserved party-roster callback is inert while loading")
assert_equal(mock.hooks["/Script/Pal.PalActiveSkillSlot:CanUse"], nil,
    "map travel leaves native active skills entirely game-owned")
local refused = first:schedule_observation(0)
assert_equal(refused.ok, false,
    "no observer can be registered during LoadMap")
assert_equal(refused.code, "map_loading",
    "the map-loading scheduling gate is explicit")
local warmup_refused = first:wake_asset_warmup("during_load_map")
assert_equal(warmup_refused.ok, false,
    "warmup cannot be registered during LoadMap")
assert_equal(warmup_refused.code, "map_loading",
    "the warmup map-loading gate is explicit")

local loads_before_map_post = mock.load_asset_requests
local helper_loads_before_map_post =
    first.asset_warmup.helper_class_loads
mock:invoke_load_map_post()
assert_equal(first.map_loading, false, "runtime leaves map-loading state")
assert_equal(first.map_retirement_active, false,
    "map-post cannot inherit the old-world retirement capability")
assert_equal(first.map_pre_events, 1, "one pre-load event is counted")
assert_equal(first.map_post_events, 1, "one post-load event is counted")
assert_true(first.actions.entries[first.observation_key] ~= nil,
    "bounded recovery restarts only after LoadMap returns")
local map_post_warmup = first.actions.entries[AssetWarmup.START_KEY]
assert_true(map_post_warmup ~= nil,
    "warmup restarts independently after LoadMap returns")
assert_equal(map_post_warmup.delay_ms, 0,
    "map-post only schedules the deferred warmup start")
assert_equal(first.asset_warmup.start_attempt_count, 0,
    "map-post begins with a fresh warmup attempt budget")
assert_equal(first.asset_warmup.discovery_dormant, false,
    "map-post does not inherit title dormancy")
assert_equal(mock.load_asset_requests, loads_before_map_post,
    "LoadMapPost hook performs no warmup asset load")
assert_equal(first.asset_warmup.spawn_count, 0,
    "LoadMapPost hook performs no warmup actor spawn")
assert_equal(first.asset_warmup.helper_class_loads,
    helper_loads_before_map_post,
    "LoadMapPost hook performs no warmup helper-class load")
assert_equal(warmup_observe_calls, 0,
    "map resume does not route warmup through the party observer")
local party_attempts_before_warmup = first.party_recovery_attempts
assert_true(mock:invoke(map_post_warmup.handle).ok,
    "independent warmup callback executes")
assert_equal(first.party_recovery_attempts, party_attempts_before_warmup,
    "warmup callback never drives the party observer")
assert_equal(warmup_observe_calls, 1,
    "only the independent warmup callback performs world discovery")
assert_equal(first.asset_warmup.playable_world_retry_count, 1,
    "fresh game-world sentinel starts a new playable retry budget")
assert_equal(first.actions.entries[AssetWarmup.START_KEY].delay_ms,
    AssetWarmup.START_RETRY_INTERVAL_MS,
    "fresh game-world discovery returns to the fast interval")
assert_equal(first.asset_warmup.discovery_dormant, false,
    "one fresh game-world miss cannot immediately become dormant")
assert_equal(first.asset_warmup.helper_class_loads,
    helper_loads_before_map_post,
    "world-not-ready callback does not load the warmup class")
assert_true(first.dodge_counter.active,
    "native damage callback is restored after the map loads")
assert_equal(mock.hook_registration_counts[shot_path], 1,
    "map-post never re-installs the process-lifetime shot boundary")
assert_equal(mock.hook_registration_counts[lifecycle_path], 1,
    "map-post resumes without replacing the Zoe lifecycle hook")
assert_equal(mock.hook_unregistration_counts[lifecycle_path] or 0, 0,
    "one complete map transition performs no lifecycle unregistration")
assert_true(mock.hooks[lifecycle_path] ~= nil,
    "the original lifecycle callback is still live after travel")
assert_equal(mock.hook_registration_counts[roster_path], 1,
    "map-post resumes without replacing the party-roster hook")
assert_equal(mock.hook_unregistration_counts[roster_path] or 0, 0,
    "one complete map transition performs no party-roster unregistration")
assert_true(mock.hooks[roster_path] ~= nil,
    "the original party-roster callback is still live after travel")
local roster_events_before = first.lifecycle.roster_events
mock:invoke_hook(
    roster_path,
    "after",
    mock.objects.holder,
    {},
    {}
)
assert_equal(first.lifecycle.roster_events, roster_events_before + 1,
    "the preserved party-roster hook wakes the first post-map edit")
local lifecycle_events_before = first.lifecycle.events
mock:invoke_hook(
    lifecycle_path,
    "before",
    mock.objects.holder,
    mock.objects.actor,
    true
)
mock:invoke_hook(
    lifecycle_path,
    "after",
    mock.objects.holder,
    mock.objects.actor,
    true
)
assert_equal(first.lifecycle.events, lifecycle_events_before + 1,
    "the preserved hook delivers the first post-map Zoe event")
assert_equal(first.observation_context.zoe_actor, mock.objects.actor,
    "the post-map lifecycle event restores the live Zoe context")

local reset_poison = seed_stale_service_uobjects(first, "reset")
local original_warmup_wake = first.asset_warmup_service.wake
function first.asset_warmup_service:wake()
    error("forced warmup wake exception")
end
assert_true(first:reset("map_lifecycle_reset").ok,
    "runtime reset fails open when optional warmup throws")
assert_stale_service_uobjects_discarded(first, reset_poison, "reset discard")
assert_true(first.asset_warmup.warmup_failed,
    "warmup exception publishes a failed readiness state")
assert_true(first.actions.entries[first.observation_key] ~= nil,
    "warmup exception does not block party recovery")
first.asset_warmup_service.wake = original_warmup_wake
assert_true(first:reset("warmup_exception_recovery").ok,
    "a later reset can restore normal warmup scheduling")
assert_true(first.actions.entries[AssetWarmup.START_KEY] ~= nil,
    "normal warmup scheduling returns after exception recovery")

-- Load-map callbacks are process-lifetime bridges. Hot reload retargets the
-- same pair instead of accumulating one stale closure per generation.
local reload_poison = seed_stale_service_uobjects(first, "hot_reload")
local second = start_runtime(api, environment)
assert_stale_service_uobjects_discarded(
    first,
    reload_poison,
    "hot-reload teardown discard"
)
local second_lifecycle_registrations =
    mock.hook_registration_counts[lifecycle_path]
local second_lifecycle_unregistrations =
    mock.hook_unregistration_counts[lifecycle_path] or 0
local second_roster_registrations =
    mock.hook_registration_counts[roster_path]
local second_roster_unregistrations =
    mock.hook_unregistration_counts[roster_path] or 0
assert_equal(first.active, false, "hot reload tears down the old runtime")
assert_equal(#mock.load_map_pre_hooks, 1,
    "hot reload reuses the process-lifetime pre-load bridge")
assert_equal(#mock.load_map_post_hooks, 1,
    "hot reload reuses the process-lifetime post-load bridge")
assert_equal(environment.ZoeSupportFireMapLifecycleBridgeV1.root, second,
    "the map bridge targets only the replacement runtime")
assert_equal(mock.hook_registration_counts[shot_path], 1,
    "hot reload retargets the shot bridge instead of re-hooking")
assert_equal(mock.hooks["/Script/Pal.PalActiveSkillSlot:CanUse"], nil,
    "hot reload does not introduce an active-skill hook")

local retired_pre_events = first.map_pre_events
mock:invoke_load_map_pre()
assert_equal(first.map_pre_events, retired_pre_events,
    "the retired runtime pre-hook is inert")
assert_equal(second.map_pre_events, 1,
    "the current runtime clears at the pre-load boundary")
assert_equal(second.actions:count(), 0,
    "hot-reloaded runtime leaves no pending timer during travel")
assert_equal(mock.hook_registration_counts[lifecycle_path],
    second_lifecycle_registrations,
    "map-pre after hot reload still reuses the lifecycle hook")
assert_equal(mock.hook_unregistration_counts[lifecycle_path] or 0,
    second_lifecycle_unregistrations,
    "map-pre after hot reload performs no lifecycle unregistration")
assert_equal(mock.hook_registration_counts[roster_path],
    second_roster_registrations,
    "map-pre after hot reload still reuses the party-roster hook")
assert_equal(mock.hook_unregistration_counts[roster_path] or 0,
    second_roster_unregistrations,
    "map-pre after hot reload performs no party-roster unregistration")

local retired_post_events = first.map_post_events
mock:invoke_load_map_post()
assert_equal(first.map_post_events, retired_post_events,
    "the retired runtime post-hook is inert")
assert_equal(second.map_post_events, 1,
    "the current runtime resumes at the post-load boundary")
assert_true(second.actions.entries[second.observation_key] ~= nil,
    "hot-reloaded recovery resumes once")
assert_true(second.actions.entries[AssetWarmup.START_KEY] ~= nil,
    "hot-reloaded warmup resumes on its independent action")
assert_equal(mock.hook_registration_counts[lifecycle_path],
    second_lifecycle_registrations,
    "map-post after hot reload reuses its lifecycle registration")
assert_equal(mock.hook_unregistration_counts[lifecycle_path] or 0,
    second_lifecycle_unregistrations,
    "the second map transition also performs no unregistration")
assert_equal(mock.hook_registration_counts[roster_path],
    second_roster_registrations,
    "map-post after hot reload reuses its party-roster registration")
assert_equal(mock.hook_unregistration_counts[roster_path] or 0,
    second_roster_unregistrations,
    "the second map transition preserves the party-roster hook")
local teardown_poison = seed_stale_service_uobjects(second, "teardown")
assert_true(second:teardown("map_lifecycle_test").ok,
    "current runtime teardown succeeds")
assert_stale_service_uobjects_discarded(
    second,
    teardown_poison,
    "explicit teardown discard"
)
assert_true(mock.hooks[shot_path] ~= nil,
    "the process-lifetime shot bridge survives teardown by design")
assert_true(environment.ZoeSupportFireWeaponShotBridgeV1 ~= nil,
    "the shot bridge state is published for hot-reload retargeting")
assert_equal(mock.hooks["/Script/Pal.PalActiveSkillSlot:CanUse"], nil,
    "teardown still leaves native active skills unhooked")
assert_equal(environment.ZoeSupportFireActiveSkillCanUseBridgeV1, nil,
    "no retired active-skill bridge state is published")
assert_equal(environment.ZoeSupportFireMapLifecycleBridgeV1.root, nil,
    "teardown releases the current runtime map handler")
assert_equal(second.actions:count(), 0,
    "teardown leaves no delayed work")

-- Ordinary reset/reload must treat a pending helicopter GetOff as a global
-- pre-commit gate. A reason string alone never grants LoadMapPre authority.
local pending_environment = {}
local pending_api = Mock.new({
    lifecycle_hook_loaded = true,
    combat = {
        candidate_sources = { zoe_native_action = true },
        target_present = false,
    },
})
local pending_root = start_runtime(pending_api, pending_environment)
local pending_helicopter = pending_root.helicopter_service
local original_pending_helicopter_clear = pending_helicopter.clear
local pending_helicopter_calls = 0
function pending_helicopter:clear()
    pending_helicopter_calls = pending_helicopter_calls + 1
    return Result.err(
        "helicopter_dismount_confirmation_pending",
        "synthetic later-tick GetOff confirmation",
        "helicopter_clear"
    )
end

local pending_voice = pending_root.voice_director_service
local original_pending_voice_clear = pending_voice.clear
local pending_voice_clears = 0
function pending_voice:clear(reason)
    pending_voice_clears = pending_voice_clears + 1
    return original_pending_voice_clear(self, reason)
end

local pending_context = { marker = "preserve_on_pending" }
pending_root.observation_context = pending_context
local pending_deployment = pending_root.deployment_serial
local pending_actor_generation = pending_root.actor_generation
local pending_action_count = pending_root.actions:count()
local pending_hook_count = pending_root.hooks:count()
local pending_map_bridge = pending_environment[Runtime.MAP_BRIDGE_NAME]

local ordinary_pending = pending_root:clear_world_services("load_map_pre")
assert_equal(ordinary_pending.code, "runtime_helicopter_clear_pending",
    "a reason string cannot bypass ordinary GetOff confirmation")
assert_equal(pending_root.deployment_serial, pending_deployment,
    "pending ordinary clear preserves deployment identity")
assert_equal(pending_root.actor_generation, pending_actor_generation,
    "pending ordinary clear preserves actor identity")
assert_equal(pending_root.active, true,
    "pending ordinary clear leaves the runtime active")
assert_equal(pending_root.actions:count(), pending_action_count,
    "pending ordinary clear preserves the shared confirmation action")
assert_equal(pending_root.hooks:count(), pending_hook_count,
    "pending ordinary clear preserves hook ownership")
assert_equal(pending_root.observation_context, pending_context,
    "pending ordinary clear preserves the current observation context")
assert_equal(pending_voice_clears, 0,
    "pending ordinary clear never tears down a later service")

local pending_reset = pending_root:reset("pending_reset")
assert_equal(pending_reset.ok, false,
    "reset reports the pending helicopter owner")
assert_equal(pending_root.active, true,
    "failed reset keeps the old runtime operational")
assert_equal(pending_root.deployment_serial, pending_deployment,
    "failed reset cannot advance deployment identity")
assert_equal(pending_root.actions:count(), pending_action_count,
    "failed reset cannot clear or replace shared actions")
assert_equal(pending_voice_clears, 0,
    "failed reset never reaches world resume or other teardown")

local pending_teardown = pending_root:teardown("pending_teardown")
assert_equal(pending_teardown.code, "runtime_helicopter_clear_pending",
    "runtime teardown reports the retained helicopter owner")
assert_equal(pending_root.active, true,
    "pending teardown preserves the old root as sole active owner")
assert_equal(pending_root.teardown_complete, false,
    "pending teardown cannot publish a partial completion")
assert_equal(pending_root.actor_generation, pending_actor_generation,
    "pending teardown preserves actor generation")
assert_equal(pending_root.actions:count(), pending_action_count,
    "pending teardown preserves the stable service tick")
assert_equal(pending_root.hooks:count(), pending_hook_count,
    "pending teardown preserves registration ownership")
assert_equal(pending_environment[Runtime.MAP_BRIDGE_NAME], pending_map_bridge,
    "pending teardown preserves the process-lifetime map bridge")
assert_equal(pending_map_bridge.root, pending_root,
    "pending teardown keeps the bridge targeted at the live old root")
assert_equal(pending_voice_clears, 0,
    "pending teardown short-circuits before every later service")

local blocked_replacement = Bootstrap.start({
    api = pending_api,
    asset_warmup_enabled = true,
    diagnostics_enabled = false,
    environment = pending_environment,
    sink = function() end,
})
assert_equal(blocked_replacement.ok, false,
    "Runtime.acquire refuses to publish over a pending helicopter owner")
assert_equal(pending_environment[Runtime.ROOT_NAME], pending_root,
    "failed replacement leaves the exact old root published")
assert_equal(pending_root.active, true,
    "failed replacement leaves the old root operational")
assert_equal(pending_root.actions:count(), pending_action_count,
    "failed replacement preserves the old confirmation actions")
assert_equal(pending_voice_clears, 0,
    "failed replacement performs no partial teardown")
assert_equal(pending_helicopter_calls, 4,
    "each explicit clear/reset/teardown/reload attempt reaches one heli gate")

-- Model the later-tick confirmation by restoring the real clear. The next
-- acquire may now retire the old root completely and publish one replacement.
pending_helicopter.clear = original_pending_helicopter_clear
pending_voice.clear = original_pending_voice_clear
local replacement = start_runtime(pending_api, pending_environment)
assert_true(replacement ~= pending_root,
    "a confirmed retry publishes a fresh runtime root")
assert_equal(pending_root.active, false,
    "the confirmed retry fully retires the old root")
assert_equal(pending_root.actions:count(), 0,
    "the confirmed retry leaves no old actions")
assert_equal(pending_root.hooks:count(), 0,
    "the confirmed retry leaves no old registrations")
assert_true(replacement:teardown("pending_gate_test_cleanup").ok,
    "the replacement runtime tears down normally")

print("PASS p2_map_lifecycle_test")
