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

local function deploy(root, mock)
    -- 관찰 키를 직접 겨눈다(150ms 근접 억제 사슬이 최소 지연을 독점).
    for _ = 1, 3 do
        local entry = root.actions.entries[root.observation_key]
        assert_true(entry ~= nil, "observer action")
        assert_true(mock:invoke(entry.handle).ok, "observer tick")
        if root.zoe.deployment_active == true then
            break
        end
    end
    assert_equal(root.zoe.deployment_active, true, "Zoe deployed")
end

local function bind_enemy_target(root, mock)
    local target = mock.objects.target
    root.combat.target_verdict = "ALLOW"
    root.combat.selected_target_object = target
    root.combat.selected_target_address = tostring(target:GetAddress())
    root.combat.target_runtime_generation = root.runtime_generation
    root.combat.target_actor_generation = root.actor_generation
    root.combat.target_deployment_serial = root.deployment_serial
end

local cycles = 100
local now = 1.0
local api, mock = Mock.new({ mode = "shotgun", distance_m = 29 })
local environment = {}
local root = nil
local stale_callback_noops = 0

for cycle = 1, cycles do
    now = cycle
    local started = Bootstrap.start({
        api = api,
        clock = function() return now end,
        dodge_random = function() return 0.1 end,
        environment = environment,
        sink = function() end,
    })
    assert_true(started.ok, "reload startup " .. tostring(cycle))
    root = started.value
    if cycle == 1 then
        local fallback = root.actions.entries[
            "p2_dodge_counter_native_fallback"
        ]
        assert_true(fallback ~= nil, "initial fallback timer")
        assert_true(mock:invoke(fallback.handle).ok,
            "initial fallback activation")
    end
    deploy(root, mock)
    bind_enemy_target(root, mock)

    -- Native readiness is latched after the first replacement runtime; the
    -- Lua applicability fallback therefore owns only the first cycle.
    if cycle == 1 then
        assert_true(mock.hooks[Mock.APPLICABILITY_PATH] ~= nil,
            "initial applicability fallback hook")
    else
        assert_equal(mock.hooks[Mock.APPLICABILITY_PATH], nil,
            "native bridge owns applicability " .. tostring(cycle))
    end
    assert_equal(mock.hooks[Mock.ADD_HP_PATH], nil,
        "AddHP hook absent " .. tostring(cycle))
    local hp_before = mock.objects.parameter_component.hp_value
    local hit = nil
    if cycle == 1 then
        hit = mock:invoke_damage()
        assert_equal(hit.applicable, false,
            "selected fallback hit rejected")
        assert_equal(hit.override, false,
            "fallback false override")
    else
        local native_route = rawget(_G, "ZSF_NativeDamageRouteV2")
        local native_callback = rawget(_G, "ZSF_NativeDamageDecisionV2")
        assert_true(type(native_route) == "function"
                and type(native_callback) == "function",
            "native V2 damage bridge callbacks")
        assert_equal(native_route(mock.objects.actor:GetAddress()), 1,
            "exact Zoe raw-address route " .. tostring(cycle))
        hit = {
            rejected = native_callback(
                mock.objects.actor,
                mock.objects.target,
                1,
                0,
                false,
                70000 + cycle
            ),
        }
        assert_equal(hit.rejected, true,
            "selected native hit rejected " .. tostring(cycle))
    end
    assert_equal(mock.objects.parameter_component.hp_value, hp_before,
        "no HP pipeline " .. tostring(cycle))
    assert_equal(root:status().dodge_counter_owner_count, 1,
        "owner active " .. tostring(cycle))
    assert_equal(root:status().dodge_counter_grenades_scheduled, 1,
        "one grenade schedule " .. tostring(cycle))

    local _, action = mock:find_delayed_by_delay(800)
    assert_true(action ~= nil, "fixed dodge window " .. tostring(cycle))
    local stale = action.callback
    if cycle < cycles then
        local next_started = Bootstrap.start({
            api = api,
            clock = function() return now end,
            dodge_random = function() return 0.1 end,
            environment = environment,
            sink = function() end,
        })
        assert_true(next_started.ok,
            "replacement startup " .. tostring(cycle))
        root = next_started.value
        local stale_result = stale()
        assert_equal(stale_result, nil,
            "stale callback is silent at the UE4SS boundary")
        stale_callback_noops = stale_callback_noops + 1
        assert_true(root:teardown("replacement_cycle").ok,
            "replacement teardown")
    end
end

assert_true(root:teardown("dodge_reload_final").ok, "final teardown")
assert_true(root:teardown("dodge_reload_idempotent").ok,
    "idempotent teardown")
assert_equal(mock:count(mock.hooks), 1,
    "only the process-lifetime shot bridge survives teardown")
assert_true(environment.ZoeSupportFireWeaponShotBridgeV1 ~= nil,
    "the process-lifetime shot bridge is published for the salvo consumer")
assert_equal(mock:count(mock.delayed), 0, "final timers")
assert_equal(root:status().dodge_counter_owner_count, 0, "final owner")
assert_equal(stale_callback_noops, cycles - 1, "stale callback count")
assert_equal(mock.damage_set_calls, 0, "no damage structure writes")
assert_equal(mock.hp_delta_set_calls, 0, "no HP-delta writes")

io.write(
    "P2_DODGE_TEARDOWN_RELOAD_TEST PASS cycles=", tostring(cycles),
    " stale_callback_noops=", tostring(stale_callback_noops),
    " applicability_hook=1 grenade_diagnostics=off ",
    "add_hp_hook=0 surviving_hooks=shot_bridge_only final_timers=0 ",
    "final_owner=0\n"
)
