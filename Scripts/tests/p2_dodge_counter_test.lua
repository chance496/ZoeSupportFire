package.path = "./?.lua;./?/init.lua;" .. package.path

local Bootstrap = require("zsf.bootstrap")
local Mock = require("tests.mocks.integrated_weapon_runtime_mock")
local Result = require("zsf.result")
local GrenadeDiagnostics = require("zsf.test.grenade_diagnostics")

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

local function find_event(logs, event)
    local event_text = "|event=" .. event .. "|"
    for index, line in ipairs(logs) do
        if line:find(event_text, 1, true) then
            return index, line
        end
    end
    return nil, nil
end

local function count_event(logs, event)
    local count = 0
    local event_text = "|event=" .. event .. "|"
    for _, line in ipairs(logs) do
        if line:find(event_text, 1, true) then
            count = count + 1
        end
    end
    return count
end

local function deploy(root, mock)
    -- 관찰 키를 직접 겨눈다. 최소 지연 헬퍼(current_action)는 150ms
    -- 근접 억제 사슬이 항상 이기면서 배치 루프를 굶긴다.
    for _ = 1, 3 do
        local entry = root.actions.entries[root.observation_key]
        assert_true(entry ~= nil, "initial observer action")
        assert_true(mock:invoke(entry.handle).ok, "initial observer tick")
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

local function activate_applicability_fallback(root, mock)
    local entry = root.actions.entries[
        "p2_dodge_counter_native_fallback"
    ]
    assert_true(entry ~= nil, "native bridge grace timer is registered")
    assert_true(mock:invoke(entry.handle).ok,
        "native bridge grace timer activates the fallback")
    assert_true(mock.hooks[Mock.APPLICABILITY_PATH] ~= nil,
        "IsApplicableDamage fallback hook registered")
    assert_equal(root:status().native_bridge_ready, false,
        "fallback does not claim native bridge readiness")
    assert_equal(root:status().applicability_fallback_active, true,
        "fallback owns the damage boundary")
end

local function make_causer(address, full_name)
    local class = {}
    function class:GetFullName()
        return "BlueprintGeneratedClass /Mock/" .. full_name .. "_C"
    end
    local value = { address = address, valid = true }
    function value:IsValid()
        return self.valid == true
    end
    function value:GetAddress()
        return self.address
    end
    function value:GetFullName()
        return full_name .. "_C /Mock/" .. full_name
    end
    function value:GetClass()
        return class
    end
    return value
end

local now = 1.0
local samples = { 0.75, 0.1, 0.75 }
local sample_index = 0
local api, mock = Mock.new({
    combat = { target_present = false },
    component_query_empty = true,
    distance_m = 8,
    mode = "shotgun",
})
local logs = {}
local started = Bootstrap.start({
    api = api,
    clock = function() return now end,
    dodge_random = function()
        sample_index = sample_index + 1
        return samples[sample_index]
    end,
    environment = {},
    grenade_diagnostics = GrenadeDiagnostics,
    log_level = "DEBUG",
    performance_metrics_enabled = true,
    sink = function(line)
        logs[#logs + 1] = line
    end,
})
assert_true(started.ok, "dodge startup")
local root = started.value
-- Timer-free warmup dormancy is fail-open just like a reported warmup failure.
-- Force the following branch to prove the grenade gate was released without
-- requiring a real damage action record.
local saved_asset_warmup = root.asset_warmup
root.asset_warmup = {}
root.asset_warmup.core_ready = false
root.asset_warmup.warmup_failed = false
root.asset_warmup.discovery_dormant = true
local saved_core_asset_failure = root.dodge_counter_service.core_asset_failure
root.dodge_counter_service.core_asset_failure = { code = "test_core_unavailable" }
local dormant_grenade = root.dodge_counter_service:schedule_counter_grenade(
    {},
    1,
    0.0
)
assert_equal(dormant_grenade.code, "dodge_grenade_service_blocked",
    "warmup dormancy releases the grenade readiness gate")
root.dodge_counter_service.core_asset_failure = saved_core_asset_failure
root.asset_warmup = saved_asset_warmup
-- 이 테스트는 회피 파이프라인 격리가 목적이다. 통합 흐름에서 자동
-- 살보가 무장되면 보호 창이 회피를 양보시키므로(설계 동작 - 살보
-- 테스트가 검증), 여기서는 창을 닫아 회피 자체를 검증한다.
root.missile_salvo_service.is_protection_window = function()
    return false
end
activate_applicability_fallback(root, mock)
deploy(root, mock)
bind_enemy_target(root, mock)

assert_true(mock.hooks[Mock.APPLICABILITY_PATH] ~= nil,
    "IsApplicableDamage hook registered")
assert_equal(mock.hooks[Mock.ADD_HP_PATH], nil,
    "AddHP mutation hook is absent")

local hp_before = mock.objects.parameter_component.hp_value
local native_rejected = mock:invoke_damage({ original_return = false })
assert_equal(native_rejected.applicable, false,
    "native false remains not applicable")
assert_equal(native_rejected.override, nil,
    "native false is not overridden")
assert_equal(mock.objects.parameter_component.hp_value, hp_before,
    "native false has no downstream damage")
assert_equal(sample_index, 0, "native false does not sample")

local foreign = mock:invoke_damage({ defender = mock.objects.target })
assert_equal(foreign.applicable, true, "foreign defender remains native")
assert_equal(sample_index, 0, "foreign defender does not sample")
assert_equal(mock.objects.parameter_component.hp_value, hp_before,
    "foreign defender does not damage Zoe")

local environmental = mock:invoke_damage({ environment = true })
assert_equal(environmental.applicable, true,
    "environmental hit remains applicable")
assert_equal(environmental.hp_delta, -240000,
    "environmental hit damages Zoe normally")
assert_equal(sample_index, 0, "environmental hit does not sample")

local applicability_calls = mock.applicability_invocations
local dot = mock:invoke_non_collision_damage({ plus_hp = -90000 })
assert_equal(dot.hp_delta, -90000, "non-collision damage remains native")
assert_equal(mock.applicability_invocations, applicability_calls,
    "DoT does not enter the direct-hit boundary")
assert_equal(sample_index, 0, "DoT does not sample")

-- Knocked out, she lies where she fell and is still hit for a few seconds. A roll would stand her up.
do
    local health = mock.objects.parameter_component
    local alive = health.hp_value
    local hurt = root.dodge_counter.damage_callbacks
    health.hp_value = 0
    assert_equal(mock:invoke_damage().applicable, true, "a hit on her is left to the game")
    assert_equal(sample_index, 0, "no dodge is drawn for her")
    assert_equal(root.dodge_counter.damage_callbacks, hurt, "and she does not cry out")
    health.hp_value = alive
end

now = 2.0
local downstream_before = {
    add_hp = mock.add_hp_invocations,
    popup = mock.damage_popup_events,
    reaction = mock.hit_reaction_events,
    status = mock.status_effect_events,
}
local normal = mock:invoke_damage()
assert_equal(normal.applicable, true,
    "non-selected hit keeps the native applicability result")
assert_equal(normal.override, nil, "non-selected hit has no override")
assert_equal(normal.hp_delta, -240000, "non-selected hit loses HP")
assert_equal(sample_index, 1, "non-selected hit samples once")
assert_equal(mock.roll_play_requests, 0,
    "non-selected hit does not start a roll")
assert_equal(mock.add_hp_invocations, downstream_before.add_hp + 1,
    "non-selected hit reaches AddHP")
assert_equal(mock.damage_popup_events, downstream_before.popup + 1,
    "non-selected hit reaches damage popup")
assert_equal(mock.hit_reaction_events, downstream_before.reaction + 1,
    "non-selected hit reaches hit reaction")
assert_equal(mock.status_effect_events, downstream_before.status + 1,
    "non-selected hit reaches status processing")

local duplicate_pass = mock:invoke_applicability()
assert_equal(duplicate_pass, true,
    "duplicate native hit check reuses pass-through")
assert_equal(sample_index, 1,
    "duplicate native hit check does not resample")

now = 2.1
downstream_before = {
    add_hp = mock.add_hp_invocations,
    popup = mock.damage_popup_events,
    reaction = mock.hit_reaction_events,
    status = mock.status_effect_events,
}
local dodged = mock:invoke_damage()
assert_equal(dodged.applicable, false,
    "selected hit overrides applicability to false")
assert_equal(dodged.override, false,
    "selected hit returns an explicit false override")
assert_equal(dodged.hp_delta, 0,
    "selected hit never reaches HP mutation")
assert_equal(sample_index, 2, "selected hit samples once")
assert_equal(mock.roll_play_requests, 1,
    "selected hit starts one mapped NPC side-step")
assert_equal(mock.last_dodge_action_type, 72,
    "sample selects Zoe's mapped right-step action")
assert_equal(mock.roll_active, true, "roll is active before rejection")
assert_equal(mock.add_hp_invocations, downstream_before.add_hp,
    "selected hit never reaches AddHP")
assert_equal(mock.damage_popup_events, downstream_before.popup,
    "selected hit has no damage popup")
assert_equal(mock.hit_reaction_events, downstream_before.reaction,
    "selected hit has no hit reaction")
assert_equal(mock.status_effect_events, downstream_before.status,
    "selected hit has no status processing")
assert_equal(mock.damage_set_calls, 0,
    "damage wrappers are never mutated")
assert_equal(mock.hp_delta_set_calls, 0,
    "FixedPoint64 wrappers are never mutated")

local duplicate_reject = mock:invoke_applicability()
assert_equal(duplicate_reject, false,
    "duplicate selected hit check remains rejected")
assert_equal(sample_index, 2,
    "duplicate selected hit check does not resample")
local component_fanout_reject = mock:invoke_applicability({
    component = make_causer(12000, "OtherReceivedComponent"),
})
assert_equal(component_fanout_reject, false,
    "the same causer/receiver hit is deduplicated across components")
assert_equal(sample_index, 2,
    "component fan-out does not resample")
assert_equal(root:status().dodge_counter_grenades_scheduled, 1,
    "duplicate hit does not schedule another grenade")
for _, primitive in ipairs(mock.objects.zoe_primitives) do
    assert_equal(primitive.collision_response, 0,
        "the Bullet channel is ignored only during the dodge window")
end

local grenade_handle = mock:find_delayed_by_delay(80)
assert_true(grenade_handle ~= nil,
    "selected hit schedules one 80ms grenade task")
assert_true(mock:invoke(grenade_handle).ok,
    "deferred grenade launch dispatch completes")
assert_equal(#mock.spawned_bullets, 1,
    "one grenade projectile is created during the roll")
assert_equal(root:status().dodge_counter_grenades_spawned, 1,
    "initial trajectory dispatch counts exactly one grenade")
assert_equal(root:status().dodge_counter_grenade_monitor_registrations, 0,
    "no 50ms grenade monitor is registered")
assert_equal(mock:find_delayed_by_delay(50), nil,
    "the grenade hot path has no 50ms callback")

now = 2.2
local rolling_hit = mock:invoke_damage({
    component = mock.objects.parameter_component,
})
assert_equal(rolling_hit.applicable, false,
    "direct hit during the roll is rejected")
assert_equal(rolling_hit.hp_delta, 0,
    "rolling hit never reaches HP mutation")
assert_equal(sample_index, 2,
    "rolling hit does not sample again")
assert_equal(root:status().dodge_counter_grenades_scheduled, 1,
    "rolling hit does not schedule another grenade")
assert_equal(#mock.spawned_bullets, 1,
    "rolling hit does not spawn another grenade")

local bullet = mock.spawned_bullets[1]
assert_equal(bullet.owner, mock.objects.actor, "grenade owner is Zoe")
assert_equal(bullet.Instigator, mock.objects.actor,
    "grenade instigator is Zoe")
assert_equal(bullet.ignored_actor, mock.objects.actor,
    "grenade ignores Zoe")
assert_equal(bullet.weapon_damage, 120, "grenade damage initialized")
assert_equal(bullet.initialization_weapon, mock.objects.grenade_weapon_cdo,
    "custom grenade CDO supplies projectile initialization only")
assert_equal(mock.create_bullet_requests, 1,
    "Palworld initializes the directly created grenade exactly once")
assert_equal(mock.spawn_bullet_requests, 0,
    "grenade avoids PalBulletCreator's detached low-level spawn")
assert_equal(mock.begin_deferred_actor_requests, 0,
    "grenade does not bypass Palworld initialization with a raw deferred spawn")
assert_equal(mock.finish_spawning_requests, 0,
    "grenade creation is completed inside Palworld's creator")
assert_equal(bullet.finished_spawning, true,
    "grenade enters the world without a throw or equip action")
assert_equal(bullet.weapon_initialized, true,
    "Palworld creator applies the grenade weapon initialization data")
assert_equal(bullet.teleported_to_launch_origin, true,
    "initialized grenade is placed back at Zoe before launch")
assert_true(bullet.ProjectileMovement.Velocity.X > 0
        and bullet.ProjectileMovement.Velocity.Y > 0,
    "grenade receives world velocity toward the attacker")
assert_true(bullet.ProjectileMovement.MaxSpeed > 1800.0,
    "grenade movement max speed is raised for the ballistic solution")
assert_equal(bullet.ProjectileMovement.activated, true,
    "grenade movement activated")
assert_true(type(bullet.rotation.Pitch) == "number",
    "grenade pitch comes from the world ballistic solution")
assert_equal(bullet.StaticMesh.visible, true,
    "pooled grenade mesh is explicitly visible")
assert_equal(bullet.StaticMesh.hidden, false,
    "pooled grenade mesh is explicitly unhidden")
assert_equal(bullet.StaticMesh.static_mesh, mock.objects.grenade_mesh,
    "a pooled stock mesh is replaced with Zoe's grenade mesh")
assert_equal(bullet.StaticMesh.materials[1], mock.objects.grenade_material,
    "material slot zero is replaced with Zoe's pink material")
assert_equal(bullet.StaticMesh.static_mesh_set_requests, 1,
    "Zoe's grenade mesh is bound exactly once")
assert_equal(bullet.StaticMesh.material_set_requests, 1,
    "Zoe's pink material is bound exactly once")
assert_equal(bullet.NS_SkillSign02.visible, false,
    "moving radius telegraph is explicitly hidden")
assert_equal(bullet.NS_SkillSign02.activated, false,
    "moving radius telegraph is explicitly deactivated")
assert_equal(bullet.NS_SkillSign02.deactivate_requests, 1,
    "a stale pooled radius telegraph is suppressed exactly once")
assert_equal(bullet.RootComponent.collision_enabled, 3,
    "pooled grenade collision is explicitly restored")
assert_equal(root:status().dodge_counter_grenade_begin_plays, 0,
    "direct projectile creation does not depend on an unreliable BeginPlay hook")
assert_equal(mock.load_asset_requests, 0,
    "the warmed grenade hot path performs no synchronous asset load")

local target_hp_before_grenade =
    mock.objects.foreign_parameter_component.hp_value
local flight = nil
for _, value in pairs(root.dodge_counter_service.grenade_flights) do
    flight = value
    break
end
assert_true(flight ~= nil, "one live grenade flight is tracked")
assert_true(flight.impact_delay_ms >= 550
        and flight.impact_delay_ms <= 1200,
    "predicted impact is clamped to the 0.55-1.20 second range")
local impact_handle = mock:find_delayed_by_delay(flight.impact_delay_ms)
assert_true(impact_handle ~= nil,
    "one predicted-impact callback is scheduled")
assert_true(mock:invoke(impact_handle).ok,
    "predicted-impact callback detonates the grenade")
assert_equal(count_event(logs, "dodge_grenade_terminal_guidance_applied"),
    0, "Lua terminal guidance is removed")
assert_equal(#mock.spawned_explosions, 1,
    "one predicted-impact stock NPC grenade explosion is spawned")
local explosion = mock.spawned_explosions[1]
assert_equal(explosion.owner, mock.objects.actor,
    "grenade explosion owner is Zoe")
assert_equal(explosion.Instigator, mock.objects.actor,
    "grenade explosion instigator is Zoe")
assert_equal(explosion.power.damage, 120,
    "grenade explosion receives the configured damage")
assert_equal(explosion.power.rate, 1.0,
    "grenade explosion receives the stock power multiplier")
assert_equal(explosion.power.pvp_weapon_damage, 0.1,
    "grenade explosion preserves the stock PvP weapon multiplier")
assert_equal(explosion.power.pvp_building_damage, 1.0,
    "grenade explosion preserves the stock PvP building multiplier")
assert_equal(explosion.power.pvp_guild_pal_damage, 0.5,
    "grenade explosion preserves the stock guild-Pal multiplier")
assert_equal(explosion.power.unknown_flag, false,
    "grenade explosion preserves the stock SetPower flag")
assert_true(mock.objects.foreign_parameter_component.hp_value
        < target_hp_before_grenade,
    "grenade explosion decreases the validated enemy's HP")
assert_equal(mock.begin_deferred_actor_requests, 1,
    "one deferred stock explosion actor is created")
assert_equal(mock.finish_spawning_requests, 1,
    "the stock explosion is finished exactly once")
assert_equal(bullet.destroyed, true,
    "grenade projectile retires after detonation")
assert_equal(bullet.ProjectileMovement.stopped, true,
    "grenade projectile movement stops after detonation")
assert_equal(bullet.ProjectileMovement.deactivated, true,
    "grenade projectile movement deactivates after detonation")
assert_equal(bullet.ProjectileMovement.stop_movement_requests, 1,
    "grenade projectile movement is stopped exactly once")
assert_equal(bullet.ProjectileMovement.deactivate_requests, 1,
    "grenade projectile movement is deactivated exactly once")
assert_equal(bullet.actor_collision, false,
    "grenade projectile collision is disabled after detonation")
assert_equal(bullet.bHidden, true,
    "grenade projectile is hidden after detonation")
assert_equal(bullet.collision_enable_requests, 2,
    "grenade collision is restored at spawn and disabled at detonation")
assert_equal(bullet.hidden_in_game_requests, 3,
    "grenade is hidden for setup, revealed, then hidden at detonation")
assert_equal(bullet.destroy_requests, 1,
    "grenade projectile receives one destroy request")
assert_equal(mock.post_destroy_projectile_accesses, 0,
    "destroyed grenade UObject is never inspected or invoked again")
assert_equal(root:status().dodge_counter_grenade_fuses_observed, 1,
    "one grenade detonation boundary is observed")
assert_equal(root:status().dodge_counter_grenade_detonations, 1,
    "predicted impact spawns exactly one explosion")
assert_equal(mock:find_delayed_by_delay(3000), nil,
    "predicted impact cancels the safety fuse")
local damage_check = mock:find_delayed_by_delay(100)
assert_true(damage_check ~= nil,
    "grenade schedules a target HP verification")
assert_true(mock:invoke(damage_check).ok,
    "grenade target HP verification completes")
local lifecycle_check = mock:find_delayed_by_delay(150)
assert_true(lifecycle_check ~= nil,
    "grenade schedules a post-detonation lifecycle check")
assert_true(mock:invoke(lifecycle_check).ok,
    "grenade post-detonation lifecycle check completes")
assert_equal(root:status().dodge_counter_grenade_lifecycle_verified, 1,
    "visual identity, direction, proximity, enemy damage and retirement correlate")

mock:finish_roll()
now = 2.3
local early_action_end_hit = mock:invoke_damage()
assert_equal(early_action_end_hit.applicable, false,
    "the dodge remains invulnerable after the action pointer ends early")
assert_equal(early_action_end_hit.hp_delta, 0,
    "the full fixed window rejects damage")
assert_equal(sample_index, 2,
    "an early action end does not resample before 0.8 seconds")
assert_equal(root:status().dodge_counter_state, "ROLLING",
    "the fixed dodge window outlives an early action end")
local roll_handle = mock:find_delayed_by_delay(800)
assert_true(roll_handle ~= nil, "0.8-second dodge window action")
assert_true(mock:invoke(roll_handle).ok, "dodge window completion")
assert_equal(root:status().dodge_counter_owner_count, 0,
    "dodge owner releases at the fixed window boundary")
assert_equal(root:status().dodge_counter_state, "DORMANT",
    "counter returns to dormant")
for _, primitive in ipairs(mock.objects.zoe_primitives) do
    assert_equal(primitive.collision_response, 2,
        "the original Bullet collision response is restored")
end

now = 3.0
local after_roll = mock:invoke_damage()
assert_equal(after_roll.applicable, true,
    "next independent hit is sampled after roll completion")
assert_equal(after_roll.hp_delta, -240000,
    "failed post-roll sample reaches native damage")
assert_equal(sample_index, 3, "post-roll hit receives a fresh sample")

local status = root:status()
assert_true(status.applicability_boundary_proven,
    "exact-Zoe original-true boundary is proven")
assert_equal(status.applicability_boundary_proof_events, 1,
    "boundary is proven once")
assert_equal(status.dodge_counter_rolls_started, 1,
    "one roll starts")
assert_equal(status.dodge_counter_damage_ignored, 3,
    "selected hit and two distinct fixed-window hits are rejected")
assert_equal(status.dodge_counter_grenades_scheduled, 1,
    "one grenade is scheduled")
assert_equal(status.dodge_counter_grenades_spawned, 1,
    "one moving grenade completes")
assert_equal(status.dodge_counter_grenade_visibility_verified, 1,
    "one visible grenade is verified")
assert_equal(status.dodge_counter_grenade_visual_identity_verified, 1,
    "one exact Zoe mesh/material identity is verified")
assert_equal(status.dodge_counter_grenade_direction_verified, 1,
    "one grenade is verified moving toward its target")
assert_equal(status.dodge_counter_grenade_damage_verified, 1,
    "one grenade is verified decreasing enemy HP")
assert_true(status.applicability_duplicate_checks >= 2,
    "fan-out checks are deduplicated")
assert_equal(status.applicability_active_roll_rejections, 2,
    "two distinct fixed-window hits are rejected")

local proof_index, proof_log = find_event(
    logs,
    "applicability_boundary_proven"
)
local decision_index, decision_log = find_event(
    logs,
    "dodge_counter_decision"
)
local reject_index, reject_log = find_event(
    logs,
    "dodge_hit_rejected_before_damage_pipeline"
)
local grenade_index, grenade_log = find_event(
    logs,
    "dodge_grenade_completed"
)
assert_true(proof_index ~= nil and decision_index ~= nil
    and reject_index ~= nil and grenade_index ~= nil,
    "applicability evidence events")
assert_true(proof_log:find("|original_return=true|", 1, true) ~= nil,
    "proof records the native true result")
assert_true(decision_log:find(
    "|transport=APPLICABLE_DAMAGE_BOOL",
    1,
    true
) ~= nil, "decision records bool transport")
assert_true(reject_log:find("|return_override=false|", 1, true) ~= nil,
    "rejection records false override")
assert_true(grenade_log:find(
    "|detonation_trigger=PREDICTED_IMPACT|",
    1,
    true
) ~= nil, "completion records the predicted-impact trigger")
assert_equal(count_event(logs, "dodge_grenade_visual_identity_verified"), 1,
    "the live mesh and material identity is logged exactly once")
assert_equal(count_event(logs, "dodge_grenade_scheduled_after_hit_rejection"), 1,
    "one grenade schedule event")

assert_true(root:teardown("dodge_counter_test").ok, "dodge teardown")
assert_equal(mock:count(mock.hooks), 1,
    "only the process-lifetime shot bridge survives teardown")
assert_equal(mock:count(mock.delayed), 0, "all delayed actions removed")

local source_now = 40.0
local source_samples = 0
local source_api, source_mock = Mock.new({
    combat = { target_present = false },
})
local source_started = Bootstrap.start({
    api = source_api,
    clock = function() return source_now end,
    dodge_random = function()
        source_samples = source_samples + 1
        return 0.75
    end,
    environment = {},
    sink = function() end,
})
assert_true(source_started.ok, "direct-source startup")
local source_root = source_started.value
activate_applicability_fallback(source_root, source_mock)
deploy(source_root, source_mock)
bind_enemy_target(source_root, source_mock)
local projectile = make_causer(12001, "BP_TestProjectile")
function projectile:GetInstigator()
    return source_mock.objects.target
end
local projectile_hit = source_mock:invoke_damage({ causer = projectile })
assert_equal(projectile_hit.applicable, true,
    "projectile hit reaches the 20 percent policy")
assert_equal(source_samples, 1, "projectile hit samples once")
source_now = 40.1
local damage_area = make_causer(12002, "BP_TestDamageArea")
function damage_area:GetOwner()
    return source_mock.objects.target
end
local area_hit = source_mock:invoke_damage({ causer = damage_area })
assert_equal(area_hit.applicable, true,
    "AoE hit reaches the 20 percent policy")
assert_equal(source_samples, 2, "AoE hit samples once")
assert_true(source_root:teardown("direct_source_test").ok,
    "direct-source teardown")

local mapped_api, mapped_mock = Mock.new({
    combat = { target_present = false },
    owner_action_busy = true,
})
local mapped_logs = {}
local mapped_started = Bootstrap.start({
    api = mapped_api,
    clock = function() return 10.0 end,
    dodge_random = function() return 0.1 end,
    environment = {},
    sink = function(line)
        mapped_logs[#mapped_logs + 1] = line
    end,
})
assert_true(mapped_started.ok, "mapped NPC dodge startup")
local mapped_root = mapped_started.value
activate_applicability_fallback(mapped_root, mapped_mock)
deploy(mapped_root, mapped_mock)
bind_enemy_target(mapped_root, mapped_mock)
local mapped_dodge = mapped_mock:invoke_damage()
assert_equal(mapped_dodge.applicable, false,
    "mapped NPC side-step permits hit rejection")
assert_equal(mapped_dodge.override, false,
    "mapped NPC side-step returns the rejection override")
assert_equal(mapped_mock.roll_play_requests, 1,
    "mapped side-step dispatches PlayActionByType once")
assert_equal(mapped_mock.roll_direct_play_requests, 0,
    "generic direct rolling Blueprint is never dispatched")
assert_equal(mapped_mock.owner_action_preempt_requests, 1,
    "the busy owner action is synchronously cleared before side-step")
local _, mapped_roll_log = find_event(mapped_logs, "dodge_roll_started")
assert_true(mapped_roll_log ~= nil and mapped_roll_log:find(
    "|dispatch_route=NPC_ACTION_MAP|",
    1,
    true
) ~= nil, "mapped NPC side-step route is recorded")
local mapped_window = mapped_mock:find_delayed_by_delay(800)
assert_true(mapped_window ~= nil,
    "mapped NPC side-step schedules one fixed 0.8-second window")
assert_equal(mapped_root:status().dodge_counter_grenades_scheduled, 1,
    "mapped NPC side-step schedules one grenade")
assert_true(mapped_root:teardown("mapped_npc_dodge").ok,
    "mapped NPC dodge teardown")
-- 구르기 연출 쿨다운(0.6.11): 4초 안의 두 번째 선택 회피는 무효화만
-- 하고 구르기 연출을 건너뛴다. 연타 보스 상대 구르기 폭풍이 소총
-- 사격을 굶기던 결함의 재발 방지 계약이다.
local cadence_now = 40.0
local cadence_api, cadence_mock = Mock.new({
    combat = { target_present = false },
})
local cadence_started = Bootstrap.start({
    api = cadence_api,
    clock = function() return cadence_now end,
    dodge_random = function() return 0.1 end,
    environment = {},
    sink = function() end,
})
assert_true(cadence_started.ok, "roll-cadence startup")
local cadence_root = cadence_started.value
activate_applicability_fallback(cadence_root, cadence_mock)
deploy(cadence_root, cadence_mock)
bind_enemy_target(cadence_root, cadence_mock)
assert_equal(cadence_mock:invoke_damage().applicable, false,
    "the first selected hit rolls and nullifies")
assert_equal(cadence_mock.roll_play_requests, 1, "the first roll starts")
cadence_mock:finish_roll()
local cadence_window = cadence_mock:find_delayed_by_delay(800)
assert_true(cadence_window ~= nil, "the fixed roll window is scheduled")
assert_true(cadence_mock:invoke(cadence_window).ok,
    "the fixed roll window completes")
cadence_now = 41.0
local second_hit = cadence_mock:invoke_damage()
assert_equal(second_hit.applicable, false,
    "the second selected hit within two seconds still nullifies")
assert_equal(second_hit.hp_delta, 0,
    "the rate-limited hit never reaches HP mutation")
assert_equal(cadence_mock.roll_play_requests, 1,
    "the roll presentation is rate-limited to one per two seconds")
assert_equal(
    cadence_root:status().dodge_counter_rolls_skipped_cooldown,
    1,
    "the cooldown skip counter records the suppression"
)
cadence_now = 45.0
local third_hit = cadence_mock:invoke_damage()
assert_equal(third_hit.applicable, false,
    "the third selected hit past the cooldown nullifies")
assert_equal(cadence_mock.roll_play_requests, 2,
    "the roll presentation resumes once the cooldown elapses")
assert_true(cadence_root:teardown("roll_cadence").ok,
    "roll-cadence teardown")

local unavailable_api, unavailable_mock = Mock.new({
    combat = { target_present = false },
    roll_action_available = false,
})
local unavailable_started = Bootstrap.start({
    api = unavailable_api,
    clock = function() return 11.0 end,
    dodge_random = function() return 0.1 end,
    environment = {},
    sink = function() end,
})
assert_true(unavailable_started.ok, "unavailable-roll startup")
local unavailable_root = unavailable_started.value
activate_applicability_fallback(unavailable_root, unavailable_mock)
deploy(unavailable_root, unavailable_mock)
bind_enemy_target(unavailable_root, unavailable_mock)
-- 개정 계약(0.6.11): 회피 무효화는 무조건이다. 구르기 연출이 시작될 수
-- 없어도 선택된 피격은 소거된다 - 과거의 "피격 보존" 폴백은 은퇴했다.
local preserved = unavailable_mock:invoke_damage()
assert_equal(preserved.applicable, false,
    "a selected dodge nullifies even when the roll cannot start")
assert_equal(preserved.override, false,
    "the roll-less nullification still returns the rejection override")
assert_equal(preserved.hp_delta, 0,
    "the nullified hit never reaches HP mutation")
assert_equal(unavailable_mock.roll_play_requests, 0,
    "unavailable roll is not dispatched")
assert_equal(unavailable_mock.roll_direct_play_requests, 0,
    "generic rolling fallback stays disabled")
assert_equal(unavailable_mock.owner_action_preempt_requests, 0,
    "missing mapped action preserves the current owner action")
assert_equal(
    unavailable_root:status().dodge_counter_nullified_without_roll,
    1,
    "the roll-less nullification is counted"
)
assert_equal(unavailable_root:status().dodge_counter_grenades_scheduled, 0,
    "failed roll start schedules no grenade")
assert_true(unavailable_root:teardown("roll_unavailable").ok,
    "unavailable-roll teardown")

local stopped_api, stopped_mock = Mock.new({
    combat = { target_present = false },
})
local stopped_started = Bootstrap.start({
    api = stopped_api,
    clock = function() return 20.0 end,
    dodge_random = function() return 0.1 end,
    environment = {},
    sink = function() end,
})
assert_true(stopped_started.ok, "stopped-roll startup")
local stopped_root = stopped_started.value
activate_applicability_fallback(stopped_root, stopped_mock)
deploy(stopped_root, stopped_mock)
bind_enemy_target(stopped_root, stopped_mock)
local stopped_hit = stopped_mock:invoke_damage()
assert_equal(stopped_hit.applicable, false,
    "selected hit remains rejected before grenade failure")
stopped_mock:finish_roll()
local stopped_grenade = stopped_mock:find_delayed_by_delay(80)
assert_true(stopped_grenade ~= nil, "stopped-roll grenade callback")
assert_true(stopped_mock:invoke(stopped_grenade).ok,
    "fixed-window grenade callback completes after an early action end")
assert_equal(#stopped_mock.spawned_bullets, 1,
    "confirmed dodge still fires its one grenade")
assert_equal(stopped_root:status().dodge_counter_grenade_failures, 0,
    "an early action-pointer end is not a grenade failure")
assert_true(stopped_root:teardown("stopped_roll").ok,
    "stopped-roll teardown")

local property_api, property_mock = Mock.new({
    combat = { target_present = false },
    grenade_mesh_getter_unavailable = true,
})
local property_started = Bootstrap.start({
    api = property_api,
    clock = function() return 24.0 end,
    dodge_random = function() return 0.1 end,
    environment = {},
    sink = function() end,
})
assert_true(property_started.ok, "mesh-property readback startup")
local property_root = property_started.value
activate_applicability_fallback(property_root, property_mock)
deploy(property_root, property_mock)
bind_enemy_target(property_root, property_mock)
assert_equal(property_mock:invoke_damage().applicable, false,
    "property-readback case rejects the selected hit")
local property_grenade = property_mock:find_delayed_by_delay(80)
assert_true(property_grenade ~= nil, "property-readback grenade callback")
assert_true(property_mock:invoke(property_grenade).ok,
    "StaticMesh property replaces unavailable GetStaticMesh")
assert_equal(#property_mock.spawned_bullets, 1,
    "property-readback case creates one grenade")
assert_equal(property_mock.spawned_bullets[1].StaticMesh.StaticMesh,
    property_mock.objects.grenade_mesh,
    "reflected StaticMesh property reads back Zoe's exact mesh")
assert_equal(property_mock:find_delayed_by_delay(50), nil,
    "property-readback path also registers no 50ms monitor")
assert_equal(
    property_root:status().dodge_counter_grenade_visual_identity_verified,
    1,
    "property readback verifies the live Zoe visual identity"
)
assert_true(property_root:teardown("mesh_property_readback").ok,
    "mesh-property readback teardown")

local gray_api, gray_mock = Mock.new({
    combat = { target_present = false },
    grenade_material_binding_fails = true,
})
local gray_started = Bootstrap.start({
    api = gray_api,
    clock = function() return 25.0 end,
    dodge_random = function() return 0.1 end,
    environment = {},
    sink = function() end,
})
assert_true(gray_started.ok, "gray-fallback rejection startup")
local gray_root = gray_started.value
activate_applicability_fallback(gray_root, gray_mock)
deploy(gray_root, gray_mock)
bind_enemy_target(gray_root, gray_mock)
assert_equal(gray_mock:invoke_damage().applicable, false,
    "selected hit remains rejected when visual setup later fails")
for retry = 1, 2 do
    local gray_grenade = gray_mock:find_delayed_by_delay(80)
    assert_true(gray_grenade ~= nil,
        "failed visual setup has a bounded spawn attempt " .. tostring(retry))
    assert_true(gray_mock:invoke(gray_grenade).ok,
        "failed visual setup callback remains controlled")
end
assert_equal(#gray_mock.spawned_bullets, 2,
    "visual setup is retried only once")
for _, gray_bullet in ipairs(gray_mock.spawned_bullets) do
    assert_equal(gray_bullet.destroyed, true,
        "a projectile retaining the gray material is destroyed")
    assert_equal(gray_bullet.StaticMesh.visible, false,
        "a gray projectile is never revealed")
end
assert_equal(gray_root:status().dodge_counter_grenade_failures, 1,
    "bounded visual identity failure is recorded once")
assert_equal(gray_root:status().dodge_counter_grenades_spawned, 0,
    "a gray projectile is never counted as Zoe's grenade")
assert_equal(
    gray_root:status().dodge_counter_grenade_visual_identity_verified,
    0,
    "failed material readback cannot satisfy Zoe visual identity"
)
assert_true(gray_root:teardown("gray_fallback_rejected").ok,
    "gray-fallback rejection teardown")

local stale_api, stale_mock = Mock.new({
    combat = { target_present = false },
})
local stale_started = Bootstrap.start({
    api = stale_api,
    clock = function() return 30.0 end,
    dodge_random = function() return 0.1 end,
    environment = {},
    sink = function() end,
})
assert_true(stale_started.ok, "stale callback startup")
local stale_root = stale_started.value
activate_applicability_fallback(stale_root, stale_mock)
deploy(stale_root, stale_mock)
bind_enemy_target(stale_root, stale_mock)
assert_equal(stale_mock:invoke_damage().applicable, false,
    "stale callback case rejects selected hit")
local _, stale_action = stale_mock:find_delayed_by_delay(80)
assert_true(stale_action ~= nil, "pending grenade action captured")
assert_true(stale_root:teardown("pending_grenade_teardown").ok,
    "pending grenade teardown")
local late = stale_action.callback()
assert_equal(late, nil,
    "late grenade callback is a silent stale no-op at the UE4SS boundary")
assert_equal(#stale_mock.spawned_bullets, 0,
    "late callback cannot spawn a grenade")

local native_route_callback_name = "ZSF_NativeDamageRouteV2"
local native_callback_name = "ZSF_NativeDamageDecisionV2"
local native_ready_callback_name = "ZSF_NativeBridgeOnReady"
local native_popup_event_callback_name = "ZSF_NativeDamagePopupEvent"
local native_ready_latch_name = "ZSF_NativeBridgeReadyLatched"
local previous_native_callback = function() return "previous" end
local previous_native_route_callback = function() return -1 end
local previous_native_ready_callback = function() return "previous_ready" end
local previous_native_popup_event_callback =
    function() return "previous_popup_event" end
rawset(_G, native_route_callback_name, previous_native_route_callback)
rawset(_G, native_callback_name, previous_native_callback)
rawset(_G, native_ready_callback_name, previous_native_ready_callback)
rawset(
    _G,
    native_popup_event_callback_name,
    previous_native_popup_event_callback
)
rawset(_G, native_ready_latch_name, nil)
local native_now = 60.0
local native_samples = { 0.75, 0.1 }
local native_sample_index = 0
local native_api, native_mock = Mock.new({
    combat = { target_present = false },
})
local native_started = Bootstrap.start({
    api = native_api,
    clock = function() return native_now end,
    dodge_random = function()
        native_sample_index = native_sample_index + 1
        return native_samples[native_sample_index]
    end,
    environment = {},
    performance_metrics_enabled = true,
    sink = function() end,
})
assert_true(native_started.ok, "native bridge startup")
local native_root = native_started.value
local native_ready_callback = rawget(_G, native_ready_callback_name)
assert_true(type(native_ready_callback) == "function"
        and native_ready_callback ~= previous_native_ready_callback,
    "native bridge ready callback installed")
assert_equal(native_ready_callback(true, 2), true,
    "native bridge readiness cancels the fallback timer")
assert_equal(native_mock.hooks[Mock.APPLICABILITY_PATH], nil,
    "ready native bridge leaves the global fallback uninstalled")
assert_equal(native_root:status().native_bridge_ready, true,
    "native bridge owns the damage boundary")
assert_equal(native_root:status().damage_popup_hook_active, true,
    "native bridge reports the optional popup hook")
assert_equal(native_root:status().applicability_fallback_active, false,
    "native and fallback ownership never overlap")
assert_true(native_root:clear_world_services("load_map_pre").ok,
    "native bridge world clear")
assert_true(native_root:resume_world_services("load_map_post").ok,
    "native bridge world resume")
assert_equal(native_root:status().native_bridge_ready, true,
    "process-lifetime readiness survives a world transition")
assert_equal(native_root:status().applicability_fallback_active, false,
    "world resume cannot overlap native and fallback ownership")
assert_equal(native_mock.hooks[Mock.APPLICABILITY_PATH], nil,
    "world resume leaves the global fallback uninstalled")
assert_equal(native_root.actions.entries[
    "p2_dodge_counter_native_fallback"
], nil, "latched readiness does not schedule a fallback timer")
deploy(native_root, native_mock)
bind_enemy_target(native_root, native_mock)
local native_route_callback = rawget(_G, native_route_callback_name)
local native_decision_callback = rawget(_G, native_callback_name)
local native_popup_event_callback =
    rawget(_G, native_popup_event_callback_name)
assert_true(type(native_route_callback) == "function"
        and native_route_callback ~= previous_native_route_callback,
    "native raw-address route callback installed")
assert_true(type(native_decision_callback) == "function"
        and native_decision_callback ~= previous_native_callback,
    "native full decision callback installed")
assert_true(type(native_popup_event_callback) == "function"
        and native_popup_event_callback
            ~= previous_native_popup_event_callback,
    "native popup diagnostic callback installed")
assert_true(type(native_root.dodge_counter_service.start_dodge) == "function",
    "stable start_dodge(zoe, causer) interface")

local native_direct_types = { [0] = true, [1] = true, [2] = true, [4] = true }
local function native_callback(
    defender,
    attacker,
    attack_type,
    weapon_type,
    is_explosion,
    damage_info_address,
    popup_boundary
)
    local route = native_route_callback(defender:GetAddress())
    if route ~= 1 or native_direct_types[attack_type] ~= true then
        return false
    end
    return native_decision_callback(
        defender,
        attacker,
        attack_type,
        weapon_type,
        is_explosion,
        damage_info_address,
        popup_boundary
    )
end

local native_helicopter = native_root.helicopter_service
local previous_helicopter_active = native_helicopter.active
local previous_helicopter_state = native_helicopter.state
local previous_mounted_damage_mode = native_helicopter.mounted_damage_mode
native_helicopter.active = true
native_helicopter.state = "MOUNTED"
native_helicopter.mounted_damage_mode = "native_bridge"
assert_equal(native_route_callback(native_mock.objects.actor:GetAddress()), 2,
    "mounted Zoe is classified from the raw defender address")
assert_equal(native_root:status().native_bridge_full_lua_decisions, 0,
    "mounted Zoe never enters the full Lua dodge decision")
native_helicopter.active = previous_helicopter_active
native_helicopter.state = previous_helicopter_state
native_helicopter.mounted_damage_mode = previous_mounted_damage_mode

assert_equal(native_callback(
    native_mock.objects.target,
    native_mock.objects.actor,
    1,
    0,
    false,
    60001
), false, "foreign native defender is preserved")
assert_equal(native_sample_index, 0,
    "foreign native defender does not sample")
assert_equal(native_callback(
    native_mock.objects.actor,
    native_mock.objects.target,
    3,
    0,
    false,
    60002
), false, "slip damage is preserved by native bridge")
assert_equal(native_callback(
    native_mock.objects.actor,
    native_mock.objects.target,
    5,
    0,
    false,
    60003
), false, "work damage is preserved by native bridge")
assert_equal(native_sample_index, 0,
    "non-direct native damage does not sample")

assert_equal(native_callback(
    native_mock.objects.actor,
    native_mock.objects.target,
    1,
    2,
    false,
    60004
), false, "failed native direct-hit sample preserves the hit")
assert_equal(native_sample_index, 1, "native direct hit samples once")
assert_equal(native_mock.roll_active, false,
    "failed native direct-hit sample does not roll")
assert_equal(native_mock.hooks[Mock.APPLICABILITY_PATH], nil,
    "native pass-through does not install or invoke the fallback hook")
assert_equal(native_sample_index, 1,
    "the same native damage path is never sampled again by a fallback")

native_now = 60.1
-- 살보 보호 창(사용자 지정 설계): 살보가 활성이면 회피는 양보하고,
-- 피해는 슈퍼아머+50% 감쇄가 받는다. 굴림·반격 수류탄이 살보 몽타주와
-- 겹치던 상태 충돌(2026-08-20 00:49 크래시)은 이 양보로 제거된다.
local native_salvo_service = native_root.missile_salvo_service
native_root.missile_salvo.salvo_serial =
    native_root.missile_salvo.salvo_serial + 1
native_root.missile_salvo.action_id = 9901
native_salvo_service.record = {
    action_id = 9901,
    serial = native_root.missile_salvo.salvo_serial,
    shots_fired = 3,
    token = {
        action_id = 9901,
        actor_generation = native_root.actor_generation,
        runtime_generation = native_root.runtime_generation,
    },
    zoe_actor = native_mock.objects.actor,
}
assert_equal(native_salvo_service:has_active_salvo(), true,
    "the concrete fourth-shot window is an active missile salvo")
assert_equal(native_salvo_service:is_protection_window(), true,
    "the active salvo opens the protection window")
local post_dodge_transition_wakes = 0
local original_is_transition_active = native_root.is_transition_active
local original_schedule_service_observation =
    native_root.schedule_service_observation
native_root.is_transition_active = function()
    return true
end
native_root.schedule_service_observation = function(_, delay_ms)
    assert_equal(delay_ms, 0,
        "dodge terminal requests an immediate cached transition wake")
    post_dodge_transition_wakes = post_dodge_transition_wakes + 1
    return Result.ok(true, "transition_wake_scheduled", "test")
end
assert_equal(native_callback(
    native_mock.objects.actor,
    native_mock.objects.target,
    4,
    3,
    true,
    60005
), false, "the dodge yields to the active salvo protection window")
assert_equal(native_root.dodge_counter.last_reason,
    "MISSILE_SALVO_PROTECTION_PASSTHROUGH",
    "the yield is attributed to the salvo window")
assert_equal(native_sample_index, 1,
    "the yielded hit is never sampled")
assert_equal(native_mock.roll_active, false,
    "no roll may start during the salvo window")
-- 창이 닫히면 회피가 정상 동작한다.
native_salvo_service.record = nil
native_root.missile_salvo.action_id = nil
assert_equal(native_callback(
    native_mock.objects.actor,
    native_mock.objects.target,
    4,
    3,
    true,
    60005,
    true
), true, "selected native explosion skips the complete hit pipeline")
assert_equal(native_popup_event_callback(1, 1), true,
    "native popup detection event is accepted")
assert_equal(native_popup_event_callback(2, 1), true,
    "native popup suppression event is accepted")
assert_equal(native_popup_event_callback(4, 1), true,
    "one-shot popup token consumption is recorded")
assert_equal(native_popup_event_callback(3, 2), true,
    "expired popup tokens are recorded")
assert_equal(native_sample_index, 2,
    "selected native direct hit samples exactly once")
assert_equal(native_mock.roll_active, true,
    "the selected dodge rolls once the window closes")
assert_equal(native_root:status().dodge_counter_grenades_scheduled, 1,
    "the immediate roll schedules exactly one grenade")
assert_equal(native_callback(
    native_mock.objects.actor,
    native_mock.objects.target,
    0,
    0,
    false,
    60005
), true, "duplicate damage-info during native roll is rejected without resampling")
assert_equal(native_sample_index, 2,
    "active native roll does not resample")
assert_equal(native_root:status().dodge_counter_grenades_scheduled, 1,
    "active native roll does not schedule another grenade")
native_now = 60.2
assert_equal(native_callback(
    native_mock.objects.actor,
    native_mock.objects.target,
    2,
    1,
    false,
    60008
), true, "independent direct hit during native roll is rejected")
assert_equal(native_sample_index, 2,
    "independent active-roll hit does not resample")
assert_equal(native_root:status().dodge_counter_grenades_scheduled, 1,
    "independent active-roll hit does not add a grenade")
assert_equal(native_callback(
    native_mock.objects.actor,
    native_mock.objects.target,
    3,
    0,
    false,
    60007
), false, "slip damage remains active during a roll")

local native_status = native_root:status()
assert_equal(native_status.damage_popup_detected, 1,
    "only the exact Zoe popup boundary is detected")
assert_equal(native_status.damage_popup_candidates, 1,
    "native popup candidate diagnostics are exposed")
assert_equal(native_status.damage_popup_suppressed, 1,
    "the rejected popup is counted once")
assert_equal(native_status.damage_popup_tokens_consumed, 1,
    "the rejected hit token is one-shot")
assert_equal(native_status.damage_popup_tokens_expired, 2,
    "stale popup tokens are observable")
assert_true(native_status.native_bridge_boundary_proven,
    "native pre-damage boundary is proven for exact Zoe")
assert_equal(native_status.native_bridge_boundary_proof_events, 1,
    "native boundary proof is recorded once")
assert_equal(native_status.native_bridge_rejections, 3,
    "selected, duplicate, and independent active-roll hits are rejected")
assert_equal(native_status.native_bridge_active_roll_rejections, 1,
    "one new damage-info hit is rejected during the roll")
assert_true(native_status.native_bridge_duplicate_checks >= 1,
    "native duplicate damage check is deduplicated")
assert_equal(native_status.native_bridge_filtered_callbacks, 0,
    "native V2 filters non-direct damage before the full Lua decision")
-- 살보 양보 프로브가 완전 결정 1회를 추가한다(양보도 완전 결정 경로다).
assert_equal(native_status.native_bridge_full_lua_decisions, 5,
    "exact-Zoe direct attacks plus the salvo-yield probe enter the decision")
assert_equal(native_status.native_bridge_route_callbacks, 10,
    "every emulated native damage entry uses the raw-address route")
assert_equal(native_status.native_bridge_route_foreign, 1,
    "foreign defenders leave through the raw-address route")
assert_equal(native_status.native_bridge_route_mounted_zoe, 1,
    "mounted Zoe is classified without constructing a UObject wrapper")
local native_window = native_root.actions.entries["p2_dodge_counter_window"]
assert_true(native_window ~= nil,
    "the deferred roll owns one fixed dodge-window callback")
local native_window_result = native_mock:invoke(native_window.handle)
assert_true(native_window_result.ok,
    "the deferred roll completes at its fixed window: "
        .. tostring(native_window_result.code) .. " "
        .. tostring(native_window_result.message))
assert_equal(post_dodge_transition_wakes, 1,
    "dodge terminal wakes assault restoration exactly once")
native_root.is_transition_active = original_is_transition_active
native_root.schedule_service_observation =
    original_schedule_service_observation

-- The native bridge and applicability post-hook are process-scoped, so an
-- in-flight damage callback may reach Lua after recall retired the actor.  A
-- poison wrapper proves both entry points consult only scalar lifetime state
-- before returning and never call IsValid/GetAddress/unwrap on that wrapper.
local retired_serial = native_root:advance_deployment_serial(
    false,
    "late_damage_poison_recall"
)
assert_true(native_root.dodge_counter_service:on_zoe_lifecycle_changing({
    active = false,
    deployment_serial = retired_serial,
    is_zoe = true,
    lifecycle_serial = retired_serial,
    reason = "late_damage_poison_recall",
}).ok, "native damage recall fence")
local retired_wrapper_reads = 0
local retired_wrapper = setmetatable({}, {
    __index = function(_, member)
        retired_wrapper_reads = retired_wrapper_reads + 1
        error("retired damage wrapper read: " .. tostring(member))
    end,
})
assert_equal(native_decision_callback(
    retired_wrapper,
    retired_wrapper,
    0,
    0,
    false,
    60009
), false, "late native damage is preserved after recall")
local applicability_ok, applicability_result = pcall(
    native_root.dodge_counter_service.on_applicability_result,
    native_root.dodge_counter_service,
    nil,
    retired_wrapper,
    retired_wrapper,
    retired_wrapper,
    retired_wrapper
)
assert_true(applicability_ok,
    "late applicability callback is a controlled recall no-op")
assert_equal(applicability_result, nil,
    "late applicability callback preserves vanilla damage")
assert_equal(retired_wrapper_reads, 0,
    "late damage callbacks never dereference recalled wrappers")
assert_true(native_root:teardown("native_bridge_test").ok,
    "native bridge teardown")
assert_equal(rawget(_G, native_callback_name), previous_native_callback,
    "native bridge callback restores the previous global")
assert_equal(
    rawget(_G, native_route_callback_name),
    previous_native_route_callback,
    "native route callback restores the previous global"
)
assert_equal(
    rawget(_G, native_ready_callback_name),
    previous_native_ready_callback,
    "native bridge ready callback restores the previous global"
)
assert_equal(
    rawget(_G, native_popup_event_callback_name),
    previous_native_popup_event_callback,
    "native popup event callback restores the previous global"
)
rawset(_G, native_callback_name, nil)
rawset(_G, native_route_callback_name, nil)
rawset(_G, native_ready_callback_name, nil)
rawset(_G, native_popup_event_callback_name, nil)
rawset(_G, native_ready_latch_name, nil)

local cold_api, cold_mock = Mock.new({
    combat = { target_present = false },
    grenade_asset_preloaded = false,
    grenade_visual_assets_preloaded = false,
})
local cold_started = Bootstrap.start({
    api = cold_api,
    clock = function() return 70.0 end,
    dodge_random = function() return 0.1 end,
    environment = {},
    sink = function() end,
})
assert_true(cold_started.ok, "unwarmed-core startup")
local cold_root = cold_started.value
activate_applicability_fallback(cold_root, cold_mock)
deploy(cold_root, cold_mock)
bind_enemy_target(cold_root, cold_mock)
assert_equal(cold_mock:invoke_damage().applicable, false,
    "an asset cache miss never restores already rejected damage")
local cold_grenade = cold_mock:find_delayed_by_delay(80)
assert_true(cold_grenade ~= nil, "unwarmed grenade callback")
assert_true(cold_mock:invoke(cold_grenade).ok,
    "unwarmed grenade failure is controlled")
assert_equal(cold_mock.load_asset_requests, 0,
    "an unwarmed core asset never triggers synchronous LoadAsset")
assert_equal(cold_root:status().dodge_counter_core_asset_failures, 1,
    "the grenade service records one cache failure")
assert_equal(cold_root:status().dodge_counter_core_asset_blocked, true,
    "the grenade service remains blocked for the current world")
assert_equal(cold_mock:find_delayed_by_delay(80), nil,
    "a core cache failure is not retried")
assert_equal(cold_root.dodge_counter_service:load_grenade_class().ok, false,
    "subsequent cache access remains blocked")
assert_equal(cold_root:status().dodge_counter_core_asset_failures, 1,
    "subsequent access does not duplicate failure accounting")
local late_native_ready = rawget(_G, "ZSF_NativeBridgeOnReady")
assert_equal(late_native_ready(false, 2), true,
    "late native readiness takes ownership from the fallback")
assert_equal(cold_mock.hooks[Mock.APPLICABILITY_PATH], nil,
    "late native readiness unregisters the fallback hook")
assert_equal(cold_root:status().native_bridge_ready, true,
    "late native bridge becomes ready")
assert_equal(cold_root:status().applicability_fallback_active, false,
    "fallback and native ownership never overlap after handoff")

-- UNKNOWN/recall retirement may not even call IsValid on the collision
-- component wrapper.  Preserve an address/value lease, then restore through a
-- newly confirmed component only while its value is still our Ignore override.
local collision_service = cold_root.dodge_counter_service
local fresh_component = cold_mock.objects.zoe_primitives[1]
local component_address = tostring(fresh_component:GetAddress())
local poison_reads = 0
local poison_component = setmetatable({}, {
    __index = function(_, member)
        poison_reads = poison_reads + 1
        error("retired collision component read: " .. tostring(member))
    end,
})
fresh_component.collision_response = 0
collision_service.bullet_collision_snapshot = {
    actor_address = tostring(cold_root.zoe.actor_address),
    components = {
        {
            address = component_address,
            component = poison_component,
            response = 2,
        },
    },
}
assert_true(collision_service:on_context_quarantined({
    reason = "test_collision_unknown",
}).ok, "collision context quarantine")
assert_equal(poison_reads, 0,
    "collision quarantine is scalar-only")
assert_equal(
    collision_service.bullet_collision_dirty_lease.components[1].component,
    nil,
    "dirty collision lease retains no component wrapper"
)
assert_true(collision_service:authorize_context(
    cold_root.observation_context
).ok, "fresh collision context authorization")
assert_equal(fresh_component.collision_response, 2,
    "same component still holding our override is restored")
assert_equal(collision_service.bullet_collision_dirty_lease, nil,
    "collision dirty lease is single-use")

fresh_component.collision_response = 0
collision_service.bullet_collision_snapshot = {
    actor_address = tostring(cold_root.zoe.actor_address),
    components = {
        {
            address = component_address,
            component = poison_component,
            response = 2,
        },
    },
}
collision_service:on_context_quarantined({
    reason = "test_collision_external_change",
})
fresh_component.collision_response = 1
collision_service:authorize_context(cold_root.observation_context)
assert_equal(fresh_component.collision_response, 1,
    "component reuse with an externally changed value is not overwritten")
assert_equal(poison_reads, 0,
    "collision reuse repair never touches the retired wrapper")
assert_true(cold_root:teardown("unwarmed_core_test").ok,
    "unwarmed-core teardown")
rawset(_G, native_ready_latch_name, nil)

io.write(
    "P2_DODGE_COUNTER_TEST PASS applicability_bool_override=true ",
    "add_hp_mutation_absent=true projectile_melee_aoe_scope=true ",
    "original_false_passthrough=true exact_zoe_only=true ",
    "duplicate_dedup=true fixed_800ms_window=true ",
    "one_grenade_per_dodge=true grenade_direct_spawn=true ",
    "zoe_mesh_material_readback=true gray_fallback_rejected=true ",
    "grenade_scheduled_explosion=true grenade_fuse_lifecycle=true ",
    "post_destroy_uobject_access=false ",
    "mapped_npc_side_step=true ",
    "roll_less_nullification=true ",
    "early_action_end_preserves_window=true native_bridge=true ",
    "native_direct_filter=true popup_suppression=true ",
    "popup_token_lifecycle=true teardown_clean=true\n"
)
