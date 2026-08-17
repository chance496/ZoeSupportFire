local Profiler = require("zsf.profiler")
local Result = require("zsf.result")

local HookRegistry = {}
HookRegistry.__index = HookRegistry

function HookRegistry.new(root, api, logger)
    return setmetatable({
        root = root,
        api = api,
        logger = logger,
        entries = {},
    }, HookRegistry)
end

function HookRegistry:count(kind)
    local total = 0
    for _, entry in pairs(self.entries) do
        if kind == nil or entry.kind == kind then
            total = total + 1
        end
    end
    return total
end

function HookRegistry:register_resource(
    key,
    kind,
    installer,
    uninstaller,
    install_validator,
    uninstall_validator
)
    if self.entries[key] ~= nil then
        return Result.err("duplicate_registration", key, "register_resource")
    end
    if type(installer) ~= "function" or type(uninstaller) ~= "function" then
        return Result.err("invalid_registration", key, "register_resource")
    end

    local install_result = Result.call(
        "register_" .. tostring(kind) .. ":" .. key,
        installer,
        install_validator
    )
    if not install_result.ok then
        local compensation = Result.call(
            "rollback_" .. tostring(kind) .. ":" .. key,
            uninstaller,
            uninstall_validator
        )
        self.logger:result("ERROR", "registration_failed", install_result, {
            compensation_code = compensation.code,
            compensation_ok = compensation.ok == true,
            key = key,
            kind = kind,
        })
        return install_result
    end

    self.entries[key] = {
        key = key,
        kind = kind,
        uninstaller = uninstaller,
        uninstall_validator = uninstall_validator,
        install_result = install_result,
    }
    self.logger:result("INFO", "registration_tracked", install_result, {
        key = key,
        kind = kind,
        registration_count = self:count(),
    })
    return install_result
end

function HookRegistry:register_hook(key, path, before, after)
    if type(self.api.RegisterHook) ~= "function"
        or type(self.api.UnregisterHook) ~= "function"
    then
        return Result.err("hook_api_unavailable", path, "register_hook")
    end

    local runtime_generation = self.root.runtime_generation
    local function guard(phase, callback)
        if type(callback) ~= "function" then
            return nil
        end
        -- CP0: 스코프 키는 훅 등록 시점에 한 번만 만든다. 콜백 안에서
        -- 문자열을 새로 만들면 계측이 측정 대상 자체를 무겁게 만든다.
        local scope_key = "hook:" .. key .. ":" .. phase
        local noop_scope_key = scope_key .. ":noop"
        return function(...)
            local scope = nil
            if Profiler.enabled then
                scope = Profiler.begin()
            end
            if self.root.active ~= true
                or self.root.runtime_generation ~= runtime_generation
            then
                if Profiler.enabled then
                    Profiler.finish(noop_scope_key, scope)
                end
                self.logger:emit("DEBUG", "hook_callback_noop", {
                    key = key,
                    phase = phase,
                    reason = "stale_runtime_generation",
                })
                return nil
            end
            local arguments = table.pack(...)
            local callback_result = Result.call(
                "hook_callback:" .. key .. ":" .. phase,
                function()
                    return callback(table.unpack(arguments, 1, arguments.n))
                end,
                function()
                    return true
                end
            )
            if Profiler.enabled then
                Profiler.finish(scope_key, scope)
            end
            if not callback_result.ok then
                self.logger:result("ERROR", "hook_callback_failed", callback_result, {
                    key = key,
                    phase = phase,
                })
                return nil
            end
            return table.unpack(
                callback_result.values,
                1,
                callback_result.values.n
            )
        end
    end

    local guarded_before = guard("before", before)
    local guarded_after = guard("after", after)
    if guarded_before == nil and guarded_after ~= nil then
        -- UE4SS requires the pre-callback position to contain a Lua function
        -- even when a caller only needs the post-hook.
        guarded_before = guard("before_bridge", function()
            return nil
        end)
    end
    local handles = nil
    return self:register_resource(
        key,
        "hook",
        function()
            local before_id, after_id = self.api.RegisterHook(
                path,
                guarded_before,
                guarded_after
            )
            handles = { before_id = before_id, after_id = after_id }
            return handles
        end,
        function()
            return self.api.UnregisterHook(
                path,
                handles.before_id,
                handles.after_id
            )
        end,
        function(value)
            return type(value) == "table"
                    and (value.before_id ~= nil or value.after_id ~= nil),
                "hook API returned no handles"
        end,
        function(value)
            return value ~= false, "hook unregistration was rejected"
        end
    )
end

function HookRegistry:unregister(key, reason)
    local entry = self.entries[key]
    if entry == nil then
        return Result.ok(false, "not_registered", "unregister_resource")
    end
    local result = Result.call(
        "unregister_" .. tostring(entry.kind) .. ":" .. key,
        entry.uninstaller,
        entry.uninstall_validator
    )
    if result.ok then
        self.entries[key] = nil
    else
        entry.uninstall_attempts = (entry.uninstall_attempts or 0) + 1
        entry.last_uninstall_failure = result
    end
    self.logger:result(
        result.ok and "INFO" or "ERROR",
        "registration_removed",
        result,
        {
            key = key,
            kind = entry.kind,
            reason = reason or "unspecified",
            registration_count = self:count(),
        }
    )
    return result
end

function HookRegistry:clear(reason)
    local keys = {}
    for key in pairs(self.entries) do
        keys[#keys + 1] = key
    end
    table.sort(keys)

    local results = {}
    for _, key in ipairs(keys) do
        results[#results + 1] = self:unregister(key, reason or "clear")
    end
    return Result.combine("clear_registrations", results)
end

return HookRegistry
