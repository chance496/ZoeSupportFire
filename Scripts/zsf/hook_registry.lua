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
        if not compensation.ok then
            -- A rejected install may already have mutated native state. Keep
            -- its cleanup route and block duplicate registration until retry.
            self.entries[key] = {
                key = key,
                kind = kind,
                uninstaller = uninstaller,
                uninstall_validator = uninstall_validator,
                install_result = install_result,
                uninstall_attempts = 1,
                last_uninstall_failure = compensation,
            }
        end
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
    -- 맵 post 한 틱에 훅 십수 개가 몰려 등록되며 나가던 반복 INFO.
    -- 요약은 runtime_world_resumed 한 줄이 담당하고 실패는 위의
    -- registration_failed ERROR 가 개별 보고하므로 DEBUG 로 강등,
    -- count() O(n) 를 포함한 필드 조립도 레벨 가드 뒤로.
    if type(self.logger.is_enabled) ~= "function"
        or self.logger:is_enabled("DEBUG")
    then
        self.logger:result("DEBUG", "registration_tracked", install_result, {
            key = key,
            kind = kind,
            registration_count = self:count(),
        })
    end
    return install_result
end

function HookRegistry:register_hook(key, path, before, after)
    if type(self.api.RegisterHook) ~= "function"
        or type(self.api.UnregisterHook) ~= "function"
    then
        return Result.err("hook_api_unavailable", path, "register_hook")
    end

    local runtime_generation = self.root.runtime_generation
    local api = self.api
    -- UE4SS may deliver a native callback after unregister returns. Runtime
    -- generations alone cannot cover clear/reinstall in the same runtime.
    -- Native closures retain only this revocable cell, never the handler.
    local cell = { active = true, root = self.root, logger = self.logger }
    local function retire()
        cell.active = false
        cell.before = nil
        cell.after = nil
        cell.before_bridge = nil
        cell.root = nil
        cell.logger = nil
    end
    local function guard(phase, callback)
        if type(callback) ~= "function" then
            return nil
        end
        -- CP0: 스코프 키는 훅 등록 시점에 한 번만 만든다. 콜백 안에서
        -- 문자열을 새로 만들면 계측이 측정 대상 자체를 무겁게 만든다.
        local scope_key = "hook:" .. key .. ":" .. phase
        local noop_scope_key = scope_key .. ":noop"
        local operation = "hook_callback:" .. key .. ":" .. phase
        cell[phase] = callback
        return function(...)
            if cell.active ~= true then return nil end
            local root, logger = cell.root, cell.logger
            local scope = nil
            if Profiler.enabled then
                scope = Profiler.begin()
            end
            if root.active ~= true
                or root.runtime_generation ~= runtime_generation
            then
                if Profiler.enabled then
                    Profiler.finish(noop_scope_key, scope)
                end
                if type(logger.is_enabled) ~= "function"
                    or logger:is_enabled("DEBUG")
                then
                    logger:emit("DEBUG", "hook_callback_noop", {
                        key = key,
                        phase = phase,
                        reason = "stale_runtime_generation",
                    })
                end
                return nil
            end
            -- Avoid per-hit argument/Result/meta tables and validator
            -- closures. Preserve false, zero returns and trailing nils.
            local returned = table.pack(pcall(cell[phase], ...))
            if Profiler.enabled then
                Profiler.finish(scope_key, scope)
            end
            if returned[1] ~= true then
                logger:result("ERROR", "hook_callback_failed",
                    Result.err("dispatch_failed", returned[2], operation), {
                    key = key,
                    phase = phase,
                })
                return nil
            end
            return table.unpack(returned, 2, returned.n)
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
            local before_id, after_id = api.RegisterHook(
                path,
                guarded_before,
                guarded_after
            )
            handles = { before_id = before_id, after_id = after_id }
            return handles
        end,
        function()
            -- Sever UObject-owning upvalues even if native removal fails.
            -- The registry retains the handles for an explicit cleanup retry.
            retire()
            if handles == nil then return true end
            return api.UnregisterHook(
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
    -- 성공 해제도 맵 pre/clear 버스트의 반복 라인이라 DEBUG 로 강등.
    -- 실패는 종전대로 개별 ERROR.
    if not result.ok
        or type(self.logger.is_enabled) ~= "function"
        or self.logger:is_enabled("DEBUG")
    then
        self.logger:result(
            result.ok and "DEBUG" or "ERROR",
            "registration_removed",
            result,
            {
                key = key,
                kind = entry.kind,
                reason = reason or "unspecified",
                registration_count = self:count(),
            }
        )
    end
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
