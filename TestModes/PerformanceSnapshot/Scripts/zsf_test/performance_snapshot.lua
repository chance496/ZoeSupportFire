local PerformanceSnapshot = {}
PerformanceSnapshot.__index = PerformanceSnapshot

PerformanceSnapshot.COMMAND = "zsf_perf_snapshot"
PerformanceSnapshot.LINE_PREFIX = "ZSF_PERF_SNAPSHOT_V1 "
PerformanceSnapshot.PROFILE_SEMANTICS = "shipping_parity"
PerformanceSnapshot.DIAGNOSTIC_GATES_ENABLED = false

local CONTROLLER_KEY = "__ZSFPerformanceSnapshotControllerV1"
local NATIVE_ON_UPDATE_CALLBACK = "ZSF_NativePerformanceOnUpdateWorkV1"
local MACHINEGUN_TEST_HOLD_SECONDS = 1.2
local WARMUP_CLASS = "BP_ZSFAssetWarmup_C"
local HELICOPTER_STATE_ORDER = {
    "absent",
    "approaching",
    "boarding",
    "mounted",
    "dismounting",
    "returning",
    "destroyed",
    "unknown",
}
local HELICOPTER_STATES = {
    ABSENT = true,
    APPROACHING = true,
    BOARDING = true,
    MOUNTED = true,
    DISMOUNTING = true,
    RETURNING = true,
    DESTROYED = true,
}
local TIMED_SERVICE_METHODS = {
    {
        key = "helicopter_tick",
        method = "tick",
    },
    {
        key = "native_ride_state",
        method = "is_native_ride_active",
    },
    {
        key = "native_ride_marker_state",
        method = "rider_marker_state",
    },
    {
        key = "mounted_context_availability",
        method = "is_zoe_available_for_session",
    },
    {
        key = "mounted_ai_tick_guard",
        method = "enforce_mounted_ai_action_component_tick",
    },
    {
        key = "mounted_heading_sync",
        method = "sync_mounted_pawn_heading",
    },
    {
        key = "mounted_heading_source",
        method = "mounted_map_heading",
    },
    {
        key = "mounted_control_watchdog",
        method = "observe_mounted_control_ownership",
    },
    {
        key = "mounted_combat_context_refresh",
        method = "try_prepare_mounted_combat_context",
    },
    {
        key = "mounted_combat_context_cache",
        method = "cache_mounted_combat_context",
    },
    {
        key = "mounted_player_shoot_guard",
        method = "refresh_mounted_player_shoot_blocks",
    },
    {
        key = "mounted_zoe_shoot_guard",
        method = "refresh_mounted_zoe_shoot_block",
    },
    {
        key = "mounted_machinegun_component_ensure",
        method = "ensure_mounted_machinegun_component",
    },
    {
        key = "mounted_interact_adapter",
        method = "update_mounted_interact_adapter",
    },
    {
        key = "mounted_interact_input_state",
        method = "primary_interact_input_state",
    },
    {
        key = "mounted_interact_mapping",
        method = "primary_interact_keys",
    },
    {
        key = "mounted_interact_enable_repair",
        method = "clear_mounted_interact_disable_flags",
    },
    {
        key = "mounted_ride_interact_enable",
        method = "ensure_ride_interact_enabled",
    },
    {
        key = "ride_target_watchdog",
        method = "observe_native_ride_target_override",
    },
    {
        key = "mounted_interact_census",
        method = "emit_mounted_interact_census",
    },
    {
        key = "machinegun_input_poll",
        method = "update_mounted_machinegun_input",
    },
    {
        key = "machinegun_mapping_refresh",
        method = "refresh_mounted_machinegun_fire_mapping",
    },
    {
        key = "machinegun_input_state",
        method = "mounted_machinegun_fire_input_down",
    },
    {
        key = "machinegun_fire_loop_20ms",
        method = "run_mounted_machinegun_due_steps",
    },
    {
        key = "machinegun_aim_update",
        method = "update_mounted_machinegun_aim",
    },
    {
        key = "machinegun_aim_trace",
        method = "trace_machinegun_aim_point",
    },
    {
        key = "bonus_rocket_processing",
        method = "process_pending_machinegun_shots",
    },
    {
        key = "bonus_rocket_spawn",
        method = "spawn_bonus_rocket",
    },
}
local TIMED_SCOPE_ORDER = {
    "helicopter_tick",
    "native_ride_state",
    "native_ride_marker_state",
    "mounted_context_availability",
    "mounted_ai_tick_guard",
    "mounted_heading_sync",
    "mounted_heading_source",
    "mounted_control_watchdog",
    "mounted_combat_context_refresh",
    "mounted_combat_context_cache",
    "mounted_player_shoot_guard",
    "mounted_zoe_shoot_guard",
    "mounted_machinegun_component_ensure",
    "mounted_interact_adapter",
    "mounted_interact_input_state",
    "mounted_interact_mapping",
    "mounted_interact_enable_repair",
    "mounted_ride_interact_enable",
    "ride_target_watchdog",
    "mounted_interact_census",
    "machinegun_input_poll",
    "machinegun_mapping_refresh",
    "machinegun_input_state",
    "machinegun_fire_loop_20ms",
    "machinegun_aim_update",
    "machinegun_aim_trace",
    "shootbullet_dispatch",
    "bonus_rocket_processing",
    "bonus_rocket_spawn",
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

local function read_clock(clock)
    if type(clock) ~= "function" then
        return nil
    end
    local ok, value = pcall(clock)
    value = ok and tonumber(value) or nil
    if value == nil or value ~= value
        or value == math.huge or value == -math.huge
    then
        return nil
    end
    return value
end

local function new_timing_stat()
    return {
        calls = 0,
        errors = 0,
        max_seconds = 0.0,
        total_seconds = 0.0,
    }
end

local function new_timing_scope()
    local states = {}
    for _, state in ipairs(HELICOPTER_STATE_ORDER) do
        states[state] = new_timing_stat()
    end
    return {
        instrumented = false,
        states = states,
        total = new_timing_stat(),
    }
end

local function new_timing_metrics()
    local timing = {}
    for _, key in ipairs(TIMED_SCOPE_ORDER) do
        timing[key] = new_timing_scope()
    end
    return timing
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
        timing = new_timing_metrics(),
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

    local clock = rawget(scope, "__ZSFPerformanceSnapshotClock")
    if type(clock) ~= "function" then
        clock = type(os) == "table" and os.clock or nil
    end
    local profile_started_at = read_clock(clock)
    local self = setmetatable({
        clock = clock,
        clock_supported = profile_started_at ~= nil,
        environment = scope,
        installed = false,
        machinegun_test_fire_activation_count = 0,
        machinegun_test_fire_until = nil,
        machinegun_test_keybind_installed = false,
        metrics = new_metrics(),
        original_environment_register_hook = nil,
        original_native_on_update_callback = nil,
        original_voice_deadline = nil,
        original_voice_observation = nil,
        profile_started_at = profile_started_at,
        root = nil,
        root_diagnostic_override = nil,
        service_method_originals = {},
        service_method_wrappers = {},
        sink = nil,
        snapshot_serial = 0,
        ue_method_original = nil,
        ue_method_wrapper = nil,
    }, PerformanceSnapshot)

    self:install_native_on_update_counter()
    self:wrap_global_hook_api()
    rawset(scope, CONTROLLER_KEY, self)
    return self
end

function PerformanceSnapshot:clock_now()
    return read_clock(self.clock)
end

function PerformanceSnapshot:record_timing(key, state, started_at, failed)
    local scope = self.metrics.timing[key]
    if type(scope) ~= "table" then
        return false
    end
    local finished_at = self:clock_now()
    local elapsed = 0.0
    if started_at ~= nil and finished_at ~= nil then
        elapsed = math.max(0.0, finished_at - started_at)
    end
    local state_name = state_key(state)
    local state_stat = scope.states[state_name] or scope.states.unknown
    for _, stat in ipairs({ scope.total, state_stat }) do
        stat.calls = stat.calls + 1
        stat.total_seconds = stat.total_seconds + elapsed
        stat.max_seconds = math.max(stat.max_seconds, elapsed)
        if failed == true then
            stat.errors = stat.errors + 1
        end
    end
    return true
end

function PerformanceSnapshot:machinegun_test_input_active(now)
    if self.installed ~= true
        or type(self.root) ~= "table"
        or self.root.active ~= true
    then
        return false
    end
    now = tonumber(now) or self:clock_now()
    local deadline = tonumber(self.machinegun_test_fire_until)
    if now == nil or deadline == nil then
        return false
    end
    if now >= deadline then
        self.machinegun_test_fire_until = nil
        return false
    end
    return true
end

function PerformanceSnapshot:activate_machinegun_test_hold()
    if self.installed ~= true
        or rawget(self.environment, CONTROLLER_KEY) ~= self
        or type(self.root) ~= "table"
        or self.root.active ~= true
    then
        return false
    end
    local service = self.root.helicopter_service
    if type(service) ~= "table" or state_key(service.state) ~= "mounted" then
        return false
    end
    local now = self:clock_now()
    if now == nil then
        return false
    end
    local deadline = tonumber(self.machinegun_test_fire_until)
    if deadline ~= nil and now < deadline then
        return false
    end
    self.machinegun_test_fire_until = now + MACHINEGUN_TEST_HOLD_SECONDS
    self.machinegun_test_fire_activation_count =
        self.machinegun_test_fire_activation_count + 1
    return true
end

local function returned_error(returned)
    local first = type(returned) == "table" and returned[1] or nil
    return type(first) == "table" and first.ok == false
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
    local now = self:clock_now()
    if now == nil then
        return false
    end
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

function PerformanceSnapshot:wrap_helicopter_service(root)
    local service = root.helicopter_service
    if type(service) ~= "table" then
        return
    end

    for _, definition in ipairs(TIMED_SERVICE_METHODS) do
        local method_name = definition.method
        local metric_key = definition.key
        local original = service[method_name]
        local metric = self.metrics.timing[metric_key]
        if type(original) == "function" then
            metric.instrumented = true
            local raw_original = rawget(service, method_name)
            self.service_method_originals[method_name] = {
                had_raw_value = raw_original ~= nil,
                raw_value = raw_original,
                resolved_value = original,
            }
            local wrapper = function(instance, ...)
                local sampled_state = state_key(instance.state)
                if metric_key == "helicopter_tick"
                    and instance.active == true
                then
                    self.metrics.helicopter_ticks[sampled_state] =
                        self.metrics.helicopter_ticks[sampled_state] + 1
                end
                local started_at = self:clock_now()
                local synthetic_input = metric_key == "machinegun_input_state"
                    and self:machinegun_test_input_active(started_at)
                local returned = synthetic_input
                    and table.pack(true)
                    or packed_call(original, instance, ...)
                self:record_timing(
                    metric_key,
                    sampled_state,
                    started_at,
                    returned_error(returned)
                )
                return restore_packed(returned)
            end
            self.service_method_wrappers[method_name] = wrapper
            rawset(service, method_name, wrapper)
        end
    end

    local ue = service.ue
    local original_ue_method = type(ue) == "table" and ue.method or nil
    if type(original_ue_method) ~= "function" then
        return
    end
    local raw_original = rawget(ue, "method")
    self.ue_method_original = {
        had_raw_value = raw_original ~= nil,
        owner = ue,
        raw_value = raw_original,
        resolved_value = original_ue_method,
    }
    self.ue_method_wrapper = function(instance, object, method_name, ...)
        local is_mounted_shootbullet = method_name == "ShootBullet"
            and object ~= nil
            and object == service.mounted_machinegun_component
        if not is_mounted_shootbullet then
            return original_ue_method(instance, object, method_name, ...)
        end
        local started_at = self:clock_now()
        local returned = packed_call(
            original_ue_method,
            instance,
            object,
            method_name,
            ...
        )
        self:record_timing(
            "shootbullet_dispatch",
            service.state,
            started_at,
            returned_error(returned)
        )
        return restore_packed(returned)
    end
    rawset(ue, "method", self.ue_method_wrapper)
    self.metrics.timing.shootbullet_dispatch.instrumented = true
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
    local profile_elapsed_ms = 0
    local current_clock = self:clock_now()
    if current_clock ~= nil and self.profile_started_at ~= nil then
        profile_elapsed_ms = rounded_non_negative_number(
            (current_clock - self.profile_started_at) * 1000
        )
    end
    local fields = {
        schema_version = 1,
        profile = "LOCAL_READ_ONLY_PERFORMANCE_SNAPSHOT",
        profile_semantics = self.PROFILE_SEMANTICS,
        diagnostic_gates_enabled = self.DIAGNOSTIC_GATES_ENABLED,
        profile_elapsed_ms = profile_elapsed_ms,
        runtime_generation = non_negative_integer(root.runtime_generation),
        snapshot_serial = non_negative_integer(self.snapshot_serial),
        timing_clock = self.clock_supported and "os.clock" or "unavailable",
        timing_clock_supported = self.clock_supported,
        timing_schema_version = 1,
        helicopter_state = state_key(
            type(root.helicopter_service) == "table"
                and root.helicopter_service.state or nil
        ),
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

        snapshot_keybind_installed = self.keybind_installed == true,
        machinegun_test_keybind_installed = self.machinegun_test_keybind_installed == true,
        machinegun_test_fire_activation_count = non_negative_integer(
            self.machinegun_test_fire_activation_count
        ),
        machinegun_test_fire_active = self:machinegun_test_input_active(
            current_clock
        ),
        mounted_machinegun_fire_loop_starts = non_negative_integer(
            helicopter.mounted_machinegun_fire_loop_starts
        ),
        mounted_machinegun_fire_loop_stops = non_negative_integer(
            helicopter.mounted_machinegun_fire_loop_stops
        ),
        mounted_machinegun_trigger_releases = non_negative_integer(
            helicopter.mounted_machinegun_trigger_releases
        ),
        mounted_machinegun_direct_shots = non_negative_integer(
            helicopter.mounted_machinegun_direct_shots
        ),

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
    for _, scope_key in ipairs(TIMED_SCOPE_ORDER) do
        local timing = self.metrics.timing[scope_key]
        local prefix = "timing_" .. scope_key
        fields[prefix .. "_instrumented"] = timing.instrumented == true
        fields[prefix .. "_calls"] = timing.total.calls
        fields[prefix .. "_errors"] = timing.total.errors
        fields[prefix .. "_max_ms"] = rounded_non_negative_number(
            timing.total.max_seconds * 1000
        )
        fields[prefix .. "_total_ms"] = rounded_non_negative_number(
            timing.total.total_seconds * 1000
        )
        for _, state in ipairs(HELICOPTER_STATE_ORDER) do
            local stat = timing.states[state]
            if stat.calls > 0 then
                local state_prefix = prefix .. "_" .. state
                fields[state_prefix .. "_calls"] = stat.calls
                fields[state_prefix .. "_errors"] = stat.errors
                fields[state_prefix .. "_max_ms"] =
                    rounded_non_negative_number(stat.max_seconds * 1000)
                fields[state_prefix .. "_total_ms"] =
                    rounded_non_negative_number(stat.total_seconds * 1000)
            end
        end
    end
    return fields
end

function PerformanceSnapshot:emit_once()
    self.snapshot_serial = self.snapshot_serial + 1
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
    self.root_diagnostic_override = {
        had_raw_value = rawget(root, "performance_diagnostics_enabled") ~= nil,
        raw_value = rawget(root, "performance_diagnostics_enabled"),
    }
    -- Keep runtime counters enabled while forcing expensive, log-only
    -- helicopter diagnostics to the same state as the shipping OFF profile.
    -- Timing wrappers remain active and therefore measure the production path
    -- instead of a diagnostic path that users never run.
    rawset(
        root,
        "performance_diagnostics_enabled",
        self.DIAGNOSTIC_GATES_ENABLED
    )
    self:wrap_helicopter_service(root)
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
    -- 보조 입력. F8은 콘솔 명령 한 번과 동일하다. UE4SS 에는 키바인드
    -- 해제 API 가 없지만 handler 가 root.active 를 검사하므로 teardown 후의
    -- 키 입력은 아무것도 출력하지 않는다. 등록 자체는 침묵한다.
    self.keybind_installed = false
    local register_key_bind = rawget(self.environment, "RegisterKeyBind")
    local is_key_bind_registered = rawget(self.environment, "IsKeyBindRegistered")
    local key_enum = rawget(self.environment, "Key")
    local function register_unoccupied_key(key_name, callback)
        -- Check the bare key, not just a modifier chord: UE4SS may dispatch a
        -- different mod's unmodified binding even when modifiers are held.
        -- Missing/uncertain collision checks disable only this optional input.
        if type(register_key_bind) ~= "function"
            or type(is_key_bind_registered) ~= "function"
            or type(key_enum) ~= "table" or key_enum[key_name] == nil
        then
            return false
        end
        local checked, occupied = pcall(
            is_key_bind_registered, key_enum[key_name]
        )
        if checked ~= true or occupied ~= false then return false end
        local called, accepted = pcall(
            register_key_bind, key_enum[key_name], callback
        )
        return called == true and accepted ~= false
    end
    self.keybind_installed = register_unoccupied_key("F8", handler)
    -- Optional, test-profile-only held WeaponUse input. F7 is deliberately
    -- separate from the shipping-parity sample window: one press keeps the
    -- measured machine-gun input boundary true for 1.2 seconds, then the real
    -- release path stops the loop without a second timer or service mutation.
    local fire_handler = function()
        self:activate_machinegun_test_hold()
        return true
    end
    self.machinegun_test_keybind_installed = register_unoccupied_key(
        "F7", fire_handler
    )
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
    self.machinegun_test_fire_until = nil
    local root = self.root
    if type(root) == "table" then
        local diagnostic = self.root_diagnostic_override
        if type(diagnostic) == "table" then
            rawset(
                root,
                "performance_diagnostics_enabled",
                diagnostic.had_raw_value and diagnostic.raw_value or nil
            )
            self.root_diagnostic_override = nil
        end
        if root.schedule_voice_observation == self.voice_observation_wrapper then
            root.schedule_voice_observation = self.original_voice_observation
        end
        if root.schedule_voice_deadline == self.voice_deadline_wrapper then
            root.schedule_voice_deadline = self.original_voice_deadline
        end
        local service = root.helicopter_service
        if type(service) == "table" then
            for method_name, wrapper in pairs(
                self.service_method_wrappers or {}
            ) do
                if rawget(service, method_name) == wrapper then
                    local original = self.service_method_originals[method_name]
                    rawset(
                        service,
                        method_name,
                        original.had_raw_value and original.raw_value or nil
                    )
                end
            end
        end
        local ue_original = self.ue_method_original
        if type(ue_original) == "table"
            and type(ue_original.owner) == "table"
            and rawget(ue_original.owner, "method") == self.ue_method_wrapper
        then
            rawset(
                ue_original.owner,
                "method",
                ue_original.had_raw_value and ue_original.raw_value or nil
            )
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
