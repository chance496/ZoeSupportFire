local Result = require("zsf.result")

local FireAuditState = {}
FireAuditState.__index = FireAuditState

FireAuditState.STATES = {
    DORMANT = "DORMANT",
    WAITING_FOR_WEAPON_READY = "WAITING_FOR_WEAPON_READY",
    QUIET_BASELINE = "QUIET_BASELINE",
    OBSERVING_TARGET = "OBSERVING_TARGET",
    OBSERVING_NATIVE_FIRE = "OBSERVING_NATIVE_FIRE",
    VERIFYING_NATIVE_STOP = "VERIFYING_NATIVE_STOP",
    AUDIT_COMPLETE = "AUDIT_COMPLETE",
    BOUNDARY = "BOUNDARY",
}

FireAuditState.STOP_REASONS = {
    TARGET_DEAD = "TARGET_DEAD",
    TARGET_LOST = "TARGET_LOST",
    ZOE_RECALLED = "ZOE_RECALLED",
    WORLD_TRANSITION = "WORLD_TRANSITION",
    NATIVE_AI_DECISION = "NATIVE_AI_DECISION",
}

FireAuditState.OWNERSHIP = {
    NATIVE_AI_TRIGGER_OWNER_CONFIRMED = "NATIVE_AI_TRIGGER_OWNER_CONFIRMED",
    NO_NATIVE_TRIGGER_OBSERVED = "NO_NATIVE_TRIGGER_OBSERVED",
    UNHOOKED_NATIVE_FIRE_PATH = "UNHOOKED_NATIVE_FIRE_PATH",
    TRIGGER_EVIDENCE_CONFLICT = "TRIGGER_EVIDENCE_CONFLICT",
    UNKNOWN = "UNKNOWN",
}

local S = FireAuditState.STATES
local ALLOWED = {
    [S.DORMANT] = {
        [S.WAITING_FOR_WEAPON_READY] = true,
        [S.QUIET_BASELINE] = true,
        [S.BOUNDARY] = true,
    },
    [S.WAITING_FOR_WEAPON_READY] = {
        [S.DORMANT] = true,
        [S.QUIET_BASELINE] = true,
        [S.BOUNDARY] = true,
    },
    [S.QUIET_BASELINE] = {
        [S.DORMANT] = true,
        [S.WAITING_FOR_WEAPON_READY] = true,
        [S.OBSERVING_TARGET] = true,
        [S.BOUNDARY] = true,
    },
    [S.OBSERVING_TARGET] = {
        [S.DORMANT] = true,
        [S.QUIET_BASELINE] = true,
        [S.OBSERVING_NATIVE_FIRE] = true,
        [S.BOUNDARY] = true,
    },
    [S.OBSERVING_NATIVE_FIRE] = {
        [S.DORMANT] = true,
        [S.VERIFYING_NATIVE_STOP] = true,
        [S.BOUNDARY] = true,
    },
    [S.VERIFYING_NATIVE_STOP] = {
        [S.DORMANT] = true,
        [S.AUDIT_COMPLETE] = true,
        [S.BOUNDARY] = true,
    },
    [S.AUDIT_COMPLETE] = {
        [S.DORMANT] = true,
        [S.QUIET_BASELINE] = true,
        [S.OBSERVING_TARGET] = true,
        [S.BOUNDARY] = true,
    },
    [S.BOUNDARY] = {
        [S.DORMANT] = true,
    },
}

local function root_defaults()
    return {
        active_episode = nil,
        boundary_reason = nil,
        completed_episodes = 0,
        episode_sequence = 0,
        matching_release_entries = 0,
        matching_trigger_entries = 0,
        observed_shots = 0,
        ownership_result = FireAuditState.OWNERSHIP.UNKNOWN,
        post_stop_shot_violations = 0,
        quiet_baseline_shots = 0,
        quiet_baseline_trigger_entries = 0,
        recall_stop_episodes = 0,
        stale_event_noops = 0,
        state = S.DORMANT,
        target_dead_stop_episodes = 0,
        unrelated_trigger_events_ignored = 0,
    }
end

function FireAuditState.new(root, logger)
    root.fire_audit = root.fire_audit or root_defaults()
    return setmetatable({ root = root, logger = logger }, FireAuditState)
end

function FireAuditState:transition(next_state, reason, fields)
    local audit = self.root.fire_audit
    local current = audit.state
    if current == next_state then
        return Result.ok(false, "state_unchanged", "fire_audit_transition")
    end
    if ALLOWED[current] == nil or ALLOWED[current][next_state] ~= true then
        return Result.err(
            "illegal_fire_audit_transition",
            tostring(current) .. "->" .. tostring(next_state),
            "fire_audit_transition"
        )
    end
    audit.state = next_state
    local details = fields or {}
    details.fire_episode_id = audit.active_episode
        and audit.active_episode.id or "none"
    details.from = current
    details.reason = reason or "unspecified"
    details.to = next_state
    self.logger:emit("INFO", "fire_audit_state_transition", details)
    return Result.ok(true, "fire_audit_state_changed", "fire_audit_transition")
end

function FireAuditState:begin_episode(snapshot)
    local audit = self.root.fire_audit
    if audit.active_episode ~= nil then
        return Result.err(
            "fire_episode_already_active",
            audit.active_episode.id,
            "fire_episode_begin"
        )
    end
    audit.episode_sequence = audit.episode_sequence + 1
    local episode = {
        actor_generation = snapshot.actor_generation,
        false_stop_samples = 0,
        first_shot_clock = nil,
        first_shot_event_id = nil,
        id = audit.episode_sequence,
        last_shot_clock = nil,
        last_shot_event_id = nil,
        release_entries = 0,
        shooter_address = snapshot.shooter_address,
        shot_counts = {},
        stop_reason = nil,
        target_address = snapshot.target_address,
        target_epoch = snapshot.target_epoch,
        target_presence_epoch = snapshot.target_presence_epoch,
        trigger_entries = snapshot.trigger_entries or 0,
        weapon_action_id = snapshot.weapon_action_id,
        weapon_address = snapshot.weapon_address,
    }
    audit.active_episode = episode
    return Result.ok(episode, "fire_episode_started", "fire_episode_begin")
end

function FireAuditState:record_trigger()
    local audit = self.root.fire_audit
    audit.matching_trigger_entries = audit.matching_trigger_entries + 1
    if audit.active_episode ~= nil then
        audit.active_episode.trigger_entries =
            audit.active_episode.trigger_entries + 1
    end
end

function FireAuditState:record_release()
    local audit = self.root.fire_audit
    audit.matching_release_entries = audit.matching_release_entries + 1
    if audit.active_episode ~= nil then
        audit.active_episode.release_entries =
            audit.active_episode.release_entries + 1
    end
end

function FireAuditState:record_shot(route, event_id, clock_value)
    local audit = self.root.fire_audit
    local episode = audit.active_episode
    if episode == nil then
        return Result.err("fire_episode_missing", route, "record_shot")
    end
    episode.shot_counts[route] = (episode.shot_counts[route] or 0) + 1
    if episode.first_shot_event_id == nil then
        episode.first_shot_event_id = event_id
        episode.first_shot_clock = clock_value
    end
    episode.last_shot_event_id = event_id
    episode.last_shot_clock = clock_value
    return Result.ok(true, "shot_recorded", "record_shot")
end

function FireAuditState:request_stop(reason)
    local episode = self.root.fire_audit.active_episode
    if episode == nil then
        return Result.err("fire_episode_missing", reason, "request_fire_stop")
    end
    episode.stop_reason = reason
    episode.false_stop_samples = 0
    return self:transition(S.VERIFYING_NATIVE_STOP, reason)
end

function FireAuditState:boundary(reason, ownership_result, fields)
    local audit = self.root.fire_audit
    audit.boundary_reason = reason
    if ownership_result ~= nil then
        audit.ownership_result = ownership_result
    end
    local transitioned = self:transition(S.BOUNDARY, reason, fields)
    if not transitioned.ok and transitioned.code ~= "state_unchanged" then
        return transitioned
    end
    self.logger:emit("ERROR", "trigger_audit_boundary", {
        boundary = reason,
        fire_episode_id = audit.active_episode
            and audit.active_episode.id or "none",
        ownership_result = audit.ownership_result,
    })
    return Result.ok(false, "trigger_audit_boundary", "fire_audit_boundary")
end

function FireAuditState:complete_episode(route, observed_shots)
    local audit = self.root.fire_audit
    local episode = audit.active_episode
    if episode == nil then
        return Result.err("fire_episode_missing", route, "complete_fire_episode")
    end
    audit.completed_episodes = audit.completed_episodes + 1
    audit.observed_shots = audit.observed_shots + observed_shots
    if episode.stop_reason == FireAuditState.STOP_REASONS.TARGET_DEAD then
        audit.target_dead_stop_episodes = audit.target_dead_stop_episodes + 1
    elseif episode.stop_reason == FireAuditState.STOP_REASONS.ZOE_RECALLED then
        audit.recall_stop_episodes = audit.recall_stop_episodes + 1
    end
    audit.ownership_result =
        FireAuditState.OWNERSHIP.NATIVE_AI_TRIGGER_OWNER_CONFIRMED
    local transitioned = self:transition(
        S.AUDIT_COMPLETE,
        "exact_native_stop_verified"
    )
    if not transitioned.ok then
        return transitioned
    end
    return Result.ok(episode, "fire_episode_completed", "complete_fire_episode")
end

function FireAuditState:dormant(reason)
    local audit = self.root.fire_audit
    if audit.state ~= S.DORMANT then
        local transitioned = self:transition(S.DORMANT, reason or "dormant")
        if not transitioned.ok then
            return transitioned
        end
    end
    audit.active_episode = nil
    return Result.ok(true, "fire_audit_dormant", "fire_audit_dormant")
end

return FireAuditState
