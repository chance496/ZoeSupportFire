local Result = require("zsf.result")

local AsyncRegistry = {}
AsyncRegistry.__index = AsyncRegistry

function AsyncRegistry.new(root, api, logger)
    return setmetatable({
        root = root,
        api = api,
        logger = logger,
        entries = {},
    }, AsyncRegistry)
end

function AsyncRegistry:count()
    local total = 0
    for _ in pairs(self.entries) do
        total = total + 1
    end
    return total
end

function AsyncRegistry:schedule(key, delay_ms, token, callback)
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
    local function guarded_callback()
        local entry = self.entries[key]
        if entry == nil or entry.action_id ~= token.action_id then
            self.logger:emit("DEBUG", "async_callback_noop", {
                action_id = token.action_id,
                key = key,
                reason = "action_not_current",
            })
            return Result.ok(false, "stale_action_noop", "async_callback")
        end
        self.entries[key] = nil

        local token_result = self.root:validate_token(token)
        if not token_result.ok then
            self.logger:result("DEBUG", "async_callback_noop", token_result, {
                action_id = token.action_id,
                key = key,
            })
            return Result.ok(false, "stale_generation_noop", "async_callback")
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
        if not callback_result.ok then
            self.logger:result("ERROR", "async_callback_failed", callback_result, {
                action_id = token.action_id,
                key = key,
            })
        end
        return callback_result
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
        delay_ms = delay_ms,
        handle = handle,
        token = token,
    }
    self.logger:emit("DEBUG", "action_scheduled", {
        action_count = self:count(),
        action_id = token.action_id,
        actor_generation = token.actor_generation,
        delay_ms = delay_ms,
        key = key,
        runtime_generation = token.runtime_generation,
    })
    return schedule_result
end

function AsyncRegistry:cancel(key, reason)
    local entry = self.entries[key]
    if entry == nil then
        return Result.ok(false, "action_not_registered", "cancel_action")
    end
    self.entries[key] = nil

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
