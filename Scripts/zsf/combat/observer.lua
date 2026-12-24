local Candidates = require("zsf.combat.candidates")
local CombatState = require("zsf.combat.state")
local Result = require("zsf.result")
local Safety = require("zsf.combat.safety")

local CombatObserver = {}
CombatObserver.__index = CombatObserver

local function field(value)
    if value == nil then
        return "unknown"
    end
    return value
end

local function presence_key(address, epoch)
    return tostring(address) .. "|" .. tostring(epoch)
end

local function route_signature(record)
    return table.concat({
        tostring(record.status),
        tostring(record.target_address or "none"),
        tostring(record.target_class or "unavailable"),
        tostring(record.error_code or "none"),
    }, ":")
end

local function sorted_keys(map)
    local keys = {}
    for key in pairs(map) do
        keys[#keys + 1] = key
    end
    table.sort(keys)
    return keys
end

local function canonical_route_matrix(route_observations)
    local entries = {}
    for _, record in ipairs(route_observations or {}) do
        local route_name = record.channel
            or (tostring(record.source) .. "|" .. tostring(record.route))
        local exact_path = record.exact_ufunction_path
            or record.ufunction_path
            or "none"
        local support_state = record.supported
        if support_state == nil then
            support_state = record.status ~= Candidates.ROUTE_STATUSES.DISPATCH_ERROR
        end
        entries[#entries + 1] = table.concat({
            tostring(route_name),
            tostring(exact_path),
            support_state and "supported" or "unsupported",
            record.countable == true and "countable" or "non_countable",
            tostring(record.status or "unknown"),
            tostring(record.error_code or "none"),
        }, ":")
    end
    table.sort(entries)
    return table.concat(entries, ",")
end

local function boundary_probe_signature(root, payload)
    return table.concat({
        tostring(root.runtime_generation),
        tostring(root.deployment_serial),
        tostring(#(payload.candidates or {})),
        canonical_route_matrix(payload.route_observations),
    }, "|")
end

function CombatObserver.new(root, ue, logger)
    local describe_targets = type(logger) ~= "table"
        or type(logger.is_enabled) ~= "function"
        or logger:is_enabled("INFO")
    return setmetatable({
        root = root,
        logger = logger,
        candidates = Candidates.new(ue, describe_targets),
        describe_targets = describe_targets,
        safety = Safety.new(ue),
        state = CombatState.new(root, logger),
        candidate_cache = {},
        presence_by_address = {},
        route_cache = {},
        verdict_cache = {},
        next_presence_epoch = 0,
        last_boundary_probe_signature = nil,
        last_context = nil,
        last_failure = nil,
        native_candidate = nil,
        started = false,
    }, CombatObserver)
end

function CombatObserver:clear_native_candidate(reason)
    local cached = self.native_candidate
    self.native_candidate = nil
    if cached ~= nil
        and self.root.combat.selected_target_address
            == tostring(cached.target_address)
    then
        self.state:clear_target(reason or "native_target_evidence_lost")
        if self.root.combat.state == CombatState.STATES.MOVE_OR_AIM then
            self.state:transition(
                CombatState.STATES.ACQUIRE_TARGET,
                reason or "native_target_evidence_lost"
            )
        end
    end
end

function CombatObserver:merge_native_candidate(payload)
    local cached = self.native_candidate
    if cached == nil then
        return
    end
    if cached.runtime_generation ~= self.root.runtime_generation
        or cached.actor_generation ~= self.root.actor_generation
        or cached.deployment_serial ~= self.root.deployment_serial
        or tostring(payload.zoe_address)
            ~= tostring(cached.zoe_address)
    then
        self:clear_native_candidate("native_target_generation_changed")
        return
    end

    local target, address = self.candidates:resolve_target(cached.target)
    if target == nil or tostring(address) ~= tostring(cached.target_address) then
        self:clear_native_candidate("native_target_reference_changed")
        return
    end
    cached.target = target
    local replaced = false
    for index, candidate in ipairs(payload.candidates) do
        if tostring(candidate.target_address) == tostring(address) then
            local sources = {}
            for _, source in ipairs(candidate.all_sources or {}) do
                sources[#sources + 1] = source
            end
            local hook_source = "zoe_native_action/" .. tostring(cached.route)
            local found = false
            for _, source in ipairs(sources) do
                if source == hook_source then
                    found = true
                end
            end
            if not found then
                sources[#sources + 1] = hook_source
            end
            cached.all_sources = sources
            payload.candidates[index] = cached
            replaced = true
            break
        end
    end
    if not replaced then
        payload.candidates[#payload.candidates + 1] = cached
    end
end

function CombatObserver:validate_cached_native_target(context)
    local cached = self.native_candidate
    if cached == nil then
        return Result.ok(false, "native_target_cache_empty",
            "validate_cached_native_target")
    end
    if cached.runtime_generation ~= self.root.runtime_generation
        or cached.actor_generation ~= self.root.actor_generation
        or cached.deployment_serial ~= self.root.deployment_serial
    then
        self:clear_native_candidate("native_target_generation_changed")
        return Result.ok(false, "native_target_generation_changed",
            "validate_cached_native_target")
    end

    local target, address = self.candidates:resolve_target(cached.target)
    if target == nil or tostring(address) ~= tostring(cached.target_address) then
        self:clear_native_candidate("native_target_reference_changed")
        return Result.ok(false, "native_target_reference_changed",
            "validate_cached_native_target")
    end
    if type(context) ~= "table"
        or context.trainer == nil
        or context.zoe_actor == nil
    then
        self:clear_native_candidate("native_target_identity_unavailable")
        return Result.ok(false, "native_target_identity_unavailable",
            "validate_cached_native_target")
    end
    local trainer_address = self.candidates.ue:address(context.trainer)
    local zoe_address = self.candidates.ue:address(context.zoe_actor)
    if not trainer_address.ok or not zoe_address.ok then
        self:clear_native_candidate("native_target_identity_unavailable")
        return Result.ok(false, "native_target_identity_unavailable",
            "validate_cached_native_target")
    end

    cached.target = target
    local evaluated = self:evaluate_candidate(cached, {
        active_party_pal_address = context.active_party_pal_address,
        trainer = context.trainer,
        trainer_address = tostring(trainer_address.value),
        zoe_address = tostring(zoe_address.value),
    })
    if evaluated.verdict ~= Safety.VERDICTS.ALLOW then
        self.state:record_verdict(evaluated.verdict, evaluated.reason)
        self:clear_native_candidate(evaluated.reason)
        return Result.ok(false, "native_target_no_longer_allowed",
            "validate_cached_native_target")
    end
    cached.verdict = evaluated.verdict
    cached.reason = evaluated.reason
    return Result.ok(true, "native_target_still_allowed",
        "validate_cached_native_target")
end

function CombatObserver:accept_native_target(value, route, context)
    if self.started ~= true
    then
        return Result.err(
            "native_target_observer_not_ready",
            "combat observer is not started",
            "accept_native_target"
        )
    end
    local identity_context = type(context) == "table"
        and context or self.last_context
    if type(identity_context) ~= "table"
        or identity_context.trainer == nil
        or identity_context.zoe_actor == nil
    then
        self:clear_native_candidate("native_target_identity_unavailable")
        return Result.err(
            "native_target_identity_unavailable",
            "trainer or deployed Zoe is unavailable",
            "accept_native_target"
        )
    end

    local target, address, error_code = self.candidates:resolve_target(value)
    if target == nil then
        self:clear_native_candidate("native_target_unavailable")
        return Result.err(
            "native_target_unstable",
            error_code or "native target is not a stable UObject",
            "accept_native_target"
        )
    end
    local trainer_address = self.candidates.ue:address(identity_context.trainer)
    local zoe_address = self.candidates.ue:address(identity_context.zoe_actor)
    if not trainer_address.ok or not zoe_address.ok then
        self:clear_native_candidate("native_target_identity_unavailable")
        return Result.err(
            "native_target_identity_unavailable",
            "trainer or Zoe address is unavailable",
            "accept_native_target"
        )
    end
    local target_address = tostring(address)
    local cached = self.native_candidate
    if cached ~= nil
        and cached.runtime_generation == self.root.runtime_generation
        and cached.actor_generation == self.root.actor_generation
        and cached.deployment_serial == self.root.deployment_serial
        and tostring(cached.zoe_address) == tostring(zoe_address.value)
        and tostring(cached.target_address) == target_address
        and tostring(self.root.combat.selected_target_address)
            == target_address
    then
        self.root.combat.native_target_events_merged =
            self.root.combat.native_target_events_merged + 1
        return Result.ok({
            accepted = true,
            action_id = self.root.combat.target_action_id,
            changed = false,
            target_address = target_address,
            target_epoch = self.root.combat.target_epoch,
        }, "native_target_event_merged", "accept_native_target")
    end
    local target_class = self.describe_targets
        and self.candidates.ue:describe_object(target).class
        or "unavailable"
    local candidate = {
        actor_generation = self.root.actor_generation,
        all_sources = {
            "zoe_native_action/" .. tostring(route),
        },
        canonical_route = tostring(route),
        canonical_source = "zoe_native_action",
        deployment_serial = self.root.deployment_serial,
        route = tostring(route),
        runtime_generation = self.root.runtime_generation,
        source = "zoe_native_action",
        target = target,
        target_address = tostring(address),
        target_class = target_class,
        zoe_address = tostring(zoe_address.value),
    }
    self.native_candidate = candidate
    local payload = {
        active_party_pal_address = identity_context.active_party_pal_address,
        candidates = { candidate },
        trainer = identity_context.trainer,
        trainer_address = tostring(trainer_address.value),
        zoe_address = tostring(zoe_address.value),
    }
    local current = self:update_presence(payload.candidates)
    candidate = current[tostring(address)] or candidate
    self.native_candidate = candidate

    local evaluated = self:evaluate_candidate(candidate, payload)
    if evaluated.verdict ~= Safety.VERDICTS.ALLOW then
        self:clear_native_candidate(evaluated.reason)
        return Result.ok({
            accepted = false,
            reason = evaluated.reason,
            verdict = evaluated.verdict,
        }, "native_target_not_allowed", "accept_native_target")
    end
    candidate.verdict = evaluated.verdict
    candidate.reason = evaluated.reason

    -- On recall the observer loop deliberately stops.  A later deploy and
    -- AttackForEnemy can therefore arrive in the same frame, before the
    -- scheduled observer tick has advanced DORMANT -> READY -> ACQUIRE_TARGET.
    -- Wake from the native event itself so the first valid target is retained
    -- and the existing missile reservation path can run immediately.
    if self.root.combat.state == CombatState.STATES.DORMANT then
        local ready = self.state:transition(
            CombatState.STATES.READY,
            "native_target_deployed"
        )
        if not ready.ok then
            self:clear_native_candidate("native_target_wake_failed")
            return ready
        end
    end
    if self.root.combat.state == CombatState.STATES.READY then
        local acquire = self.state:transition(
            CombatState.STATES.ACQUIRE_TARGET,
            "native_target_ready"
        )
        if not acquire.ok then
            self:clear_native_candidate("native_target_wake_failed")
            return acquire
        end
    end

    local selected_address = self.root.combat.selected_target_address
    if selected_address ~= nil
        and tostring(selected_address) ~= tostring(address)
    then
        self.state:clear_target("native_target_replaced")
    end
    self.state:record_verdict(evaluated.verdict, evaluated.reason)
    local action_id = self.root:next_action_id()
    local selected = self.state:select_target(candidate, action_id)
    if not selected.ok then
        self:clear_native_candidate("native_target_selection_failed")
        return selected
    end
    if selected.code == "target_unchanged" then
        action_id = self.root.combat.target_action_id or action_id
    end
    if self.root.combat.state ~= CombatState.STATES.MOVE_OR_AIM then
        local moved = self.state:transition(
            CombatState.STATES.MOVE_OR_AIM,
            "native_target_hook_validated",
            {
                candidate_presence_epoch =
                    candidate.candidate_presence_epoch,
                target_address = candidate.target_address,
            }
        )
        if not moved.ok then
            self:clear_native_candidate("native_target_transition_failed")
            return moved
        end
    end
    self.logger:emit("INFO", "native_target_hook_validated", {
        candidate_presence_epoch = candidate.candidate_presence_epoch,
        route = candidate.canonical_route,
        target_address = candidate.target_address,
        target_class = candidate.target_class,
        verdict = evaluated.verdict,
    })
    self.root.combat.native_target_events_validated =
        self.root.combat.native_target_events_validated + 1
    return Result.ok({
        accepted = true,
        action_id = action_id,
        changed = true,
        target_address = candidate.target_address,
        target_epoch = self.root.combat.target_epoch,
    }, "native_target_accepted", "accept_native_target")
end

function CombatObserver:start()
    if self.started == true then
        return Result.ok(false, "already_started", "combat_observer_start")
    end
    self.started = true
    self.logger:emit("INFO", "combat_observer_started", {
        combat_control_enabled = false,
        combat_observation_enabled = true,
        weapon_control_enabled = false,
    })
    return Result.ok(true, "combat_observer_started", "combat_observer_start")
end

function CombatObserver:validate_callback_token(token)
    return self.root:validate_token(token)
end

function CombatObserver:emit_route(record)
    local key = tostring(record.source) .. "|" .. tostring(record.route)
    local signature = route_signature(record)
    if self.route_cache[key] == signature then
        return
    end
    self.route_cache[key] = signature

    local level = "DEBUG"
    if record.status == Candidates.ROUTE_STATUSES.DISPATCH_ERROR then
        level = "WARN"
    end
    self.logger:emit(level, "target_route_observed", {
        error_code = record.error_code or "none",
        route = record.route,
        source = record.source,
        status = record.status,
        target_address = record.target_address or "none",
        target_class = record.target_class or "unavailable",
        value_lua_type = record.value_lua_type or "nil",
    })
end

function CombatObserver:emit_candidate(candidate)
    local key = presence_key(
        candidate.target_address,
        candidate.candidate_presence_epoch
    )
    local all_sources = table.concat(candidate.all_sources or {}, ",")
    local signature = table.concat({
        tostring(candidate.canonical_source),
        tostring(candidate.canonical_route),
        tostring(candidate.target_class),
        all_sources,
    }, ":")
    if self.candidate_cache[key] == signature then
        return
    end
    self.candidate_cache[key] = signature
    self.logger:emit("INFO", "target_candidate_observed", {
        all_sources = all_sources,
        candidate_presence_epoch = candidate.candidate_presence_epoch,
        canonical_route = candidate.canonical_route,
        canonical_source = candidate.canonical_source,
        route = candidate.canonical_route,
        source = candidate.canonical_source,
        target_address = candidate.target_address,
        target_class = candidate.target_class,
    })
end

function CombatObserver:emit_verdict(candidate, evaluated)
    local evidence = evaluated.evidence or {}
    local key = presence_key(
        candidate.target_address,
        candidate.candidate_presence_epoch
    )
    local signature = table.concat({
        tostring(evaluated.verdict),
        tostring(evaluated.reason),
        tostring(field(evidence.active)),
        tostring(field(evidence.dead)),
        tostring(field(evidence.friend)),
        tostring(field(evidence.enemy)),
        tostring(candidate.canonical_source),
        tostring(candidate.canonical_route),
    }, ":")
    if self.verdict_cache[key] == signature then
        return
    end
    self.verdict_cache[key] = signature
    self.logger:emit("INFO", "target_verdict", {
        active = field(evidence.active),
        candidate_presence_epoch = candidate.candidate_presence_epoch,
        canonical_route = candidate.canonical_route,
        canonical_source = candidate.canonical_source,
        dead = field(evidence.dead),
        enemy = field(evidence.enemy),
        friend = field(evidence.friend),
        reason = evaluated.reason,
        route = candidate.canonical_route,
        source = candidate.canonical_source,
        target_address = evaluated.target_address,
        verdict = evaluated.verdict,
    })
end

function CombatObserver:reset_observation_caches(reset_epoch)
    self.candidate_cache = {}
    self.presence_by_address = {}
    self.route_cache = {}
    self.verdict_cache = {}
    if reset_epoch == true then
        self.next_presence_epoch = 0
    end
end

function CombatObserver:update_presence(candidates)
    local current = {}
    for _, candidate in ipairs(candidates) do
        local address = tostring(candidate.target_address)
        local presence = self.presence_by_address[address]
        if presence == nil then
            self.next_presence_epoch = self.next_presence_epoch + 1
            presence = { epoch = self.next_presence_epoch }
            self.presence_by_address[address] = presence
        end
        candidate.candidate_presence_epoch = presence.epoch
        current[address] = candidate
        self:emit_candidate(candidate)
    end

    for _, address in ipairs(sorted_keys(self.presence_by_address)) do
        if current[address] == nil then
            local presence = self.presence_by_address[address]
            local key = presence_key(address, presence.epoch)
            self.logger:emit("INFO", "target_candidate_lost", {
                candidate_presence_epoch = presence.epoch,
                reason = "no_current_native_evidence",
                target_address = address,
            })
            self.presence_by_address[address] = nil
            self.candidate_cache[key] = nil
            self.verdict_cache[key] = nil
        end
    end
    return current
end

function CombatObserver:evaluate_candidate(candidate, payload)
    local evaluated_result = self.safety:evaluate(candidate, payload)
    local evaluated = evaluated_result.ok and evaluated_result.value or {
        evidence = {},
        reason = "SAFETY_EVALUATION_FAILED",
        target_address = candidate.target_address,
        verdict = Safety.VERDICTS.UNKNOWN,
    }
    self:emit_verdict(candidate, evaluated)
    return evaluated
end

-- P1A/P1B compatibility keeps the closed, read-only polling contract available
-- only when the P2 weapon director is disabled. Production P2 uses the native
-- target-event path in observe(), so this collector never adds target-acquisition
-- work to the live rocket sequence.
function CombatObserver:observe_legacy(context, callback_token)
    local collected = self.candidates:collect(context)
    if not collected.ok then
        local signature = table.concat({
            tostring(collected.code),
            tostring(collected.operation),
            tostring(collected.message),
        }, ":")
        if self.last_failure ~= signature then
            self.last_failure = signature
            self.logger:result("ERROR", "combat_observation_failed", collected)
        end
        self.state:record_verdict("UNKNOWN", collected.code)
        self.state:clear_target("structural_observation_failure")
        self:reset_observation_caches(false)
        local recovered = self.state:transition(
            CombatState.STATES.RECOVER,
            "structural_observation_failure"
        )
        if recovered.code == "state_unchanged" then
            return Result.ok(false, "recovering", "combat_observe")
        end
        return recovered
    end
    self.last_failure = nil
    if self.root.combat.state == CombatState.STATES.RECOVER then
        local acquire = self.state:transition(
            CombatState.STATES.ACQUIRE_TARGET,
            "clean_observation"
        )
        if not acquire.ok then
            return acquire
        end
    end

    local payload = collected.value
    self:merge_native_candidate(payload)
    for _, record in ipairs(payload.route_observations or {}) do
        self:emit_route(record)
    end
    local current = self:update_presence(payload.candidates)

    local boundary_signature = boundary_probe_signature(self.root, payload)
    if #payload.candidates == 0
        and self.last_boundary_probe_signature ~= boundary_signature
    then
        self.logger:emit("INFO", "native_candidate_boundary_probe", {
            candidate_count = 0,
            route_count = #(payload.route_observations or {}),
            route_matrix = payload.route_matrix or "unavailable",
        })
    end
    self.last_boundary_probe_signature = boundary_signature

    local evaluation_order = {}
    local selected_address = self.root.combat.selected_target_address
    if selected_address ~= nil and current[selected_address] ~= nil then
        evaluation_order[#evaluation_order + 1] = current[selected_address]
    end
    for _, candidate in ipairs(payload.candidates) do
        if selected_address == nil
            or tostring(candidate.target_address) ~= tostring(selected_address)
        then
            evaluation_order[#evaluation_order + 1] = candidate
        end
    end

    local evaluations = {}
    local first_evaluated = nil
    for _, candidate in ipairs(evaluation_order) do
        local evaluated = self:evaluate_candidate(candidate, payload)
        evaluations[tostring(candidate.target_address)] = evaluated
        if first_evaluated == nil then
            first_evaluated = evaluated
        end
    end

    local retained = false
    if selected_address ~= nil then
        local selected_candidate = current[tostring(selected_address)]
        if selected_candidate == nil then
            if self.native_candidate ~= nil
                and tostring(self.native_candidate.target_address)
                    == tostring(selected_address)
            then
                self:clear_native_candidate("NATIVE_TARGET_DISAPPEARED")
            else
                self.state:clear_target("NATIVE_TARGET_DISAPPEARED")
            end
        else
            local selected_verdict = evaluations[tostring(selected_address)]
            if selected_verdict ~= nil
                and selected_verdict.verdict == Safety.VERDICTS.ALLOW
            then
                self.state:record_verdict(
                    selected_verdict.verdict,
                    selected_verdict.reason
                )
                retained = true
            else
                local clear_reason = selected_verdict
                    and selected_verdict.reason
                    or "SAFETY_EVALUATION_FAILED"
                self.state:record_verdict(
                    selected_verdict and selected_verdict.verdict
                        or Safety.VERDICTS.UNKNOWN,
                    clear_reason
                )
                if self.native_candidate ~= nil
                    and tostring(self.native_candidate.target_address)
                        == tostring(selected_address)
                then
                    self:clear_native_candidate(clear_reason)
                else
                    self.state:clear_target(clear_reason)
                end
            end
        end
    end

    if retained then
        return Result.ok(false, "target_stable", "combat_observe")
    end

    local allowed = nil
    for _, candidate in ipairs(payload.candidates) do
        local evaluated = evaluations[tostring(candidate.target_address)]
        if evaluated ~= nil
            and evaluated.verdict == Safety.VERDICTS.ALLOW
        then
            candidate.verdict = evaluated.verdict
            candidate.reason = evaluated.reason
            allowed = candidate
            break
        end
    end

    if allowed == nil then
        if #payload.candidates == 0 then
            self.state:record_verdict("UNKNOWN", "NO_CURRENT_CANDIDATE")
        elseif first_evaluated ~= nil then
            self.state:record_verdict(
                first_evaluated.verdict,
                first_evaluated.reason
            )
        end
        local transition_reason = #payload.candidates == 0
            and "NATIVE_TARGET_DISAPPEARED"
            or (first_evaluated and first_evaluated.reason
                or "NO_ALLOWED_TARGET")
        if self.root.combat.state == CombatState.STATES.MOVE_OR_AIM then
            return self.state:transition(
                CombatState.STATES.ACQUIRE_TARGET,
                transition_reason
            )
        end
        return Result.ok(false, "no_allowed_target", "combat_observe")
    end

    self.state:record_verdict(allowed.verdict, allowed.reason)
    local action_id = type(callback_token) == "table"
        and callback_token.action_id or nil
    local selected = self.state:select_target(allowed, action_id)
    if not selected.ok then
        self.state:clear_target("selection_failed")
        return self.state:transition(
            CombatState.STATES.RECOVER,
            "selection_failed"
        )
    end
    if self.root.combat.state ~= CombatState.STATES.MOVE_OR_AIM then
        return self.state:transition(
            CombatState.STATES.MOVE_OR_AIM,
            "validated_target_observed",
            {
                candidate_presence_epoch =
                    allowed.candidate_presence_epoch,
                target_address = allowed.target_address,
            }
        )
    end
    return Result.ok(false, "target_selected_in_active_state", "combat_observe")
end

function CombatObserver:observe(context, callback_token)
    self.root.combat.observer_scan_count =
        self.root.combat.observer_scan_count + 1

    if self.root.zoe.state ~= "PARTY_ZOE_DEPLOYED"
        or self.root.zoe.deployment_baseline_committed ~= true
        or self.root.zoe.deployment_active ~= true
    then
        self.last_context = nil
        self.state:record_verdict("UNKNOWN", "ZOE_NOT_DEPLOYED")
        self.state:dormant("zoe_not_deployed")
        self:reset_observation_caches(false)
        self.last_failure = nil
        return Result.ok(false, "zoe_not_deployed", "combat_observe")
    end
    self.last_context = context
    if self.root.combat.state == CombatState.STATES.DORMANT then
        local ready = self.state:transition(
            CombatState.STATES.READY,
            "zoe_deployed"
        )
        if not ready.ok then
            return ready
        end
        local acquire = self.state:transition(
            CombatState.STATES.ACQUIRE_TARGET,
            "observation_ready"
        )
        if not acquire.ok then
            return acquire
        end
    elseif self.root.combat.state == CombatState.STATES.READY then
        local acquire = self.state:transition(
            CombatState.STATES.ACQUIRE_TARGET,
            "observation_ready"
        )
        if not acquire.ok then
            return acquire
        end
    end
    if type(self.root.features) ~= "table"
        or self.root.features.missile_salvo_enabled ~= true
    then
        return self:observe_legacy(context, callback_token)
    end
    local salvo = self.root.missile_salvo
    if self.native_candidate ~= nil
        and (type(salvo) ~= "table" or salvo.action_id == nil)
    then
        local current = self:validate_cached_native_target(context)
        if not current.ok then
            return current
        end
    end
    self.last_failure = nil
    return Result.ok(
        false,
        self.native_candidate ~= nil
            and "native_target_event_active"
            or "waiting_for_native_target_event",
        "combat_observe"
    )
end

function CombatObserver:clear(reason)
    -- A manual runtime reset reuses this observer instance. Keep the
    -- per-runtime epoch monotonic so an address cannot reuse an earlier
    -- presence identity after reset; a brand-new runtime gets a new observer.
    self:reset_observation_caches(false)
    self.last_boundary_probe_signature = nil
    self.last_context = nil
    self.last_failure = nil
    self.native_candidate = nil
    self.started = false
    return self.state:dormant(reason or "clear")
end

return CombatObserver
