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
            trigger_audit_enabled = false,
            weapon_control_enabled = false,
            weapon_equip_enabled = false,
            weapon_fire_enabled = false,
            weapon_generation_enabled = false,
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

    function root:bind(
        actions,
        hooks,
        observer,
        combat_observer,
        weapon_preparation,
        trigger_audit
    )
        self.actions = actions
        self.hooks = hooks
        self.observer = observer
        self.combat_observer = combat_observer
        self.weapon_preparation = weapon_preparation
        self.trigger_audit = trigger_audit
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
            trigger_audit_enabled = self.features.trigger_audit_enabled,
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
            weapon_address = self.weapon
                and self.weapon.weapon_address or "none",
            weapon_change_requests = self.weapon
                and self.weapon.change_requests or 0,
            weapon_control_enabled = self.features.weapon_control_enabled,
            weapon_equip_enabled = self.features.weapon_equip_enabled,
            weapon_equip_requests = self.weapon
                and self.weapon.equip_requests or 0,
            weapon_fire_enabled = self.features.weapon_fire_enabled,
            weapon_generation_enabled = self.features.weapon_generation_enabled,
            weapon_generation_requests = self.weapon
                and self.weapon.generation_requests or 0,
            weapon_preparation_enabled = self.features.weapon_preparation_enabled,
            weapon_preparation_policy = self.features.weapon_preparation_policy,
            fire_audit_state = self.fire_audit
                and self.fire_audit.state or "UNAVAILABLE",
            fire_episode_id = self.fire_audit
                and self.fire_audit.active_episode
                and self.fire_audit.active_episode.id or "none",
            native_fire_episodes = self.fire_audit
                and self.fire_audit.completed_episodes or 0,
            matching_trigger_entries = self.fire_audit
                and self.fire_audit.matching_trigger_entries or 0,
            matching_release_entries = self.fire_audit
                and self.fire_audit.matching_release_entries or 0,
            observed_shots = self.fire_audit
                and self.fire_audit.observed_shots or 0,
            ownership_result = self.fire_audit
                and self.fire_audit.ownership_result or "UNKNOWN",
            post_stop_shot_violations = self.fire_audit
                and self.fire_audit.post_stop_shot_violations or 0,
            quiet_baseline_shots = self.fire_audit
                and self.fire_audit.quiet_baseline_shots or 0,
            quiet_baseline_trigger_entries = self.fire_audit
                and self.fire_audit.quiet_baseline_trigger_entries or 0,
            recall_stop_episodes = self.fire_audit
                and self.fire_audit.recall_stop_episodes or 0,
            target_dead_stop_episodes = self.fire_audit
                and self.fire_audit.target_dead_stop_episodes or 0,
            unrelated_trigger_events_ignored = self.fire_audit
                and self.fire_audit.unrelated_trigger_events_ignored or 0,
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
        self:advance_actor_generation()
        local results = {}
        if self.actions then
            results[#results + 1] = self.actions:clear(reason or "teardown")
        end
        if self.trigger_audit then
            results[#results + 1] = self.trigger_audit:clear(
                reason or "teardown"
            )
        end
        if self.weapon_preparation then
            results[#results + 1] = self.weapon_preparation:clear(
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
