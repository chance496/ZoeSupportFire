local DeferredBootstrap = {}

DeferredBootstrap.BRIDGE_NAME = "ZoeSupportFireDeferredBootstrapV1"
DeferredBootstrap.PLAYER_CLASS = "PalPlayerCharacter"

local DEFAULT_DELAY_MS = 100
local RETRY_DELAYS_MS = { 250, 1000, 5000 }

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
    local ok, result = pcall(previous.teardown, previous, "deferred_hot_reload")
    return ok and previous.active ~= true and result ~= false
        and not (type(result) == "table" and result.ok == false)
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
        starting = false,
        attempts = 0,
        world_wait_attempts = 0,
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

    function controller:failed_start(result)
        self.starting = false
        self.started = false
        self.start_result = result
        local sink = bootstrap_options.sink or environment.print or print
        if callable(sink) then
            pcall(sink, "ZSF|level=WARN|event=deferred_bootstrap_failed|attempt="
                .. tostring(self.attempts) .. "|code="
                .. tostring(result.code or "invalid_result")
                    :gsub("[\r\n|]", " ") .. "\n")
        end
        -- Only real delayed dispatch may retry automatically. An inline
        -- compatibility fallback must never recurse after an error.
        local retry_delay = RETRY_DELAYS_MS[self.attempts]
        if retry_delay and callable(environment.ExecuteInGameThreadWithDelay) then
            self:schedule("bootstrap_retry", retry_delay)
        end
        return false
    end

    function controller:start_now(trigger)
        if bridge.controller ~= self
            or bridge.generation ~= self.generation
            or self.started == true
            or self.starting == true
        then
            return false
        end
        self.scheduled = false
        -- LoadMapPost can also describe the title map. Do not load gameplay
        -- services or register data until a real player world is ready.
        if not world_is_ready(environment) then
            self.world_wait_attempts = self.world_wait_attempts + 1
            local retry_delay = RETRY_DELAYS_MS[self.world_wait_attempts]
            if retry_delay and callable(environment.ExecuteInGameThreadWithDelay) then
                self:schedule("world_ready_retry", retry_delay)
            end
            return false
        end
        self.world_wait_attempts = 0
        self.starting = true
        self.attempts = self.attempts + 1
        self.trigger = trigger or "unspecified"
        if not stop_previous_runtime(environment) then
            return self:failed_start({
                ok = false, code = "previous_runtime_teardown_failed",
            })
        end

        local require_started = type(profile_callback) == "function"
            and sample_clock(profile_clock) or nil
        local loaded, bootstrap = pcall(loader)
        local require_finished = type(profile_callback) == "function"
            and sample_clock(profile_clock) or nil
        if not loaded or type(bootstrap) ~= "table"
            or not callable(bootstrap.start)
        then
            return self:failed_start({
                ok = false,
                code = "bootstrap_load_failed",
                message = tostring(bootstrap),
            })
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
        self.starting = false
        self.started = dispatched
            and type(self.start_result) == "table"
            and self.start_result.ok == true
        if not self.started then
            return self:failed_start(type(self.start_result) == "table"
                and self.start_result or { ok = false, code = "bootstrap_invalid_result" })
        end
        return true
    end

    function controller:schedule(trigger, requested_delay)
        if bridge.controller ~= self
            or bridge.generation ~= self.generation
            or self.started == true
            or self.starting == true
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
            local ok, handle = pcall(delayed, requested_delay or delay_ms, callback)
            if ok and handle ~= nil then
                self.handle = handle
                return true
            end
        end
        if trigger == "bootstrap_retry" then
            self.scheduled = false
            return false
        end
        local game_thread = environment.ExecuteInGameThread
        if callable(game_thread) then
            local ok = pcall(game_thread, callback)
            if ok then
                return true
            end
        end
        -- Data registration must never fall back to the Lua loader thread.
        self.scheduled = false
        self.start_result = {
            ok = false, code = "game_thread_dispatch_unavailable",
        }
        local sink = bootstrap_options.sink or environment.print or print
        if callable(sink) then
            pcall(sink, "ZSF|level=WARN|event=game_thread_dispatch_unavailable\n")
        end
        return false
    end

    if bridge.post_hook_installed ~= true then
        local register_post = environment.RegisterLoadMapPostHook
        if callable(register_post) then
            local ok, handle = pcall(register_post, function()
                local current = bridge.controller
                if type(current) == "table" then
                    -- Each loaded map gets its own wait for the player; time
                    -- spent at the title must not use it up.
                    current.world_wait_attempts = 0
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
