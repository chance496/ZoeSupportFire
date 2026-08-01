local FireAuditState = require("zsf.combat.fire_audit_state")
local Result = require("zsf.result")
local ShotEvidence = require("zsf.combat.shot_evidence")

local TriggerAudit = {}
TriggerAudit.__index = TriggerAudit

local S = FireAuditState.STATES
local STOP = FireAuditState.STOP_REASONS
local OWNERSHIP = FireAuditState.OWNERSHIP

local PATHS = {
    {
        key = "p1c0_pal_shooter_pull_trigger",
        kind = "TRIGGER_START",
        path = "/Script/Pal.PalShooterComponent:PullTrigger",
        receiver = "shooter",
    },
    {
        key = "p1c0_pal_shooter_release_trigger",
        kind = "TRIGGER_STOP",
        path = "/Script/Pal.PalShooterComponent:ReleaseTrigger",
        receiver = "shooter",
    },
    {
        key = "p1c0_pal_shooter_set_hold",
        kind = "TRIGGER_HOLD",
        path = "/Script/Pal.PalShooterComponent:SetShootingHold",
        receiver = "shooter",
    },
    {
        key = "p1c0_pal_shooter_on_shoot_bullet",
        kind = "SHOT",
        path = "/Script/Pal.PalShooterComponent:OnShootBullet",
        receiver = "shooter",
        route = ShotEvidence.ROUTES.SHOOTER_SHOT,
    },
    {
        key = "p1c0_monster_weapon_shoot_one_bullet",
        kind = "SHOT",
        path = "/Script/Pal.PalMonsterEquipWeaponBase:ShootOneBullet",
        receiver = "weapon",
        route = ShotEvidence.ROUTES.MONSTER_WEAPON_SHOT,
    },
}

local function clock_text()
    return string.format("%.6f", os.clock())
end

function TriggerAudit.new(root, ue, hooks, logger)
    return setmetatable({
        active = false,
        event_sequence = 0,
        hooks = hooks,
        installed_paths = {},
        logger = logger,
        pending_trigger_entries = 0,
        root = root,
        shot_evidence = ShotEvidence.new(ue),
        state = FireAuditState.new(root, logger),
        ue = ue,
    }, TriggerAudit)
end

function TriggerAudit:current_snapshot()
    local weapon = self.root.weapon or {}
    local combat = self.root.combat or {}
    return {
        actor_generation = self.root.actor_generation,
        runtime_generation = self.root.runtime_generation,
        shooter_address = weapon.shooter_address,
        target_address = combat.selected_target_address,
        target_epoch = combat.target_epoch,
        target_presence_epoch = combat.selected_target_presence_epoch,
        weapon_action_id = weapon.weapon_action_id,
        weapon_address = weapon.weapon_address,
    }
end

function TriggerAudit:validate_event_token(token)
    if self.active ~= true or self.root.active ~= true then
        return Result.err("trigger_audit_inactive", "inactive", "validate_trigger_event")
    end
    if type(token) ~= "table" then
        return Result.err("trigger_event_token_missing", "nil", "validate_trigger_event")
    end
    local current = self:current_snapshot()
    local checks = {
        { "runtime_generation", "stale_runtime_generation" },
        { "actor_generation", "stale_actor_generation" },
        { "weapon_action_id", "stale_weapon_action" },
        { "shooter_address", "stale_shooter_address" },
        { "weapon_address", "stale_weapon_address" },
        { "target_epoch", "stale_target_epoch" },
        { "target_address", "stale_target_address" },
    }
    for _, check in ipairs(checks) do
        local key = check[1]
        if token[key] ~= current[key] then
            return Result.err(check[2], key .. " differs", "validate_trigger_event")
        end
    end
    local audit = self.root.fire_audit
    local current_episode_id = audit.active_episode
        and audit.active_episode.id or nil
    if token.fire_episode_id ~= current_episode_id then
        return Result.err(
            "stale_fire_episode",
            "fire episode id differs",
            "validate_trigger_event"
        )
    end
    return Result.ok(true, "trigger_event_current", "validate_trigger_event")
end

function TriggerAudit:capture_event_token()
    local token = self:current_snapshot()
    token.fire_episode_id = self.root.fire_audit.active_episode
        and self.root.fire_audit.active_episode.id or nil
    return token
end

function TriggerAudit:matches_receiver(spec, address)
    local audit = self.root.fire_audit
    local episode = audit.active_episode
    local expected = nil
    if spec.receiver == "shooter" then
        expected = episode and episode.shooter_address
            or self.root.weapon.shooter_address
    elseif spec.receiver == "weapon" then
        expected = episode and episode.weapon_address
            or self.root.weapon.weapon_address
    end
    return expected ~= nil and tostring(expected) == tostring(address)
end

function TriggerAudit:emit_trigger_event(spec, receiver_address)
    local combat = self.root.combat
    self.logger:emit("INFO", "trigger_entry_observed", {
        actor_generation = self.root.actor_generation,
        current_lifecycle_state = self.root.zoe.state,
        event_id = self.event_sequence,
        matches_verified_weapon = spec.receiver == "weapon",
        matches_zoe_shooter = spec.receiver == "shooter",
        method_path = spec.path,
        origin = "native_external",
        receiver_address = receiver_address,
        target_address = combat.selected_target_address or "none",
        target_epoch = combat.target_epoch,
        weapon_action_id = self.root.weapon.weapon_action_id or "none",
    })
end

function TriggerAudit:begin_episode_if_possible()
    local combat = self.root.combat
    if combat.selected_target_address == nil then
        return Result.err(
            "target_missing_for_fire_episode",
            "no P1A selected target",
            "begin_native_fire_episode"
        )
    end
    local begun = self.state:begin_episode({
        actor_generation = self.root.actor_generation,
        shooter_address = self.root.weapon.shooter_address,
        target_address = combat.selected_target_address,
        target_epoch = combat.target_epoch,
        target_presence_epoch = combat.selected_target_presence_epoch,
        trigger_entries = self.pending_trigger_entries,
        weapon_action_id = self.root.weapon.weapon_action_id,
        weapon_address = self.root.weapon.weapon_address,
    })
    if not begun.ok then
        return begun
    end
    self.pending_trigger_entries = 0
    local transitioned = self.state:transition(
        S.OBSERVING_NATIVE_FIRE,
        "matching_trigger_and_countable_shot"
    )
    if not transitioned.ok then
        return transitioned
    end
    local episode = begun.value
    self.logger:emit("INFO", "native_fire_episode_started", {
        fire_episode_id = episode.id,
        shooter_address = episode.shooter_address,
        target_address = episode.target_address,
        target_epoch = episode.target_epoch,
        trigger_entries = episode.trigger_entries,
        weapon_action_id = episode.weapon_action_id,
        weapon_address = episode.weapon_address,
    })
    return begun
end

function TriggerAudit:handle_trigger_start(spec, receiver_address)
    self.state:record_trigger()
    self.pending_trigger_entries = self.pending_trigger_entries + 1
    if self.root.fire_audit.state == S.QUIET_BASELINE then
        self.root.fire_audit.quiet_baseline_trigger_entries =
            self.root.fire_audit.quiet_baseline_trigger_entries + 1
    end
    self:emit_trigger_event(spec, receiver_address)
    return Result.ok(true, "native_trigger_observed", "trigger_hook")
end

function TriggerAudit:handle_trigger_stop(spec, receiver_address)
    self.state:record_release()
    self:emit_trigger_event(spec, receiver_address)
    self.logger:emit("INFO", "native_fire_stop_requested_or_observed", {
        event_id = self.event_sequence,
        evidence_route = spec.path,
        fire_episode_id = self.root.fire_audit.active_episode
            and self.root.fire_audit.active_episode.id or "none",
        receiver_address = receiver_address,
    })
    return Result.ok(true, "native_stop_entry_observed", "trigger_hook")
end

function TriggerAudit:handle_shot(spec, receiver_address)
    local audit = self.root.fire_audit
    if audit.state == S.QUIET_BASELINE then
        audit.quiet_baseline_shots = audit.quiet_baseline_shots + 1
        return self.state:boundary(
            "QUIET_BASELINE_SHOT_EVIDENCE",
            OWNERSHIP.TRIGGER_EVIDENCE_CONFLICT
        )
    end
    if audit.state == S.VERIFYING_NATIVE_STOP
        or audit.state == S.AUDIT_COMPLETE
    then
        audit.post_stop_shot_violations = audit.post_stop_shot_violations + 1
        return self.state:boundary(
            "SHOT_AFTER_STOP_DECLARED",
            OWNERSHIP.TRIGGER_EVIDENCE_CONFLICT
        )
    end
    if audit.active_episode == nil then
        if self.pending_trigger_entries < 1 then
            return self.state:boundary(
                "UNHOOKED_NATIVE_FIRE_PATH",
                OWNERSHIP.UNHOOKED_NATIVE_FIRE_PATH,
                { shot_evidence_route = spec.route }
            )
        end
        local begun = self:begin_episode_if_possible()
        if not begun.ok then
            return begun
        end
    end
    local recorded = self.state:record_shot(
        spec.route,
        self.event_sequence,
        clock_text()
    )
    if not recorded.ok then
        return recorded
    end
    local episode = audit.active_episode
    if episode.shot_counts[spec.route] == 1 then
        self.logger:emit("INFO", "shot_evidence_observed", {
            evidence_route = spec.route,
            event_id = self.event_sequence,
            fire_episode_id = episode.id,
            receiver_address = receiver_address,
            stable_weapon_address = episode.weapon_address,
        })
    end
    return Result.ok(true, "countable_shot_observed", "shot_hook")
end

function TriggerAudit:handle_hook(spec, receiver_parameter, first_parameter)
    local token = self:capture_event_token()
    local current = self:validate_event_token(token)
    if not current.ok then
        self.root.fire_audit.stale_event_noops =
            self.root.fire_audit.stale_event_noops + 1
        return Result.ok(false, "stale_trigger_event_noop", "trigger_hook")
    end
    local receiver = self.shot_evidence:address(receiver_parameter)
    if not receiver.ok then
        return receiver
    end
    if not self:matches_receiver(spec, receiver.value.address) then
        self.root.fire_audit.unrelated_trigger_events_ignored =
            self.root.fire_audit.unrelated_trigger_events_ignored + 1
        return Result.ok(false, "unrelated_receiver_ignored", "trigger_hook")
    end
    self.event_sequence = self.event_sequence + 1
    if spec.kind == "TRIGGER_HOLD" then
        local hold = self.shot_evidence:unwrap_value(first_parameter)
        if not hold.ok or type(hold.value) ~= "boolean" then
            return Result.err(
                "trigger_hold_value_unknown",
                "SetShootingHold parameter is not boolean",
                "trigger_hook"
            )
        end
        if hold.value == true then
            return self:handle_trigger_start(spec, receiver.value.address)
        end
        return self:handle_trigger_stop(spec, receiver.value.address)
    elseif spec.kind == "TRIGGER_START" then
        return self:handle_trigger_start(spec, receiver.value.address)
    elseif spec.kind == "TRIGGER_STOP" then
        return self:handle_trigger_stop(spec, receiver.value.address)
    elseif spec.kind == "SHOT" then
        return self:handle_shot(spec, receiver.value.address)
    end
    return Result.err("unknown_hook_kind", spec.kind, "trigger_hook")
end

function TriggerAudit:register_spec(spec)
    local reflected = self.ue:static_find(spec.path)
    if not reflected.ok then
        return Result.err(
            "trigger_hook_boundary",
            spec.path,
            "probe_trigger_hook_path"
        )
    end
    local registered = self.hooks:register_hook(
        spec.key,
        spec.path,
        function(receiver, first_parameter)
            return self:handle_hook(spec, receiver, first_parameter)
        end,
        nil
    )
    if registered.ok then
        self.installed_paths[spec.path] = spec
    end
    return registered
end

function TriggerAudit:start()
    if self.active == true then
        return Result.ok(false, "trigger_audit_already_started", "trigger_audit_start")
    end
    self.active = true
    local results = {}
    local trigger_paths = 0
    local shot_paths = 0
    for _, spec in ipairs(PATHS) do
        local registered = self:register_spec(spec)
        results[#results + 1] = registered
        if registered.ok then
            if spec.kind == "SHOT" then
                shot_paths = shot_paths + 1
            else
                trigger_paths = trigger_paths + 1
            end
        else
            self.logger:result("WARN", "trigger_hook_path_unavailable", registered, {
                method_path = spec.path,
            })
        end
    end
    self.logger:emit("INFO", "trigger_audit_started", {
        gameplay_mutation_count = 0,
        registered_shot_paths = shot_paths,
        registered_trigger_paths = trigger_paths,
        trigger_audit_enabled = true,
    })
    if trigger_paths < 1 then
        return self.state:boundary("TRIGGER_HOOK_BOUNDARY", nil)
    end
    if shot_paths < 1 then
        return self.state:boundary("SHOT_COUNT_OBSERVABILITY_BOUNDARY", nil)
    end
    return Result.ok(true, "trigger_audit_started", "trigger_audit_start")
end

function TriggerAudit:classify_stop_reason()
    local combat = self.root.combat
    local episode = self.root.fire_audit.active_episode
    if self.root.zoe.state ~= "PARTY_ZOE_DEPLOYED"
        or self.root.zoe.deployment_active ~= true
    then
        return STOP.ZOE_RECALLED
    end
    if episode ~= nil
        and combat.last_cleared_reason == "DEAD"
        and combat.last_cleared_target_address == episode.target_address
        and combat.last_cleared_target_epoch == episode.target_epoch
    then
        return STOP.TARGET_DEAD
    end
    if combat.selected_target_address == nil then
        return STOP.TARGET_LOST
    end
    return nil
end

function TriggerAudit:verify_stop()
    local audit = self.root.fire_audit
    local episode = audit.active_episode
    if episode == nil then
        return self.state:boundary(
            "STOP_EPISODE_MISSING",
            OWNERSHIP.TRIGGER_EVIDENCE_CONFLICT
        )
    end
    local shooter = self.root.weapon_preparation
        and self.root.weapon_preparation.shooter or nil
    if shooter == nil and self.cached_shooter ~= nil then
        shooter = self.cached_shooter
    end
    local fire_state = self.shot_evidence:read_fire_state(shooter)
    local exact = fire_state.ok and fire_state.value.exact == true
    if exact and fire_state.value.firing == false then
        episode.false_stop_samples = episode.false_stop_samples + 1
    else
        episode.false_stop_samples = 0
        if fire_state.ok and fire_state.value.firing == true then
            return Result.ok(false, "native_fire_still_active", "verify_native_stop")
        end
        return Result.ok(false, "native_stop_evidence_unknown", "verify_native_stop")
    end
    if episode.false_stop_samples < 2 then
        return Result.ok(false, "native_stop_second_sample_pending", "verify_native_stop")
    end
    local route = self.shot_evidence:select_route(episode.shot_counts)
    if not route.ok then
        return self.state:boundary(
            "SHOT_COUNT_OBSERVABILITY_BOUNDARY",
            OWNERSHIP.TRIGGER_EVIDENCE_CONFLICT
        )
    end
    local completed = self.state:complete_episode(
        route.value.route,
        route.value.count
    )
    if not completed.ok then
        return completed
    end
    self.logger:emit("INFO", "native_fire_episode_completed", {
        countable_shot_route = route.value.route,
        false_stop_samples = episode.false_stop_samples,
        fire_episode_id = episode.id,
        first_shot_clock = episode.first_shot_clock,
        first_shot_event_id = episode.first_shot_event_id,
        last_shot_clock = episode.last_shot_clock,
        last_shot_event_id = episode.last_shot_event_id,
        matching_release_entries = episode.release_entries,
        matching_trigger_entries = episode.trigger_entries,
        observed_shots = route.value.count,
        shooter_address = episode.shooter_address,
        stop_reason = episode.stop_reason,
        target_address = episode.target_address,
        target_epoch = episode.target_epoch,
        weapon_address = episode.weapon_address,
    })
    self.logger:emit("INFO", "trigger_ownership_result", {
        native_fire_episodes = audit.completed_episodes,
        ownership_result = audit.ownership_result,
        recall_stop_episodes = audit.recall_stop_episodes,
        target_dead_stop_episodes = audit.target_dead_stop_episodes,
    })
    self.cached_shooter = nil
    self.pending_trigger_entries = 0
    audit.active_episode = nil
    return completed
end

function TriggerAudit:observe()
    if self.active ~= true or self.root.active ~= true then
        return Result.err("trigger_audit_inactive", "inactive", "trigger_audit_observe")
    end
    local audit = self.root.fire_audit
    if self.root.zoe.state == "WAITING_FOR_WORLD" then
        self.pending_trigger_entries = 0
        self.cached_shooter = nil
        return self.state:dormant(STOP.WORLD_TRANSITION)
    end

    if audit.state == S.VERIFYING_NATIVE_STOP then
        return self:verify_stop()
    end
    if audit.state == S.OBSERVING_NATIVE_FIRE then
        local stop_reason = self:classify_stop_reason()
        if stop_reason ~= nil then
            self.cached_shooter = self.root.weapon_preparation
                and self.root.weapon_preparation.shooter or nil
            return self.state:request_stop(stop_reason)
        end
        return Result.ok(false, "native_fire_observation_active", "trigger_audit_observe")
    end

    if self.root.zoe.state ~= "PARTY_ZOE_DEPLOYED"
        or self.root.zoe.deployment_active ~= true
    then
        self.pending_trigger_entries = 0
        return self.state:dormant(STOP.ZOE_RECALLED)
    end
    if audit.state == S.BOUNDARY then
        return Result.ok(false, "trigger_audit_boundary_stable", "trigger_audit_observe")
    end
    local weapon = self.root.weapon
    if weapon == nil or weapon.state ~= "READY"
        or weapon.readiness_path ~= "ADOPTED_EXISTING"
    then
        if weapon ~= nil and weapon.state == "FAILED" then
            return self.state:boundary(
                "P1C0_EXACT_ADOPTED_RIFLE_UNAVAILABLE",
                nil
            )
        end
        return self.state:transition(
            S.WAITING_FOR_WEAPON_READY,
            "exact_adopted_rifle_not_ready"
        )
    end
    if weapon.approved_weapon_mutation_count ~= 0
        or weapon.unexpected_gameplay_mutation_count ~= 0
    then
        return self.state:boundary(
            "P1C0_GAMEPLAY_MUTATION_DETECTED",
            OWNERSHIP.TRIGGER_EVIDENCE_CONFLICT
        )
    end

    local target_address = self.root.combat.selected_target_address
    if audit.state == S.DORMANT
        or audit.state == S.WAITING_FOR_WEAPON_READY
    then
        local baseline = self.state:transition(
            S.QUIET_BASELINE,
            "exact_adopted_rifle_ready"
        )
        if not baseline.ok then
            return baseline
        end
    end
    if target_address == nil then
        if audit.state == S.OBSERVING_TARGET
            and self.pending_trigger_entries > 0
        then
            return self.state:boundary(
                "TRIGGER_WITHOUT_COUNTABLE_SHOT",
                OWNERSHIP.TRIGGER_EVIDENCE_CONFLICT
            )
        end
        self.pending_trigger_entries = 0
        if audit.state == S.AUDIT_COMPLETE then
            return self.state:transition(S.QUIET_BASELINE, "episode_complete")
        end
        return self.state:transition(S.QUIET_BASELINE, "no_selected_target")
    end
    if audit.state == S.QUIET_BASELINE or audit.state == S.AUDIT_COMPLETE then
        return self.state:transition(
            S.OBSERVING_TARGET,
            "p1a_allow_target_observed",
            {
                target_address = target_address,
                target_epoch = self.root.combat.target_epoch,
            }
        )
    end
    return Result.ok(false, "trigger_audit_state_stable", "trigger_audit_observe")
end

function TriggerAudit:reset(reason)
    self.pending_trigger_entries = 0
    self.cached_shooter = nil
    return self.state:dormant(reason or "reset")
end

function TriggerAudit:clear(reason)
    self.active = false
    self.pending_trigger_entries = 0
    self.cached_shooter = nil
    return self.state:dormant(reason or "clear")
end

TriggerAudit.PATHS = PATHS

return TriggerAudit
