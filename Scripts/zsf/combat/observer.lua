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
        tostring(#(payload.candidates or {})),
        canonical_route_matrix(payload.route_observations),
    }, "|")
end

function CombatObserver.new(root, ue, logger)
    return setmetatable({
        root = root,
        logger = logger,
        candidates = Candidates.new(ue),
        safety = Safety.new(ue),
        state = CombatState.new(root, logger),
        candidate_cache = {},
        presence_by_address = {},
        route_cache = {},
        verdict_cache = {},
        next_presence_epoch = 0,
        last_boundary_probe_signature = nil,
        last_failure = nil,
        started = false,
    }, CombatObserver)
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

function CombatObserver:observe(context, callback_token)
    self.root.combat.observer_scan_count =
        self.root.combat.observer_scan_count + 1

    if self.root.zoe.state ~= "PARTY_ZOE_DEPLOYED"
        or self.root.zoe.deployment_baseline_committed ~= true
        or self.root.zoe.deployment_active ~= true
    then
        self.state:record_verdict("UNKNOWN", "ZOE_NOT_DEPLOYED")
        self.state:dormant("zoe_not_deployed")
        self:reset_observation_caches(false)
        self.last_failure = nil
        return Result.ok(false, "zoe_not_deployed", "combat_observe")
    end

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
    for _, record in ipairs(payload.route_observations or {}) do
        self:emit_route(record)
    end
    local current = self:update_presence(payload.candidates)

    local boundary_signature = boundary_probe_signature(self.root, payload)
    if #payload.candidates == 0 then
        if self.last_boundary_probe_signature ~= boundary_signature then
            self.logger:emit("INFO", "native_candidate_boundary_probe", {
                candidate_count = 0,
                route_count = #(payload.route_observations or {}),
                route_matrix = payload.route_matrix or "unavailable",
            })
        end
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
            self.state:clear_target("NATIVE_TARGET_DISAPPEARED")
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
                self.state:clear_target(clear_reason)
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

function CombatObserver:clear(reason)
    -- A manual runtime reset reuses this observer instance. Keep the
    -- per-runtime epoch monotonic so an address cannot reuse an earlier
    -- presence identity after reset; a brand-new runtime gets a new observer.
    self:reset_observation_caches(false)
    self.last_boundary_probe_signature = nil
    self.last_failure = nil
    self.started = false
    return self.state:dormant(reason or "clear")
end

return CombatObserver
