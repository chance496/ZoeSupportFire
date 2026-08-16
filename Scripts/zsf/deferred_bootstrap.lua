local DeferredBootstrap = {}

DeferredBootstrap.BRIDGE_NAME = "ZoeSupportFireDeferredBootstrapV1"
DeferredBootstrap.PLAYER_CLASS = "PalPlayerCharacter"

local DEFAULT_DELAY_MS = 100

local function callable(value)
    if type(value) == "function" then
        return true
    end
    local metatable = getmetatable(value)
    return type(metatable) == "table"
        and type(metatable.__call) == "function"
end

local function invoke(callback, ...)
    if not callable(callback) then
        return false, "callable unavailable"
    end
    return pcall(callback, ...)
end

local function object_is_valid(object)
    if object == nil then
        return false
    end
    local validity = object.IsValid
    if callable(validity) then
        local ok, valid = pcall(validity, object)
        return ok and valid == true
    end
    return true
end

local function world_is_ready(environment)
    local finder = environment and environment.FindFirstOf or nil
    local ok, player = invoke(finder, DeferredBootstrap.PLAYER_CLASS)
    return ok and object_is_valid(player)
end

local function copy_bootstrap_options(options)
    local copied = {}
    for key, value in pairs(options or {}) do
        copied[key] = value
    end
    return copied
end

local function stop_previous_runtime(environment)
    local previous = rawget(environment, "ZoeSupportFireRuntimeV1")
    if type(previous) ~= "table" or previous.active ~= true
        or not callable(previous.teardown)
    then
        return true
    end
    local ok = pcall(previous.teardown, previous, "deferred_hot_reload")
    return ok
end

local function default_loader()
    return require("zsf.bootstrap")
end

local function sample_clock(clock)
    if not callable(clock) then
        return nil
    end
    local ok, value = pcall(clock)
    if ok and type(value) == "number" then
        return value
    end
    return nil
end

local function elapsed_ms(started_at, finished_at)
    if type(started_at) ~= "number" or type(finished_at) ~= "number" then
        return nil
    end
    return math.max(0, (finished_at - started_at) * 1000)
end

function DeferredBootstrap.start(options, controls)
    local settings = controls or {}
    local environment = settings.environment or _G
    local bridge = rawget(environment, DeferredBootstrap.BRIDGE_NAME)
    if type(bridge) ~= "table" then
        bridge = {
            generation = 0,
            post_hook_installed = false,
        }
        rawset(environment, DeferredBootstrap.BRIDGE_NAME, bridge)
    end

    bridge.generation = (tonumber(bridge.generation) or 0) + 1
    local controller = {
        generation = bridge.generation,
        scheduled = false,
        started = false,
        start_result = nil,
        trigger = nil,
    }
    bridge.controller = controller

    stop_previous_runtime(environment)

    local loader = settings.bootstrap_loader or default_loader
    local bootstrap_options = copy_bootstrap_options(options)
    local profile_callback = settings.profile_callback
    local profile_clock = settings.clock or os.clock
    local delay_ms = math.max(
        0,
        math.floor(tonumber(settings.delay_ms) or DEFAULT_DELAY_MS)
    )

    function controller:start_now(trigger)
        if bridge.controller ~= self
            or bridge.generation ~= self.generation
            or self.started == true
        then
            return false
        end
        self.scheduled = false
        self.started = true
        self.trigger = trigger or "unspecified"

        local require_started = type(profile_callback) == "function"
            and sample_clock(profile_clock) or nil
        local loaded, bootstrap = pcall(loader)
        local require_finished = type(profile_callback) == "function"
            and sample_clock(profile_clock) or nil
        if not loaded or type(bootstrap) ~= "table"
            or not callable(bootstrap.start)
        then
            self.start_result = {
                ok = false,
                code = "bootstrap_load_failed",
                message = tostring(bootstrap),
            }
            return false
        end

        local start_finished = nil
        local dispatched, result = pcall(
            bootstrap.start,
            bootstrap_options
        )
        if type(profile_callback) == "function" then
            start_finished = sample_clock(profile_clock)
        end
        if dispatched then
            self.start_result = result
        else
            self.start_result = {
                ok = false,
                code = "bootstrap_start_failed",
                message = tostring(result),
            }
        end

        if type(profile_callback) == "function" then
            pcall(profile_callback, {
                deferred_trigger = self.trigger,
                module_require_ms = elapsed_ms(
                    require_started,
                    require_finished
                ),
                runtime_start_ms = elapsed_ms(
                    require_finished,
                    start_finished
                ),
                total_deferred_ms = elapsed_ms(
                    require_started,
                    start_finished
                ),
            })
        end
        return dispatched
            and type(self.start_result) == "table"
            and self.start_result.ok == true
    end

    function controller:schedule(trigger)
        if bridge.controller ~= self
            or bridge.generation ~= self.generation
            or self.started == true
            or self.scheduled == true
        then
            return false
        end
        self.scheduled = true
        self.trigger = trigger or "unspecified"
        local callback = function()
            self:start_now(self.trigger)
            return nil
        end
        local delayed = environment.ExecuteInGameThreadWithDelay
        if callable(delayed) then
            local ok, handle = pcall(delayed, delay_ms, callback)
            if ok and handle ~= nil then
                self.handle = handle
                return true
            end
        end
        local game_thread = environment.ExecuteInGameThread
        if callable(game_thread) then
            local ok = pcall(game_thread, callback)
            if ok then
                return true
            end
        end
        callback()
        return true
    end

    if bridge.post_hook_installed ~= true then
        local register_post = environment.RegisterLoadMapPostHook
        if callable(register_post) then
            local ok, handle = pcall(register_post, function()
                local current = bridge.controller
                if type(current) == "table" then
                    current:schedule("load_map_post")
                end
                return nil
            end)
            if ok then
                bridge.post_hook_installed = true
                bridge.post_hook_handle = handle
            end
        end
    end

    if world_is_ready(environment) then
        controller:schedule("existing_world")
    elseif bridge.post_hook_installed ~= true then
        -- Preserve functionality on an older UE4SS build that lacks the map
        -- hook. This compatibility fallback is a one-shot start, never a poll.
        controller:schedule("map_hook_unavailable")
    end

    return controller
end

return DeferredBootstrap
