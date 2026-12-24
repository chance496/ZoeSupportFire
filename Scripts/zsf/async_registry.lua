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

-- The installed UE4SS build keeps every delayed callback in its native Lua
-- registry and releases a cancelled callback on the next EngineTick cleanup.
-- Retain one coarse os.time window as defence in depth, but do not mirror the
-- original delay or keep guards for 10/60 seconds: those extra roots only add
-- Lua GC churn during rapid summon/recall cycles.  A hard cap makes the guard
-- set bounded even if a future engine build stops advancing callback cleanup.
local COMPLETED_CALLBACK_GRACE_SECONDS = 2
local CANCELLED_CALLBACK_GRACE_SECONDS = 2
local MAX_RETIRED_CALLBACKS = 256
local MAX_CANCEL_BACKLOG = 64
local MAX_CANCEL_RETRY_SECONDS = 30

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
        pending_cancellations = {},
        pending_cancel_count = 0,
        next_cancel_sweep_at = 0,
        retired_callbacks = {},
        retired_callback_count = 0,
        retired_buckets = {},
        retired_bucket_heap = {},
        retired_prune_entries = 0,
        retired_prune_runs = 0,
        retired_prune_skips = 0,
        retired_cap_evictions = 0,
        retired_sequence = 0,
        callback_noops = 0,
        actor_callback_releases = 0,
        deployment_callback_releases = 0,
        stale_deployment_callback_noops = 0,
        next_retired_prune_at = 0,
    }, AsyncRegistry)
end

-- Advancing a deployment epoch happens inside the native lifecycle pre-hook.
-- Do not call CancelDelayedAction there; only sever Lua's edge to callbacks
-- whose closures can own UObjects from the retiring deployment.  The small
-- scalar native guard remains registered and will cancel/no-op when it fires,
-- or a fresh schedule for the same key will replace it outside this boundary.
function AsyncRegistry:retire_stale_deployment_callbacks(current_serial)
    local released = 0
    for _, entry in pairs(self.entries) do
        local token = type(entry) == "table" and entry.token or nil
        if type(token) == "table"
            and token.deployment_serial ~= nil
            and token.deployment_serial ~= current_serial
            and type(entry.user_callback) == "function"
        then
            entry.user_callback = nil
            released = released + 1
        end
    end
    self.deployment_callback_releases =
        self.deployment_callback_releases + released
    return released
end

function AsyncRegistry:retire_stale_actor_callbacks(current_generation)
    local released = 0
    for _, entry in pairs(self.entries) do
        local token = type(entry) == "table" and entry.token or nil
        if type(token) == "table"
            and token.actor_generation ~= nil
            and token.actor_generation ~= current_generation
            and type(entry.user_callback) == "function"
        then
            entry.user_callback = nil
            released = released + 1
        end
    end
    self.actor_callback_releases =
        (self.actor_callback_releases or 0) + released
    return released
end

-- Called only after the native lifecycle function has returned (or from the
-- scan fallback, which is already outside it).  Raw user closures were
-- severed in the pre-boundary; this second phase can now remove their small
-- native guards without doing delayed-action bookkeeping inside vanilla
-- destruction.
function AsyncRegistry:cancel_stale_lifetime_actions(reason)
    local keys = {}
    for key, entry in pairs(self.entries) do
        local token = type(entry) == "table" and entry.token or nil
        if type(token) == "table"
            and ((token.deployment_serial ~= nil
                    and token.deployment_serial
                        ~= self.root.deployment_serial)
                or (token.actor_generation ~= nil
                    and token.actor_generation
                        ~= self.root.actor_generation))
        then
            keys[#keys + 1] = key
        end
    end
    table.sort(keys)
    local results = {}
    for _, key in ipairs(keys) do
        results[#results + 1] = self:cancel(
            key,
            reason or "lifetime_stale"
        )
    end
    if #results == 0 then
        return Result.ok(
            false,
            "no_stale_lifetime_actions",
            "cancel_stale_lifetime_actions"
        )
    end
    return Result.combine("cancel_stale_lifetime_actions", results)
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

function AsyncRegistry:finish_pending_cancel(key, action_id)
    local pending = self.pending_cancellations[key]
    if pending ~= nil and pending.action_id == action_id then
        self.pending_cancellations[key] = nil
        self.pending_cancel_count = self.pending_cancel_count - 1
    end
end

-- Only scalar handles survive a failed cancellation, never user callbacks or
-- UObject wrappers. Keep at most one unresolved action per key; its inert
-- native guard retries even after runtime teardown. UE4SS ignores loop return
-- values, so returning nil/true alone cannot stop an orphaned native loop.
function AsyncRegistry:retry_cancel(key, action_id, force)
    local pending = self.pending_cancellations[key]
    if pending == nil or pending.action_id ~= action_id then
        return Result.ok(false, "action_not_registered", "cancel_action")
    end
    local now = callback_clock()
    if not force and now < pending.next_retry_at then
        return Result.err("cancel_retry_pending", key, "cancel_action")
    end
    local result = Result.call("cancel_action:" .. key, function()
        local cancelled = self.api.CancelDelayedAction(pending.handle)
        if cancelled == false
            and type(self.api.IsValidDelayedActionHandle) == "function"
        then
            -- false can mean UE4SS has already removed the action. Confirm
            -- that explicitly instead of retaining an irrecoverable handle.
            return self.api.IsValidDelayedActionHandle(pending.handle) == false
        end
        return cancelled
    end, function(value)
        return value ~= false, "cancellation was rejected"
    end)
    if result.ok then
        self:finish_pending_cancel(key, action_id)
    else
        pending.attempts = math.min(pending.attempts + 1, 6)
        pending.next_retry_at = now + math.min(
            2 ^ (pending.attempts - 1), MAX_CANCEL_RETRY_SECONDS
        )
    end
    return result
end

function AsyncRegistry:retry_pending_cancellations()
    if self.pending_cancel_count == 0 then return end
    local now = callback_clock()
    if now < self.next_cancel_sweep_at then return end
    self.next_cancel_sweep_at = now + 1
    local budget = 8
    for key, pending in pairs(self.pending_cancellations) do
        if now >= pending.next_retry_at then
            self:retry_cancel(key, pending.action_id, false)
            budget = budget - 1
            if budget == 0 then break end
        end
    end
end

function AsyncRegistry:can_schedule(key)
    self:retry_pending_cancellations()
    return self.pending_cancellations[key] == nil
        and self.pending_cancel_count < MAX_CANCEL_BACKLOG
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
    self.retired_sequence = self.retired_sequence + 1
    retired.sequence = self.retired_sequence
    retired.callback = entry.callback
    self:set_retired_expiry(
        id,
        retired,
        callback_clock() + math.max(1, grace_seconds or 1)
    )

    while self.retired_callback_count > MAX_RETIRED_CALLBACKS do
        local oldest_id = nil
        local oldest_sequence = nil
        for candidate_id, candidate in pairs(self.retired_callbacks) do
            local sequence = type(candidate) == "table"
                and tonumber(candidate.sequence) or nil
            if sequence ~= nil and (oldest_sequence == nil
                or sequence < oldest_sequence)
            then
                oldest_id = candidate_id
                oldest_sequence = sequence
            end
        end
        if oldest_id == nil or not self:remove_retired_callback(oldest_id) then
            break
        end
        self.retired_cap_evictions = self.retired_cap_evictions + 1
    end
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
        and entry.token.deployment_serial == token.deployment_serial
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
        return false, "runtime_inactive"
    end
    if token.runtime_generation ~= root.runtime_generation
        or type(token.action_id) ~= "number"
    then
        return false, "stale_runtime_generation"
    end
    if token.actor_generation ~= nil
        and token.actor_generation ~= root.actor_generation
    then
        return false, "stale_actor_generation"
    end
    if token.deployment_serial ~= nil
        and token.deployment_serial ~= root.deployment_serial
    then
        return false, "stale_deployment_serial"
    end
    if token.target_epoch ~= nil then
        local combat = root.combat
        local current_address = type(combat) == "table"
            and (combat.selected_target_address or "none") or "none"
        if type(combat) ~= "table"
            or token.target_epoch ~= combat.target_epoch
            or token.target_address ~= current_address
        then
            return false, "stale_target"
        end
    end
    return true, nil
end

-- A native looping action keeps one Lua callback registered for its whole
-- lifetime. High-frequency services use this path so they do not create and
-- retire a fresh EngineTick callback on every iteration.
function AsyncRegistry:schedule_loop(key, delay_ms, token, callback)
    self:prune_retired_callbacks()
    if not self:can_schedule(key) then
        return Result.err("cancel_retry_pending", key, "schedule_loop_action")
    end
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
            self:retry_cancel(key, token.action_id, false)
            if Profiler.enabled then
                Profiler.finish(loop_stale_scope_key, scope)
            end
            return nil
        end
        local current, stale_reason = token_is_current(self.root, token)
        if not current then
            self.callback_noops = self.callback_noops + 1
            if stale_reason == "stale_deployment_serial" then
                self.stale_deployment_callback_noops =
                    self.stale_deployment_callback_noops + 1
            end
            self:cancel(key, "loop_token_stale")
            if Profiler.enabled then
                Profiler.finish(loop_stale_scope_key, scope)
            end
            return nil
        end

        -- The native guard is retained after cancellation, but the user
        -- callback may close over deployment-owned UObjects.  Resolve it only
        -- through the live entry so cancel() can sever that edge immediately.
        local user_callback = entry.user_callback
        if type(user_callback) ~= "function" then
            self:cancel(key, "loop_callback_retired")
            if Profiler.enabled then
                Profiler.finish(loop_stale_scope_key, scope)
            end
            return nil
        end
        local dispatched, callback_result = pcall(user_callback)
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
            -- The callback can synchronously cancel and replace its own key.
            -- Its failure belongs only to the entry that was invoked; the
            -- replacement already owns a different native handle and token.
            if self.entries[key] == entry then
                self:cancel(key, "loop_callback_failed")
            end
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
        user_callback = callback,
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
    if not self:can_schedule(key) then
        return Result.err("cancel_retry_pending", key, "schedule_action")
    end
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
            self.callback_noops = self.callback_noops + 1
            -- This one-shot is already unwinding; UE4SS removes it itself.
            self:finish_pending_cancel(key, token.action_id)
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
        local user_callback = entry.user_callback
        -- Retired native guards must never keep the deployment callback (and
        -- therefore its UObject upvalues) alive through the UE4SS cleanup
        -- grace period.
        entry.user_callback = nil
        self.entries[key] = nil
        self:retire_callback(
            key,
            entry,
            COMPLETED_CALLBACK_GRACE_SECONDS
        )

        local token_result = self.root:validate_token(token)
        if not token_result.ok then
            self.callback_noops = self.callback_noops + 1
            if token_result.code == "stale_deployment_serial" then
                self.stale_deployment_callback_noops =
                    self.stale_deployment_callback_noops + 1
            end
            self.logger:result("DEBUG", "async_callback_noop", token_result, {
                action_id = token.action_id,
                key = key,
            })
            return nil
        end

        if type(user_callback) ~= "function" then
            self.callback_noops = self.callback_noops + 1
            return nil
        end
        local callback_result = Result.call(
            "async_callback:" .. key,
            user_callback,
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
        user_callback = callback,
    }
    if log_enabled(self.logger, "DEBUG") then
        self.logger:emit("DEBUG", "action_scheduled", {
            action_count = self:count(),
            action_id = token.action_id,
            actor_generation = token.actor_generation,
            deployment_serial = token.deployment_serial,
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
        local pending = self.pending_cancellations[key]
        if pending ~= nil then
            return self:retry_cancel(key, pending.action_id, true)
        end
        return Result.ok(false, "action_not_registered", "cancel_action")
    end
    self.entries[key] = nil
    -- Keep only the small native guard rooted.  The user callback can own Zoe,
    -- her components or projectiles and must become collectible before
    -- vanilla destroys them.
    entry.user_callback = nil
    self:retire_callback(
        key,
        entry,
        CANCELLED_CALLBACK_GRACE_SECONDS
    )

    if Profiler.enabled then
        Profiler.tally("async_cancel_call")
    end
    self.pending_cancellations[key] = {
        handle = entry.handle,
        action_id = entry.action_id,
        attempts = 0,
        next_retry_at = 0,
    }
    self.pending_cancel_count = self.pending_cancel_count + 1
    local result = self:retry_cancel(key, entry.action_id, true)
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
    for key in pairs(self.pending_cancellations) do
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
