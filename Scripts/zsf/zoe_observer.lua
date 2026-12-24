local Result = require("zsf.result")
local Profiler = require("zsf.profiler")

local ZoeObserver = {}
ZoeObserver.__index = ZoeObserver

local function log_enabled(logger, level)
    return type(logger) == "table"
        and (type(logger.is_enabled) ~= "function"
            or logger:is_enabled(level))
end

local HOLDER_CLASS = "/Game/Pal/Blueprint/Component/OtomoHolder/"
    .. "BP_OtomoPalHolderComponent.BP_OtomoPalHolderComponent_C"
local ZOE_CHARACTER_ID = "GrassBoss"
local ACTOR_FLAG_DEPLOYMENT_ROUTE = "active_actor_flag"
local SPAWNED_ACTOR_DEPLOYMENT_ROUTE =
    "PalOtomoHolderComponentBase.TryGetSpawnedOtomo"
local SPAWNED_HANDLE_DEPLOYMENT_ROUTE =
    "PalOtomoHolderComponentBase.TryGetSpawnedOtomoHandle"
local LIFECYCLE_ROUTE = "PalOtomoHolderComponentBase.OnChangeOtomoActive"
local INITIAL_BASELINE_REQUIRED_SAMPLES = 2
local INITIAL_BASELINE_WARNING_SCANS = 10
local GAMEPLAY_STATICS_DEFAULT = "/Script/Engine.Default__GameplayStatics"

local function non_nil(value)
    return value ~= nil, "expected a value"
end

local function boolean(value)
    return type(value) == "boolean", "expected an exact boolean"
end

local function is_null_uobject_failure(result)
    if type(result) ~= "table" or result.ok == true then
        return false
    end
    local message = string.lower(tostring(result.message or ""))
    return message:find("uobject instance is nullptr", 1, true) ~= nil
end

function ZoeObserver.new(root, ue, logger)
    return setmetatable({
        root = root,
        ue = ue,
        logger = logger,
        handles = {},
        holder_class = nil,
        last_failures = {},
        last_deployment_evidence_signature = nil,
        cached_trainer = nil,
        controller_address = nil,
        controller_probe_emitted = false,
        controller_route_emitted = false,
        initial_baseline_committed = false,
        initial_baseline_warning_emitted = false,
        initial_baseline_wait_scans = 0,
        initial_candidate_active = nil,
        initial_candidate_count = 0,
        initial_candidate_identity = nil,
        consecutive_inconclusive_scans = 0,
        inconclusive_scan_count = 0,
        last_inconclusive_reason = nil,
        pending_scan_lifecycle = nil,
        scan_retry_pending = false,
        scan_count = 0,
        state = "WAITING_FOR_WORLD",
    }, ZoeObserver)
end

-- A failed reflection call is absence of evidence, not evidence of recall.
-- Preserve the committed scalar deployment verdict, but immediately revoke
-- access to every cached UObject.  A later complete sample must explicitly
-- authorize a newly assembled context before runtime may fan it out again.
function ZoeObserver:mark_scan_inconclusive(reason, fields)
    local zoe = self.root.zoe
    local first = self.scan_retry_pending ~= true
    self.scan_retry_pending = true
    self.inconclusive_scan_count =
        (self.inconclusive_scan_count or 0) + 1
    self.consecutive_inconclusive_scans =
        (self.consecutive_inconclusive_scans or 0) + 1
    self.last_inconclusive_reason = reason or "party_probe_inconclusive"
    zoe.probe_inconclusive_count = self.inconclusive_scan_count
    zoe.probe_inconclusive_streak = self.consecutive_inconclusive_scans
    zoe.probe_last_inconclusive_reason = self.last_inconclusive_reason
    zoe.probe_retry_pending = true
    if zoe.context_quarantined ~= true then
        zoe.context_quarantine_id =
            (tonumber(zoe.context_quarantine_id) or 0) + 1
        zoe.context_quarantine_count =
            (tonumber(zoe.context_quarantine_count) or 0) + 1
    end
    zoe.context_authorized = false
    zoe.context_quarantined = true
    zoe.context_quarantine_reason = self.last_inconclusive_reason
    zoe.context_quarantine_pending_reason = self.last_inconclusive_reason
    zoe.context_quarantine_actor_generation = nil
    self.root.observation_context = nil
    self.cached_trainer = nil
    self.holder_class = nil
    if first then
        local details = fields or {}
        details.reason = self.last_inconclusive_reason
        details.streak = self.consecutive_inconclusive_scans
        self.logger:emit("WARN", "zoe_party_probe_inconclusive", details)
    end
end

function ZoeObserver:set_context_authorization(authorized, reason)
    local zoe = self.root.zoe
    zoe.context_authorized = authorized == true
    zoe.context_quarantined = false
    zoe.context_quarantine_reason = reason
end

function ZoeObserver:queue_context_replacement(reason)
    local zoe = self.root.zoe
    local quarantine_id = tonumber(zoe.context_quarantine_id) or 0
    local applied_id = tonumber(zoe.context_quarantine_applied_id) or 0
    if quarantine_id <= applied_id then
        quarantine_id = quarantine_id + 1
        zoe.context_quarantine_id = quarantine_id
        zoe.context_quarantine_count =
            (tonumber(zoe.context_quarantine_count) or 0) + 1
    end
    zoe.context_authorized = false
    zoe.context_quarantine_pending_reason = reason
        or "confirmed_context_replaced"
    self.root.observation_context = nil
    return quarantine_id
end

function ZoeObserver:clear_scan_inconclusive()
    if self.scan_retry_pending == true then
        self.root.zoe.probe_recoveries =
            (self.root.zoe.probe_recoveries or 0) + 1
    end
    self.scan_retry_pending = false
    self.consecutive_inconclusive_scans = 0
    self.last_inconclusive_reason = nil
    self.root.zoe.probe_inconclusive_streak = 0
    self.root.zoe.probe_last_inconclusive_reason = nil
    self.root.zoe.probe_retry_pending = false
end

function ZoeObserver:reset_initial_candidate(reset_interval)
    self.initial_candidate_active = nil
    self.initial_candidate_count = 0
    self.initial_candidate_identity = nil
    if reset_interval == true then
        self.initial_baseline_wait_scans = 0
        self.initial_baseline_warning_emitted = false
    end
end

function ZoeObserver:reset_initial_baseline(reason)
    self:reset_initial_candidate(true)
    self.initial_baseline_committed = false
    self.root.zoe.deployment_active = nil
    self.root.zoe.deployment_baseline_committed = false
    self.root.zoe.deployment_baseline_reset_reason = reason
end

-- Party scans are the fallback when the native lifecycle hook is unavailable.
-- Actor addresses can remain stable across recall/redeploy, so publish the
-- same deployment lifetime fence used by the hook whenever scan evidence
-- changes the exact active flag.
function ZoeObserver:advance_deployment_lifetime(active, reason)
    if type(active) ~= "boolean"
        or self.root.zoe.deployment_active == active
    then
        return self.root.deployment_serial or 0, false
    end
    local serial = nil
    if type(self.root.advance_deployment_serial) == "function" then
        serial = self.root:advance_deployment_serial(active, reason)
    else
        self.root.deployment_serial =
            (self.root.deployment_serial or 0) + 1
        self.root.zoe_lifecycle_serial = self.root.deployment_serial
        self.root.zoe.deployment_active = active
        self.root.zoe.deployment_serial = self.root.deployment_serial
        serial = self.root.deployment_serial
    end
    -- Defer listener fan-out until scan() has assembled the fresh context.
    -- This record is scalar-only; a recall never retains the actor wrapper
    -- while moving from commit_observation back to the runtime dispatcher.
    self.pending_scan_lifecycle = {
        active = active,
        deployment_serial = serial,
        reason = reason,
    }
    return serial, true
end

function ZoeObserver:track_initial_baseline(primary, actor_address)
    local active_flag = primary.active_flag
    local deployment_route = primary.deployment_route
        or ACTOR_FLAG_DEPLOYMENT_ROUTE
    local identity = table.concat({
        primary.handle_address,
        actor_address,
        tostring(self.root.actor_generation),
    }, ":")

    self.initial_baseline_wait_scans = self.initial_baseline_wait_scans + 1
    if self.initial_candidate_identity == identity
        and self.initial_candidate_active == active_flag
    then
        self.initial_candidate_count = self.initial_candidate_count + 1
    else
        self.initial_candidate_identity = identity
        self.initial_candidate_active = active_flag
        self.initial_candidate_count = 1
    end

    -- 맵 진입 복구 버스트마다 스캔당 1줄씩 나가던 반복 라인. 판정
    -- 결과는 baseline_committed 한 줄이 이미 요약하므로 DEBUG 로 강등,
    -- 필드 조립도 레벨 가드 뒤로 (INFO 배포에서 조립 비용 0).
    if self.logger:is_enabled("DEBUG") then
        self.logger:emit("DEBUG", "zoe_initial_deployment_candidate", {
            active_flag = active_flag,
            actor_address = actor_address,
            actor_generation = self.root.actor_generation,
            consecutive_samples = self.initial_candidate_count,
            handle_address = primary.handle_address,
            required_samples = INITIAL_BASELINE_REQUIRED_SAMPLES,
            route = deployment_route,
        })
    end

    if self.initial_candidate_count >= INITIAL_BASELINE_REQUIRED_SAMPLES then
        local state = active_flag
            and "PARTY_ZOE_DEPLOYED" or "PARTY_ZOE_RECALLED"
        self.initial_baseline_committed = true
        self:advance_deployment_lifetime(
            active_flag,
            "initial_active_actor_flag_baseline"
        )
        self.root.zoe.deployment_active = active_flag
        self.root.zoe.deployment_baseline_committed = true
        self.root.zoe.deployment_baseline_reset_reason = nil
        self.logger:emit(
            "INFO",
            "zoe_initial_deployment_baseline_committed",
            {
                active_flag = active_flag,
                actor_address = actor_address,
                actor_generation = self.root.actor_generation,
                consecutive_samples = self.initial_candidate_count,
                handle_address = primary.handle_address,
                required_samples = INITIAL_BASELINE_REQUIRED_SAMPLES,
                route = deployment_route,
                state = state,
            }
        )
        self:reset_initial_candidate(false)
        self:transition(
            state,
            "initial_active_actor_flag_baseline",
            { evidence = "initial_active_actor_flag_baseline" }
        )
        return true
    end

    if self.initial_baseline_wait_scans >= INITIAL_BASELINE_WARNING_SCANS
        and self.initial_baseline_warning_emitted ~= true
    then
        self.initial_baseline_warning_emitted = true
        self.logger:emit("WARN", "zoe_initial_deployment_baseline_unstable", {
            diagnostic_interval_scans = INITIAL_BASELINE_WARNING_SCANS,
            observed_scans = self.initial_baseline_wait_scans,
            required_samples = INITIAL_BASELINE_REQUIRED_SAMPLES,
            route = deployment_route,
        })
    end

    self.root.zoe.deployment_active = nil
    self.root.zoe.deployment_baseline_committed = false
    self:transition(
        "WAITING_FOR_INITIAL_DEPLOYMENT_BASELINE",
        "initial_active_actor_flag_unstable"
    )
    return false
end

function ZoeObserver:observe_deployment_result(stage, result)
    if result.ok then
        self.last_failures[stage] = nil
        return true
    end

    local signature = table.concat({
        result.code or "unknown",
        result.operation or "unknown",
        result.message or "none",
    }, ":")
    if self.last_failures[stage] ~= signature then
        self.last_failures[stage] = signature
        self.logger:result(
            "ERROR",
            "zoe_deployment_evidence_unavailable",
            result,
            {
                route = ACTOR_FLAG_DEPLOYMENT_ROUTE,
                stage = stage,
            }
        )
    end
    return false
end

function ZoeObserver:emit_controller_probe(trainer, controller)
    if self.controller_probe_emitted then
        return
    end
    self.controller_probe_emitted = true
    if not log_enabled(self.logger, "INFO") then
        return
    end

    local trainer_info = self.ue:describe_object(trainer)
    local member_info = self.ue:describe_member(trainer, "GetController")
    local controller_info = self.ue:describe_object(
        controller.ok and controller.value or nil
    )
    self.logger:emit("INFO", "zoe_controller_probe", {
        controller_address = controller_info.address,
        controller_class = controller_info.class,
        controller_full_name = controller_info.full_name,
        controller_valid = controller_info.valid,
        member_lua_type = member_info.lua_type,
        member_present = member_info.present,
        member_ue_type = member_info.ue_type,
        member_valid = member_info.valid,
        result_code = controller.code,
        result_ok = controller.ok,
        result_verified = controller.verified,
        trainer_address = trainer_info.address,
        trainer_class = trainer_info.class,
        trainer_full_name = trainer_info.full_name,
        trainer_valid = trainer_info.valid,
    })
end

function ZoeObserver:emit_controller_route(controller)
    if self.controller_route_emitted then
        return
    end
    self.controller_route_emitted = true
    if not log_enabled(self.logger, "INFO") then
        return
    end
    local controller_info = self.ue:describe_object(controller)
    self.logger:emit("INFO", "zoe_controller_discovery", {
        controller_address = controller_info.address,
        controller_class = controller_info.class,
        controller_full_name = controller_info.full_name,
        route = "ufunction",
    })
end

function ZoeObserver:observe_result(stage, result)
    if result.ok then
        self.last_failures[stage] = nil
        return true
    end
    if result.code == "verification_failed"
        or result.code == "object_missing"
        or result.code == "object_invalid"
    then
        return false
    end

    local signature = table.concat({
        result.code or "unknown",
        result.operation or "unknown",
        result.message or "none",
    }, ":")
    if self.last_failures[stage] ~= signature then
        self.last_failures[stage] = signature
        self.logger:result("ERROR", "zoe_observation_call_failed", result, {
            stage = stage,
        })
    end
    return false
end

function ZoeObserver:transition(state, reason, fields)
    if self.state == state then
        return
    end
    local previous = self.state
    self.state = state
    self.root.zoe.state = state
    local details = fields or {}
    details.from = previous
    details.reason = reason
    details.to = state
    self.logger:emit("INFO", "zoe_observer_state", details)
end

function ZoeObserver:accept_lifecycle_context(context, active)
    if type(context) ~= "table" or context.zoe_actor == nil
        or type(active) ~= "boolean"
    then
        return Result.err(
            "zoe_lifecycle_context_invalid",
            "actor context and active flag are required",
            "zoe_lifecycle_context"
        )
    end
    if active == false then
        -- LifecycleDispatcher has already proved the parameter is Zoe while
        -- the native pre-hook is live.  Re-validating or taking its address
        -- here is both redundant and unsafe at the destruction edge: UE4SS
        -- IsValid can dereference a wrapper whose UObject was retired by an
        -- overlapping native callback.  Preserve the last committed scalar
        -- identity and publish recall without retaining the supplied wrapper.
        local actor_address = self.root.zoe.actor_address
        self.root.zoe.deployment_active = false
        self.root.zoe.deployment_baseline_committed = true
        self.root.zoe.deployment_baseline_reset_reason = nil
        self.root.zoe.deployment_route = LIFECYCLE_ROUTE
        self:set_context_authorization(false, "native_lifecycle_recall")
        self.initial_baseline_committed = true
        self.root.observation_context = nil
        self:reset_initial_candidate(false)
        self:transition(
            "PARTY_ZOE_RECALLED",
            "native_otomo_active_changed",
            {
                actor_address = actor_address,
                evidence = LIFECYCLE_ROUTE,
            }
        )
        return Result.ok(
            {
                active = false,
                actor_address = actor_address,
                sanitized = true,
            },
            "zoe_lifecycle_recall_accepted",
            "zoe_lifecycle_context"
        )
    end
    local valid = self.ue:is_valid(context.zoe_actor)
    local address = valid.ok and self.ue:address(context.zoe_actor)
        or valid
    if not address.ok then
        return address
    end
    local actor_address = tostring(address.value)
    if self.root.zoe.actor_address ~= actor_address then
        self.root:advance_actor_generation()
        -- Another Zoe of the party. The event names her body only, the next scan adds her handle.
        self.root.zoe.primary_handle = nil
        self.root.zoe.primary_slot = nil
    end

    self.root.zoe.actor_address = actor_address
    self.root.zoe.deployment_active = active
    self.root.zoe.deployment_baseline_committed = true
    self.root.zoe.deployment_baseline_reset_reason = nil
    self.root.zoe.deployment_route = LIFECYCLE_ROUTE
    -- The hook itself stays mutation-free.  This confirmed wrapper becomes
    -- usable only after the outside-hook recovery scan has resolved any
    -- scalar dirty leases against the fresh component identities.
    self.root.zoe.context_authorized = false
    self.root.zoe.context_quarantined = false
    self.root.zoe.context_quarantine_reason =
        "native_lifecycle_deploy_pending_authorization"
    self.initial_baseline_committed = true
    self.root.observation_context = context
    -- 수명주기 이벤트의 trainer 는 방금 네이티브에서 온 확실한 참조다.
    -- 스캔 캐시를 여기서 갱신하면 월드 로드 직후의 첫 전역 검색도 아낀다.
    if context.trainer ~= nil then
        self.cached_trainer = context.trainer
    end
    self:reset_initial_candidate(false)
    self:transition(
        active and "PARTY_ZOE_DEPLOYED" or "PARTY_ZOE_RECALLED",
        "native_otomo_active_changed",
        {
            actor_address = actor_address,
            evidence = LIFECYCLE_ROUTE,
        }
    )
    return Result.ok(
        context,
        "zoe_lifecycle_context_accepted",
        "zoe_lifecycle_context"
    )
end

function ZoeObserver:get_holder_class()
    if self.holder_class ~= nil then
        local valid = self.ue:is_valid(self.holder_class)
        if self:observe_result("cached_holder_class", valid) then
            return Result.ok(
                self.holder_class,
                "cached_holder_class",
                "get_holder_class"
            )
        end
        self.holder_class = nil
    end

    local found = self.ue:static_find(HOLDER_CLASS)
    if found.ok then
        self.holder_class = found.value
    end
    return found
end

function ZoeObserver:read_zoe_handle(handle, slot_index)
    local valid = self.ue:is_valid(handle)
    if not self:observe_result("handle_valid_" .. slot_index, valid) then
        return nil, false, "handle_validation_failed"
    end

    local parameter = self.ue:method(
        handle,
        "TryGetIndividualParameter",
        non_nil
    )
    if not self:observe_result("parameter_" .. slot_index, parameter) then
        return nil, false, "parameter_lookup_failed"
    end
    local character_id = self.ue:method(
        parameter.value,
        "GetCharacterID",
        non_nil
    )
    if not self:observe_result("character_id_" .. slot_index, character_id) then
        return nil, false, "character_id_lookup_failed"
    end
    local text = self.ue:text(character_id.value)
    if not self:observe_result("character_text_" .. slot_index, text) then
        return nil, false, "character_id_text_failed"
    end
    -- Optional diagnostics reuse the existing census; never resolve all five
    -- party handles/parameters again merely to learn their order.
    local glider_probe_slot = nil
    if self.root.glider_probe_enabled == true or self.root.party_recovery ~= nil then
        local diagnostic_address = self.ue:address(handle)
        local diagnostic_parameter_address = self.ue:address(parameter.value)
        glider_probe_slot = {
            slot = slot_index,
            character_id = text.value,
            handle_address = diagnostic_address.ok
                and tostring(diagnostic_address.value) or "unknown",
            parameter_address = diagnostic_parameter_address.ok
                and tostring(diagnostic_parameter_address.value) or "unknown",
        }
    end
    if text.value ~= ZOE_CHARACTER_ID then
        -- A successfully identified non-Zoe handle is a complete negative
        -- observation, not a failed party-slot probe.
        return nil, true, "non_zoe_handle", glider_probe_slot
    end

    local address = self.ue:address(handle)
    if not self:observe_result("handle_address_" .. slot_index, address) then
        return nil, false, "handle_address_failed"
    end
    local key = tostring(address.value)

    local actor_address = nil
    local actor_reference = nil
    local active_flag = nil
    local actor_probe = "missing"
    local active_probe = "unknown"
    local actor = self.ue:method(handle, "TryGetIndividualActor", nil)
    if not self:observe_result("actor_lookup_" .. slot_index, actor) then
        actor_probe = "unknown"
    else
        local unwrapped_actor = self:unwrap_optional_object(
            actor.value,
            "handle_actor_value_" .. slot_index
        )
        if not self:observe_deployment_result(
            "handle_actor_value_" .. slot_index,
            unwrapped_actor
        ) then
            actor_probe = "unknown"
        elseif unwrapped_actor.value ~= nil then
            local actor_address_result = self.ue:address(
                unwrapped_actor.value
            )
            if self:observe_result(
                "actor_address_" .. slot_index,
                actor_address_result
            ) then
                actor_address = tostring(actor_address_result.value)
                actor_reference = unwrapped_actor.value
                actor_probe = "present"
                local active = self.ue:method(
                    unwrapped_actor.value,
                    "GetActiveActorFlag",
                    boolean
                )
                if self:observe_deployment_result(
                    "deployment_active_flag_" .. slot_index,
                    active
                ) then
                    active_flag = active.value
                    active_probe = "known"
                end
            else
                actor_probe = "unknown"
            end
        end
    end

    return {
        active_flag = active_flag,
        active_probe = active_probe,
        actor = actor_reference,
        actor_address = actor_address,
        actor_probe = actor_probe,
        deployment_route = active_flag ~= nil
            and ACTOR_FLAG_DEPLOYMENT_ROUTE or nil,
        handle = handle,
        handle_address = key,
        parameter = parameter.value,
        slot = slot_index,
    }, true, actor_probe, glider_probe_slot
end

function ZoeObserver:unwrap_optional_object(value, operation)
    if value == nil then
        return Result.ok(nil, "optional_object_nil", operation)
    end
    local direct_valid = self.ue:is_valid(value)
    if direct_valid.ok then
        return Result.ok(value, "optional_object_direct", operation)
    end

    -- UE4SS represents a native null UObject return as a non-nil Lua proxy on
    -- this Palworld build. Depending on the proxy, IsValid() either raises the
    -- nullptr error here or returns false before get() raises it below.
    if is_null_uobject_failure(direct_valid) then
        return Result.ok(nil, "optional_object_null_uobject", operation)
    end

    -- Current UE4SS null returns can report IsValid=false without throwing.
    -- GetAddress is a wrapper operation (also used by glider_probe), so an
    -- explicit zero proves absence without asking a null UObject for get().
    -- Invalid nonzero objects remain unknown and follow the original checks.
    if direct_valid.code == "verification_failed" then
        local address = self.ue:address(value)
        if address.ok and (address.value == 0 or address.value == "0") then
            if Profiler.enabled then Profiler.tally("party_null_address") end
            return Result.ok(nil, "optional_object_null_address", operation)
        end
    end

    -- Native UObject return values can arrive as RemoteUnrealParam wrappers
    -- in UE4SS. A recalled Pal unwraps to nil; a deployed Pal unwraps to the
    -- actual actor/handle. Neither case is a dispatch failure.
    local unwrapped = self.ue:method(value, "get", nil)
    if not unwrapped.ok then
        if is_null_uobject_failure(unwrapped) then
            return Result.ok(nil, "optional_object_null_uobject", operation)
        end
        return Result.err(
            "optional_object_unwrap_failed",
            unwrapped.message or unwrapped.code,
            operation,
            { direct = direct_valid, unwrap = unwrapped }
        )
    end
    if unwrapped.value == nil then
        return Result.ok(nil, "optional_object_unwrapped_nil", operation)
    end
    local unwrapped_valid = self.ue:is_valid(unwrapped.value)
    if not unwrapped_valid.ok then
        return Result.err(
            "optional_object_invalid",
            unwrapped_valid.message or unwrapped_valid.code,
            operation,
            { direct = direct_valid, validation = unwrapped_valid }
        )
    end
    return Result.ok(
        unwrapped.value,
        "optional_object_unwrapped",
        operation
    )
end

function ZoeObserver:apply_spawned_actor_evidence(holder, seen)
    local spawned = self.ue:method(holder, "TryGetSpawnedOtomo", nil)
    if not spawned.ok then
        return false, nil
    end

    local spawned_actor = self:unwrap_optional_object(
        spawned.value,
        "spawned_actor_value"
    )
    if not self:observe_deployment_result(
        "spawned_actor_value",
        spawned_actor
    ) then
        return false, nil
    end
    local spawned_actor_address = nil
    if spawned_actor.value ~= nil then
        local address = self.ue:address(spawned_actor.value)
        if not self:observe_deployment_result(
            "spawned_actor_address",
            address
        ) then
            return false, nil
        end
        spawned_actor_address = tostring(address.value)
    end

    for _, observation in pairs(seen) do
        observation.active_flag = spawned_actor_address ~= nil
            and observation.actor_address == spawned_actor_address
        observation.active_probe = "known"
        observation.deployment_route = SPAWNED_ACTOR_DEPLOYMENT_ROUTE
    end
    self.last_failures.spawned_actor_valid = nil
    self.last_failures.spawned_actor_address = nil
    return true, {
        address = spawned_actor_address,
        kind = "actor",
        route = SPAWNED_ACTOR_DEPLOYMENT_ROUTE,
    }
end

function ZoeObserver:apply_spawned_handle_evidence(holder, seen)
    local spawned = self.ue:method(
        holder,
        "TryGetSpawnedOtomoHandle",
        nil
    )
    if not spawned.ok then
        return false, nil
    end

    local spawned_handle = self:unwrap_optional_object(
        spawned.value,
        "spawned_handle_value"
    )
    if not self:observe_deployment_result(
        "spawned_handle_value",
        spawned_handle
    ) then
        return false, nil
    end
    local spawned_handle_address = nil
    if spawned_handle.value ~= nil then
        local address = self.ue:address(spawned_handle.value)
        if not self:observe_deployment_result(
            "spawned_handle_address",
            address
        ) then
            return false, nil
        end
        spawned_handle_address = tostring(address.value)
    end

    for handle_address, observation in pairs(seen) do
        observation.active_flag = spawned_handle_address ~= nil
            and handle_address == spawned_handle_address
        observation.active_probe = "known"
        observation.deployment_route = SPAWNED_HANDLE_DEPLOYMENT_ROUTE
    end
    self.last_failures.spawned_handle_valid = nil
    self.last_failures.spawned_handle_address = nil
    return true, {
        address = spawned_handle_address,
        kind = "handle",
        route = SPAWNED_HANDLE_DEPLOYMENT_ROUTE,
    }
end

function ZoeObserver:commit_observation(seen, probe)
    local deployment_was_committed_active =
        self.root.zoe.deployment_baseline_committed == true
        and self.root.zoe.deployment_active == true
    local candidates = {}
    for _, observation in pairs(seen) do
        candidates[#candidates + 1] = observation
    end
    table.sort(candidates, function(left, right)
        if left.slot == right.slot then
            return left.handle_address < right.handle_address
        end
        return left.slot < right.slot
    end)

    -- With more than one Zoe in the party: the one that is out, else the one that was out last.
    local function first_with(field, value)
        for _, observation in ipairs(candidates) do
            if value ~= nil and observation[field] == value then
                return observation
            end
        end
        return nil
    end
    local primary = first_with("active_flag", true)
        or first_with("handle_address", self.root.zoe.primary_handle)
        or first_with("actor_address", self.root.zoe.actor_address)
        or candidates[1]

    local keys = {}
    for _, observation in ipairs(candidates) do
        keys[#keys + 1] = observation.handle_address
    end

    -- A complete empty slot census or a successfully decoded Zoe handle whose
    -- actor lookup returned nil is positive disappearance evidence. A thrown
    -- slot/handle/actor/active-flag probe is only UNKNOWN and must not retire a
    -- deployment that was already committed active.
    local evidence = type(probe) == "table" and probe or {}
    local spawned = type(evidence.spawned) == "table"
        and evidence.spawned or nil
    local spawned_matches_committed = false
    if spawned ~= nil and spawned.address ~= nil then
        if spawned.kind == "actor" then
            spawned_matches_committed =
                tostring(spawned.address)
                    == tostring(self.root.zoe.actor_address)
        elseif spawned.kind == "handle" then
            spawned_matches_committed =
                tostring(spawned.address)
                    == tostring(self.root.zoe.primary_handle)
        end
    end

    local inconclusive_reason = nil
    if #keys == 0 then
        if spawned_matches_committed then
            inconclusive_reason = "slot_empty_spawned_identity_current"
        elseif evidence.complete ~= true then
            inconclusive_reason = "party_slot_probe_incomplete"
        end
    elseif primary ~= nil then
        if primary.actor_probe == "unknown" then
            inconclusive_reason = "zoe_actor_probe_failed"
        elseif primary.actor_address == nil
            and (primary.active_flag == true
                or spawned_matches_committed)
        then
            inconclusive_reason = "zoe_actor_missing_but_spawned_current"
        elseif primary.actor_address ~= nil
            and primary.active_flag == nil
        then
            inconclusive_reason = "zoe_active_flag_probe_failed"
        elseif evidence.complete ~= true
            and primary.active_flag ~= true
        then
            inconclusive_reason = "destructive_party_probe_incomplete"
        end
    end

    if inconclusive_reason ~= nil then
        if self.root.zoe.deployment_baseline_committed ~= true then
            self:reset_initial_candidate(true)
            self.root.zoe.deployment_active = nil
            self.root.zoe.deployment_baseline_committed = false
            self:transition(
                "WAITING_FOR_DEPLOYMENT_EVIDENCE",
                inconclusive_reason
            )
        end
        self:mark_scan_inconclusive(inconclusive_reason, {
            decoded_zoe_handles = #keys,
            deployment_was_committed_active =
                deployment_was_committed_active,
            handle_probe_failures = evidence.handle_probe_failures or 0,
            slot_probe_failures = evidence.slot_probe_failures or 0,
        })
        -- Do not replace committed scalar handle/address state with a partial
        -- sample. scan() returns nil; runtime keeps the scalar verdict but
        -- cannot reuse or extend the lifetime of any prior UObject context.
        return primary, {
            inconclusive = true,
            reason = inconclusive_reason,
        }
    end
    self:clear_scan_inconclusive()

    for key, observation in pairs(seen) do
        if self.handles[key] == nil then
            self.logger:emit("INFO", "zoe_party_handle_observed", {
                actor_address = observation.actor_address or "none",
                handle_address = key,
                slot = observation.slot,
            })
        end
    end
    for key, previous in pairs(self.handles) do
        if seen[key] == nil then
            self.logger:emit("INFO", "zoe_party_handle_lost", {
                handle_address = key,
                slot = previous.slot,
            })
        end
    end

    local primary_handle = primary and primary.handle_address or nil
    local actor_address = primary and primary.actor_address or nil
    local previous_handle = self.root.zoe.primary_handle
    local previous_actor = self.root.zoe.actor_address
    local actor_changed = previous_actor ~= actor_address
    -- A summon event is proof enough that its Zoe is out: the first scan after it only adds her
    -- handle, and nothing starts over.
    local handle_added = previous_handle == nil and not actor_changed
        and self.initial_baseline_committed == true
    local handle_changed = previous_handle ~= primary_handle and not handle_added
    if actor_changed and previous_actor ~= nil and actor_address ~= nil then
        self:queue_context_replacement("actor_identity_changed")
    elseif handle_changed and previous_handle ~= nil
        and primary_handle ~= nil and previous_actor == actor_address
    then
        self:queue_context_replacement("party_handle_identity_changed")
    end
    if handle_changed or actor_changed then
        self:reset_initial_baseline(
            actor_changed and "actor_address_changed" or "party_handle_changed"
        )
    end

    if actor_changed then
        local actor_generation = self.root:advance_actor_generation()
        if (tonumber(self.root.zoe.context_quarantine_id) or 0)
            > (tonumber(self.root.zoe.context_quarantine_applied_id) or 0)
        then
            self.root.zoe.context_quarantine_actor_generation =
                actor_generation
        end
        self.logger:emit("INFO", "zoe_actor_generation_changed", {
            actor_address = actor_address or "none",
            actor_generation = actor_generation,
            handle_address = primary_handle or "none",
        })
    end

    local stored = {}
    for key, observation in pairs(seen) do
        stored[key] = {
            active_flag = observation.active_flag,
            actor_address = observation.actor_address,
            handle_address = observation.handle_address,
            slot = observation.slot,
        }
    end
    self.handles = stored
    self.root.zoe.handles = stored
    self.root.zoe.handle_count = #keys
    self.root.zoe.primary_handle = primary_handle
    self.root.zoe.primary_slot = primary and primary.slot or nil
    self.root.zoe.actor_address = actor_address
    self.root.zoe.deployment_route = actor_address ~= nil
        and primary ~= nil and primary.deployment_route or nil

    if primary ~= nil
        and actor_address ~= nil
        and primary.active_flag ~= nil
    then
        local deployment_route = primary.deployment_route
            or ACTOR_FLAG_DEPLOYMENT_ROUTE
        local evidence_signature = table.concat({
            tostring(self.root.runtime_generation),
            primary_handle,
            actor_address,
            tostring(self.root.actor_generation),
            tostring(primary.active_flag),
            deployment_route,
        }, ":")
        if self.last_deployment_evidence_signature ~= evidence_signature then
            self.last_deployment_evidence_signature = evidence_signature
            self.logger:emit("INFO", "zoe_deployment_evidence", {
                active_flag = primary.active_flag,
                actor_address = actor_address,
                actor_generation = self.root.actor_generation,
                handle_address = primary_handle,
                route = deployment_route,
            })
        end
    else
        self.last_deployment_evidence_signature = nil
    end

    if #keys == 0 then
        self:reset_initial_baseline("party_handle_unavailable")
        if deployment_was_committed_active then
            self:advance_deployment_lifetime(
                false,
                "deployed_party_handle_disappeared"
            )
            self.root.zoe.deployment_active = false
        end
        self:transition("NO_PARTY_ZOE", "scan_complete")
        self:set_context_authorization(false, "party_handle_unavailable")
    elseif actor_address == nil then
        self:reset_initial_baseline("actor_unavailable")
        if deployment_was_committed_active then
            self:advance_deployment_lifetime(
                false,
                "deployed_actor_disappeared"
            )
            self.root.zoe.deployment_active = false
        end
        self:transition("WAITING_FOR_ACTOR", "actor_unavailable")
        self:set_context_authorization(false, "actor_unavailable")
    elseif primary.active_flag == nil then
        self:reset_initial_candidate(true)
        self.root.zoe.deployment_active = nil
        self:transition(
            "WAITING_FOR_DEPLOYMENT_EVIDENCE",
            "active_actor_flag_unknown"
        )
    elseif self.initial_baseline_committed ~= true then
        self:track_initial_baseline(primary, actor_address)
        self:set_context_authorization(
            self.root.zoe.deployment_active == true
                and self.root.zoe.deployment_baseline_committed == true,
            "initial_deployment_evidence"
        )
    elseif primary.active_flag == true then
        self:advance_deployment_lifetime(true, "active_actor_flag_true")
        self.root.zoe.deployment_active = true
        self:transition(
            "PARTY_ZOE_DEPLOYED",
            "active_actor_flag_true",
            {
                evidence = primary.deployment_route
                    or ACTOR_FLAG_DEPLOYMENT_ROUTE,
            }
        )
        self:set_context_authorization(true, "active_actor_flag_true")
    elseif primary.active_flag == false then
        self:advance_deployment_lifetime(false, "active_actor_flag_false")
        self.root.zoe.deployment_active = false
        self:transition(
            "PARTY_ZOE_RECALLED",
            "active_actor_flag_false",
            {
                evidence = primary.deployment_route
                    or ACTOR_FLAG_DEPLOYMENT_ROUTE,
            }
        )
        self:set_context_authorization(false, "active_actor_flag_false")
    end
    return primary, {
        inconclusive = false,
    }
end

function ZoeObserver:resolve_controller(trainer)
    local controller = self.ue:method_object(trainer, "GetController")
    if controller.ok then return controller end
    local function rejected(stage, failed)
        if Profiler.enabled then
            Profiler.tally("party_controller_fallback_failed:" .. stage
                .. ":" .. tostring(failed.code))
        end
        return controller
    end

    -- Native Pal riding unpossesses the trainer and may clear its cached
    -- PlayerState too. Resolve the engine's local controller without a global
    -- UObject scan, then prove this exact trainer is its rider in this world.
    -- Index 0 alone is not ownership proof (especially on a dedicated server).
    -- Never retain these fallback wrappers or relax quarantine on failure.
    local statics = self.ue:static_find(GAMEPLAY_STATICS_DEFAULT)
    if not statics.ok then return rejected("statics", statics) end
    local candidate = self.ue:method_object(
        statics.value, "GetPlayerController", trainer, 0)
    if not candidate.ok then return rejected("candidate", candidate) end
    local is_local = self.ue:method(candidate.value, "IsLocalController", boolean)
    if not is_local.ok or is_local.value ~= true then
        return rejected("local_controller", is_local)
    end
    local rider = self.ue:method_object(candidate.value, "GetRiderCharacter")
    if not rider.ok then return rejected("rider", rider) end
    local trainer_address = self.ue:address(trainer)
    local rider_address = self.ue:address(rider.value)
    if not trainer_address.ok or not rider_address.ok
        or tostring(trainer_address.value) ~= tostring(rider_address.value)
    then
        return rejected("rider_identity", controller)
    end

    local trainer_world = self.ue:method_object(trainer, "GetWorld")
    local controller_world = self.ue:method_object(candidate.value, "GetWorld")
    if not trainer_world.ok then return rejected("trainer_world", trainer_world) end
    if not controller_world.ok then
        return rejected("controller_world", controller_world)
    end
    local trainer_world_address = self.ue:address(trainer_world.value)
    local controller_world_address = self.ue:address(controller_world.value)
    if not trainer_world_address.ok or not controller_world_address.ok
        or tostring(trainer_world_address.value)
            ~= tostring(controller_world_address.value)
    then
        return rejected("world_identity", controller)
    end
    if Profiler.enabled then Profiler.tally("party_controller_local_rider") end
    return candidate
end

function ZoeObserver:scan()
    self.scan_count = self.scan_count + 1
    local phase_started = Profiler.enabled and Profiler.begin() or nil
    -- FindFirstOf 는 전체 UObject 배열을 순회하므로 1회 수십 ms 가 든다
    -- (docs/02_PERFORMANCE_CP0.md 측정 기록 1·2). 직전에 찾은 trainer 가
    -- 아직 유효하면 재사용하고, 사망·월드 전환 등으로 무효가 되었을 때만
    -- 다시 검색한다. 유효성은 매 스캔 is_valid 로 확인한다.
    local trainer = nil
    if self.cached_trainer ~= nil
        and self.ue:is_valid(self.cached_trainer).ok
    then
        trainer = Result.ok(
            self.cached_trainer,
            "cached_trainer",
            "zoe_observer_scan"
        )
    else
        self.cached_trainer = nil
        if Profiler.enabled then Profiler.tally("party_trainer_global_lookup") end
        trainer = self.ue:find_first("PalPlayerCharacter")
        if trainer.ok then
            self.cached_trainer = trainer.value
        end
    end
    if Profiler.enabled then Profiler.finish("party:trainer", phase_started) end
    if not self:observe_result("trainer", trainer) then
        self.cached_trainer = nil
        self.controller_address = nil
        if self.root.zoe.deployment_baseline_committed == true then
            self:mark_scan_inconclusive("trainer_probe_failed", {
                operation = trainer.code,
            })
            return Result.ok(nil, "observation_inconclusive",
                "zoe_observer_scan")
        end
        self:reset_initial_baseline("world_unavailable")
        self:transition("WAITING_FOR_WORLD", trainer.code)
        return Result.ok(false, "world_not_ready", "zoe_observer_scan")
    end

    phase_started = Profiler.enabled and Profiler.begin() or nil
    local controller = self:resolve_controller(trainer.value)
    if Profiler.enabled then Profiler.finish("party:controller", phase_started) end
    self:emit_controller_probe(trainer.value, controller)
    if not self:observe_result("controller", controller) then
        self.controller_address = nil
        if self.root.zoe.deployment_baseline_committed == true then
            self:mark_scan_inconclusive("controller_probe_failed", {
                operation = controller.code,
            })
            return Result.ok(nil, "observation_inconclusive",
                "zoe_observer_scan")
        end
        self:reset_initial_baseline("controller_unavailable")
        self:transition("WAITING_FOR_CONTROLLER", controller.code)
        return Result.ok(false, "controller_not_ready", "zoe_observer_scan")
    end
    self:emit_controller_route(controller.value)

    local controller_address = self.ue:address(controller.value)
    if not self:observe_result("controller_address", controller_address) then
        self.controller_address = nil
        if self.root.zoe.deployment_baseline_committed == true then
            self:mark_scan_inconclusive("controller_address_probe_failed", {
                operation = controller_address.code,
            })
            return Result.ok(nil, "observation_inconclusive",
                "zoe_observer_scan")
        end
        self:reset_initial_baseline("controller_address_unavailable")
        self:transition("WAITING_FOR_CONTROLLER", controller_address.code)
        return Result.ok(false, "controller_not_ready", "zoe_observer_scan")
    end
    local controller_key = tostring(controller_address.value)
    if self.controller_address ~= controller_key then
        if self.controller_address ~= nil then
            self:queue_context_replacement("controller_identity_changed")
        end
        self.controller_address = controller_key
        self:reset_initial_baseline("controller_changed")
    end

    phase_started = Profiler.enabled and Profiler.begin() or nil
    local holder_class = self:get_holder_class()
    if not self:observe_result("holder_class", holder_class) then
        if self.root.zoe.deployment_baseline_committed == true then
            self:mark_scan_inconclusive("holder_class_probe_failed", {
                operation = holder_class.code,
            })
            return Result.ok(nil, "observation_inconclusive",
                "zoe_observer_scan")
        end
        self:reset_initial_candidate(true)
        self:transition("WAITING_FOR_HOLDER_CLASS", holder_class.code)
        return Result.ok(false, "holder_class_not_ready", "zoe_observer_scan")
    end
    local holder = self.ue:method_object(
        controller.value,
        "GetComponentByClass",
        holder_class.value
    )
    if Profiler.enabled then Profiler.finish("party:holder", phase_started) end
    if not self:observe_result("holder", holder) then
        if self.root.zoe.deployment_baseline_committed == true then
            self:mark_scan_inconclusive("holder_probe_failed", {
                operation = holder.code,
            })
            return Result.ok(nil, "observation_inconclusive",
                "zoe_observer_scan")
        end
        self:reset_initial_candidate(true)
        self:transition("WAITING_FOR_HOLDER", holder.code)
        return Result.ok(false, "holder_not_ready", "zoe_observer_scan")
    end

    local recovery = self.root.party_recovery
    local pending = recovery and recovery:pending(holder.value) or nil
    if type(pending) == "number" and pending > 0 then
        self:mark_scan_inconclusive("party_preset_update_pending")
        return Result.ok(nil, "observation_inconclusive", "zoe_observer_scan")
    end
    phase_started = Profiler.enabled and Profiler.begin() or nil
    local seen = {}
    local glider_probe_roster = (self.root.glider_probe_enabled == true
        or recovery ~= nil)
        and {} or nil
    local probe = {
        complete = true,
        handle_probe_failures = 0,
        slot_probe_failures = 0,
        spawned = nil,
    }
    for slot_index = 0, 4 do
        local diagnostic_slot = glider_probe_roster and {
            slot = slot_index, character_id = "none", handle_address = "none",
            parameter_address = "none",
        } or nil
        local handle = self.ue:method(
            holder.value,
            "GetOtomoIndividualHandle",
            nil,
            slot_index
        )
        if not self:observe_result("slot_" .. slot_index, handle) then
            if diagnostic_slot then
                diagnostic_slot.character_id = "unknown"
                diagnostic_slot.handle_address = "unknown"
                diagnostic_slot.parameter_address = "unknown"
            end
            probe.complete = false
            probe.slot_probe_failures = probe.slot_probe_failures + 1
        elseif handle.value ~= nil then
            local slot_handle = self:unwrap_optional_object(
                handle.value,
                "slot_handle_value_" .. slot_index
            )
            if not self:observe_result(
                "slot_handle_value_" .. slot_index,
                slot_handle
            ) then
                if diagnostic_slot then
                    diagnostic_slot.character_id = "unknown"
                    diagnostic_slot.handle_address = "unknown"
                    diagnostic_slot.parameter_address = "unknown"
                end
                probe.complete = false
                probe.handle_probe_failures =
                    probe.handle_probe_failures + 1
            elseif slot_handle.value ~= nil then
                local observation, complete, _reason, slot_snapshot = self:read_zoe_handle(
                    slot_handle.value,
                    slot_index
                )
                if diagnostic_slot then
                    diagnostic_slot = slot_snapshot or {
                        slot = slot_index, character_id = "unknown",
                        handle_address = "unknown",
                        parameter_address = "unknown",
                    }
                end
                if complete ~= true then
                    probe.complete = false
                    probe.handle_probe_failures =
                        probe.handle_probe_failures + 1
                end
                if observation ~= nil then
                    seen[observation.handle_address] = observation
                end
            end
        end
        if glider_probe_roster then
            glider_probe_roster[#glider_probe_roster + 1] = diagnostic_slot
        end
    end
    if Profiler.enabled then Profiler.finish("party:census", phase_started) end
    if recovery ~= nil and probe.complete
        and not recovery:accept_census(glider_probe_roster, pending) then
        self:mark_scan_inconclusive("party_preset_settling")
        return Result.ok(nil, "observation_inconclusive", "zoe_observer_scan")
    end
    phase_started = Profiler.enabled and Profiler.begin() or nil
    local spawned_applied, spawned =
        self:apply_spawned_actor_evidence(holder.value, seen)
    if not spawned_applied then
        spawned_applied, spawned =
            self:apply_spawned_handle_evidence(holder.value, seen)
    end
    if spawned_applied then
        probe.spawned = spawned
    end
    if Profiler.enabled then Profiler.finish("party:spawned", phase_started) end
    local primary, committed = self:commit_observation(seen, probe)
    local candidates = {}
    for _, observation in pairs(seen) do
        candidates[#candidates + 1] = observation
    end
    table.sort(candidates, function(left, right)
        if left.slot == right.slot then
            return left.handle_address < right.handle_address
        end
        return left.slot < right.slot
    end)
    local context = nil
    if not (type(committed) == "table"
        and committed.inconclusive == true)
    then
        context = {
            glider_probe_roster = glider_probe_roster,
            controller = controller.value,
            holder = holder.value,
            trainer = trainer.value,
            zoe_actor = primary and primary.actor or nil,
            zoe_candidates = candidates,
            zoe_handle = primary and primary.handle or nil,
            zoe_parameter = primary and primary.parameter or nil,
            zoe_primary_handle = primary and primary.handle_address or nil,
            zoe_party_slot = primary and primary.slot or nil,
        }
    end
    local pending_lifecycle = self.pending_scan_lifecycle
    self.pending_scan_lifecycle = nil
    if type(pending_lifecycle) == "table"
        and tonumber(pending_lifecycle.deployment_serial)
            == tonumber(self.root.deployment_serial)
    then
        local dispatcher = self.root.lifecycle_dispatcher
        if type(dispatcher) == "table"
            and type(dispatcher.dispatch_scan_lifecycle) == "function"
        then
            dispatcher:dispatch_scan_lifecycle(
                pending_lifecycle.active,
                pending_lifecycle.active == true and context or nil,
                pending_lifecycle.reason
            )
        end
    end
    return Result.ok(
        context,
        "observation_complete",
        "zoe_observer_scan"
    )
end

function ZoeObserver:clear(reason)
    self.handles = {}
    self.holder_class = nil
    self.last_failures = {}
    self.last_deployment_evidence_signature = nil
    self.controller_address = nil
    -- clear 는 맵 pre(구세계 객체가 아직 유효한 시점)에 호출된다. 여기서
    -- 버리지 않으면 다음 스캔이 해제된 구세계 폰에 is_valid 를 호출한다 -
    -- 검증 없는 UObject 참조는 IsValid 호출만으로도 네이티브 크래시를
    -- 낼 수 있다(halt/MOUNTED 경로와 동일 패턴).
    self.cached_trainer = nil
    self.initial_baseline_committed = false
    self.initial_baseline_warning_emitted = false
    self.initial_baseline_wait_scans = 0
    self.initial_candidate_active = nil
    self.initial_candidate_count = 0
    self.initial_candidate_identity = nil
    self.consecutive_inconclusive_scans = 0
    self.inconclusive_scan_count = 0
    self.last_inconclusive_reason = nil
    self.pending_scan_lifecycle = nil
    self.scan_retry_pending = false
    self.root.zoe = {
        state = "STOPPED",
        handles = {},
        handle_count = 0,
        primary_handle = nil,
        primary_slot = nil,
        actor_address = nil,
        deployment_serial = self.root.deployment_serial or 0,
        deployment_active = nil,
        deployment_baseline_committed = false,
        deployment_baseline_reset_reason = reason or "clear",
        deployment_route = nil,
        probe_inconclusive_count = 0,
        probe_inconclusive_streak = 0,
        probe_last_inconclusive_reason = nil,
        probe_recoveries = 0,
        probe_retry_pending = false,
        context_authorized = false,
        context_quarantined = false,
        context_quarantine_count = 0,
        context_quarantine_id = 0,
        context_quarantine_reason = nil,
        context_quarantine_pending_reason = nil,
        context_quarantine_actor_generation = nil,
    }
    self.root.observation_context = nil
    self.state = "STOPPED"
    return Result.ok(reason or "clear", "observer_cleared", "zoe_observer_clear")
end

return ZoeObserver
