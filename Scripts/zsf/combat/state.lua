local Result = require("zsf.result")

local CombatState = {}
CombatState.__index = CombatState

CombatState.STATES = {
    DORMANT = "DORMANT",
    READY = "READY",
    ACQUIRE_TARGET = "ACQUIRE_TARGET",
    MOVE_OR_AIM = "MOVE_OR_AIM",
    RECOVER = "RECOVER",
}

local ALLOWED = {
    DORMANT = { READY = true },
    READY = { ACQUIRE_TARGET = true, DORMANT = true, RECOVER = true },
    ACQUIRE_TARGET = { DORMANT = true, MOVE_OR_AIM = true, RECOVER = true },
    MOVE_OR_AIM = { ACQUIRE_TARGET = true, DORMANT = true, RECOVER = true },
    RECOVER = { ACQUIRE_TARGET = true, DORMANT = true },
}

local function no_value(value)
    if value == nil then
        return "none"
    end
    return value
end

function CombatState.new(root, logger)
    local state = setmetatable({
        root = root,
        logger = logger,
    }, CombatState)
    root.combat = {
        state = CombatState.STATES.DORMANT,
        selected_target_address = nil,
        selected_target_object = nil,
        selected_target_presence_epoch = nil,
        selected_target_route = nil,
        selected_target_source = nil,
        target_verdict = "UNKNOWN",
        verdict_reason = "NOT_OBSERVED",
        target_epoch = 0,
        target_action_id = nil,
        target_actor_generation = nil,
        target_deployment_serial = nil,
        gameplay_mutation_count = 0,
        target_runtime_generation = nil,
        observer_scan_count = 0,
        native_target_events_merged = 0,
        native_target_events_validated = 0,
        last_cleared_reason = nil,
        last_cleared_target_address = nil,
        last_cleared_target_epoch = nil,
    }
    return state
end

function CombatState:transition(next_state, reason, fields)
    local current = self.root.combat.state
    if current == next_state then
        return Result.ok(false, "state_unchanged", "combat_transition")
    end
    if ALLOWED[current] == nil or ALLOWED[current][next_state] ~= true then
        return Result.err(
            "illegal_combat_transition",
            tostring(current) .. "->" .. tostring(next_state),
            "combat_transition",
            { from = current, to = next_state }
        )
    end

    self.root.combat.state = next_state
    local details = fields or {}
    details.control_enabled = false
    details.from = current
    details.gameplay_mutation_count = self.root.combat.gameplay_mutation_count
    details.reason = reason or "unspecified"
    details.selected_target_address = no_value(
        self.root.combat.selected_target_address
    )
    details.target_epoch = self.root.combat.target_epoch
    details.to = next_state
    self.logger:emit("INFO", "combat_state_transition", details)
    return Result.ok(true, "state_changed", "combat_transition")
end

function CombatState:record_verdict(verdict, reason)
    self.root.combat.target_verdict = verdict or "UNKNOWN"
    self.root.combat.verdict_reason = reason or "UNSPECIFIED"
end

function CombatState:select_target(candidate, action_id)
    if type(candidate) ~= "table"
        or candidate.verdict ~= "ALLOW"
        or candidate.target_address == nil
    then
        return Result.err(
            "target_not_allowed",
            "selection requires an ALLOW verdict and stable address",
            "combat_select_target"
        )
    end

    local address = tostring(candidate.target_address)
    local source = tostring(
        candidate.canonical_source or candidate.source or "unknown"
    )
    local route = tostring(
        candidate.canonical_route or candidate.route or "unknown"
    )
    local presence_epoch = candidate.candidate_presence_epoch
    if type(presence_epoch) ~= "number" then
        return Result.err(
            "candidate_presence_epoch_missing",
            "selection requires a candidate presence epoch",
            "combat_select_target"
        )
    end
    if self.root.combat.selected_target_address == address then
        return Result.ok(false, "target_unchanged", "combat_select_target")
    end

    if self.root.combat.selected_target_address ~= nil then
        return Result.err(
            "target_already_selected",
            "the current target must be cleared before replacement",
            "combat_select_target"
        )
    end
    self.root.combat.target_epoch = self.root.combat.target_epoch + 1
    self.root.combat.selected_target_address = address
    self.root.combat.selected_target_object = candidate.target
    self.root.combat.selected_target_presence_epoch = presence_epoch
    self.root.combat.selected_target_route = route
    self.root.combat.selected_target_source = source
    self.root.combat.target_action_id = action_id
    self.root.combat.target_actor_generation = self.root.actor_generation
    self.root.combat.target_deployment_serial = self.root.deployment_serial
    self.root.combat.target_runtime_generation = self.root.runtime_generation
    self.root.combat.last_cleared_reason = nil
    self.root.combat.last_cleared_target_address = nil
    self.root.combat.last_cleared_target_epoch = nil
    self.logger:emit("INFO", "target_selected", {
        candidate_presence_epoch = presence_epoch,
        canonical_route = route,
        canonical_source = source,
        control_enabled = false,
        route = route,
        source = source,
        target_action_id = no_value(action_id),
        target_actor_generation = self.root.combat.target_actor_generation,
        target_address = address,
        target_deployment_serial =
            self.root.combat.target_deployment_serial,
        target_epoch = self.root.combat.target_epoch,
        target_runtime_generation = self.root.combat.target_runtime_generation,
    })
    if type(self.root.on_voice_target_changed) == "function" then
        local voice = self.root:on_voice_target_changed(
            address,
            nil,
            "combat_target_selected"
        )
        if not voice.ok then
            self.logger:result(
                "WARN",
                "voice_target_selected_failed",
                voice
            )
        end
    end
    return Result.ok(true, "target_selected", "combat_select_target")
end

function CombatState:clear_target(reason)
    local prior_address = self.root.combat.selected_target_address
    if prior_address == nil then
        return Result.ok(false, "target_already_clear", "combat_clear_target")
    end

    local prior_source = self.root.combat.selected_target_source
    local prior_route = self.root.combat.selected_target_route
    local prior_presence_epoch =
        self.root.combat.selected_target_presence_epoch
    local prior_target_epoch = self.root.combat.target_epoch
    self.root.combat.last_cleared_reason = reason or "unspecified"
    self.root.combat.last_cleared_target_address = prior_address
    self.root.combat.last_cleared_target_epoch = prior_target_epoch
    self.root.combat.selected_target_address = nil
    self.root.combat.selected_target_object = nil
    self.root.combat.selected_target_presence_epoch = nil
    self.root.combat.selected_target_route = nil
    self.root.combat.selected_target_source = nil
    self.root.combat.target_action_id = nil
    self.root.combat.target_actor_generation = nil
    self.root.combat.target_deployment_serial = nil
    self.root.combat.target_runtime_generation = nil
    self.logger:emit("INFO", "target_cleared", {
        candidate_presence_epoch = no_value(prior_presence_epoch),
        prior_route = no_value(prior_route),
        prior_source = no_value(prior_source),
        prior_target_address = prior_address,
        reason = reason or "unspecified",
        target_epoch = prior_target_epoch,
    })
    if type(self.root.on_voice_target_changed) == "function" then
        local voice = self.root:on_voice_target_changed(
            nil,
            prior_address,
            "combat_target_cleared"
        )
        if not voice.ok then
            self.logger:result(
                "WARN",
                "voice_target_cleared_failed",
                voice
            )
        end
    end
    -- 표적 해제 = 전투 종료 순간. 홀스터 뒤에도 슈터 트리거가 걸린
    -- 채 남으면 맨손 사격(주먹 꼬리)이 이어지므로, 살보 서비스의
    -- 고아 트리거 청소를 이벤트 구동으로 예약한다(0ms/1200ms 일회쌍).
    local salvo = self.root.missile_salvo_service
    if type(salvo) == "table"
        and type(salvo.schedule_orphan_trigger_sweep) == "function"
    then
        salvo:schedule_orphan_trigger_sweep(reason or "target_cleared")
    end
    return Result.ok(true, "target_cleared", "combat_clear_target")
end

function CombatState:dormant(reason)
    local cleared = self:clear_target(reason or "dormant")
    local transitioned = self:transition(
        CombatState.STATES.DORMANT,
        reason or "dormant"
    )
    if transitioned.code == "state_unchanged" then
        transitioned = Result.ok(false, "already_dormant", "combat_transition")
    end
    return Result.combine("combat_dormant", { cleared, transitioned })
end

return CombatState
