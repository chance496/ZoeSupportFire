local Profiler = require("zsf.profiler")
local Result = require("zsf.result")

local AsyncRegistry = {}
AsyncRegistry.__index = AsyncRegistry

-- DEBUG 필드 테이블(특히 count() O(n) 순회)을 레벨 확인 전에 조립하지
-- 않기 위한 가드. is_enabled 가 없는 로거(테스트 목)는 허용으로 본다.
local function log_enabled(logger, level)
    return type(logger) == "table"
        and (type(logger.is_enabled) ~= "function"
            or logger:is_enabled(level))
end

-- UE4SS removes delayed callbacks from its native EngineTick list after a
-- separate garbage-collection pass. Keep recently completed callbacks alive
-- briefly and cancelled callbacks through their original due time, otherwise
-- the native list can retain a registry id whose Lua function was reclaimed.
local COMPLETED_CALLBACK_GRACE_SECONDS = 10
local CANCELLED_CALLBACK_GRACE_SECONDS = 60

local function callback_clock()
    if type(os) ~= "table" or type(os.time) ~= "function" then
        return 0
    end
    local ok, value = pcall(os.time)
    return ok and tonumber(value) or 0
end

local function heap_push(heap, value)
    local index = #heap + 1
    heap[index] = value
    while index > 1 do
        local parent = math.floor(index / 2)
        if heap[parent] <= value then
            break
        end
        heap[index] = heap[parent]
        index = parent
    end
    heap[index] = value
end

local function heap_pop(heap)
    local first = heap[1]
    local last = table.remove(heap)
    if #heap == 0 then
        return first
    end
    local index = 1
    while true do
        local left = index * 2
        if left > #heap then
            break
        end
        local right = left + 1
        local child = right <= #heap and heap[right] < heap[left]
            and right or left
        if heap[child] >= last then
            break
        end
        heap[index] = heap[child]
        index = child
    end
    heap[index] = last
    return first
end

function AsyncRegistry.new(root, api, logger)
    return setmetatable({
        root = root,
        api = api,
        logger = logger,
        entries = {},
        retired_callbacks = {},
        retired_callback_count = 0,
        retired_buckets = {},
        retired_bucket_heap = {},
        retired_prune_entries = 0,
        retired_prune_runs = 0,
        retired_prune_skips = 0,
        next_retired_prune_at = 0,
    }, AsyncRegistry)
end

function AsyncRegistry:count()
    local total = 0
    for _ in pairs(self.entries) do
        total = total + 1
    end
    return total
end

function AsyncRegistry:retired_count()
    return self.retired_callback_count
end

function AsyncRegistry:remove_retired_callback(id)
    local retired = self.retired_callbacks[id]
    if type(retired) ~= "table" then
        return false
    end
    self.retired_callbacks[id] = nil
    self.retired_callback_count = math.max(
        0,
        self.retired_callback_count - 1
    )
    local bucket_id = retired.bucket_id
    local bucket = self.retired_buckets[bucket_id]
    if type(bucket) == "table" then
        bucket[id] = nil
        if next(bucket) == nil then
            self.retired_buckets[bucket_id] = nil
        end
    end
    return true
end

function AsyncRegistry:set_retired_expiry(id, retired, expires_at)
    local bucket_id = math.ceil(tonumber(expires_at) or callback_clock())
    local previous_bucket_id = retired.bucket_id
    local previous_bucket = self.retired_buckets[previous_bucket_id]
    if previous_bucket_id == bucket_id
        and type(previous_bucket) == "table"
    then
        retired.expires_at = expires_at
        previous_bucket[id] = true
        return
    end
    if type(previous_bucket) == "table" then
        previous_bucket[id] = nil
        if next(previous_bucket) == nil then
            self.retired_buckets[previous_bucket_id] = nil
        end
    end

    local bucket = self.retired_buckets[bucket_id]
    if type(bucket) ~= "table" then
        bucket = {}
        self.retired_buckets[bucket_id] = bucket
        heap_push(self.retired_bucket_heap, bucket_id)
    end
    retired.expires_at = expires_at
    retired.bucket_id = bucket_id
    bucket[id] = true
end

function AsyncRegistry:prune_retired_callbacks(force)
    local now = callback_clock()
    if force ~= true and now < self.next_retired_prune_at then
        self.retired_prune_skips = self.retired_prune_skips + 1
        return 0
    end
    self.next_retired_prune_at = now + 1
    self.retired_prune_runs = self.retired_prune_runs + 1
    local removed = 0
    while #self.retired_bucket_heap > 0
        and self.retired_bucket_heap[1] <= now
    do
        local bucket_id = heap_pop(self.retired_bucket_heap)
        local bucket = self.retired_buckets[bucket_id]
        self.retired_buckets[bucket_id] = nil
        if type(bucket) == "table" then
            for id in pairs(bucket) do
                local retired = self.retired_callbacks[id]
                self.retired_prune_entries = self.retired_prune_entries + 1
                if type(retired) == "table"
                    and retired.bucket_id == bucket_id
                    and tonumber(retired.expires_at) ~= nil
                    and retired.expires_at <= now
                then
                    self.retired_callbacks[id] = nil
                    self.retired_callback_count = math.max(
                        0,
                        self.retired_callback_count - 1
                    )
                    removed = removed + 1
                end
            end
        end
    end
    return removed
end

function AsyncRegistry:retire_callback(key, entry, grace_seconds)
    if type(entry) ~= "table" or type(entry.callback) ~= "function" then
        return
    end
    local id = tostring(key) .. ":" .. tostring(entry.action_id)
    local retired = self.retired_callbacks[id]
    if type(retired) ~= "table" then
        retired = {}
        self.retired_callbacks[id] = retired
        self.retired_callback_count = self.retired_callback_count + 1
    end
    retired.callback = entry.callback
    self:set_retired_expiry(
        id,
        retired,
        callback_clock() + math.max(1, grace_seconds or 1)
    )
end

-- Coalesce repeated wake-ups for the same service generation. Native hooks can
-- fire several times in one frame; replacing the same delayed action each time
-- turns that burst into needless CancelDelayedAction/registration work on the
-- game thread. A generation change is intentionally allowed to replace the
-- old entry so recall, world travel, and hot reload cannot strand fresh work
-- behind a stale callback.
function AsyncRegistry:schedule_unique(key, delay_ms, token, callback)
    local entry = self.entries[key]
    if entry ~= nil and type(entry.token) == "table"
        and type(token) == "table"
        and entry.token.runtime_generation == token.runtime_generation
        and entry.token.actor_generation == token.actor_generation
        and (tonumber(delay_ms) or 0) >= (tonumber(entry.delay_ms) or 0)
    then
        return Result.ok(
            false,
            "action_already_scheduled",
            "schedule_unique_action"
        )
    end
    return self:schedule(key, delay_ms, token, callback)
end

local function token_is_current(root, token)
    if root.active ~= true or type(token) ~= "table" then
        return false
    end
    if token.runtime_generation ~= root.runtime_generation
        or type(token.action_id) ~= "number"
    then
        return false
    end
    if token.actor_generation ~= nil
        and token.actor_generation ~= root.actor_generation
    then
        return false
    end
    if token.target_epoch ~= nil then
        local combat = root.combat
        local current_address = type(combat) == "table"
            and (combat.selected_target_address or "none") or "none"
        if type(combat) ~= "table"
            or token.target_epoch ~= combat.target_epoch
            or token.target_address ~= current_address
        then
            return false
        end
    end
    return true
end

-- A native looping action keeps one Lua callback registered for its whole
-- lifetime. High-frequency services use this path so they do not create and
-- retire a fresh EngineTick callback on every iteration.
function AsyncRegistry:schedule_loop(key, delay_ms, token, callback)
    self:prune_retired_callbacks()
    if type(self.api.LoopInGameThreadWithDelay) ~= "function" then
        return Result.err("loop_api_unavailable", key, "schedule_loop_action")
    end
    if type(self.api.CancelDelayedAction) ~= "function" then
        return Result.err("cancel_api_unavailable", key, "schedule_loop_action")
    end
    if type(callback) ~= "function" then
        return Result.err("invalid_callback", key, "schedule_loop_action")
    end
    if self.entries[key] ~= nil then
        return Result.ok(
            false,
            "loop_already_scheduled",
            "schedule_loop_action"
        )
    end

    local handle = nil
    -- CP0: 루프 스코프 키는 예약 시점에 한 번만 만든다.
    local loop_scope_key = "loop:" .. tostring(key)
    local loop_stale_scope_key = loop_scope_key .. ":stale"
    local function guarded_loop_callback()
        local scope = nil
        if Profiler.enabled then
            scope = Profiler.begin()
        end
        local entry = self.entries[key]
        if entry == nil or entry.action_id ~= token.action_id then
            if Profiler.enabled then
                Profiler.finish(loop_stale_scope_key, scope)
            end
            return nil
        end
        if not token_is_current(self.root, token) then
            self:cancel(key, "loop_token_stale")
            if Profiler.enabled then
                Profiler.finish(loop_stale_scope_key, scope)
            end
            return nil
        end

        local dispatched, callback_result = pcall(callback)
        if Profiler.enabled then
            Profiler.finish(loop_scope_key, scope)
        end
        if not dispatched
            or (type(callback_result) == "table"
                and callback_result.ok == false)
        then
            self.logger:emit("ERROR", "async_loop_callback_failed", {
                action_id = token.action_id,
                error = dispatched and callback_result.code
                    or tostring(callback_result),
                key = key,
            })
            self:cancel(key, "loop_callback_failed")
        end
        return nil
    end

    local schedule_result = Result.call(
        "schedule_loop_action:" .. key,
        function()
            handle = self.api.LoopInGameThreadWithDelay(
                delay_ms,
                guarded_loop_callback
            )
            return handle
        end,
        function(value)
            return value ~= nil, "loop API returned no action handle"
        end
    )
    if not schedule_result.ok then
        self.logger:result("ERROR", "loop_action_schedule_failed", schedule_result, {
            action_id = token.action_id,
            key = key,
        })
        return schedule_result
    end

    self.entries[key] = {
        action_id = token.action_id,
        callback = guarded_loop_callback,
        delay_ms = delay_ms,
        handle = handle,
        looping = true,
        token = token,
    }
    self.logger:emit("INFO", "loop_action_scheduled", {
        action_id = token.action_id,
        delay_ms = delay_ms,
        key = key,
    })
    return schedule_result
end

function AsyncRegistry:schedule(key, delay_ms, token, callback)
    if Profiler.enabled then
        -- 재예약 횟수는 EngineTick 콜백 등록/해제 부하의 직접 지표다.
        Profiler.tally("async_schedule_call")
    end
    self:prune_retired_callbacks()
    if type(self.api.ExecuteInGameThreadWithDelay) ~= "function" then
        return Result.err("delay_api_unavailable", key, "schedule_action")
    end
    if type(self.api.CancelDelayedAction) ~= "function" then
        return Result.err("cancel_api_unavailable", key, "schedule_action")
    end
    if type(callback) ~= "function" then
        return Result.err("invalid_callback", key, "schedule_action")
    end
    if self.entries[key] ~= nil then
        local cancel_result = self:cancel(key, "replace")
        if not cancel_result.ok then
            return cancel_result
        end
    end

    local handle = nil
    -- CP0: 일회성 예약 스코프 키도 예약 시점에 한 번만 만든다.
    local once_scope_key = "once:" .. tostring(key)
    local function guarded_callback()
        local scope = nil
        if Profiler.enabled then
            scope = Profiler.begin()
            Profiler.tally("async_schedule_fire")
        end
        local entry = self.entries[key]
        if entry == nil or entry.action_id ~= token.action_id then
            local retired_id = tostring(key) .. ":" .. tostring(token.action_id)
            local retired = self.retired_callbacks[retired_id]
            if type(retired) == "table" then
                self:set_retired_expiry(
                    retired_id,
                    retired,
                    math.max(
                        tonumber(retired.expires_at) or 0,
                        callback_clock() + COMPLETED_CALLBACK_GRACE_SECONDS
                    )
                )
            end
            self.logger:emit("DEBUG", "async_callback_noop", {
                action_id = token.action_id,
                key = key,
                reason = "action_not_current",
            })
            -- UE4SS delayed callbacks are notification callbacks.  Returning
            -- our Result table crosses the Lua/C++ boundary as an unsupported
            -- callback result and, on the Palworld UE4SS build, can leave the
            -- delayed-action dispatcher in an invalid state.  Keep the
            -- Result internal and always return nil to UE4SS.
            return nil
        end
        self.entries[key] = nil
        self:retire_callback(
            key,
            entry,
            COMPLETED_CALLBACK_GRACE_SECONDS
        )

        local token_result = self.root:validate_token(token)
        if not token_result.ok then
            self.logger:result("DEBUG", "async_callback_noop", token_result, {
                action_id = token.action_id,
                key = key,
            })
            return nil
        end

        local callback_result = Result.call(
            "async_callback:" .. key,
            callback,
            function(value)
                if type(value) == "table" and value.ok == false then
                    return false, value.code or "callback returned an error"
                end
                return true
            end
        )
        if Profiler.enabled then
            Profiler.finish(once_scope_key, scope)
        end
        if not callback_result.ok then
            self.logger:result("ERROR", "async_callback_failed", callback_result, {
                action_id = token.action_id,
                key = key,
            })
        end
        return nil
    end

    local schedule_result = Result.call(
        "schedule_action:" .. key,
        function()
            handle = self.api.ExecuteInGameThreadWithDelay(
                delay_ms,
                guarded_callback
            )
            return handle
        end,
        function(value)
            return value ~= nil, "delay API returned no action handle"
        end
    )
    if not schedule_result.ok then
        self.logger:result("ERROR", "action_schedule_failed", schedule_result, {
            action_id = token.action_id,
            key = key,
        })
        return schedule_result
    end

    self.entries[key] = {
        action_id = token.action_id,
        -- Keep the Lua closure strongly reachable until it fires or is
        -- cancelled.  The native delayed-action handle alone is not a strong
        -- Lua reference on the installed UE4SS build; without this field its
        -- callback can be reclaimed by FCallbackGarbageCollector.
        callback = guarded_callback,
        delay_ms = delay_ms,
        handle = handle,
        token = token,
    }
    if log_enabled(self.logger, "DEBUG") then
        self.logger:emit("DEBUG", "action_scheduled", {
            action_count = self:count(),
            action_id = token.action_id,
            actor_generation = token.actor_generation,
            delay_ms = delay_ms,
            key = key,
            runtime_generation = token.runtime_generation,
        })
    end
    return schedule_result
end

function AsyncRegistry:cancel(key, reason)
    self:prune_retired_callbacks()
    local entry = self.entries[key]
    if entry == nil then
        return Result.ok(false, "action_not_registered", "cancel_action")
    end
    self.entries[key] = nil
    local remaining_delay_seconds = math.ceil(
        math.max(0, tonumber(entry.delay_ms) or 0) / 1000
    )
    self:retire_callback(
        key,
        entry,
        remaining_delay_seconds + CANCELLED_CALLBACK_GRACE_SECONDS
    )

    if Profiler.enabled then
        Profiler.tally("async_cancel_call")
    end
    local result = Result.call(
        "cancel_action:" .. key,
        function()
            return self.api.CancelDelayedAction(entry.handle)
        end,
        function(value)
            return self.entries[key] == nil and value ~= false,
                "action remained tracked or cancellation was rejected"
        end
    )
    if not result.ok or log_enabled(self.logger, "DEBUG") then
        self.logger:result(
            result.ok and "DEBUG" or "ERROR",
            "action_removed",
            result,
            {
                action_count = self:count(),
                action_id = entry.action_id,
                key = key,
                reason = reason or "unspecified",
            }
        )
    end
    return result
end

function AsyncRegistry:clear(reason)
    local keys = {}
    for key in pairs(self.entries) do
        keys[#keys + 1] = key
    end
    table.sort(keys)

    local results = {}
    for _, key in ipairs(keys) do
        results[#results + 1] = self:cancel(key, reason or "clear")
    end
    return Result.combine("clear_actions", results)
end

return AsyncRegistry
