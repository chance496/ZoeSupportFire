local Result = require("zsf.result")

local Runtime = {}

Runtime.ROOT_NAME = "ZoeSupportFireRuntimeV1"
Runtime.ABI_VERSION = 1

local function registry_count(registry)
    if type(registry) == "table" and type(registry.count) == "function" then
        return registry:count()
    end
    return 0
end

local function new_root(generation, logger)
    local root = {
        abi_version = Runtime.ABI_VERSION,
        runtime_generation = generation,
        actor_generation = 0,
        next_action_sequence = 0,
        active = true,
        teardown_complete = false,
        logger = logger,
        observation_context = nil,
        capabilities = {},
        features = {
            aim_control_enabled = false,
            aiming_enabled = false,
            automatic_revive_enabled = false,
            combat_control_enabled = false,
            combat_observation_enabled = true,
            gameplay_enabled = false,
            gameplay_scope = "OBSERVATION_ONLY",
            firing_enabled = false,
            helicopter_enabled = false,
            movement_control_enabled = false,
            mounting_enabled = false,
            reload_control_enabled = false,
            runtime_mode = "P1A_TARGET_OBSERVATION_ONLY",
            native_ai_suppression_enabled = false,
            weapon_control_enabled = false,
            weapon_equip_enabled = false,
            weapon_fire_enabled = false,
            weapon_generation_enabled = false,
            weapon_director_enabled = false,
            weapon_action_enabled = false,
            dodge_counter_enabled = false,
            weapon_preparation_enabled = false,
            weapon_preparation_policy = "DISABLED",
        },
        zoe = {
            state = "WAITING_FOR_WORLD",
            handles = {},
            handle_count = 0,
            primary_handle = nil,
            actor_address = nil,
            deployment_active = nil,
            deployment_baseline_committed = false,
            deployment_baseline_reset_reason = "runtime_created",
            deployment_route = nil,
        },
    }

    function root:next_action_id()
        self.next_action_sequence = self.next_action_sequence + 1
        return self.next_action_sequence
    end

    function root:advance_actor_generation()
        self.actor_generation = self.actor_generation + 1
        return self.actor_generation
    end

    function root:make_token(action_id)
        local token = {
            runtime_generation = self.runtime_generation,
            actor_generation = self.actor_generation,
            action_id = action_id,
        }
        if type(self.combat) == "table" then
            token.target_epoch = self.combat.target_epoch
            token.target_address = self.combat.selected_target_address or "none"
        end
        return token
    end

    function root:validate_token(token)
        if self.active ~= true then
            return Result.err("runtime_inactive", "runtime is not active", "validate_token")
        end
        if type(token) ~= "table" then
            return Result.err("token_missing", "callback token is missing", "validate_token")
        end
        if token.runtime_generation ~= self.runtime_generation then
            return Result.err("stale_runtime_generation", "runtime generation differs", "validate_token")
        end
        if token.actor_generation ~= self.actor_generation then
            return Result.err("stale_actor_generation", "actor generation differs", "validate_token")
        end
        if type(token.action_id) ~= "number" then
            return Result.err("action_id_missing", "action id is missing", "validate_token")
        end
        if token.target_epoch ~= nil then
            if type(self.combat) ~= "table"
                or token.target_epoch ~= self.combat.target_epoch
            then
                return Result.err(
                    "stale_target_epoch",
                    "target epoch differs",
                    "validate_token"
                )
            end
            local current_address = self.combat.selected_target_address or "none"
            if token.target_address ~= current_address then
                return Result.err(
                    "stale_target_address",
                    "target address differs",
                    "validate_token"
                )
            end
        end
        return Result.ok(true, "token_current", "validate_token")
    end

    function root:configure_features(settings, preparation_policy)
        local options = settings or {}
        local preparation_enabled = options.weapon_preparation_enabled
        if preparation_enabled == nil then
            preparation_enabled = true
        end
        local director_enabled = options.weapon_director_enabled
        if director_enabled == nil then
            director_enabled = options.weapon_preparation_enabled == nil
                and preparation_enabled
        end
        director_enabled = director_enabled == true
            and preparation_enabled == true

        self.features.gameplay_enabled = preparation_enabled
        self.features.gameplay_scope = director_enabled
            and "P2_AUTOMATIC_ASSAULT_MISSILE"
            or (preparation_enabled
                and "WEAPON_PREPARATION_ONLY" or "OBSERVATION_ONLY")
        self.features.runtime_mode = director_enabled
            and "P2_AUTOMATIC_ASSAULT_MISSILE"
            or (preparation_enabled
                and "P1B_WEAPON_PREPARATION_ONLY"
                or "P1A_TARGET_OBSERVATION_ONLY")
        self.features.combat_control_enabled = director_enabled
        self.features.firing_enabled = director_enabled
        self.features.weapon_control_enabled = director_enabled
        self.features.weapon_director_enabled = director_enabled
        self.features.weapon_action_enabled = director_enabled
        self.features.dodge_counter_enabled = director_enabled
        self.features.weapon_equip_enabled = preparation_enabled
        self.features.weapon_generation_enabled = preparation_enabled
        self.features.weapon_fire_enabled = director_enabled
        self.features.weapon_preparation_enabled = preparation_enabled
        if preparation_enabled == true
            and type(preparation_policy) ~= "string"
        then
            return Result.err(
                "weapon_preparation_policy_missing",
                "enabled preparation requires an explicit policy",
                "runtime_features"
            )
        end
        self.features.weapon_preparation_policy = preparation_enabled
            and preparation_policy or "DISABLED"
        return Result.ok({
            director_enabled = director_enabled,
            preparation_enabled = preparation_enabled,
        }, "features_configured", "runtime_features")
    end

    function root:bind(services)
        local bound = services or {}
        self.actions = bound.actions
        self.hooks = bound.hooks
        self.observer = bound.observer
        self.combat_observer = bound.combat_observer
        self.native_target_observer = bound.native_target_observer
        self.weapon_preparation = bound.weapon_preparation
        self.weapon_director_service = bound.weapon_director
        self.weapon_action_service = bound.weapon_action
        self.dodge_counter_service = bound.dodge_counter
        self.combat_action_interval_ms =
            bound.combat_action_interval_ms or 100
        self.target_probe_interval_ms =
            bound.target_probe_interval_ms or 1000
        self.observation_key = bound.observation_key or "zoe_party_observer"
        return Result.ok(true, "services_bound", "runtime_bind")
    end

    function root:start_services()
        local results = { self.combat_observer:start() }
        if self.features.weapon_director_enabled == true
            and self.native_target_observer ~= nil
        then
            results[#results + 1] = self.native_target_observer:start()
        end
        if self.features.weapon_preparation_enabled == true then
            results[#results + 1] = self.weapon_preparation:start()
        end
        if self.features.dodge_counter_enabled == true then
            results[#results + 1] = self.dodge_counter_service:start()
        end
        if self.features.weapon_action_enabled == true then
            results[#results + 1] = self.weapon_action_service:start()
        end
        if self.features.weapon_director_enabled == true then
            results[#results + 1] = self.weapon_director_service:start()
        end
        return Result.combine("runtime_start_services", results)
    end

    function root:observe_tick(token)
        local context = self.observation_context
        local scan_result = nil
        if type(context) == "table" and context.zoe_actor ~= nil then
            scan_result = Result.ok(
                context,
                "cached_zoe_context",
                "observer_tick"
            )
        else
            scan_result = self.observer:scan()
            if type(scan_result.value) == "table"
                and scan_result.value.zoe_actor ~= nil
            then
                context = scan_result.value
                self.observation_context = context
            end
        end
        if not scan_result.ok then
            self.logger:result("ERROR", "zoe_observation_failed", scan_result)
        end
        local callback_token = token
        if type(token) == "table"
            and token.actor_generation ~= self.actor_generation
        then
            callback_token = self:make_token(self:next_action_id())
            if self.features.weapon_director_enabled == true then
                self.weapon_director_service:decorate_callback_token(
                    callback_token
                )
            elseif self.features.weapon_preparation_enabled == true then
                self.weapon_preparation:decorate_callback_token(callback_token)
            end
        end
        local native_target_result = Result.ok(
            false,
            "native_target_observer_disabled",
            "observer_tick"
        )
        if self.features.weapon_director_enabled == true
            and self.native_target_observer ~= nil
        then
            native_target_result = self.native_target_observer:observe(context)
            if not native_target_result.ok then
                self.logger:result(
                    "ERROR",
                    "native_target_observer_tick_failed",
                    native_target_result
                )
            end
        end
        local combat_result = self.combat_observer:observe(
            context,
            callback_token
        )
        if not combat_result.ok then
            self.logger:result(
                "ERROR",
                "combat_observer_tick_failed",
                combat_result
            )
        end

        local weapon_result = Result.ok(
            false,
            "weapon_preparation_disabled",
            "observer_tick"
        )
        if self.features.weapon_director_enabled == true
            and self.dodge_counter
            and self.dodge_counter.owner_count == 1
        then
            weapon_result = Result.ok(
                false,
                "dodge_counter_owns_movement",
                "observer_tick"
            )
        elseif self.features.weapon_director_enabled == true then
            local current =
                self.weapon_director_service:validate_callback_token(
                    callback_token
                )
            if current.ok then
                weapon_result = self.weapon_director_service:observe(context)
            else
                self.logger:result(
                    "DEBUG",
                    "weapon_director_callback_noop",
                    current
                )
                weapon_result = Result.ok(
                    false,
                    "stale_director_callback_noop",
                    "observer_tick"
                )
            end
        elseif self.features.weapon_preparation_enabled == true then
            local current = self.weapon_preparation:validate_callback_token(
                callback_token
            )
            if current.ok then
                weapon_result = self.weapon_preparation:observe(context)
            else
                weapon_result = self.weapon_preparation:callback_noop(current)
            end
        end
        if not weapon_result.ok then
            self.logger:result("ERROR", "weapon_tick_failed", weapon_result)
        end

        local schedule_result = Result.ok(false, "observer_idle",
            "observer_reschedule")
        local director = self.weapon_director
        local weapon_action = self.weapon_action
        local weapon = self.weapon
        local transition_active = type(director) == "table"
            and (director.action_id ~= nil
                or director.state == "MISSILE_LAUNCHER_READY")
        transition_active = transition_active
            or (type(weapon_action) == "table"
                and weapon_action.owner_count == 1)
            or (type(weapon) == "table"
                and weapon.weapon_action_id ~= nil
                and weapon.state ~= "READY"
                and weapon.state ~= "FAILED")
        local zoe_deployed = self.zoe.state == "PARTY_ZOE_DEPLOYED"
            and self.zoe.deployment_active == true
            and type(context) == "table"
            and context.zoe_actor ~= nil
        if self.active == true and weapon_result.ok and transition_active then
            schedule_result = self:schedule_observation(
                self.combat_action_interval_ms
            )
        elseif self.active == true and zoe_deployed then
            schedule_result = self:schedule_observation(
                self.target_probe_interval_ms
            )
        end
        if not schedule_result.ok then
            self.logger:result(
                "ERROR",
                "observer_reschedule_failed",
                schedule_result
            )
        end
        return Result.combine("observer_tick", {
            scan_result,
            native_target_result,
            combat_result,
            weapon_result,
            schedule_result,
        })
    end

    function root:schedule_observation(delay_ms)
        if self.active ~= true then
            return Result.err(
                "runtime_inactive",
                "cannot schedule",
                "schedule_observation"
            )
        end
        local action_id = self:next_action_id()
        local token = self:make_token(action_id)
        if self.features.weapon_director_enabled == true then
            self.weapon_director_service:decorate_callback_token(token)
        elseif self.features.weapon_preparation_enabled == true then
            self.weapon_preparation:decorate_callback_token(token)
        end
        return self.actions:schedule(
            self.observation_key,
            delay_ms,
            token,
            function()
                return self:observe_tick(token)
            end
        )
    end

    function root:reset(reason)
        if self.active ~= true then
            return Result.err("runtime_inactive", "cannot reset", "runtime_reset")
        end
        local results = {}
        if self.dodge_counter_service then
            results[#results + 1] = self.dodge_counter_service:clear("reset")
        end
        results[#results + 1] = self.actions:clear("reset")
        if self.native_target_observer then
            results[#results + 1] =
                self.native_target_observer:clear("reset")
        end
        if self.weapon_director_service then
            results[#results + 1] =
                self.weapon_director_service:clear("reset")
        end
        if self.weapon_action_service then
            results[#results + 1] = self.weapon_action_service:clear("reset")
        end
        if self.weapon_preparation then
            results[#results + 1] = self.weapon_preparation:clear("reset")
        end
        results[#results + 1] = self.combat_observer:clear("reset")
        results[#results + 1] = self.observer:clear("reset")
        self.observation_context = nil
        self:advance_actor_generation()
        self.observer.state = "WAITING_FOR_WORLD"
        self.zoe.state = "WAITING_FOR_WORLD"
        results[#results + 1] = self:start_services()
        if self.capabilities.mandatory_ready == true then
            results[#results + 1] = self:schedule_observation(0)
        end
        local combined = Result.combine("runtime_reset", results)
        self.logger:result(
            combined.ok and "INFO" or "ERROR",
            "runtime_reset",
            combined,
            { reason = reason or "unspecified" }
        )
        return combined
    end

    function root:status()
        local deployment_active = nil
        if self.zoe ~= nil then
            deployment_active = self.zoe.deployment_active
        end
        return {
            abi_version = self.abi_version,
            action_count = registry_count(self.actions),
            actor_generation = self.actor_generation,
            active = self.active,
            aim_control_enabled = self.features.aim_control_enabled,
            aiming_enabled = self.features.aiming_enabled,
            approved_weapon_mutation_count = self.weapon
                and self.weapon.approved_weapon_mutation_count or 0,
            automatic_revive_enabled = self.features.automatic_revive_enabled,
            combat_control_enabled = self.features.combat_control_enabled,
            combat_observation_enabled = self.features.combat_observation_enabled,
            combat_state = self.combat and self.combat.state or "UNAVAILABLE",
            gameplay_enabled = self.features.gameplay_enabled,
            gameplay_mutation_count = (self.weapon
                and self.weapon.approved_weapon_mutation_count or 0)
                + (self.weapon
                    and self.weapon.unexpected_gameplay_mutation_count or 0),
            gameplay_scope = self.features.gameplay_scope,
            firing_enabled = self.features.firing_enabled,
            dodge_counter_enabled = self.features.dodge_counter_enabled,
            dodge_counter_action_id = self.dodge_counter
                and self.dodge_counter.action_id or "none",
            dodge_counter_damage_ignored = self.dodge_counter
                and self.dodge_counter.damage_ignored or 0,
            dodge_counter_damage_callbacks = self.dodge_counter
                and self.dodge_counter.damage_callbacks or 0,
            dodge_counter_defender_mismatches = self.dodge_counter
                and self.dodge_counter.defender_mismatches or 0,
            dodge_counter_grenade_failures = self.dodge_counter
                and self.dodge_counter.grenade_failures or 0,
            dodge_counter_grenades_scheduled = self.dodge_counter
                and self.dodge_counter.grenades_scheduled or 0,
            dodge_counter_grenades_spawned = self.dodge_counter
                and self.dodge_counter.grenades_spawned or 0,
            dodge_counter_last_terminal = self.dodge_counter
                and self.dodge_counter.last_terminal or "UNAVAILABLE",
            dodge_counter_owner_count = self.dodge_counter
                and self.dodge_counter.owner_count or 0,
            dodge_counter_rolls_started = self.dodge_counter
                and self.dodge_counter.rolls_started or 0,
            dodge_counter_state = self.dodge_counter
                and self.dodge_counter.state or "UNAVAILABLE",
            damage_process_probe_callbacks = self.dodge_counter
                and self.dodge_counter.damage_process_probe_callbacks or 0,
            damage_process_probe_after_callbacks = self.dodge_counter
                and self.dodge_counter.damage_process_probe_after_callbacks or 0,
            damage_process_probe_exact_zoe = self.dodge_counter
                and self.dodge_counter.damage_process_probe_exact_zoe or 0,
            damage_process_probe_hp_decreases = self.dodge_counter
                and self.dodge_counter.damage_process_probe_hp_decreases or 0,
            damage_process_probe_positive = self.dodge_counter
                and self.dodge_counter.damage_process_probe_positive or 0,
            damage_process_probe_timing_failures = self.dodge_counter
                and self.dodge_counter.damage_process_probe_timing_failures or 0,
            damage_process_probe_timing_pairs = self.dodge_counter
                and self.dodge_counter.damage_process_probe_timing_pairs or 0,
            damage_process_probe_identity_failures = self.dodge_counter
                and self.dodge_counter.damage_process_probe_identity_failures or 0,
            damage_process_probe_unwrap_failures = self.dodge_counter
                and self.dodge_counter.damage_process_probe_unwrap_failures or 0,
            damage_boundary_proven = self.dodge_counter
                and self.dodge_counter.damage_boundary_proven == true,
            damage_boundary_proof_events = self.dodge_counter
                and self.dodge_counter.damage_boundary_proof_events or 0,
            helicopter_enabled = self.features.helicopter_enabled,
            hook_count = self.hooks and self.hooks:count("hook") or 0,
            mounting_enabled = self.features.mounting_enabled,
            movement_control_enabled = self.features.movement_control_enabled,
            native_ai_suppression_enabled =
                self.features.native_ai_suppression_enabled,
            observer_action_count = registry_count(self.actions),
            registration_count = registry_count(self.hooks),
            reload_control_enabled = self.features.reload_control_enabled,
            runtime_generation = self.runtime_generation,
            runtime_mode = self.features.runtime_mode,
            selected_target_address = self.combat
                and self.combat.selected_target_address or "none",
            selected_target_presence_epoch = self.combat
                and self.combat.selected_target_presence_epoch or "none",
            selected_target_route = self.combat
                and self.combat.selected_target_route or "none",
            selected_target_source = self.combat
                and self.combat.selected_target_source or "none",
            target_action_id = self.combat
                and self.combat.target_action_id or "none",
            target_actor_generation = self.combat
                and self.combat.target_actor_generation or "none",
            target_epoch = self.combat and self.combat.target_epoch or 0,
            target_verdict = self.combat
                and self.combat.target_verdict or "UNKNOWN",
            target_runtime_generation = self.combat
                and self.combat.target_runtime_generation or "none",
            verdict_reason = self.combat
                and self.combat.verdict_reason or "NOT_OBSERVED",
            unexpected_gameplay_mutation_count = self.weapon
                and self.weapon.unexpected_gameplay_mutation_count or 0,
            weapon_action_id = self.weapon
                and self.weapon.weapon_action_id or "none",
            weapon_action_pending_count = self.weapon
                and self.weapon.weapon_action_id ~= nil
                and self.weapon.state ~= "DORMANT"
                and self.weapon.state ~= "READY"
                and self.weapon.state ~= "FAILED" and 1 or 0,
            discharge_action_id = self.weapon_action
                and self.weapon_action.action_id or "none",
            discharge_action_owner = self.weapon_action
                and self.weapon_action.owner or "none",
            discharge_action_owner_count = self.weapon_action
                and self.weapon_action.owner_count or 0,
            discharge_action_state = self.weapon_action
                and self.weapon_action.state or "UNAVAILABLE",
            discharge_action_last_terminal = self.weapon_action
                and self.weapon_action.last_terminal or "UNAVAILABLE",
            discharge_aim_last_dot = self.weapon_action
                and self.weapon_action.aim_last_dot or "none",
            discharge_aim_ready_count = self.weapon_action
                and self.weapon_action.aim_ready_count or 0,
            discharge_can_shoot_ready_observations = self.weapon_action
                and self.weapon_action.can_shoot_ready_observations or 0,
            discharge_can_shoot_wait_samples = self.weapon_action
                and self.weapon_action.can_shoot_wait_samples or 0,
            discharge_pull_requests = self.weapon_action
                and self.weapon_action.pull_requests or 0,
            discharge_fire_animation_completions = self.weapon_action
                and self.weapon_action.fire_animation_completions or 0,
            discharge_pulse_requests = self.weapon_action
                and self.weapon_action.pulse_requests or 0,
            discharge_release_completions = self.weapon_action
                and self.weapon_action.release_completions or 0,
            discharge_release_requests = self.weapon_action
                and self.weapon_action.release_requests or 0,
            discharge_same_weapon_reload_completions = self.weapon_action
                and self.weapon_action.same_weapon_reload_completions or 0,
            discharge_same_weapon_reload_dispatch_attempts = self.weapon_action
                and self.weapon_action.same_weapon_reload_dispatch_attempts or 0,
            discharge_same_weapon_reload_requests = self.weapon_action
                and self.weapon_action.same_weapon_reload_requests or 0,
            discharge_same_weapon_reload_retry_requests = self.weapon_action
                and self.weapon_action.same_weapon_reload_retry_requests or 0,
            discharge_shot_events = self.weapon_action
                and self.weapon_action.shot_events or 0,
            discharge_shots_observed = self.weapon_action
                and self.weapon_action.shots_observed or 0,
            discharge_shots_required = self.weapon_action
                and self.weapon_action.shots_required or 0,
            discharge_last_terminal_shots_observed = self.weapon_action
                and self.weapon_action.last_terminal_shots_observed or 0,
            discharge_last_terminal_shots_required = self.weapon_action
                and self.weapon_action.last_terminal_shots_required or 0,
            discharge_weapon_change_last_elapsed = self.weapon_action
                and self.weapon_action.weapon_change_last_elapsed or "none",
            discharge_weapon_change_last_interp = self.weapon_action
                and self.weapon_action.weapon_change_last_interp or "none",
            discharge_weapon_change_last_weight = self.weapon_action
                and self.weapon_action.weapon_change_last_weight or "none",
            discharge_weapon_change_ready_count = self.weapon_action
                and self.weapon_action.weapon_change_ready_count or 0,
            weapon_address = self.weapon
                and self.weapon.weapon_address or "none",
            weapon_change_requests = self.weapon
                and self.weapon.change_requests or 0,
            weapon_control_enabled = self.features.weapon_control_enabled,
            weapon_director_action_id = self.weapon_director
                and self.weapon_director.action_id or "none",
            weapon_director_assault_restore_animation_completions =
                self.weapon_director
                and self.weapon_director.assault_restore_animation_completions
                or 0,
            weapon_director_assault_restore_last_elapsed = self.weapon_director
                and self.weapon_director.assault_restore_last_elapsed or "none",
            weapon_director_assault_restore_last_interp = self.weapon_director
                and self.weapon_director.assault_restore_last_interp or "none",
            weapon_director_assault_restore_last_weight = self.weapon_director
                and self.weapon_director.assault_restore_last_weight or "none",
            weapon_director_enabled = self.features.weapon_director_enabled,
            weapon_director_last_terminal = self.weapon_director
                and self.weapon_director.last_terminal or "UNAVAILABLE",
            weapon_director_grenade_cooldown_seconds = self.weapon_director
                and self.weapon_director.grenade_cooldown_remaining_seconds
                or 0,
            weapon_director_missile_cooldown_seconds = self.weapon_director
                and self.weapon_director.missile_cooldown_remaining_seconds
                or 0,
            weapon_director_missile_completed_target_address =
                self.weapon_director
                and self.weapon_director.missile_completed_target_address
                or "none",
            weapon_director_missile_completed_target_presence_epoch =
                self.weapon_director
                and self.weapon_director
                    .missile_completed_target_presence_epoch
                or "none",
            weapon_director_missile_failed_target_address =
                self.weapon_director
                and self.weapon_director.missile_failed_target_address
                or "none",
            weapon_director_missile_failed_target_epoch =
                self.weapon_director
                and self.weapon_director.missile_failed_target_epoch
                or "none",
            weapon_director_missile_failed_target_presence_epoch =
                self.weapon_director
                and self.weapon_director
                    .missile_failed_target_presence_epoch
                or "none",
            weapon_director_missile_retry_backoff_seconds =
                self.weapon_director
                and self.weapon_director
                    .missile_retry_backoff_remaining_seconds
                or 0,
            weapon_director_native_quiet_completions = self.weapon_director
                and self.weapon_director.native_quiet_completions or 0,
            weapon_director_native_quiet_release_requests =
                self.weapon_director
                and self.weapon_director.native_quiet_release_requests or 0,
            weapon_director_native_quiet_samples = self.weapon_director
                and self.weapon_director.native_quiet_samples or 0,
            weapon_director_owner = self.weapon_director
                and self.weapon_director.owner or "none",
            weapon_director_owner_count = self.weapon_director
                and self.weapon_director.owner_count or 0,
            weapon_director_requested_weapon = self.weapon_director
                and self.weapon_director.requested_weapon or "none",
            weapon_director_state = self.weapon_director
                and self.weapon_director.state or "UNAVAILABLE",
            weapon_equip_enabled = self.features.weapon_equip_enabled,
            weapon_equip_requests = self.weapon
                and self.weapon.equip_requests or 0,
            weapon_fire_enabled = self.features.weapon_fire_enabled,
            weapon_action_enabled = self.features.weapon_action_enabled,
            weapon_generation_enabled = self.features.weapon_generation_enabled,
            weapon_generation_requests = self.weapon
                and self.weapon.generation_requests or 0,
            weapon_preparation_enabled = self.features.weapon_preparation_enabled,
            weapon_preparation_policy = self.features.weapon_preparation_policy,
            weapon_readiness_path = self.weapon
                and self.weapon.readiness_path or "none",
            weapon_state = self.weapon and self.weapon.state or "UNAVAILABLE",
            zoe_deployment_active = deployment_active,
            zoe_deployment_baseline_committed = self.zoe
                and self.zoe.deployment_baseline_committed == true,
            zoe_deployment_baseline_reset_reason = self.zoe
                and self.zoe.deployment_baseline_reset_reason or nil,
            zoe_deployment_route = self.zoe
                and self.zoe.deployment_route or nil,
            zoe_handle_count = self.zoe and self.zoe.handle_count or 0,
            zoe_state = self.zoe and self.zoe.state or "UNAVAILABLE",
        }
    end

    function root:teardown(reason)
        if self.teardown_complete == true then
            return Result.ok(false, "already_torn_down", "runtime_teardown")
        end

        self.active = false
        local results = {}
        if self.dodge_counter_service then
            results[#results + 1] = self.dodge_counter_service:clear(
                reason or "teardown"
            )
        end
        if self.actions then
            results[#results + 1] = self.actions:clear(reason or "teardown")
        end
        if self.weapon_director_service then
            results[#results + 1] =
                self.weapon_director_service:clear(reason or "teardown")
        end
        if self.weapon_action_service then
            results[#results + 1] = self.weapon_action_service:clear(
                reason or "teardown"
            )
        end
        if self.weapon_preparation then
            results[#results + 1] = self.weapon_preparation:clear(
                reason or "teardown"
            )
        end
        if self.native_target_observer then
            results[#results + 1] = self.native_target_observer:clear(
                reason or "teardown"
            )
        end
        if self.combat_observer then
            results[#results + 1] = self.combat_observer:clear(
                reason or "teardown"
            )
        end
        if self.observer then
            results[#results + 1] = self.observer:clear(reason or "teardown")
        end
        if self.hooks then
            results[#results + 1] = self.hooks:clear(reason or "teardown")
        end
        self:advance_actor_generation()
        self.teardown_complete = true

        local combined = Result.combine("runtime_teardown", results)
        self.logger:result(
            combined.ok and "INFO" or "ERROR",
            "runtime_torn_down",
            combined,
            {
                action_count = registry_count(self.actions),
                reason = reason or "unspecified",
                registration_count = registry_count(self.hooks),
            }
        )
        return combined
    end

    return root
end

function Runtime.acquire(environment, logger)
    local target = environment or _G
    local existing = target[Runtime.ROOT_NAME]
    local generation = 1
    local previous_result = Result.ok(false, "no_previous_runtime", "previous_teardown")

    if type(existing) == "table" then
        if type(existing.runtime_generation) == "number" then
            generation = existing.runtime_generation + 1
        end
        if type(existing.teardown) == "function" then
            previous_result = Result.call(
                "previous_teardown",
                function()
                    return existing:teardown("reload")
                end,
                function(value)
                    return type(value) == "table" and value.ok == true,
                        "previous teardown did not complete"
                end
            )
        else
            previous_result = Result.err(
                "incompatible_previous_root",
                "previous runtime has no teardown function",
                "previous_teardown"
            )
        end
    end

    local root = new_root(generation, logger)
    target[Runtime.ROOT_NAME] = root
    return root, previous_result
end

return Runtime
