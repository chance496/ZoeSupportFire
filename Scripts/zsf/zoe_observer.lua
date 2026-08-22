local Result = require("zsf.result")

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
        scan_count = 0,
        state = "WAITING_FOR_WORLD",
    }, ZoeObserver)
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
    local valid = self.ue:is_valid(context.zoe_actor)
    local address = valid.ok and self.ue:address(context.zoe_actor)
        or valid
    if not address.ok then
        return address
    end
    local actor_address = tostring(address.value)
    if self.root.zoe.actor_address ~= actor_address then
        self.root:advance_actor_generation()
    end

    self.root.zoe.actor_address = actor_address
    self.root.zoe.deployment_active = active
    self.root.zoe.deployment_baseline_committed = true
    self.root.zoe.deployment_baseline_reset_reason = nil
    self.root.zoe.deployment_route = LIFECYCLE_ROUTE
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
        return nil
    end

    local parameter = self.ue:method(
        handle,
        "TryGetIndividualParameter",
        non_nil
    )
    if not self:observe_result("parameter_" .. slot_index, parameter) then
        return nil
    end
    local character_id = self.ue:method(
        parameter.value,
        "GetCharacterID",
        non_nil
    )
    if not self:observe_result("character_id_" .. slot_index, character_id) then
        return nil
    end
    local text = self.ue:text(character_id.value)
    if not self:observe_result("character_text_" .. slot_index, text)
        or text.value ~= ZOE_CHARACTER_ID
    then
        return nil
    end

    local address = self.ue:address(handle)
    if not self:observe_result("handle_address_" .. slot_index, address) then
        return nil
    end
    local key = tostring(address.value)

    local actor_address = nil
    local actor_reference = nil
    local active_flag = nil
    local actor = self.ue:method(handle, "TryGetIndividualActor", nil)
    if self:observe_result("actor_lookup_" .. slot_index, actor)
        and actor.value ~= nil
    then
        local actor_valid = self.ue:is_valid(actor.value)
        if self:observe_result("actor_valid_" .. slot_index, actor_valid) then
            local actor_address_result = self.ue:address(actor.value)
            if self:observe_result(
                "actor_address_" .. slot_index,
                actor_address_result
            ) then
                actor_address = tostring(actor_address_result.value)
                actor_reference = actor.value
                local active = self.ue:method(
                    actor.value,
                    "GetActiveActorFlag",
                    boolean
                )
                if self:observe_deployment_result(
                    "deployment_active_flag_" .. slot_index,
                    active
                ) then
                    active_flag = active.value
                end
            end
        end
    end

    return {
        active_flag = active_flag,
        actor = actor_reference,
        actor_address = actor_address,
        deployment_route = active_flag ~= nil
            and ACTOR_FLAG_DEPLOYMENT_ROUTE or nil,
        handle = handle,
        handle_address = key,
        parameter = parameter.value,
        slot = slot_index,
    }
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
        return false
    end

    local spawned_actor = self:unwrap_optional_object(
        spawned.value,
        "spawned_actor_value"
    )
    if not self:observe_deployment_result(
        "spawned_actor_value",
        spawned_actor
    ) then
        return false
    end
    local spawned_actor_address = nil
    if spawned_actor.value ~= nil then
        local address = self.ue:address(spawned_actor.value)
        if not self:observe_deployment_result(
            "spawned_actor_address",
            address
        ) then
            return false
        end
        spawned_actor_address = tostring(address.value)
    end

    for _, observation in pairs(seen) do
        observation.active_flag = spawned_actor_address ~= nil
            and observation.actor_address == spawned_actor_address
        observation.deployment_route = SPAWNED_ACTOR_DEPLOYMENT_ROUTE
    end
    self.last_failures.spawned_actor_valid = nil
    self.last_failures.spawned_actor_address = nil
    return true
end

function ZoeObserver:apply_spawned_handle_evidence(holder, seen)
    local spawned = self.ue:method(
        holder,
        "TryGetSpawnedOtomoHandle",
        nil
    )
    if not spawned.ok then
        return false
    end

    local spawned_handle = self:unwrap_optional_object(
        spawned.value,
        "spawned_handle_value"
    )
    if not self:observe_deployment_result(
        "spawned_handle_value",
        spawned_handle
    ) then
        return false
    end
    local spawned_handle_address = nil
    if spawned_handle.value ~= nil then
        local address = self.ue:address(spawned_handle.value)
        if not self:observe_deployment_result(
            "spawned_handle_address",
            address
        ) then
            return false
        end
        spawned_handle_address = tostring(address.value)
    end

    for handle_address, observation in pairs(seen) do
        observation.active_flag = spawned_handle_address ~= nil
            and handle_address == spawned_handle_address
        observation.deployment_route = SPAWNED_HANDLE_DEPLOYMENT_ROUTE
    end
    self.last_failures.spawned_handle_valid = nil
    self.last_failures.spawned_handle_address = nil
    return true
end

function ZoeObserver:commit_observation(seen)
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

    local primary = nil
    for _, observation in ipairs(candidates) do
        if observation.active_flag == true then
            primary = observation
            break
        end
    end
    if primary == nil and self.root.zoe.primary_handle ~= nil then
        for _, observation in ipairs(candidates) do
            if observation.handle_address == self.root.zoe.primary_handle then
                primary = observation
                break
            end
        end
    end
    primary = primary or candidates[1]

    local keys = {}
    for _, observation in ipairs(candidates) do
        keys[#keys + 1] = observation.handle_address
    end
    local primary_handle = primary and primary.handle_address or nil
    local actor_address = primary and primary.actor_address or nil
    local handle_changed = self.root.zoe.primary_handle ~= primary_handle
    local actor_changed = self.root.zoe.actor_address ~= actor_address
    if handle_changed or actor_changed then
        self:reset_initial_baseline(
            actor_changed and "actor_address_changed" or "party_handle_changed"
        )
    end

    if actor_changed then
        local actor_generation = self.root:advance_actor_generation()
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
        self:transition("NO_PARTY_ZOE", "scan_complete")
    elseif actor_address == nil then
        self:reset_initial_baseline("actor_unavailable")
        self:transition("WAITING_FOR_ACTOR", "actor_unavailable")
    elseif primary.active_flag == nil then
        self:reset_initial_candidate(true)
        self.root.zoe.deployment_active = nil
        self:transition(
            "WAITING_FOR_DEPLOYMENT_EVIDENCE",
            "active_actor_flag_unknown"
        )
    elseif self.initial_baseline_committed ~= true then
        self:track_initial_baseline(primary, actor_address)
    elseif primary.active_flag == true then
        self.root.zoe.deployment_active = true
        self:transition(
            "PARTY_ZOE_DEPLOYED",
            "active_actor_flag_true",
            {
                evidence = primary.deployment_route
                    or ACTOR_FLAG_DEPLOYMENT_ROUTE,
            }
        )
    elseif primary.active_flag == false then
        self.root.zoe.deployment_active = false
        self:transition(
            "PARTY_ZOE_RECALLED",
            "active_actor_flag_false",
            {
                evidence = primary.deployment_route
                    or ACTOR_FLAG_DEPLOYMENT_ROUTE,
            }
        )
    end
    return primary
end

function ZoeObserver:scan()
    self.scan_count = self.scan_count + 1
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
        trainer = self.ue:find_first("PalPlayerCharacter")
        if trainer.ok then
            self.cached_trainer = trainer.value
        end
    end
    if not self:observe_result("trainer", trainer) then
        self.cached_trainer = nil
        self.controller_address = nil
        self:reset_initial_baseline("world_unavailable")
        self:transition("WAITING_FOR_WORLD", trainer.code)
        return Result.ok(false, "world_not_ready", "zoe_observer_scan")
    end

    local controller = self.ue:method_object(
        trainer.value,
        "GetController"
    )
    self:emit_controller_probe(trainer.value, controller)
    if not self:observe_result("controller", controller) then
        self.controller_address = nil
        self:reset_initial_baseline("controller_unavailable")
        self:transition("WAITING_FOR_CONTROLLER", controller.code)
        return Result.ok(false, "controller_not_ready", "zoe_observer_scan")
    end
    self:emit_controller_route(controller.value)

    local controller_address = self.ue:address(controller.value)
    if not self:observe_result("controller_address", controller_address) then
        self.controller_address = nil
        self:reset_initial_baseline("controller_address_unavailable")
        self:transition("WAITING_FOR_CONTROLLER", controller_address.code)
        return Result.ok(false, "controller_not_ready", "zoe_observer_scan")
    end
    local controller_key = tostring(controller_address.value)
    if self.controller_address ~= controller_key then
        self.controller_address = controller_key
        self:reset_initial_baseline("controller_changed")
    end

    local holder_class = self:get_holder_class()
    if not self:observe_result("holder_class", holder_class) then
        self:reset_initial_candidate(true)
        self:transition("WAITING_FOR_HOLDER_CLASS", holder_class.code)
        return Result.ok(false, "holder_class_not_ready", "zoe_observer_scan")
    end
    local holder = self.ue:method_object(
        controller.value,
        "GetComponentByClass",
        holder_class.value
    )
    if not self:observe_result("holder", holder) then
        self:reset_initial_candidate(true)
        self:transition("WAITING_FOR_HOLDER", holder.code)
        return Result.ok(false, "holder_not_ready", "zoe_observer_scan")
    end

    local seen = {}
    for slot_index = 0, 4 do
        local handle = self.ue:method(
            holder.value,
            "GetOtomoIndividualHandle",
            nil,
            slot_index
        )
        if self:observe_result("slot_" .. slot_index, handle)
            and handle.value ~= nil
        then
            local observation = self:read_zoe_handle(handle.value, slot_index)
            if observation ~= nil then
                seen[observation.handle_address] = observation
            end
        end
    end
    if not self:apply_spawned_actor_evidence(holder.value, seen) then
        self:apply_spawned_handle_evidence(holder.value, seen)
    end
    local primary = self:commit_observation(seen)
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
    return Result.ok(
        {
            controller = controller.value,
            holder = holder.value,
            trainer = trainer.value,
            zoe_actor = primary and primary.actor or nil,
            zoe_candidates = candidates,
            zoe_handle = primary and primary.handle or nil,
            zoe_parameter = primary and primary.parameter or nil,
            zoe_primary_handle = primary and primary.handle_address or nil,
        },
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
    self.root.zoe = {
        state = "STOPPED",
        handles = {},
        handle_count = 0,
        primary_handle = nil,
        actor_address = nil,
        deployment_active = nil,
        deployment_baseline_committed = false,
        deployment_baseline_reset_reason = reason or "clear",
        deployment_route = nil,
    }
    self.root.observation_context = nil
    self.state = "STOPPED"
    return Result.ok(reason or "clear", "observer_cleared", "zoe_observer_clear")
end

return ZoeObserver
