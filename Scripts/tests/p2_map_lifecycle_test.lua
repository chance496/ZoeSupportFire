package.path = "./?.lua;./?/init.lua;" .. package.path

local Bootstrap = require("zsf.bootstrap")
local LifecycleDispatcher = require("zsf.lifecycle_dispatcher")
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

local function start_runtime(api, environment)
    local started = Bootstrap.start({
        api = api,
        diagnostics_enabled = false,
        environment = environment,
        sink = function() end,
    })
    assert_true(started.ok, "runtime starts")
    return started.value
end

local function invoke_observer(root, mock)
    local entry = root.actions.entries[root.observation_key]
    assert_true(entry ~= nil, "observer action is scheduled")
    assert_true(mock:invoke(entry.handle).ok, "observer action succeeds")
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
local lifecycle_path = LifecycleDispatcher.HOOK_PATH
local shot_path = Mock.SHOT_PATH
assert_equal(#mock.load_map_pre_hooks, 1, "one pre-load hook")
assert_equal(#mock.load_map_post_hooks, 1, "one post-load hook")
assert_equal(mock.hook_registration_counts[lifecycle_path], 1,
    "the Zoe lifecycle boundary is registered exactly once")
assert_equal(mock.hook_unregistration_counts[lifecycle_path] or 0, 0,
    "startup has not removed the Zoe lifecycle boundary")
assert_true(mock.hooks[lifecycle_path] ~= nil,
    "the Zoe lifecycle callback is live before travel")
assert_equal(mock.hook_registration_counts[shot_path], 1,
    "the salvo burst consumer installs the shot boundary exactly once")
assert_equal(mock.hooks["/Script/Pal.PalActiveSkillSlot:CanUse"], nil,
    "helicopter startup never hooks or blocks native active skills")
invoke_observer(first, mock)
assert_true(first.observation_context ~= nil,
    "the live world context is cached before travel")
local first_generation = first.actor_generation

mock:invoke_load_map_pre()
assert_true(first.map_loading, "runtime enters map-loading state")
assert_equal(first.actions:count(), 0,
    "pre-load clears every delayed callback")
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
local loading_unwraps = first.lifecycle.object_unwraps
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
assert_equal(mock.hooks["/Script/Pal.PalActiveSkillSlot:CanUse"], nil,
    "map travel leaves native active skills entirely game-owned")
local refused = first:schedule_observation(0)
assert_equal(refused.ok, false,
    "no observer can be registered during LoadMap")
assert_equal(refused.code, "map_loading",
    "the map-loading scheduling gate is explicit")

mock:invoke_load_map_post()
assert_equal(first.map_loading, false, "runtime leaves map-loading state")
assert_equal(first.map_pre_events, 1, "one pre-load event is counted")
assert_equal(first.map_post_events, 1, "one post-load event is counted")
assert_true(first.actions.entries[first.observation_key] ~= nil,
    "bounded recovery restarts only after LoadMap returns")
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

-- Load-map callbacks are process-lifetime bridges. Hot reload retargets the
-- same pair instead of accumulating one stale closure per generation.
local second = start_runtime(api, environment)
local second_lifecycle_registrations =
    mock.hook_registration_counts[lifecycle_path]
local second_lifecycle_unregistrations =
    mock.hook_unregistration_counts[lifecycle_path] or 0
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

local retired_post_events = first.map_post_events
mock:invoke_load_map_post()
assert_equal(first.map_post_events, retired_post_events,
    "the retired runtime post-hook is inert")
assert_equal(second.map_post_events, 1,
    "the current runtime resumes at the post-load boundary")
assert_true(second.actions.entries[second.observation_key] ~= nil,
    "hot-reloaded recovery resumes once")
assert_equal(mock.hook_registration_counts[lifecycle_path],
    second_lifecycle_registrations,
    "map-post after hot reload reuses its lifecycle registration")
assert_equal(mock.hook_unregistration_counts[lifecycle_path] or 0,
    second_lifecycle_unregistrations,
    "the second map transition also performs no unregistration")
assert_true(second:teardown("map_lifecycle_test").ok,
    "current runtime teardown succeeds")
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

print("PASS p2_map_lifecycle_test")
