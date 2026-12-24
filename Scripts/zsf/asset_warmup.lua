local Result = require("zsf.result")
local Catalog = require("zsf.voice.catalog")

local AssetWarmup = {}
AssetWarmup.__index = AssetWarmup

local HELPER_ASSET =
    "/Game/Mods/ZoeSupportFire/System/BP_ZSFAssetWarmup"
local HELPER_CLASS_NAME = "BP_ZSFAssetWarmup_C"
local PLAYABLE_WORLD_CLASS_NAME = "PalGameStateInGame"
local START_KEY = "zsf_asset_warmup_start"
local POLL_KEY = "zsf_asset_warmup_status"
local START_RETRY_INTERVAL_MS = 250
local START_FAST_RETRY_LIMIT = 20
local START_FALLBACK_INTERVAL_MS = 1000
local START_FALLBACK_RETRY_LIMIT = 120
local START_PRE_WORLD_INTERVAL_MS = 5000
local START_PRE_WORLD_RETRY_LIMIT = 24
local CORE_POLL_INTERVAL_MS = 100
local VOICE_POLL_INTERVAL_MS = 250
local MAX_WARMUP_MS = 60000
local CORE_ASSET_COUNT = 10
local EXPECTED_LOADED_ASSET_COUNT =
    CORE_ASSET_COUNT + Catalog.expected_line_count

local function is_boolean(value)
    return type(value) == "boolean", "expected a boolean"
end

local function is_number(value)
    return type(value) == "number", "expected a number"
end

function AssetWarmup.new(root, ue, logger, actions)
    root.asset_warmup = {
        active = false,
        core_ready = false,
        voice_ready = false,
        loaded_assets = 0,
        expected_loaded_assets = EXPECTED_LOADED_ASSET_COUNT,
        warmup_failed = false,
        failure_reason = nil,
        helper_class_loads = 0,
        synchronous_core_loads = 0,
        spawn_count = 0,
        start_attempt_count = 0,
        start_retry_count = 0,
        start_retry_delay_ms = 0,
        pre_world_retry_count = 0,
        playable_world_retry_count = 0,
        playable_world_confirmed = false,
        waiting_for_playable_world = false,
        discovery_dormant = false,
        discovery_dormant_count = 0,
        last_start_reason = nil,
        last_world_error_code = nil,
        last_playable_world_error_code = nil,
        poll_count = 0,
        core_poll_count = 0,
        voice_poll_count = 0,
        poll_elapsed_ms = 0,
        world_address = nil,
        world_generation = 0,
    }
    return setmetatable({
        actions = actions,
        active = false,
        actor = nil,
        helper_class = nil,
        logger = logger,
        start_attempt_count = 0,
        poll_count = 0,
        poll_elapsed_ms = 0,
        scheduled_poll_interval_ms = 0,
        root = root,
        ue = ue,
        world_address = nil,
        world_generation = 0,
        completion_logged = false,
        failure_logged = false,
        partial_failure_logged = false,
    }, AssetWarmup)
end

function AssetWarmup:start()
    if self.active == true then
        return Result.ok(false, "asset_warmup_already_started", "asset_warmup_start")
    end
    self.active = true
    self.root.asset_warmup.active = true
    return Result.ok(true, "asset_warmup_started", "asset_warmup_start")
end

function AssetWarmup:resolve_world(context)
    local trainer = type(context) == "table" and context.trainer or nil
    if trainer == nil then
        local found = self.ue:find_first("PalPlayerCharacter")
        if not found.ok then
            return found
        end
        trainer = found.value
    end
    return self.ue:method_object(trainer, "GetWorld")
end

function AssetWarmup:cancel_poll(reason)
    return self.actions:cancel(POLL_KEY, reason or "asset_warmup_cancel")
end

function AssetWarmup:cancel_start(reason)
    return self.actions:cancel(START_KEY, reason or "asset_warmup_cancel")
end

function AssetWarmup:destroy_actor(reason)
    local actor = self.actor
    self.actor = nil
    if actor == nil or not self.ue:is_valid(actor).ok then
        return Result.ok(false, "asset_warmup_actor_absent", "asset_warmup_destroy")
    end
    return self.ue:method(actor, "K2_DestroyActor", nil)
end

function AssetWarmup:reset_world_state(world_address)
    local state = self.root.asset_warmup
    self.poll_count = 0
    self.poll_elapsed_ms = 0
    self.scheduled_poll_interval_ms = 0
    self.start_attempt_count = 0
    self.completion_logged = false
    self.failure_logged = false
    self.partial_failure_logged = false
    state.core_ready = false
    state.voice_ready = false
    state.loaded_assets = 0
    state.warmup_failed = false
    state.failure_reason = nil
    state.start_attempt_count = 0
    state.start_retry_count = 0
    state.start_retry_delay_ms = 0
    state.pre_world_retry_count = 0
    state.playable_world_retry_count = 0
    state.playable_world_confirmed = false
    state.waiting_for_playable_world = false
    state.discovery_dormant = false
    state.last_start_reason = nil
    state.last_world_error_code = nil
    state.last_playable_world_error_code = nil
    state.poll_count = 0
    state.core_poll_count = 0
    state.voice_poll_count = 0
    state.poll_elapsed_ms = 0
    state.world_address = world_address
    state.world_generation = self.world_generation
end

function AssetWarmup:invalidate_world(reason)
    local start_cancelled = self:cancel_start(reason or "world_changed")
    local poll_cancelled = self:cancel_poll(reason or "world_changed")
    local destroyed = self:destroy_actor(reason or "world_changed")
    self.world_address = nil
    self.world_generation = self.world_generation + 1
    self:reset_world_state(nil)
    return Result.combine("asset_warmup_world_invalidated", {
        start_cancelled,
        poll_cancelled,
        destroyed,
    })
end

function AssetWarmup:fail(reason, operation)
    local state = self.root.asset_warmup
    state.warmup_failed = true
    state.failure_reason = tostring(reason or "unknown_failure")
    if self.failure_logged ~= true then
        self.failure_logged = true
        self.logger:emit("ERROR", "asset_warmup_core_failed", {
            loaded_assets = state.loaded_assets,
            operation = operation or "asset_warmup",
            reason = state.failure_reason,
            synchronous_core_loads = state.synchronous_core_loads,
            world_address = state.world_address or "none",
        })
    end
    return Result.err(
        "asset_warmup_failed",
        state.failure_reason,
        operation or "asset_warmup"
    )
end

function AssetWarmup:enter_discovery_dormant()
    local state = self.root.asset_warmup
    state.discovery_dormant = true
    state.waiting_for_playable_world = true
    state.start_retry_delay_ms = 0
    state.discovery_dormant_count =
        (tonumber(state.discovery_dormant_count) or 0) + 1
    self.logger:emit("INFO", "asset_warmup_world_discovery_dormant", {
        attempts = self.start_attempt_count,
        last_error = state.last_playable_world_error_code
            or state.last_world_error_code or "unknown",
        pre_world_retries = state.pre_world_retry_count,
        world_generation = self.world_generation,
    })
    return Result.ok(
        false,
        "asset_warmup_world_discovery_dormant",
        "asset_warmup_start"
    )
end

function AssetWarmup:load_helper_class()
    if self.helper_class ~= nil and self.ue:is_valid(self.helper_class).ok then
        return Result.ok(
            self.helper_class,
            "asset_warmup_class_cached",
            "asset_warmup_class"
        )
    end
    self.helper_class = nil
    local state = self.root.asset_warmup
    state.helper_class_loads = state.helper_class_loads + 1
    local loaded = self.ue:load_blueprint_class(
        HELPER_ASSET,
        HELPER_CLASS_NAME
    )
    if not loaded.ok then
        return self:fail(
            loaded.message or loaded.code,
            "asset_warmup_class"
        )
    end
    self.helper_class = loaded.value
    return Result.ok(
        self.helper_class,
        "asset_warmup_class_loaded",
        "asset_warmup_class"
    )
end

function AssetWarmup:spawn(world)
    local class_result = self:load_helper_class()
    if not class_result.ok then
        return class_result
    end
    local spawned = self.ue:method_object(
        world,
        "SpawnActor",
        class_result.value,
        {},
        {}
    )
    if not spawned.ok then
        return self:fail(
            spawned.message or spawned.code,
            "asset_warmup_spawn"
        )
    end
    self.actor = spawned.value
    self.root.asset_warmup.spawn_count =
        self.root.asset_warmup.spawn_count + 1
    return Result.ok(
        self.actor,
        "asset_warmup_actor_spawned",
        "asset_warmup_spawn"
    )
end

function AssetWarmup:read_status()
    if self.actor == nil or not self.ue:is_valid(self.actor).ok then
        return self:fail("warmup actor became invalid", "asset_warmup_status")
    end
    local core = self.ue:member(self.actor, "core_ready", is_boolean)
    local voice = self.ue:member(self.actor, "voice_ready", is_boolean)
    local loaded = self.ue:member(self.actor, "loaded_assets", is_number)
    local failed = self.ue:member(self.actor, "warmup_failed", is_boolean)
    if type(core) ~= "table" or core.ok ~= true
        or type(voice) ~= "table" or voice.ok ~= true
        or type(loaded) ~= "table" or loaded.ok ~= true
        or type(failed) ~= "table" or failed.ok ~= true
    then
        return self:fail(
            "warmup Blueprint status is unreadable",
            "asset_warmup_status"
        )
    end

    local state = self.root.asset_warmup
    state.core_ready = core.value
    state.voice_ready = voice.value
    state.loaded_assets = math.max(0, math.floor(loaded.value))
    state.warmup_failed = failed.value

    if state.core_ready == true and state.voice_ready == true
        and state.loaded_assets < EXPECTED_LOADED_ASSET_COUNT
    then
        state.warmup_failed = true
        state.failure_reason = string.format(
            "voice warmup catalog mismatch: expected at least %d assets, loaded %d",
            EXPECTED_LOADED_ASSET_COUNT,
            state.loaded_assets
        )
        if self.partial_failure_logged ~= true then
            self.partial_failure_logged = true
            self.logger:emit("ERROR", "asset_warmup_voice_catalog_mismatch", {
                expected_loaded_assets = EXPECTED_LOADED_ASSET_COUNT,
                loaded_assets = state.loaded_assets,
                world_address = state.world_address or "none",
            })
        end
        return Result.ok(
            true,
            "asset_warmup_core_ready_voice_catalog_mismatch",
            "asset_warmup_status"
        )
    end

    if state.warmup_failed == true and state.core_ready ~= true then
        return self:fail(
            "core asset async load reported failure",
            "asset_warmup_status"
        )
    end
    if state.warmup_failed == true and state.core_ready == true then
        state.failure_reason = "voice asset async load reported failure"
        if self.partial_failure_logged ~= true then
            self.partial_failure_logged = true
            self.logger:emit("WARN", "asset_warmup_voice_partial_failure", {
                loaded_assets = state.loaded_assets,
                world_address = state.world_address or "none",
            })
        end
        return Result.ok(
            true,
            "asset_warmup_core_ready_voice_failed",
            "asset_warmup_status"
        )
    end
    if state.core_ready == true and state.voice_ready == true then
        if self.completion_logged ~= true then
            self.completion_logged = true
            self.logger:emit("INFO", "asset_warmup_complete", {
                helper_class_loads = state.helper_class_loads,
                loaded_assets = state.loaded_assets,
                spawn_count = state.spawn_count,
                synchronous_core_loads = state.synchronous_core_loads,
                world_address = state.world_address or "none",
            })
        end
        return Result.ok(true, "asset_warmup_complete", "asset_warmup_status")
    end
    return Result.ok(false, "asset_warmup_pending", "asset_warmup_status")
end

function AssetWarmup:schedule_poll(interval_ms)
    if self.active ~= true or self.root.active ~= true then
        return Result.ok(false, "asset_warmup_inactive", "asset_warmup_schedule")
    end
    local expected_world_generation = self.world_generation
    local delay_ms = tonumber(interval_ms)
        or (self.root.asset_warmup.core_ready == true
            and VOICE_POLL_INTERVAL_MS or CORE_POLL_INTERVAL_MS)
    self.scheduled_poll_interval_ms = delay_ms
    local token = self.root:make_runtime_token(self.root:next_action_id())
    local scheduled = self.actions:schedule_unique(
        POLL_KEY,
        delay_ms,
        token,
        function()
            return self:poll(expected_world_generation)
        end
    )
    if not scheduled.ok then
        return self:fail(
            scheduled.message or scheduled.code,
            "asset_warmup_schedule"
        )
    end
    return scheduled
end

function AssetWarmup:schedule_start(delay_ms, reason)
    if self.active ~= true or self.root.active ~= true then
        return Result.ok(
            false,
            "asset_warmup_inactive",
            "asset_warmup_schedule_start"
        )
    end
    if self.root.map_loading == true then
        return Result.err(
            "map_loading",
            "cannot start asset warmup while a map is loading",
            "asset_warmup_schedule_start"
        )
    end
    local expected_world_generation = self.world_generation
    local selected_delay = math.max(0, tonumber(delay_ms) or 0)
    local state = self.root.asset_warmup
    state.start_retry_delay_ms = selected_delay
    state.last_start_reason = reason or state.last_start_reason or "unspecified"
    local token = self.root:make_runtime_token(self.root:next_action_id())
    local scheduled = self.actions:schedule_unique(
        START_KEY,
        selected_delay,
        token,
        function()
            return self:attempt_start(expected_world_generation)
        end
    )
    if not scheduled.ok then
        return self:fail(
            scheduled.message or scheduled.code,
            "asset_warmup_schedule_start"
        )
    end
    return scheduled
end

function AssetWarmup:wake(reason)
    if self.active ~= true or self.root.active ~= true then
        return Result.ok(false, "asset_warmup_inactive", "asset_warmup_wake")
    end
    if self.root.map_loading == true then
        return Result.err(
            "map_loading",
            "cannot wake asset warmup while a map is loading",
            "asset_warmup_wake"
        )
    end
    local state = self.root.asset_warmup
    if state.warmup_failed == true then
        return Result.ok(false, "asset_warmup_blocked", "asset_warmup_wake")
    end
    if state.discovery_dormant == true then
        return Result.ok(
            false,
            "asset_warmup_world_discovery_dormant",
            "asset_warmup_wake"
        )
    end
    if state.core_ready == true and state.voice_ready == true then
        return Result.ok(false, "asset_warmup_complete", "asset_warmup_wake")
    end
    -- Do not touch the UObject here.  wake() is called from LoadMapPost and
    -- must only enqueue work that runs after the native map hook returns.
    if self.actor ~= nil then
        return Result.ok(false, "asset_warmup_running", "asset_warmup_wake")
    end
    return self:schedule_start(0, reason or "unspecified")
end

function AssetWarmup:attempt_start(expected_world_generation)
    if expected_world_generation ~= self.world_generation then
        return Result.ok(
            false,
            "asset_warmup_stale_world_noop",
            "asset_warmup_start"
        )
    end
    if self.active ~= true or self.root.active ~= true
        or self.root.map_loading == true
    then
        return Result.ok(false, "asset_warmup_inactive", "asset_warmup_start")
    end

    self.start_attempt_count = self.start_attempt_count + 1
    local state = self.root.asset_warmup
    state.start_attempt_count = self.start_attempt_count
    local observed = self:observe(nil)
    if observed.ok ~= true then
        if state.warmup_failed == true then
            return observed
        end
        return self:fail(
            observed.message or observed.code,
            "asset_warmup_start"
        )
    end
    if observed.code ~= "asset_warmup_world_not_ready" then
        return observed
    end

    state.start_retry_count = state.start_retry_count + 1
    state.last_world_error_code = type(observed.meta) == "table"
        and observed.meta.cause_code or nil
    local playable_world = self.ue:find_first(PLAYABLE_WORLD_CLASS_NAME)
    if playable_world.ok ~= true then
        state.playable_world_confirmed = false
        state.waiting_for_playable_world = true
        state.pre_world_retry_count = state.pre_world_retry_count + 1
        state.last_playable_world_error_code = playable_world.code
        if state.pre_world_retry_count
            > START_FAST_RETRY_LIMIT + START_PRE_WORLD_RETRY_LIMIT
        then
            return self:enter_discovery_dormant()
        end
        local pre_world_delay =
            state.pre_world_retry_count <= START_FAST_RETRY_LIMIT
                and START_RETRY_INTERVAL_MS or START_PRE_WORLD_INTERVAL_MS
        local scheduled = self:schedule_start(
            pre_world_delay,
            "playable_world_not_ready"
        )
        if not scheduled.ok then
            return scheduled
        end
        return Result.combine("asset_warmup_start_retry", {
            observed,
            scheduled,
        })
    end

    state.playable_world_confirmed = true
    state.waiting_for_playable_world = false
    state.last_playable_world_error_code = nil
    state.playable_world_retry_count = state.playable_world_retry_count + 1
    if state.playable_world_retry_count
        > START_FAST_RETRY_LIMIT + START_FALLBACK_RETRY_LIMIT
    then
        return self:fail(
            string.format(
                "playable world discovery timed out after %d attempts (last=%s)",
                state.playable_world_retry_count,
                tostring(state.last_world_error_code or "unknown")
            ),
            "asset_warmup_start"
        )
    end
    local retry_delay =
        state.playable_world_retry_count <= START_FAST_RETRY_LIMIT
        and START_RETRY_INTERVAL_MS or START_FALLBACK_INTERVAL_MS
    local scheduled = self:schedule_start(retry_delay, "world_not_ready")
    if not scheduled.ok then
        return scheduled
    end
    return Result.combine("asset_warmup_start_retry", {
        observed,
        scheduled,
    })
end

function AssetWarmup:poll(expected_world_generation)
    if expected_world_generation ~= self.world_generation then
        return Result.ok(
            false,
            "asset_warmup_stale_world_noop",
            "asset_warmup_poll"
        )
    end
    self.poll_count = self.poll_count + 1
    local elapsed = math.max(0, tonumber(self.scheduled_poll_interval_ms) or 0)
    self.poll_elapsed_ms = self.poll_elapsed_ms + elapsed
    local state = self.root.asset_warmup
    state.poll_count = self.poll_count
    state.poll_elapsed_ms = self.poll_elapsed_ms
    if state.core_ready == true then
        state.voice_poll_count = state.voice_poll_count + 1
    else
        state.core_poll_count = state.core_poll_count + 1
    end
    local status = self:read_status()
    if not status.ok or state.warmup_failed == true
        or (state.core_ready == true and state.voice_ready == true)
    then
        return status
    end
    if self.poll_elapsed_ms >= MAX_WARMUP_MS then
        return self:fail("async warmup timed out", "asset_warmup_poll")
    end
    return self:schedule_poll(
        state.core_ready == true
            and VOICE_POLL_INTERVAL_MS or CORE_POLL_INTERVAL_MS
    )
end

function AssetWarmup:observe(context)
    if self.active ~= true or self.root.active ~= true then
        return Result.ok(false, "asset_warmup_inactive", "asset_warmup_observe")
    end
    if self.root.asset_warmup.warmup_failed == true then
        return Result.ok(false, "asset_warmup_blocked", "asset_warmup_observe")
    end

    local resolved = self:resolve_world(context)
    if not resolved.ok then
        return Result.ok(
            false,
            "asset_warmup_world_not_ready",
            "asset_warmup_observe",
            {
                cause_code = resolved.code,
                cause_operation = resolved.operation,
            }
        )
    end
    local address = self.ue:address(resolved.value)
    if not address.ok then
        return Result.ok(
            false,
            "asset_warmup_world_not_ready",
            "asset_warmup_observe",
            {
                cause_code = address.code,
                cause_operation = address.operation,
            }
        )
    end
    local world_address = tostring(address.value)
    if self.world_address ~= nil and self.world_address ~= world_address then
        self:invalidate_world("world_changed")
    end
    if self.world_address == nil then
        self.world_address = world_address
        self.root.asset_warmup.world_address = world_address
        self.root.asset_warmup.world_generation = self.world_generation
    end

    if self.actor == nil or not self.ue:is_valid(self.actor).ok then
        local spawned = self:spawn(resolved.value)
        if not spawned.ok then
            return spawned
        end
    end
    local status = self:read_status()
    local state = self.root.asset_warmup
    if status.ok and state.warmup_failed ~= true
        and (state.core_ready ~= true or state.voice_ready ~= true)
    then
        local scheduled = self:schedule_poll(
            state.core_ready == true
                and VOICE_POLL_INTERVAL_MS or CORE_POLL_INTERVAL_MS
        )
        return Result.combine("asset_warmup_observe", { status, scheduled })
    end
    return status
end

function AssetWarmup:clear(reason)
    self.active = false
    self.root.asset_warmup.active = false
    local start_cancelled = self:cancel_start(reason or "asset_warmup_clear")
    local poll_cancelled = self:cancel_poll(reason or "asset_warmup_clear")
    local destroyed = self:destroy_actor(reason or "asset_warmup_clear")
    self.helper_class = nil
    self.world_address = nil
    self.world_generation = self.world_generation + 1
    self:reset_world_state(nil)
    return Result.combine("asset_warmup_clear", {
        start_cancelled,
        poll_cancelled,
        destroyed,
    })
end

AssetWarmup.START_KEY = START_KEY
AssetWarmup.POLL_KEY = POLL_KEY
AssetWarmup.PLAYABLE_WORLD_CLASS_NAME = PLAYABLE_WORLD_CLASS_NAME
AssetWarmup.START_RETRY_INTERVAL_MS = START_RETRY_INTERVAL_MS
AssetWarmup.START_FAST_RETRY_LIMIT = START_FAST_RETRY_LIMIT
AssetWarmup.START_FALLBACK_INTERVAL_MS = START_FALLBACK_INTERVAL_MS
AssetWarmup.START_FALLBACK_RETRY_LIMIT = START_FALLBACK_RETRY_LIMIT
AssetWarmup.START_PRE_WORLD_INTERVAL_MS = START_PRE_WORLD_INTERVAL_MS
AssetWarmup.START_PRE_WORLD_RETRY_LIMIT = START_PRE_WORLD_RETRY_LIMIT
AssetWarmup.MAX_START_ATTEMPTS = 1
    + START_FAST_RETRY_LIMIT + START_FALLBACK_RETRY_LIMIT
AssetWarmup.MAX_PRE_WORLD_ATTEMPTS = 1
    + START_FAST_RETRY_LIMIT + START_PRE_WORLD_RETRY_LIMIT

return AssetWarmup
