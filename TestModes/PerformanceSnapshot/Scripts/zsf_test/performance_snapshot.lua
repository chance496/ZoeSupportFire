local PerformanceSnapshot = {}
PerformanceSnapshot.__index = PerformanceSnapshot

PerformanceSnapshot.COMMAND = "zsf_perf_snapshot"
PerformanceSnapshot.LINE_PREFIX = "ZSF_PERF_SNAPSHOT_V1 "

local CONTROLLER_KEY = "__ZSFPerformanceSnapshotControllerV1"
local NATIVE_ON_UPDATE_CALLBACK = "ZSF_NativePerformanceOnUpdateWorkV1"
local WARMUP_CLASS = "BP_ZSFAssetWarmup_C"
local HELICOPTER_STATES = {
    ABSENT = true,
    APPROACHING = true,
    BOARDING = true,
    MOUNTED = true,
    DISMOUNTING = true,
    RETURNING = true,
    DESTROYED = true,
}

local function packed_call(callable, ...)
    return table.pack(callable(...))
end

local function restore_packed(values)
    return table.unpack(values, 1, values.n)
end

local function non_negative_integer(value)
    return math.max(0, math.floor(tonumber(value) or 0))
end

local function rounded_non_negative_number(value)
    local number = tonumber(value) or 0
    if number ~= number or number == math.huge or number == -math.huge then
        number = 0
    end
    number = math.max(0, number)
    return math.floor(number * 1000 + 0.5) / 1000
end

local function ok_result(value, code, source)
    return {
        ok = true,
        value = value,
        code = code,
        source = source,
    }
end

local function err_result(code, message, source)
    return {
        ok = false,
        code = code,
        error = message,
        source = source,
    }
end

local function count_registry(registry, method)
    if type(registry) ~= "table" or type(registry[method]) ~= "function" then
        return 0
    end
    local ok, value = pcall(registry[method], registry)
    return ok and non_negative_integer(value) or 0
end

local function result_did_schedule(result)
    return type(result) == "table"
        and result.ok == true
        and result.value ~= false
end

local function json_string(value)
    local text = tostring(value)
    text = text:gsub("\\", "\\\\")
        :gsub('"', '\\"')
        :gsub("\b", "\\b")
        :gsub("\f", "\\f")
        :gsub("\n", "\\n")
        :gsub("\r", "\\r")
        :gsub("\t", "\\t")
    return '"' .. text .. '"'
end

local function json_value(value)
    if type(value) == "boolean" then
        return value and "true" or "false"
    end
    if type(value) == "number" then
        if value ~= value or value == math.huge or value == -math.huge then
            return "null"
        end
        return tostring(value)
    end
    if value == nil then
        return "null"
    end
    return json_string(value)
end

local function encode_flat_json(fields)
    local keys = {}
    for key in pairs(fields) do
        keys[#keys + 1] = key
    end
    table.sort(keys)
    local encoded = {}
    for _, key in ipairs(keys) do
        encoded[#encoded + 1] = json_string(key)
            .. ":" .. json_value(fields[key])
    end
    return "{" .. table.concat(encoded, ",") .. "}"
end

local function state_key(state)
    local name = tostring(state or "UNKNOWN"):upper()
    return HELICOPTER_STATES[name] and name:lower() or "unknown"
end

local function valid_object(service, object)
    if object == nil then
        return false
    end
    local ue = type(service) == "table" and service.ue or nil
    if type(ue) ~= "table" or type(ue.is_valid) ~= "function" then
        return true
    end
    local ok, result = pcall(ue.is_valid, ue, object)
    return ok and type(result) == "table" and result.ok == true
end

local function read_actor_number(service, member)
    local actor = type(service) == "table" and service.actor or nil
    local ue = type(service) == "table" and service.ue or nil
    if actor == nil or type(ue) ~= "table" or type(ue.member) ~= "function" then
        return nil
    end
    local ok, result = pcall(
        ue.member,
        ue,
        actor,
        member,
        function(value)
            return tonumber(value) ~= nil, "expected a numeric counter"
        end
    )
    if not ok or type(result) ~= "table" or result.ok ~= true then
        return nil
    end
    return non_negative_integer(result.value)
end

local function new_metrics()
    return {
        global_hook_entry_count = 0,
        global_hook_entry_before_count = 0,
        global_hook_entry_after_count = 0,
        global_hook_processed_count = 0,
        global_hook_processed_before_count = 0,
        global_hook_processed_after_count = 0,
        module_require_ms = 0,
        module_require_ratio_pct = 0,
        runtime_start_ms = 0,
        total_deferred_ms = 0,
        helicopter_ticks = {
            absent = 0,
            approaching = 0,
            boarding = 0,
            mounted = 0,
            dismounting = 0,
            returning = 0,
            destroyed = 0,
            unknown = 0,
        },
        native_on_update_publish_count = 0,
        native_on_update_work_count = 0,
        voice_ambient_wake_count = 0,
        voice_deadline_wake_count = 0,
        voice_event_wake_count = 0,
    }
end

function PerformanceSnapshot.prepare(environment)
    local scope = environment or _G
    local previous = rawget(scope, CONTROLLER_KEY)
    if type(previous) == "table" and type(previous.cleanup) == "function" then
        pcall(previous.cleanup, previous, "profile_reprepared")
    end

    local self = setmetatable({
        environment = scope,
        installed = false,
        metrics = new_metrics(),
        original_environment_register_hook = nil,
        original_helicopter_tick = nil,
        original_native_on_update_callback = nil,
        original_voice_deadline = nil,
        original_voice_observation = nil,
        root = nil,
        sink = nil,
    }, PerformanceSnapshot)

    self:install_native_on_update_counter()
    self:wrap_global_hook_api()
    rawset(scope, CONTROLLER_KEY, self)
    return self
end

function PerformanceSnapshot:set_deferred_profile(profile)
    local values = type(profile) == "table" and profile or {}
    local module_require_ms = rounded_non_negative_number(
        values.module_require_ms
    )
    local runtime_start_ms = rounded_non_negative_number(
        values.runtime_start_ms
    )
    local total_deferred_ms = rounded_non_negative_number(
        values.total_deferred_ms
    )
    local ratio = 0
    if total_deferred_ms > 0 then
        ratio = rounded_non_negative_number(
            module_require_ms / total_deferred_ms * 100
        )
    end
    self.metrics.module_require_ms = module_require_ms
    self.metrics.runtime_start_ms = runtime_start_ms
    self.metrics.total_deferred_ms = total_deferred_ms
    self.metrics.module_require_ratio_pct = ratio
    return true
end

-- 콘솔 키와 UE4SS 키바인드가 모두 동작하지 않는 설치가 확인되어, 측정
-- 빌드는 사람 입력 없이 주기적으로 스스로 한 줄을 낸다. 게임 상태는 읽기
-- 전용 그대로다. os.clock 기준 60초 간격이며, 타이머 검사는 이미 돌고 있는
-- 콜백(네이티브 on_update 통지, 전역 훅 카운터)에 얹혀 별도 루프를 만들지
-- 않는다.
local AUTO_EMIT_SECONDS = 60

function PerformanceSnapshot:maybe_auto_emit()
    if self.installed ~= true
        or type(self.root) ~= "table"
        or self.root.active ~= true
    then
        return false
    end
    local now = os.clock()
    if self.next_auto_emit_at == nil then
        self.next_auto_emit_at = now + AUTO_EMIT_SECONDS
        return false
    end
    if now < self.next_auto_emit_at then
        return false
    end
    self.next_auto_emit_at = now + AUTO_EMIT_SECONDS
    pcall(self.emit_once, self)
    return true
end

function PerformanceSnapshot:install_native_on_update_counter()
    local scope = self.environment
    self.original_native_on_update_callback =
        rawget(scope, NATIVE_ON_UPDATE_CALLBACK)
    self.native_on_update_callback = function(cumulative_work)
        local value = non_negative_integer(cumulative_work)
        self.metrics.native_on_update_work_count = math.max(
            self.metrics.native_on_update_work_count,
            value
        )
        self.metrics.native_on_update_publish_count =
            self.metrics.native_on_update_publish_count + 1
        self:maybe_auto_emit()
        return true
    end
    rawset(scope, NATIVE_ON_UPDATE_CALLBACK, self.native_on_update_callback)
end

function PerformanceSnapshot:wrap_global_hook_api()
    local scope = self.environment
    local original = rawget(scope, "RegisterHook")
    if type(original) ~= "function" then
        return
    end
    self.original_environment_register_hook = original
    local function counted(phase, callback)
        if type(callback) ~= "function" then
            return nil
        end
        return function(...)
            self.metrics.global_hook_entry_count =
                self.metrics.global_hook_entry_count + 1
            local field = "global_hook_entry_" .. phase .. "_count"
            self.metrics[field] = self.metrics[field] + 1
            local runtime = rawget(scope, "ZoeSupportFireRuntimeV1")
            if type(runtime) == "table" and runtime.active == true then
                self.metrics.global_hook_processed_count =
                    self.metrics.global_hook_processed_count + 1
                local processed = "global_hook_processed_" .. phase .. "_count"
                self.metrics[processed] = self.metrics[processed] + 1
            end
            -- 네이티브 on_update 통지가 오지 않는 환경에서도 자동 보고가
            -- 나가도록 훅 발화 시점에도 같은 타이머를 검사한다.
            self:maybe_auto_emit()
            return callback(...)
        end
    end
    self.environment_register_hook_wrapper = function(path, before, after)
        return original(
            path,
            counted("before", before),
            counted("after", after)
        )
    end
    rawset(scope, "RegisterHook", self.environment_register_hook_wrapper)
end

function PerformanceSnapshot:wrap_helicopter_tick(root)
    local service = root.helicopter_service
    if type(service) ~= "table" or type(service.tick) ~= "function" then
        return
    end
    self.original_helicopter_tick = service.tick
    self.helicopter_tick_wrapper = function(instance, ...)
        if instance.active == true then
            local key = state_key(instance.state)
            self.metrics.helicopter_ticks[key] =
                self.metrics.helicopter_ticks[key] + 1
        end
        local returned = packed_call(self.original_helicopter_tick, instance, ...)
        return restore_packed(returned)
    end
    service.tick = self.helicopter_tick_wrapper
end

function PerformanceSnapshot:wrap_voice_wakes(root)
    if type(root.schedule_voice_observation) == "function" then
        self.original_voice_observation = root.schedule_voice_observation
        self.voice_observation_wrapper = function(
            instance,
            delay_ms,
            exact_event,
            reason
        )
            local returned = packed_call(
                self.original_voice_observation,
                instance,
                delay_ms,
                exact_event,
                reason
            )
            if result_did_schedule(returned[1]) then
                local field = exact_event == true
                    and "voice_event_wake_count"
                    or "voice_ambient_wake_count"
                self.metrics[field] = self.metrics[field] + 1
            end
            return restore_packed(returned)
        end
        root.schedule_voice_observation = self.voice_observation_wrapper
    end
    if type(root.schedule_voice_deadline) == "function" then
        self.original_voice_deadline = root.schedule_voice_deadline
        self.voice_deadline_wrapper = function(instance, ...)
            local returned = packed_call(
                self.original_voice_deadline,
                instance,
                ...
            )
            if result_did_schedule(returned[1]) then
                self.metrics.voice_deadline_wake_count =
                    self.metrics.voice_deadline_wake_count + 1
            end
            return restore_packed(returned)
        end
        root.schedule_voice_deadline = self.voice_deadline_wrapper
    end
end

function PerformanceSnapshot:find_warmup_actor_count(api, service)
    if type(api) ~= "table" or type(api.FindAllOf) ~= "function" then
        return -1
    end
    local ok, actors = pcall(api.FindAllOf, WARMUP_CLASS)
    if not ok or type(actors) ~= "table" then
        return -1
    end
    local total = 0
    for _, actor in ipairs(actors) do
        if valid_object(service, actor) then
            total = total + 1
        end
    end
    return total
end

function PerformanceSnapshot:collect()
    local root = self.root or {}
    local helicopter = type(root.helicopter) == "table" and root.helicopter or {}
    local voice = type(root.voice) == "table" and root.voice or {}
    local warmup = type(root.asset_warmup) == "table"
        and root.asset_warmup or {}
    local dodge = type(root.dodge_counter) == "table"
        and root.dodge_counter or {}
    local warmup_service = root.asset_warmup_service
    local core_requests = read_actor_number(
        warmup_service,
        "core_requested_count"
    )
    local voice_requests = read_actor_number(
        warmup_service,
        "voice_requested_count"
    )
    local request_counters_available = core_requests ~= nil
        and voice_requests ~= nil
    local fields = {
        schema_version = 1,
        profile = "LOCAL_READ_ONLY_PERFORMANCE_SNAPSHOT",
        runtime_generation = non_negative_integer(root.runtime_generation),
        module_require_ms = self.metrics.module_require_ms,
        runtime_start_ms = self.metrics.runtime_start_ms,
        total_deferred_ms = self.metrics.total_deferred_ms,
        module_require_ratio_pct = self.metrics.module_require_ratio_pct,

        party_scan_count = non_negative_integer(root.party_scan_count),
        party_watchdog_wake_count = non_negative_integer(
            root.party_watchdog_wake_count
        ),
        party_watchdog_halt_count = non_negative_integer(
            root.party_watchdog_halt_count
        ),

        helicopter_tick_count = non_negative_integer(helicopter.tick_count),
        helicopter_tick_wake_count = non_negative_integer(
            helicopter.tick_wake_count
        ),
        helicopter_tick_halt_count = non_negative_integer(
            helicopter.tick_halt_count
        ),
        helicopter_tick_absent_count = self.metrics.helicopter_ticks.absent,
        helicopter_tick_approaching_count =
            self.metrics.helicopter_ticks.approaching,
        helicopter_tick_boarding_count = self.metrics.helicopter_ticks.boarding,
        helicopter_tick_mounted_count = self.metrics.helicopter_ticks.mounted,
        helicopter_tick_dismounting_count =
            self.metrics.helicopter_ticks.dismounting,
        helicopter_tick_returning_count = self.metrics.helicopter_ticks.returning,
        helicopter_tick_destroyed_count = self.metrics.helicopter_ticks.destroyed,
        helicopter_tick_unknown_count = self.metrics.helicopter_ticks.unknown,

        voice_event_wake_count = self.metrics.voice_event_wake_count,
        voice_ambient_wake_count = self.metrics.voice_ambient_wake_count,
        voice_deadline_wake_count = self.metrics.voice_deadline_wake_count,
        voice_event_tick_count = non_negative_integer(root.voice_event_tick_count),
        voice_ambient_tick_count = non_negative_integer(
            root.voice_ambient_tick_count
        ),
        voice_deadline_tick_count = non_negative_integer(
            root.voice_deadline_tick_count
        ),
        voice_director_event_work_count = non_negative_integer(voice.event_ticks),
        voice_director_ambient_work_count = non_negative_integer(
            voice.ambient_ticks
        ),
        voice_director_deadline_work_count = non_negative_integer(
            voice.deadline_ticks
        ),

        target_fallback_probe_count = non_negative_integer(root.target_probe_count),
        target_fallback_probe_wake_count = non_negative_integer(
            root.target_probe_wake_count
        ),
        target_fallback_probe_halt_count = non_negative_integer(
            root.target_probe_halt_count
        ),

        warmup_actor_find_all_count = self:find_warmup_actor_count(
            self.api,
            warmup_service
        ),
        warmup_actor_owned_count = valid_object(
            warmup_service,
            type(warmup_service) == "table" and warmup_service.actor or nil
        ) and 1 or 0,
        warmup_actor_spawn_count = non_negative_integer(warmup.spawn_count),
        warmup_poll_count = non_negative_integer(warmup.poll_count),
        warmup_core_poll_count = non_negative_integer(warmup.core_poll_count),
        warmup_voice_poll_count = non_negative_integer(warmup.voice_poll_count),
        warmup_asset_request_counters_available = request_counters_available,
        warmup_core_asset_request_count = core_requests or -1,
        warmup_voice_asset_request_count = voice_requests or -1,
        warmup_asset_request_count = request_counters_available
            and (core_requests + voice_requests) or -1,
        warmup_loaded_asset_count = non_negative_integer(warmup.loaded_assets),

        delayed_action_active_count = count_registry(root.actions, "count"),
        delayed_action_retired_count = count_registry(
            root.actions,
            "retired_count"
        ),
        delayed_action_retired_prune_count = non_negative_integer(
            type(root.actions) == "table"
                and root.actions.retired_prune_entries or 0
        ),

        global_hook_entry_count = self.metrics.global_hook_entry_count,
        global_hook_entry_before_count =
            self.metrics.global_hook_entry_before_count,
        global_hook_entry_after_count =
            self.metrics.global_hook_entry_after_count,
        global_hook_processed_count = self.metrics.global_hook_processed_count,
        global_hook_processed_before_count =
            self.metrics.global_hook_processed_before_count,
        global_hook_processed_after_count =
            self.metrics.global_hook_processed_after_count,

        native_full_lua_damage_decision_count = non_negative_integer(
            dodge.native_bridge_full_lua_decisions
        ),
        native_damage_route_entry_count = non_negative_integer(
            dodge.native_bridge_route_callbacks
        ),
        native_popup_hook_event_count = non_negative_integer(
            dodge.damage_popup_candidates
        ),
        native_popup_full_lua_decision_count = non_negative_integer(
            dodge.damage_popup_detected
        ),
        native_popup_suppressed_count = non_negative_integer(
            dodge.damage_popup_suppressed
        ),
        native_on_update_work_count = self.metrics.native_on_update_work_count,
        native_on_update_publish_count =
            self.metrics.native_on_update_publish_count,
    }
    return fields
end

function PerformanceSnapshot:emit_once()
    local ok, fields = pcall(self.collect, self)
    local line
    if ok then
        line = self.LINE_PREFIX .. encode_flat_json(fields)
    else
        line = self.LINE_PREFIX .. encode_flat_json({
            schema_version = 1,
            snapshot_error = tostring(fields),
        })
    end
    self.sink(line)
    return true
end

function PerformanceSnapshot:install(root, api, sink)
    if self.installed == true then
        return ok_result(false, "performance_snapshot_already_installed", "snapshot")
    end
    if type(root) ~= "table" or type(root.hooks) ~= "table"
        or type(root.hooks.register_resource) ~= "function"
    then
        return err_result(
            "performance_snapshot_root_unavailable",
            "runtime hook registry is required",
            "snapshot"
        )
    end
    if type(api) ~= "table" then
        return err_result(
            "performance_snapshot_api_unavailable",
            "api capture table is required",
            "snapshot"
        )
    end
    if type(sink) ~= "function" then
        return err_result(
            "performance_snapshot_sink_unavailable",
            "one-line output sink is required",
            "snapshot"
        )
    end

    self.root = root
    self.api = api
    self.sink = sink
    self:wrap_helicopter_tick(root)
    self:wrap_voice_wakes(root)

    local handler = function()
        if root.active == true then
            return self:emit_once()
        end
        return true
    end
    -- 이 설치본의 UE4SS 에는 UnregisterConsoleCommandHandler 가 없다.
    -- 콘솔 명령은 등록·해제 API 가 모두 있을 때만 선택적으로 걸고, 없으면
    -- 키바인드와 자동 보고만으로 동작한다.
    self.command_installed = false
    if type(api.RegisterConsoleCommandHandler) == "function"
        and type(api.UnregisterConsoleCommandHandler) == "function"
    then
        local command = root.hooks:register_resource(
            "local_performance_snapshot_command",
            "command",
            function()
                return api.RegisterConsoleCommandHandler(self.COMMAND, handler)
            end,
            function()
                return api.UnregisterConsoleCommandHandler(self.COMMAND)
            end,
            function(value)
                return value ~= false, "console command registration was rejected"
            end,
            function(value)
                return value ~= false, "console command unregistration was rejected"
            end
        )
        if not command.ok then
            self:cleanup("command_registration_failed")
            return command
        end
        self.command_installed = true
    end
    -- 콘솔을 열 수 없는 환경(게임 내 콘솔 키가 동작하지 않는 설치)을 위한
    -- 보조 입력. F8 한 번이 콘솔 명령 한 번과 동일하다. UE4SS 에는 키바인드
    -- 해제 API 가 없지만 handler 가 root.active 를 검사하므로 teardown 후의
    -- 키 입력은 아무것도 출력하지 않는다. 등록 자체는 침묵한다.
    self.keybind_installed = false
    local register_key_bind = rawget(self.environment, "RegisterKeyBind")
    local key_enum = rawget(self.environment, "Key")
    if type(register_key_bind) == "function"
        and type(key_enum) == "table"
        and key_enum.F8 ~= nil
    then
        self.keybind_installed = pcall(register_key_bind, key_enum.F8, handler)
    end
    local cleanup = root.hooks:register_resource(
        "zz_local_performance_snapshot_cleanup",
        "test_profile",
        function()
            return true
        end,
        function()
            self:cleanup("runtime_teardown")
            return true
        end,
        function(value)
            return value == true, "cleanup lease was not installed"
        end,
        function(value)
            return value == true, "cleanup lease was not released"
        end
    )
    if not cleanup.ok then
        root.hooks:unregister(
            "local_performance_snapshot_command",
            "cleanup_registration_failed"
        )
        self:cleanup("cleanup_registration_failed")
        return cleanup
    end
    self.installed = true
    return ok_result(true, "performance_snapshot_installed", "snapshot")
end

function PerformanceSnapshot:cleanup(_reason)
    local root = self.root
    if type(root) == "table" then
        if root.schedule_voice_observation == self.voice_observation_wrapper then
            root.schedule_voice_observation = self.original_voice_observation
        end
        if root.schedule_voice_deadline == self.voice_deadline_wrapper then
            root.schedule_voice_deadline = self.original_voice_deadline
        end
        local service = root.helicopter_service
        if type(service) == "table"
            and service.tick == self.helicopter_tick_wrapper
        then
            service.tick = self.original_helicopter_tick
        end
    end
    local scope = self.environment
    if rawget(scope, "RegisterHook") == self.environment_register_hook_wrapper then
        rawset(scope, "RegisterHook", self.original_environment_register_hook)
    end
    if rawget(scope, NATIVE_ON_UPDATE_CALLBACK)
        == self.native_on_update_callback
    then
        rawset(
            scope,
            NATIVE_ON_UPDATE_CALLBACK,
            self.original_native_on_update_callback
        )
    end
    if rawget(scope, CONTROLLER_KEY) == self then
        rawset(scope, CONTROLLER_KEY, nil)
    end
    self.installed = false
    return true
end

return PerformanceSnapshot
