local Result = require("zsf.result")

-- OnShootBullet 경계의 단독 소유자. 과거 weapon_action.lua 의 살아 있던
-- 유일한 부분(관측 브리지)을 그대로 옮긴 것으로, 훅 하나를 설치하고
-- 등록된 관측자에게 사수(shooter)를 중계만 한다. 무기 상태를 읽거나
-- 바꾸지 않는다. 현재 소비자는 헬기 탑승 기관총의 보너스 로켓 판정뿐이다.
local ShotObserver = {}
ShotObserver.__index = ShotObserver

local HOOK_KEY = "p2_weapon_shot_boundary"
local HOOK_PATH = "/Script/Pal.PalShooterComponent:OnShootBullet"
local SHOT_BRIDGE_KEY = "ZoeSupportFireWeaponShotBridgeV1"

function ShotObserver.new(root, ue, logger, hooks, options)
    root.shot_observer = {
        active = false,
        shot_observer_count = 0,
        shot_observer_dispatches = 0,
        shot_observer_failures = 0,
        shot_hook_entries = 0,
        shot_hot_path_skips = 0,
    }
    local settings = options or {}
    return setmetatable({
        bridge_handler = nil,
        bridge_scope = settings.bridge_scope or _G,
        hooks = hooks,
        logger = logger,
        root = root,
        shot_observer_order = {},
        shot_observers = {},
        ue = ue,
    }, ShotObserver)
end

function ShotObserver:rebuild_shot_observer_order()
    local keys = {}
    for key in pairs(self.shot_observers) do
        keys[#keys + 1] = key
    end
    table.sort(keys)
    self.shot_observer_order = {}
    for _, key in ipairs(keys) do
        self.shot_observer_order[#self.shot_observer_order + 1] =
            self.shot_observers[key]
    end
    self.root.shot_observer.shot_observer_count = #self.shot_observer_order
end

function ShotObserver:add_shot_observer(
    key,
    observer,
    active_when,
    needs_shooter_address
)
    if type(key) ~= "string" or key == "" then
        return Result.err(
            "invalid_shot_observer_key",
            tostring(key),
            "shot_observer"
        )
    end
    if type(observer) ~= "function" then
        return Result.err(
            "invalid_shot_observer",
            type(observer),
            "shot_observer"
        )
    end
    if active_when ~= nil and type(active_when) ~= "function" then
        return Result.err(
            "invalid_shot_observer_predicate",
            type(active_when),
            "shot_observer"
        )
    end
    local replaced = self.shot_observers[key] ~= nil
    self.shot_observers[key] = {
        active_when = active_when,
        key = key,
        needs_shooter_address = needs_shooter_address == true,
        observer = observer,
    }
    self:rebuild_shot_observer_order()
    local count = self.root.shot_observer.shot_observer_count
    return Result.ok(
        true,
        replaced and "shot_observer_replaced" or "shot_observer_bound",
        "shot_observer",
        { key = key, observer_count = count }
    )
end

function ShotObserver:remove_shot_observer(key)
    if type(key) ~= "string" or key == "" then
        return Result.err(
            "invalid_shot_observer_key",
            tostring(key),
            "shot_observer"
        )
    end
    local removed = self.shot_observers[key] ~= nil
    self.shot_observers[key] = nil
    self:rebuild_shot_observer_order()
    local count = self.root.shot_observer.shot_observer_count
    return Result.ok(
        removed,
        removed and "shot_observer_removed" or "shot_observer_absent",
        "shot_observer",
        { key = key, observer_count = count }
    )
end

function ShotObserver:shot_observer_active(entry)
    if type(entry) ~= "table" or type(entry.observer) ~= "function" then
        return false
    end
    if type(entry.active_when) ~= "function" then
        return true
    end
    local ok, active = pcall(entry.active_when)
    if not ok then
        self.root.shot_observer.shot_observer_failures =
            self.root.shot_observer.shot_observer_failures + 1
        self.logger:emit("WARN", "shot_observer_predicate_failed", {
            error = tostring(active),
            key = entry.key,
        })
        return false
    end
    return active == true
end

function ShotObserver:has_active_shot_route()
    for _, entry in ipairs(self.shot_observer_order) do
        if self:shot_observer_active(entry) then
            return true
        end
    end
    return false
end

function ShotObserver:notify_shot_observers(shooter)
    local shooter_address = nil
    local shooter_address_resolved = false
    for _, entry in ipairs(self.shot_observer_order) do
        if self:shot_observer_active(entry) then
            if entry.needs_shooter_address and not shooter_address_resolved then
                local address = self.ue:address(shooter)
                shooter_address = address.ok and tostring(address.value) or nil
                shooter_address_resolved = true
            end
            local dispatched, observed = pcall(
                entry.observer,
                shooter,
                shooter_address
            )
            if self.root.performance_metrics_enabled == true then
                self.root.shot_observer.shot_observer_dispatches =
                    self.root.shot_observer.shot_observer_dispatches + 1
            end
            if not dispatched
                or (type(observed) == "table" and observed.ok == false)
            then
                self.root.shot_observer.shot_observer_failures =
                    self.root.shot_observer.shot_observer_failures + 1
                local failure = dispatched and observed or Result.err(
                    "shot_observer_dispatch_failed",
                    tostring(observed),
                    "shot_observer"
                )
                self.logger:result(
                    "WARN",
                    "shot_observer_failed",
                    failure,
                    { key = entry.key }
                )
            end
        end
    end
end

function ShotObserver:on_shot(shooter_param)
    if self.root.active ~= true
        or self.root.map_loading == true
        or self.root.shot_observer.active ~= true
    then
        return nil
    end
    local state = self.root.shot_observer
    local metrics_enabled = self.root.performance_metrics_enabled == true
    if metrics_enabled then
        state.shot_hook_entries = state.shot_hook_entries + 1
    end
    if not self:has_active_shot_route() then
        if metrics_enabled then
            state.shot_hot_path_skips = state.shot_hot_path_skips + 1
        end
        return nil
    end
    local shooter = self.ue:unwrap_once(shooter_param)
    if not shooter.ok then
        return nil
    end
    self:notify_shot_observers(shooter.value)
    return nil
end

function ShotObserver:install_shot_boundary()
    local scope = self.bridge_scope
    local bridge = rawget(scope, SHOT_BRIDGE_KEY)
    if type(bridge) ~= "table" or bridge.path ~= HOOK_PATH then
        bridge = {
            callback_failures = 0,
            installed = false,
            path = HOOK_PATH,
        }
        rawset(scope, SHOT_BRIDGE_KEY, bridge)
    end

    local handler = function(shooter)
        return self:on_shot(shooter)
    end
    self.bridge_handler = handler
    bridge.handler = handler

    local registered = self.hooks:register_resource(
        HOOK_KEY,
        "hook",
        function()
            if bridge.installed ~= true then
                local before_id, after_id = self.ue.api.RegisterHook(
                    HOOK_PATH,
                    function()
                        return nil
                    end,
                    function(shooter)
                        local current = rawget(scope, SHOT_BRIDGE_KEY)
                        local current_handler = type(current) == "table"
                            and current.handler or nil
                        if type(current_handler) ~= "function" then
                            return nil
                        end
                        local returned = table.pack(
                            pcall(current_handler, shooter)
                        )
                        if returned[1] ~= true then
                            current.callback_failures =
                                (current.callback_failures or 0) + 1
                            return nil
                        end
                        return table.unpack(returned, 2, returned.n)
                    end
                )
                bridge.before_id = before_id
                bridge.after_id = after_id
                bridge.installed = true
            end
            return {
                before_id = bridge.before_id,
                after_id = bridge.after_id,
            }
        end,
        function()
            -- Native UFunction hook removal is deferred until the next call.
            -- Leave this one inert process-lifetime bridge installed and only
            -- release the current runtime handler.
            if bridge.handler == handler then
                bridge.handler = nil
            end
            self.bridge_handler = nil
            return true
        end,
        function(value)
            return type(value) == "table"
                    and (value.before_id ~= nil or value.after_id ~= nil),
                "shot bridge returned no handles"
        end,
        function(value)
            return value ~= false, "shot bridge release was rejected"
        end
    )
    if not registered.ok and bridge.handler == handler then
        bridge.handler = nil
        self.bridge_handler = nil
    end
    return registered
end

function ShotObserver:start()
    local state = self.root.shot_observer
    if state.active == true then
        return Result.ok(
            false,
            "shot_observer_already_started",
            "shot_observer_start"
        )
    end
    local boundary = self.ue:static_find(HOOK_PATH)
    if not boundary.ok then
        return Result.err(
            "shot_boundary_unavailable",
            boundary.message or boundary.code,
            "shot_observer_start",
            { cause = boundary }
        )
    end
    local installed = self:install_shot_boundary()
    if not installed.ok then
        return installed
    end
    state.active = true
    self.logger:emit("INFO", "shot_observer_started", {
        hook_path = HOOK_PATH,
    })
    return Result.ok(true, "shot_observer_started", "shot_observer_start")
end

function ShotObserver:clear(reason)
    local state = self.root.shot_observer
    local was_active = state.active == true
    state.active = false
    self.shot_observers = {}
    self:rebuild_shot_observer_order()
    local released = self.hooks:unregister(
        HOOK_KEY,
        reason or "shot_observer_clear"
    )
    if not released.ok and released.code ~= "resource_absent" then
        return released
    end
    return Result.ok(
        was_active,
        "shot_observer_cleared",
        "shot_observer_clear"
    )
end

return ShotObserver
