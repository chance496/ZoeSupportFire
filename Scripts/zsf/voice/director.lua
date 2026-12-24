local Catalog = require("zsf.voice.catalog")
local Result = require("zsf.result")
local UnrealParam = require("zsf.unreal_param")

local VoiceDirector = {}
VoiceDirector.__index = VoiceDirector

local GAMEPLAY_STATICS_DEFAULT = "/Script/Engine.Default__GameplayStatics"
local ASSET_REGISTRY_HELPERS =
    "/Script/AssetRegistry.Default__AssetRegistryHelpers"
local PAL_FACIAL_COMPONENT_CLASS = "/Script/Pal.PalFacialComponent"
local NEGATIVE_TIME = -1e9
local HELICOPTER_BOARDING_EVENT = "helicopter_boarding"
local HOOK_EVENT_DEDUP_SECONDS = 0.5
local ASSET_EVENT_RETENTION_SECONDS = 5.0
local REGION_OVERLAP_HOOK = {
    key = "zsf_voice_region_overlap",
    path = "/Script/Pal.PalRegionAreaTriggerBase:OnOverlap",
    route = "PalRegionAreaTriggerBase.OnOverlap",
}
local GAMEPLAY_HOOKS = {
    {
        event = "fishing_start",
        key = "zsf_voice_fishing_state",
        path = "/Script/Pal.PalFishingComponent:OnChangeRodState",
        route = "PalFishingComponent.OnChangeRodState",
        type = "fishing_state",
    },
    {
        event = "capture_success",
        key = "zsf_voice_capture_success",
        path = "/Script/Pal.PalCaptureJudgeObject:OnCaptureSuccess",
        route = "PalCaptureJudgeObject.OnCaptureSuccess",
        type = "event",
    },
    {
        event = "capture_fail",
        key = "zsf_voice_capture_fail_test",
        path = "/Script/Pal.PalCaptureJudgeObject:OnFailedByTest",
        route = "PalCaptureJudgeObject.OnFailedByTest",
        type = "event",
    },
    {
        event = "capture_fail",
        key = "zsf_voice_capture_fail_mp",
        path = "/Script/Pal.PalCaptureJudgeObject:OnFailedByMP",
        route = "PalCaptureJudgeObject.OnFailedByMP",
        type = "event",
    },
}

local function non_nil(value)
    return value ~= nil, "expected a non-nil value"
end

local function boolean(value)
    return type(value) == "boolean", "expected a boolean"
end

local function number(value)
    return type(value) == "number", "expected a number"
end

local function scalar(value, upper, lower)
    if type(value) ~= "table" then
        return nil
    end
    return tonumber(value[upper] or value[lower])
end

local function angle_delta(left, right)
    local delta = math.abs((tonumber(left) or 0) - (tonumber(right) or 0))
        % 360.0
    return math.min(delta, 360.0 - delta)
end

local unwrap = UnrealParam.unwrap

local function reflected_value_text(value)
    local current = unwrap(value)
    if current == nil then
        return nil
    end
    local converted, text = pcall(function()
        return current:ToString()
    end)
    if converted and text ~= nil then
        return tostring(text)
    end
    local stringified, fallback = pcall(tostring, current)
    return stringified and fallback or nil
end

local function object_address(value)
    local current = unwrap(value)
    if current == nil then
        return nil
    end
    local ok, address = pcall(function()
        return current:GetAddress()
    end)
    return ok and tostring(address) or nil
end

local function counter(state, field)
    if type(state) ~= "table" or type(state[field]) ~= "number" then
        return 0
    end
    return state[field]
end

local function event_count(catalog)
    local count = 0
    for _, event in pairs(catalog.events or {}) do
        count = count + #(event.lines or {})
    end
    return count
end

function VoiceDirector.new(root, ue, logger, options)
    local settings = options or {}
    local catalog = settings.catalog or Catalog
    root.voice = {
        asset_failures = 0,
        asset_not_ready_skips = 0,
        asset_pending_expired = 0,
        asset_pending_retained = 0,
        boarding_deferred_missing_asset = 0,
        boarding_last_serial = nil,
        boarding_plays = 0,
        boarding_requests = 0,
        dropped_busy = 0,
        dropped_cooldown = 0,
        dropped_events = 0,
        dropped_stale = 0,
        dropped_superseded = 0,
        enabled = false,
        event_only = settings.event_only == true,
        event_count = event_count(catalog),
        events_offered = 0,
        events_played = {},
        failures = 0,
        gameplay_hook_events = 0,
        gameplay_hook_ignored = 0,
        gameplay_hook_state = "UNREGISTERED",
        ambient_ticks = 0,
        deadline_ticks = 0,
        event_ticks = 0,
        direct_events = 0,
        lifecycle_events = 0,
        idle_offers = 0,
        last_event = nil,
        last_line = nil,
        mouth_failures = 0,
        mouth_starts = 0,
        mouth_state = "CLOSED",
        plays = 0,
        queue_size = 0,
        region_hook_events = 0,
        region_hook_ignored = 0,
        region_hook_state = "UNREGISTERED",
        region_interruptions = 0,
        region_plays = 0,
        region_requests = 0,
        state = "DORMANT",
        zone_entries = 0,
    }
    return setmetatable({
        active = false,
        attenuation = nil,
        catalog = catalog,
        -- The supported Windows CRT clock measures elapsed process time with
        -- subsecond precision; os.time quantizes the 50/500 ms dedup windows.
        clock = settings.clock or os.clock,
        combat_end_due_at = nil,
        current_audio = nil,
        current_facial = nil,
        deployment_serial = tonumber(root.deployment_serial),
        last_recall_serial = nil,
        recall_retired = false,
        event_sequence = 0,
        event_only = settings.event_only == true,
        facial_component_class = nil,
        fishing_active_by_component = {},
        gameplay_statics = nil,
        gameplay_hooks_installed = {},
        hooks = settings.hooks,
        idle_due_at = nil,
        idle_snapshot = nil,
        last_hook_event_at = {},
        last_runtime_event_at = {},
        last_actor = nil,
        last_actor_generation = nil,
        last_damage_callbacks = nil,
        last_deployed = nil,
        last_event_at = {},
        last_line_by_event = {},
        last_missile_serial = nil,
        last_rolls_started = nil,
        last_spoke_at = NEGATIVE_TIME,
        last_target_address = nil,
        logger = logger,
        low_hp_latched = nil,
        next_combat_taunt_at = nil,
        priority_request = nil,
        pending_hook_events = {},
        pending_runtime_events = {},
        pending_asset_events = {},
        region_hook_installed = false,
        region_played = {},
        region_request = nil,
        candidates = {},
        random = settings.random or math.random,
        root = root,
        sound_cache = {},
        ue = ue,
        busy_until = NEGATIVE_TIME,
    }, VoiceDirector)
end

-- Zoe-owned audio/facial components are destroyed with their actor.  Recall
-- cleanup must therefore be a pure Lua reference drop: even IsValid on a freed
-- UE4SS wrapper can raise a native access violation that pcall cannot contain.
function VoiceDirector:drop_owner_attached_references(reason, serial)
    self.current_audio = nil
    self.current_facial = nil
    self.last_actor = nil
    self.priority_request = nil
    self.busy_until = NEGATIVE_TIME
    self.deployment_serial = tonumber(serial)
        or tonumber(self.root.deployment_serial)
    self.root.voice.mouth_state = "CLOSED"
    if self.root.voice.state == "PLAYING" then
        self.root.voice.state = self.active == true and "READY" or "DORMANT"
    end
    if type(self.logger.is_enabled) == "function"
        and self.logger:is_enabled("DEBUG")
    then
        self.logger:emit("DEBUG", "voice_owner_references_dropped", {
            reason = reason or "unspecified",
            deployment_serial = self.deployment_serial or "none",
        })
    end
end

function VoiceDirector:now()
    local ok, value = pcall(self.clock)
    if ok and type(value) == "number" then
        return value
    end
    return 0
end

function VoiceDirector:random_sample()
    local ok, value = pcall(self.random)
    if not ok or type(value) ~= "number" then
        return 0
    end
    if value < 0 then
        return 0
    end
    if value >= 1 then
        return 0.999999
    end
    return value
end

function VoiceDirector:random_between(minimum, maximum)
    return minimum + (maximum - minimum) * self:random_sample()
end

function VoiceDirector:update_queue_size()
    local queued = 0
    if self.region_request ~= nil then
        queued = queued + 1
    end
    if self.priority_request ~= nil then
        queued = queued + 1
    end
    for _ in pairs(self.pending_asset_events) do
        queued = queued + 1
    end
    self.root.voice.queue_size = queued
end

function VoiceDirector:has_pending_asset_work()
    if self.priority_request ~= nil or self.region_request ~= nil then
        return true
    end
    return next(self.pending_asset_events) ~= nil
end

function VoiceDirector:clear_candidates()
    self.candidates = {}
    self:update_queue_size()
end

function VoiceDirector:helicopter_state()
    local service = self.root.helicopter_service
    if type(service) == "table" and type(service.state) == "string" then
        return service.state
    end
    local state = type(self.root.helicopter) == "table"
        and self.root.helicopter.state or nil
    return type(state) == "string" and state or nil
end

function VoiceDirector:is_helicopter_voice_active()
    local state = self:helicopter_state()
    return state == "BOARDING" or state == "MOUNTED" or state == "RETURNING"
end

function VoiceDirector:is_voice_available()
    -- A real recall must win over a helicopter state that has not completed
    -- its asynchronous teardown yet.  Exact native Ride/GetOff bookkeeping is
    -- filtered by the lifecycle dispatcher and never sets this latch.
    if self.recall_retired == true then
        return false
    end
    return (type(self.root.zoe) == "table"
            and self.root.zoe.deployment_active == true)
        or self:is_helicopter_voice_active()
end

-- Recall-pre cleanup owns no UObject operations.  Only the helicopter Ride
-- transition is exempt: in that route the same live Zoe stays attached to the
-- helicopter even though the stock holder deployment flag briefly clears.
function VoiceDirector:retire_recalled_deployment(event)
    local event_serial = type(event) == "table"
        and (tonumber(event.deployment_serial)
            or tonumber(event.lifecycle_serial))
        or nil
    event_serial = event_serial or tonumber(self.root.deployment_serial)
    self.deployment_serial = event_serial
    if type(event) == "table"
        and event.active == false
        and event.ownership_transition == true
    then
        -- Ride is a continuous Zoe lifetime from the voice user's point of
        -- view. Rebase queued scalar metadata so the newly advanced fence
        -- invalidates old callbacks without discarding valid boarding work.
        local function rebase(item)
            if type(item) ~= "table" then
                return
            end
            item.deployment_serial = event_serial
            if type(item.metadata) == "table" then
                item.metadata.deployment_serial = event_serial
            end
        end
        rebase(self.priority_request)
        rebase(self.region_request)
        for _, pending in pairs(self.pending_hook_events) do
            rebase(pending)
        end
        for _, pending in pairs(self.pending_runtime_events) do
            rebase(pending)
        end
        for _, pending in pairs(self.pending_asset_events) do
            rebase(pending)
        end
        for _, candidate in ipairs(self.candidates) do
            rebase(candidate)
        end
        self.recall_retired = false
        return Result.ok(
            false,
            "voice_helicopter_deployment_continues",
            "voice_lifecycle_change"
        )
    end
    if self.recall_retired == true
        and (event_serial == nil
            or event_serial == self.last_recall_serial)
    then
        return Result.ok(
            false,
            "voice_recall_already_retired",
            "voice_lifecycle_change"
        )
    end
    self.recall_retired = true
    self.last_recall_serial = event_serial

    self:drop_owner_attached_references("zoe_recalled", event_serial)
    self.pending_hook_events = {}
    self.pending_runtime_events = {}
    self.pending_asset_events = {}
    self.priority_request = nil
    self.region_request = nil
    self.candidates = {}
    self.fishing_active_by_component = {}
    self.combat_end_due_at = nil
    self.next_combat_taunt_at = nil
    self.low_hp_latched = nil
    self.idle_due_at = nil
    self.idle_snapshot = nil
    self.last_actor_generation = nil
    self.last_deployed = false
    self:update_queue_size()
    -- root:advance_deployment_serial has already severed every stale
    -- actor/deployment callback's user closure in pure Lua.  Do not call
    -- CancelDelayedAction through halt_voice_periodic from this native
    -- lifecycle pre-listener; LifecycleDispatcher performs the native guard
    -- cancellation only after vanilla's active-change function returns.
    return Result.ok(
        true,
        "voice_recall_retired",
        "voice_lifecycle_change"
    )
end

function VoiceDirector:on_zoe_lifecycle_changing(event)
    if type(event) ~= "table" or event.is_zoe ~= true
        or type(event.active) ~= "boolean"
    then
        return Result.ok(
            false,
            "voice_lifecycle_change_ignored",
            "voice_lifecycle_change"
        )
    end
    self.deployment_serial = tonumber(event.deployment_serial)
        or tonumber(event.lifecycle_serial)
        or tonumber(self.root.deployment_serial)
    if event.active == true then
        self.recall_retired = false
        return Result.ok(
            false,
            "voice_deployment_advanced",
            "voice_lifecycle_change"
        )
    end
    return self:retire_recalled_deployment(event)
end

function VoiceDirector:resolve_voice_actor(context)
    local service = self.root.helicopter_service
    local candidates = {}
    local function append(actor)
        if actor ~= nil then
            candidates[#candidates + 1] = actor
        end
    end
    append(type(context) == "table" and context.zoe_actor or nil)
    append(type(service) == "table" and service.zoe or nil)
    append(self.last_actor)
    for _, actor in ipairs(candidates) do
        if actor ~= nil and self.ue:is_valid(actor).ok then
            return actor
        end
    end
    return nil
end

function VoiceDirector:is_local_region_overlap_actor(actor_parameter)
    local observed_address = object_address(actor_parameter)
    if observed_address == nil then
        return false
    end
    local context = self.root.observation_context
    local service = self.root.helicopter_service
    local candidates = {}
    local function append(candidate)
        if candidate ~= nil then
            candidates[#candidates + 1] = candidate
        end
    end
    append(type(context) == "table" and context.trainer or nil)
    append(type(service) == "table" and service.player or nil)
    append(type(service) == "table" and service.zoe or nil)
    append(type(service) == "table" and service.controller_actor or nil)
    for _, candidate in ipairs(candidates) do
        local candidate_address = object_address(candidate)
        if candidate_address ~= nil and candidate_address == observed_address then
            return true
        end
    end
    return false
end

function VoiceDirector:region_row_key(trigger_parameter)
    local trigger = unwrap(trigger_parameter)
    if trigger == nil then
        return nil
    end
    local ok, key = pcall(function()
        return trigger.AreaName.Key
    end)
    return ok and reflected_value_text(key) or nil
end

function VoiceDirector:queue_region_event(row_key, now)
    local definition = self.catalog.region_rows
        and self.catalog.region_rows[row_key] or nil
    if type(definition) ~= "table" then
        self.root.voice.region_hook_ignored =
            self.root.voice.region_hook_ignored + 1
        return Result.ok(false, "voice_region_unmapped", "voice_region_queue")
    end
    if not self:is_voice_available() then
        self.root.voice.region_hook_ignored =
            self.root.voice.region_hook_ignored + 1
        return Result.ok(false, "voice_region_zoe_absent", "voice_region_queue")
    end
    local once_key = definition.once_key or definition.event
    if self.region_played[once_key] == true
        or (self.region_request ~= nil
            and self.region_request.once_key == once_key)
    then
        return Result.ok(false, "voice_region_already_handled", "voice_region_queue")
    end
    if not self:event_available(definition.event) then
        return Result.err(
            "voice_region_event_unavailable",
            tostring(definition.event),
            "voice_region_queue"
        )
    end
    self.region_request = {
        actor_generation = tonumber(self.root.actor_generation),
        deployment_serial = tonumber(self.root.deployment_serial),
        event = definition.event,
        once_key = once_key,
        requested_at = now,
        row_key = row_key,
    }
    self.root.voice.region_requests = self.root.voice.region_requests + 1
    self:update_queue_size()
    local scheduled = type(self.root.schedule_voice_observation) == "function"
        and self.root:schedule_voice_observation(0, true) or nil
    if type(scheduled) == "table" and scheduled.ok ~= true then
        self.logger:result("WARN", "voice_region_wake_failed", scheduled, {
            row_key = row_key,
        })
    end
    return Result.ok(true, "voice_region_queued", "voice_region_queue", {
        event = definition.event,
        row_key = row_key,
    })
end

function VoiceDirector:on_region_overlap(trigger_parameter, actor_parameter)
    if self.active ~= true or self.root.active ~= true then
        return nil
    end
    if not self:is_local_region_overlap_actor(actor_parameter) then
        self.root.voice.region_hook_ignored =
            self.root.voice.region_hook_ignored + 1
        return nil
    end
    local row_key = self:region_row_key(trigger_parameter)
    if row_key == nil then
        self.root.voice.region_hook_ignored =
            self.root.voice.region_hook_ignored + 1
        return nil
    end
    self.root.voice.region_hook_events =
        self.root.voice.region_hook_events + 1
    local queued = self:queue_region_event(row_key, self:now())
    if not queued.ok then
        self.logger:result("WARN", "voice_region_event_rejected", queued, {
            row_key = row_key,
            route = REGION_OVERLAP_HOOK.route,
        })
    end
    return nil
end

function VoiceDirector:wake_voice_observation(source)
    local scheduled = type(self.root.schedule_voice_observation) == "function"
        and self.root:schedule_voice_observation(0, true, source) or nil
    if type(scheduled) == "table" and scheduled.ok ~= true then
        self.logger:result("WARN", "voice_gameplay_wake_failed", scheduled, {
            source = source or "unknown",
        })
    end
end

-- Native gameplay boundaries enqueue only the exact presentation edge they
-- observed.  The queue is bounded by event name, actor generation and the
-- existing five-second asset-retention rule; it is not a polling backlog.
function VoiceDirector:queue_runtime_event(event_name, metadata, source)
    if self.active ~= true or self.root.active ~= true
        or self.event_only == true or not self:is_voice_available()
    then
        return Result.ok(
            false,
            "voice_runtime_event_inactive",
            "voice_runtime_event_queue"
        )
    end
    if not self:event_available(event_name) then
        return Result.err(
            "voice_runtime_event_unavailable",
            tostring(event_name),
            "voice_runtime_event_queue"
        )
    end
    local now = self:now()
    local last = self.last_runtime_event_at[event_name] or NEGATIVE_TIME
    if now - last < 0.05 then
        return Result.ok(
            false,
            "voice_runtime_event_duplicate",
            "voice_runtime_event_queue"
        )
    end
    self.last_runtime_event_at[event_name] = now
    local fields = metadata or {}
    fields.actor_generation = tonumber(self.root.actor_generation)
    fields.deployment_serial = tonumber(self.root.deployment_serial)
    fields.requested_at = fields.requested_at or now
    fields.source = fields.source or source or "runtime_event"
    self.pending_runtime_events[event_name] = fields
    self.root.voice.direct_events = self.root.voice.direct_events + 1
    self:reset_idle(now)
    self:wake_voice_observation(source or event_name)
    return Result.ok(
        true,
        "voice_runtime_event_queued",
        "voice_runtime_event_queue"
    )
end

function VoiceDirector:observe_runtime_events(now)
    for event_name, pending in pairs(self.pending_runtime_events) do
        self.pending_runtime_events[event_name] = nil
        if type(pending) == "table"
            and pending.actor_generation == tonumber(self.root.actor_generation)
            and (pending.deployment_serial == nil
                or pending.deployment_serial
                    == tonumber(self.root.deployment_serial))
        then
            self:offer_event(event_name, now, pending)
        else
            self:record_dropped("stale", 1)
        end
    end
end

function VoiceDirector:schedule_deadline(now)
    if type(self.root.schedule_voice_deadline) ~= "function" then
        return Result.ok(false, "voice_deadline_scheduler_unavailable",
            "voice_deadline_schedule")
    end
    local due = nil
    if self.combat_end_due_at ~= nil then
        due = self.combat_end_due_at
    end
    if self.next_combat_taunt_at ~= nil
        and (due == nil or self.next_combat_taunt_at < due)
    then
        due = self.next_combat_taunt_at
    end
    if due == nil then
        if type(self.root.halt_voice_deadline) == "function" then
            return self.root:halt_voice_deadline("voice_deadline_absent")
        end
        return Result.ok(false, "voice_deadline_absent",
            "voice_deadline_schedule")
    end
    local delay_ms = math.max(0, math.floor((due - now) * 1000))
    return self.root:schedule_voice_deadline(delay_ms, "combat_voice_deadline")
end

function VoiceDirector:on_combat_target_changed(current, previous, source)
    if self.active ~= true or self.event_only == true then
        return Result.ok(false, "voice_combat_event_inactive",
            "voice_combat_event")
    end
    if current == previous then
        return Result.ok(false, "voice_combat_target_unchanged",
            "voice_combat_event")
    end
    local now = self:now()
    self.last_target_address = current
    if previous == nil and current ~= nil then
        self.combat_end_due_at = nil
        self:schedule_next_taunt(now)
        local queued = self:queue_runtime_event("combat_start", {
            target_address = tostring(current),
        }, source or "target_selected")
        self:schedule_deadline(now)
        return queued
    end
    if previous ~= nil and current == nil then
        self.combat_end_due_at = now
            + (self.catalog.combat_end_delay_seconds or 3)
        self.next_combat_taunt_at = nil
        return self:schedule_deadline(now)
    end
    self.combat_end_due_at = nil
    self:schedule_next_taunt(now)
    self:schedule_deadline(now)
    return self:queue_runtime_event("combat_start", {
        target_address = tostring(current),
    }, source or "target_replaced")
end

function VoiceDirector:on_zoe_lifecycle_event(event)
    if self.active ~= true or type(event) ~= "table"
        or event.is_zoe ~= true or type(event.active) ~= "boolean"
    then
        return Result.ok(false, "voice_lifecycle_event_ignored",
            "voice_lifecycle_event")
    end
    self.root.voice.lifecycle_events = self.root.voice.lifecycle_events + 1
    local event_serial = tonumber(event.deployment_serial)
        or tonumber(event.lifecycle_serial)
        or tonumber(self.root.deployment_serial)
    if event.active == true then
        self.recall_retired = false
    end
    -- The dispatcher consumes exact Ride/GetOff ownership bookkeeping before
    -- listeners.  Consequently every other inactive event is destructive,
    -- even if the helicopter state machine has not yet left BOARDING/MOUNTED.
    -- Retire before consulting is_voice_available so stale service state can
    -- never retain an audio, facial or actor wrapper past vanilla recall.
    if event.active == false and event.ownership_transition ~= true then
        self:retire_recalled_deployment(event)
        self.last_deployed = false
        self:snapshot_counters()
        return Result.ok(true, "voice_lifecycle_recalled",
            "voice_lifecycle_event")
    end
    local now = self:now()
    local available = self:is_voice_available()
    if event_serial ~= nil and event_serial ~= self.deployment_serial then
        -- Stock Ride temporarily clears the holder deployment while the same
        -- live Zoe remains owned by the helicopter session.  Adopt the new
        -- scalar fence without discarding its just-queued boarding request.
        if event.active == false
            and event.ownership_transition == true
            and available
        then
            self.deployment_serial = event_serial
        elseif event.active == false then
            self:retire_recalled_deployment(event)
        else
            self:drop_owner_attached_references(
                "zoe_redeployed",
                event_serial
            )
        end
    else
        self.deployment_serial = event_serial
    end
    local previous = self.last_deployed
    self.last_deployed = available
    self:snapshot_counters()
    if available then
        if type(event.context) == "table" then
            local actor = self:resolve_voice_actor(event.context)
            if actor ~= nil then
                self.last_actor = actor
            end
            self:reset_idle(
                now,
                self:trainer_idle_snapshot(event.context.trainer)
            )
        end
        if self.event_only ~= true and previous ~= true
            and event.active == true
        then
            self:queue_runtime_event("summon", {
                actor_generation = tonumber(self.root.actor_generation),
                deployment_serial = event_serial,
            }, event.route or "zoe_lifecycle")
        end
        if self.event_only ~= true
            and event.active == true
            and type(self.root.schedule_voice_observation) == "function"
        then
            self.root:schedule_voice_observation(
                self.root.voice_interval_ms or 1000,
                false,
                "zoe_deployed"
            )
        end
        return Result.ok(true, "voice_lifecycle_available",
            "voice_lifecycle_event")
    end

    -- Backup for integrations that have not wired the native pre-listener;
    -- a pre-retired event is a scalar-token no-op here.
    self:retire_recalled_deployment(event)
    return Result.ok(true, "voice_lifecycle_recalled",
        "voice_lifecycle_event")
end

function VoiceDirector:initialize_context(context)
    local now = self:now()
    self.last_deployed = self:is_voice_available()
    self.last_actor_generation = tonumber(self.root.actor_generation)
    self.deployment_serial = tonumber(self.root.deployment_serial)
    self:snapshot_counters()
    local actor = self:resolve_voice_actor(context)
    if actor ~= nil then
        self.last_actor = actor
    end
    if self.last_deployed == true and type(context) == "table" then
        self:reset_idle(now, self:trainer_idle_snapshot(context.trainer))
    else
        self.idle_due_at = nil
        self.idle_snapshot = nil
    end
    return Result.ok(true, "voice_context_initialized", "voice_context")
end

function VoiceDirector:reset_idle(now, snapshot)
    self.idle_due_at = now + (self.catalog.idle_delay_seconds or 15.0)
    if snapshot ~= nil then
        self.idle_snapshot = snapshot
    end
end

function VoiceDirector:queue_hook_event(event_name, source)
    if self.active ~= true or self.root.active ~= true
        or not self:is_voice_available()
    then
        self.root.voice.gameplay_hook_ignored =
            self.root.voice.gameplay_hook_ignored + 1
        return Result.ok(false, "voice_gameplay_zoe_absent", "voice_gameplay_queue")
    end
    if not self:event_available(event_name) then
        return Result.err(
            "voice_gameplay_event_unavailable",
            tostring(event_name),
            "voice_gameplay_queue"
        )
    end
    local now = self:now()
    local last = self.last_hook_event_at[event_name] or NEGATIVE_TIME
    if now - last < HOOK_EVENT_DEDUP_SECONDS then
        self.root.voice.gameplay_hook_ignored =
            self.root.voice.gameplay_hook_ignored + 1
        return Result.ok(false, "voice_gameplay_duplicate", "voice_gameplay_queue")
    end
    self.last_hook_event_at[event_name] = now
    self.pending_hook_events[event_name] = {
        actor_generation = tonumber(self.root.actor_generation),
        deployment_serial = tonumber(self.root.deployment_serial),
        requested_at = now,
        source = source,
    }
    self.root.voice.gameplay_hook_events =
        self.root.voice.gameplay_hook_events + 1
    self:reset_idle(now)
    self:wake_voice_observation(source)
    return Result.ok(true, "voice_gameplay_queued", "voice_gameplay_queue")
end

function VoiceDirector:is_local_fishing_component(context_parameter)
    local component = unwrap(context_parameter)
    if component == nil then
        return false, nil
    end
    local owner = self.ue:method_object(component, "GetOwner")
    if not owner.ok then
        return false, component
    end
    local owner_address = object_address(owner.value)
    local context = self.root.observation_context
    local trainer_address = object_address(
        type(context) == "table" and context.trainer or nil
    )
    return owner_address ~= nil and owner_address == trainer_address, component
end

function VoiceDirector:fishing_state_value(state_parameter)
    local value = unwrap(state_parameter)
    local numeric = tonumber(value)
    local text = string.lower(reflected_value_text(value) or "")
    return numeric, text
end

function VoiceDirector:on_fishing_state(context_parameter, state_parameter, route)
    local is_local, component = self:is_local_fishing_component(context_parameter)
    if not is_local then
        self.root.voice.gameplay_hook_ignored =
            self.root.voice.gameplay_hook_ignored + 1
        return nil
    end
    local address = object_address(component)
    if address == nil then
        return nil
    end
    local numeric, text = self:fishing_state_value(state_parameter)
    local is_start = numeric == 3 or numeric == 6
        or string.find(text, "throwing", 1, true) ~= nil
        or string.find(text, "waithit", 1, true) ~= nil
        or string.find(text, "wait_hit", 1, true) ~= nil
    local is_reset = numeric == 0 or numeric == 1 or numeric == 8
        or string.find(text, "idle", 1, true) ~= nil
        or string.find(text, "return", 1, true) ~= nil
    local active = self.fishing_active_by_component[address] == true
    if is_reset then
        self.fishing_active_by_component[address] = false
    elseif is_start and not active then
        self.fishing_active_by_component[address] = true
        self:queue_hook_event("fishing_start", route)
    end
    return nil
end

function VoiceDirector:on_gameplay_event(event_name, route)
    self:queue_hook_event(event_name, route)
    return nil
end

function VoiceDirector:ensure_gameplay_hooks()
    if self.hooks == nil or type(self.hooks.register_hook) ~= "function" then
        self.root.voice.gameplay_hook_state = "UNAVAILABLE"
        return Result.ok(
            false,
            "voice_gameplay_hook_registry_unavailable",
            "voice_gameplay_hooks"
        )
    end
    local installed = 0
    local unavailable = 0
    for _, definition in ipairs(GAMEPLAY_HOOKS) do
        if self.gameplay_hooks_installed[definition.key] == true then
            installed = installed + 1
        else
            local found = self.ue:static_find(definition.path)
            if not found.ok then
                unavailable = unavailable + 1
                self.logger:emit("WARN", "voice_gameplay_hook_unavailable", {
                    path = definition.path,
                    route = definition.route,
                })
            else
                local callback = nil
                if definition.type == "fishing_state" then
                    callback = function(context_parameter, state_parameter)
                        return self:on_fishing_state(
                            context_parameter,
                            state_parameter,
                            definition.route
                        )
                    end
                else
                    callback = function()
                        return self:on_gameplay_event(
                            definition.event,
                            definition.route
                        )
                    end
                end
                local registered = self.hooks:register_hook(
                    definition.key,
                    definition.path,
                    nil,
                    callback
                )
                if registered.ok then
                    self.gameplay_hooks_installed[definition.key] = true
                    installed = installed + 1
                else
                    unavailable = unavailable + 1
                    self.logger:result(
                        "WARN",
                        "voice_gameplay_hook_failed",
                        registered,
                        { route = definition.route }
                    )
                end
            end
        end
    end
    self.root.voice.gameplay_hook_state = unavailable == 0
        and "READY" or (installed > 0 and "PARTIAL" or "UNAVAILABLE")
    return Result.ok({
        installed = installed,
        unavailable = unavailable,
    }, "voice_gameplay_hooks_checked", "voice_gameplay_hooks")
end

function VoiceDirector:request_helicopter_boarding(actor, mount_serial)
    local serial = tonumber(mount_serial)
    self.root.voice.boarding_requests =
        self.root.voice.boarding_requests + 1
    if serial == nil then
        return Result.err(
            "voice_boarding_serial_invalid",
            tostring(mount_serial),
            "voice_boarding_request"
        )
    end
    if type(self.root.is_external_voice_active) == "function"
        and self.root:is_external_voice_active()
        and type(self.root.emit_external_voice_event) == "function"
    then
        return self.root:emit_external_voice_event(
            HELICOPTER_BOARDING_EVENT,
            { mount_serial = serial },
            "helicopter_boarding"
        )
    end
    if self.root.voice.boarding_last_serial == serial
        or (self.priority_request ~= nil
            and self.priority_request.serial == serial)
    then
        return Result.ok(
            false,
            "voice_boarding_already_requested",
            "voice_boarding_request"
        )
    end
    -- A missing cooked SoundWave must not block the native Ride transition.
    if not self:event_available(HELICOPTER_BOARDING_EVENT) then
        self.root.voice.boarding_deferred_missing_asset =
            self.root.voice.boarding_deferred_missing_asset + 1
        self.root.voice.boarding_last_serial = serial
        return Result.ok(
            false,
            "voice_boarding_asset_pending",
            "voice_boarding_request",
            { serial = serial }
        )
    end
    if actor == nil or not self.ue:is_valid(actor).ok then
        return Result.err(
            "voice_boarding_actor_unavailable",
            "Zoe actor is unavailable",
            "voice_boarding_request"
        )
    end
    local requested_at = self:now()
    self.priority_request = {
        actor = actor,
        actor_generation = tonumber(self.root.actor_generation),
        deployment_serial = tonumber(self.root.deployment_serial),
        event = HELICOPTER_BOARDING_EVENT,
        expires_at = requested_at + ASSET_EVENT_RETENTION_SECONDS,
        requested_at = requested_at,
        serial = serial,
    }
    self:update_queue_size()
    self:wake_voice_observation(HELICOPTER_BOARDING_EVENT)
    return Result.ok(
        true,
        "voice_boarding_queued",
        "voice_boarding_request",
        { serial = serial }
    )
end

function VoiceDirector:play_priority_request(now)
    local request = self.priority_request
    if request == nil then
        return Result.ok(
            false,
            "voice_priority_absent",
            "voice_priority_play"
        )
    end
    if now > request.expires_at then
        self.priority_request = nil
        self.root.voice.asset_pending_expired =
            self.root.voice.asset_pending_expired + 1
        self:update_queue_size()
        self:record_dropped("stale", 1)
        return Result.ok(
            false,
            "voice_priority_expired",
            "voice_priority_play"
        )
    end
    if (request.deployment_serial ~= nil
            and request.deployment_serial
                ~= tonumber(self.root.deployment_serial))
        or request.actor_generation ~= tonumber(self.root.actor_generation)
    then
        self.priority_request = nil
        self:update_queue_size()
        self:record_dropped("stale", 1)
        return Result.ok(
            false,
            "voice_priority_stale",
            "voice_priority_play"
        )
    end
    if not self.ue:is_valid(request.actor).ok then
        self.priority_request = nil
        self:update_queue_size()
        self:record_dropped("stale", 1)
        return Result.ok(
            false,
            "voice_priority_stale",
            "voice_priority_play"
        )
    end
    if self:audio_busy(now) then
        self:update_queue_size()
        return Result.ok(
            false,
            "voice_priority_waiting_for_audio",
            "voice_priority_play"
        )
    end
    -- This explicit mount line bypasses the ordinary global cooldown, but it
    -- never overlaps an existing Zoe line.
    local played = self:play_event(
        request.event,
        request.actor,
        now,
        { mount_serial = request.serial }
    )
    if played.ok and played.value ~= false then
        self.root.voice.boarding_last_serial = request.serial
        self.root.voice.boarding_plays =
            self.root.voice.boarding_plays + 1
        self.priority_request = nil
        self:update_queue_size()
    elseif played.ok and played.value == false then
        -- Asset lookup can still lag a map load. Retain the one request so it
        -- is not lost to the presentation subsystem's normal cooldown.
        self:update_queue_size()
    else
        self.priority_request = nil
        self:update_queue_size()
    end
    return played
end

function VoiceDirector:play_region_request(context, now)
    local request = self.region_request
    if request == nil then
        return Result.ok(false, "voice_region_absent", "voice_region_play")
    end
    if now - request.requested_at > ASSET_EVENT_RETENTION_SECONDS then
        self.region_request = nil
        self.root.voice.asset_pending_expired =
            self.root.voice.asset_pending_expired + 1
        self:update_queue_size()
        self:record_dropped("stale", 1)
        return Result.ok(false, "voice_region_expired", "voice_region_play")
    end
    if (request.deployment_serial ~= nil
            and request.deployment_serial
                ~= tonumber(self.root.deployment_serial))
        or request.actor_generation ~= tonumber(self.root.actor_generation)
        or not self:is_voice_available()
    then
        self.region_request = nil
        self:update_queue_size()
        self:record_dropped("stale", 1)
        return Result.ok(false, "voice_region_stale", "voice_region_play")
    end
    local actor = self:resolve_voice_actor(context)
    if actor == nil then
        self:update_queue_size()
        return Result.ok(
            false,
            "voice_region_waiting_for_actor",
            "voice_region_play"
        )
    end

    -- Region presentation is the one voice class allowed to preempt. Stop is
    -- deliberately performed on this deferred game-thread tick, never inside
    -- the native overlap hook's ProcessEvent stack.
    if self:audio_busy(now) then
        self.root.voice.region_interruptions =
            self.root.voice.region_interruptions + 1
        self:stop_current("region_priority")
    end
    local played = self:play_event(
        request.event,
        actor,
        now,
        {
            once_key = request.once_key,
            region_row = request.row_key,
        }
    )
    if played.ok and played.value ~= false then
        self.region_played[request.once_key] = true
        self.root.voice.region_plays = self.root.voice.region_plays + 1
        self.root.voice.zone_entries = self.root.voice.zone_entries + 1
        self.region_request = nil
        self:update_queue_size()
    elseif played.ok and played.value == false then
        -- Keep a single pending request while an asynchronously warmed asset is
        -- not yet visible to StaticFindObject.
        self:update_queue_size()
    else
        self.region_request = nil
        self:update_queue_size()
    end
    return played
end

function VoiceDirector:record_dropped(reason, count)
    local amount = tonumber(count) or 0
    if amount <= 0 then
        return
    end
    self.root.voice.dropped_events = self.root.voice.dropped_events + amount
    local field = reason == "busy" and "dropped_busy"
        or (reason == "cooldown" and "dropped_cooldown")
        or (reason == "superseded" and "dropped_superseded")
        or "dropped_stale"
    self.root.voice[field] = (self.root.voice[field] or 0) + amount
end

function VoiceDirector:event_available(event_name)
    local definition = self.catalog.events
        and self.catalog.events[event_name] or nil
    return type(definition) == "table"
        and type(definition.lines) == "table"
        and #definition.lines > 0
end

function VoiceDirector:get_facial_component(actor)
    if actor == nil or not self.ue:is_valid(actor).ok then
        return Result.err(
            "voice_facial_actor_unavailable",
            "Zoe actor is unavailable",
            "voice_facial_component"
        )
    end

    if self.facial_component_class == nil
        or not self.ue:is_valid(self.facial_component_class).ok
    then
        local class = self.ue:static_find(PAL_FACIAL_COMPONENT_CLASS)
        if class.ok then
            self.facial_component_class = class.value
        end
    end
    if self.facial_component_class ~= nil then
        local component = self.ue:method_object(
            actor,
            "GetComponentByClass",
            self.facial_component_class
        )
        if component.ok then
            return component
        end
    end

    -- The reflected member name can vary between Blueprint compiler versions.
    -- These fallbacks keep presentation failures isolated from voice playback.
    for _, member_name in ipairs({
        "PalFacialComponent",
        "PalFacialComponent_GEN_VARIABLE",
        "PalFacial_GEN_VARIABLE",
    }) do
        local component = self.ue:member(actor, member_name, non_nil)
        if component.ok and self.ue:is_valid(component.value).ok then
            return Result.ok(
                component.value,
                "voice_facial_component_member",
                "voice_facial_component"
            )
        end
    end

    return Result.err(
        "voice_facial_component_unavailable",
        PAL_FACIAL_COMPONENT_CLASS,
        "voice_facial_component"
    )
end

function VoiceDirector:start_talking_mouth(actor)
    local facial = self:get_facial_component(actor)
    if not facial.ok then
        self.root.voice.mouth_failures = self.root.voice.mouth_failures + 1
        self.logger:result("DEBUG", "voice_mouth_unavailable", facial, {})
        return facial
    end

    local started = self.ue:method(
        facial.value,
        "StartNPCTalkMouth",
        nil
    )
    if not started.ok then
        self.root.voice.mouth_failures = self.root.voice.mouth_failures + 1
        self.logger:result("DEBUG", "voice_mouth_start_failed", started, {})
        return started
    end

    self.current_facial = facial.value
    self.root.voice.mouth_starts = self.root.voice.mouth_starts + 1
    self.root.voice.mouth_state = "TALKING"
    return Result.ok(true, "voice_mouth_started", "voice_mouth_start")
end

function VoiceDirector:stop_talking_mouth(reason)
    local facial = self.current_facial
    self.current_facial = nil
    self.root.voice.mouth_state = "CLOSED"
    -- The external pack shares Zoe's facial component and may already be
    -- speaking when we observe its activation. Drop our reference without
    -- stopping the component that the pack now controls.
    if type(self.root.is_external_voice_active) == "function"
        and self.root:is_external_voice_active()
    then
        return
    end
    if facial == nil or not self.ue:is_valid(facial).ok then
        return
    end

    local stopped = self.ue:method(facial, "StopNPCTalkMouth", nil)
    if not stopped.ok then
        self.root.voice.mouth_failures = self.root.voice.mouth_failures + 1
        self.logger:result("DEBUG", "voice_mouth_stop_failed", stopped, {
            reason = reason or "unspecified",
        })
    end
end

function VoiceDirector:stop_current(reason)
    if self.current_audio ~= nil and self.ue:is_valid(self.current_audio).ok then
        local stopped = self.ue:method(self.current_audio, "Stop", nil)
        if not stopped.ok then
            self.logger:result("DEBUG", "voice_stop_failed", stopped, {
                reason = reason or "unspecified",
            })
        end
    end
    self:stop_talking_mouth(reason or "stop_current")
    self.current_audio = nil
    self.busy_until = NEGATIVE_TIME
end

function VoiceDirector:ensure_region_hook()
    if self.region_hook_installed == true then
        self.root.voice.region_hook_state = "READY"
        return Result.ok(false, "voice_region_hook_current", "voice_region_hook")
    end
    if self.hooks == nil or type(self.hooks.register_hook) ~= "function" then
        self.root.voice.region_hook_state = "UNAVAILABLE"
        return Result.ok(
            false,
            "voice_region_hook_registry_unavailable",
            "voice_region_hook"
        )
    end
    local found = self.ue:static_find(REGION_OVERLAP_HOOK.path)
    if not found.ok then
        self.root.voice.region_hook_state = "UNAVAILABLE"
        return Result.ok(
            false,
            "voice_region_hook_function_unavailable",
            "voice_region_hook",
            { path = REGION_OVERLAP_HOOK.path }
        )
    end
    local registered = self.hooks:register_hook(
        REGION_OVERLAP_HOOK.key,
        REGION_OVERLAP_HOOK.path,
        nil,
        function(trigger, actor)
            return self:on_region_overlap(trigger, actor)
        end
    )
    if not registered.ok then
        self.root.voice.region_hook_state = "FAILED"
        return registered
    end
    self.region_hook_installed = true
    self.root.voice.region_hook_state = "READY"
    self.logger:emit("INFO", "voice_region_hook_registered", {
        path = REGION_OVERLAP_HOOK.path,
        route = REGION_OVERLAP_HOOK.route,
    })
    return Result.ok(true, "voice_region_hook_registered", "voice_region_hook")
end

function VoiceDirector:start()
    if self.active == true then
        return Result.ok(false, "voice_already_started", "voice_start")
    end
    self.active = true
    self.root.voice.enabled = true
    self.root.voice.state = self.event_only and "EVENT_ONLY_READY" or "READY"
    local region_hook = self:ensure_region_hook()
    if not region_hook.ok then
        self.logger:result("WARN", "voice_region_hook_failed", region_hook, {})
    end
    if self.event_only then
        self.root.voice.gameplay_hook_state = "DISABLED_EVENT_ONLY"
    else
        local gameplay_hooks = self:ensure_gameplay_hooks()
        if not gameplay_hooks.ok then
            self.logger:result(
                "WARN",
                "voice_gameplay_hooks_failed",
                gameplay_hooks,
                {}
            )
        end
    end
    local region_row_count = 0
    for _ in pairs(self.catalog.region_rows or {}) do
        region_row_count = region_row_count + 1
    end
    self.logger:emit("INFO", "voice_director_started", {
        event_count = self.root.voice.event_count,
        event_only = self.event_only,
        gameplay_hook_state = self.root.voice.gameplay_hook_state,
        region_row_count = region_row_count,
        spatial_playback = "SPAWN_SOUND_ATTACHED",
        subtitles = false,
    })
    return Result.ok(true, "voice_started", "voice_start")
end

function VoiceDirector:clear(reason)
    self:stop_current(reason or "clear")
    self.priority_request = nil
    self.region_request = nil
    self.pending_hook_events = {}
    self.pending_runtime_events = {}
    self.pending_asset_events = {}
    self.fishing_active_by_component = {}
    self.idle_due_at = nil
    self.idle_snapshot = nil
    self:clear_candidates()
    self.active = false
    self.attenuation = nil
    self.combat_end_due_at = nil
    self.gameplay_statics = nil
    self.last_actor = nil
    self.last_actor_generation = nil
    self.last_damage_callbacks = nil
    self.last_deployed = nil
    self.last_event_at = {}
    self.last_runtime_event_at = {}
    self.last_line_by_event = {}
    self.last_missile_serial = nil
    self.last_rolls_started = nil
    self.last_spoke_at = NEGATIVE_TIME
    self.last_target_address = nil
    self.low_hp_latched = nil
    self.next_combat_taunt_at = nil
    self.sound_cache = {}
    self.root.voice.enabled = false
    self.root.voice.state = "STOPPED"
    return Result.ok(reason or "clear", "voice_cleared", "voice_clear")
end

function VoiceDirector:candidate_offered(event_name)
    for _, candidate in ipairs(self.candidates) do
        if candidate.event == event_name then
            return true
        end
    end
    return false
end

function VoiceDirector:offer_event(event_name, now, metadata)
    local definition = self.catalog.events[event_name]
    if type(definition) ~= "table" or #(definition.lines or {}) == 0 then
        return Result.err(
            "voice_event_unknown",
            tostring(event_name),
            "voice_offer_event"
        )
    end
    if self:candidate_offered(event_name) then
        return Result.ok(
            false,
            "voice_event_already_offered",
            "voice_offer_event"
        )
    end
    local last = self.last_event_at[event_name] or NEGATIVE_TIME
    local cooldown = definition.cooldown_seconds or 0
    if now - last < cooldown then
        return Result.ok(false, "voice_event_cooldown", "voice_offer_event")
    end

    self.event_sequence = self.event_sequence + 1
    self.candidates[#self.candidates + 1] = {
        event = event_name,
        metadata = metadata or {},
        priority = definition.priority or 0,
        requested_at = type(metadata) == "table" and metadata.requested_at or now,
        sequence = self.event_sequence,
    }
    table.sort(self.candidates, function(left, right)
        if left.priority == right.priority then
            return left.sequence < right.sequence
        end
        return left.priority > right.priority
    end)
    self.root.voice.events_offered = self.root.voice.events_offered + 1
    return Result.ok(true, "voice_event_offered", "voice_offer_event")
end

function VoiceDirector:retain_asset_candidate(candidate, now)
    local metadata = candidate.metadata or {}
    local requested_at = tonumber(candidate.requested_at)
        or tonumber(metadata.requested_at) or now
    if now - requested_at > ASSET_EVENT_RETENTION_SECONDS then
        self.pending_asset_events[candidate.event] = nil
        self.root.voice.asset_pending_expired =
            self.root.voice.asset_pending_expired + 1
        self:record_dropped("stale", 1)
        self:update_queue_size()
        return false
    end
    if self.pending_asset_events[candidate.event] == nil then
        self.root.voice.asset_pending_retained =
            self.root.voice.asset_pending_retained + 1
    end
    self.pending_asset_events[candidate.event] = {
        event = candidate.event,
        metadata = metadata,
        priority = candidate.priority,
        requested_at = requested_at,
        sequence = candidate.sequence,
    }
    self:update_queue_size()
    return true
end

function VoiceDirector:restore_pending_asset_events(context, now)
    for event_name, candidate in pairs(self.pending_asset_events) do
        local expired = now - candidate.requested_at
            > ASSET_EVENT_RETENTION_SECONDS
        if expired or not self:event_still_relevant(candidate, context) then
            self.pending_asset_events[event_name] = nil
            if expired then
                self.root.voice.asset_pending_expired =
                    self.root.voice.asset_pending_expired + 1
            end
            self:record_dropped("stale", 1)
        elseif not self:candidate_offered(event_name) then
            self.candidates[#self.candidates + 1] = {
                event = candidate.event,
                from_asset_pending = true,
                metadata = candidate.metadata,
                priority = candidate.priority,
                requested_at = candidate.requested_at,
                sequence = candidate.sequence,
            }
        end
    end
    table.sort(self.candidates, function(left, right)
        if left.priority == right.priority then
            return left.sequence < right.sequence
        end
        return left.priority > right.priority
    end)
    self:update_queue_size()
end

function VoiceDirector:audio_busy(now)
    if self.current_audio ~= nil then
        local valid = self.ue:is_valid(self.current_audio)
        if valid.ok then
            local playing = self.ue:method(
                self.current_audio,
                "IsPlaying",
                boolean
            )
            if playing.ok then
                if playing.value == true then
                    return true
                end
                self.current_audio = nil
                self.busy_until = NEGATIVE_TIME
                self:stop_talking_mouth("audio_completed")
                return false
            end
        else
            self.current_audio = nil
            self.busy_until = NEGATIVE_TIME
            self:stop_talking_mouth("audio_invalid")
            return false
        end
    end
    if now < self.busy_until then
        return true
    end
    self.current_audio = nil
    self.busy_until = NEGATIVE_TIME
    self:stop_talking_mouth("audio_fallback_elapsed")
    return false
end

function VoiceDirector:get_gameplay_statics()
    if self.gameplay_statics ~= nil
        and self.ue:is_valid(self.gameplay_statics).ok
    then
        return Result.ok(
            self.gameplay_statics,
            "cached_gameplay_statics",
            "voice_gameplay_statics"
        )
    end
    local found = self.ue:static_find(GAMEPLAY_STATICS_DEFAULT)
    if found.ok then
        self.gameplay_statics = found.value
    end
    return found
end

function VoiceDirector:load_object(package_path, object_path, cache_field, asset_name)
    local cached = self[cache_field]
    if cached ~= nil and self.ue:is_valid(cached).ok then
        return Result.ok(cached, "voice_asset_cached", "voice_asset_load")
    end
    local found = self.ue:static_find(object_path)
    if not found.ok then
        return Result.err(
            "voice_asset_not_ready",
            object_path,
            "voice_asset_cache_lookup",
            {
                asset_name = asset_name or "none",
                package_path = package_path,
            }
        )
    end
    if found.ok then
        self[cache_field] = found.value
    end
    return found
end

function VoiceDirector:get_attenuation()
    return self:load_object(
        self.catalog.attenuation_package,
        self.catalog.attenuation_object,
        "attenuation",
        "SA_ZoeVoice"
    )
end

function VoiceDirector:load_registry_object(package_path, asset_name)
    local helpers = self.ue:static_find(ASSET_REGISTRY_HELPERS)
    if not helpers.ok then
        return helpers
    end
    local package_fname = self.ue:fname(package_path)
    local asset_fname = self.ue:fname(asset_name)
    if not package_fname.ok or not asset_fname.ok then
        return not package_fname.ok and package_fname or asset_fname
    end
    return self.ue:method_object(
        helpers.value,
        "GetAsset",
        {
            PackageName = package_fname.value,
            AssetName = asset_fname.value,
        }
    )
end

function VoiceDirector:get_sound(line_id)
    local cached = self.sound_cache[line_id]
    if cached ~= nil and self.ue:is_valid(cached).ok then
        return Result.ok(cached, "voice_sound_cached", "voice_sound_load")
    end
    local package_path = self.catalog.sound_package(line_id)
    local object_path = self.catalog.sound_object(line_id)
    local found = self.ue:static_find(object_path)
    if not found.ok then
        return Result.err(
            "voice_asset_not_ready",
            object_path,
            "voice_sound_cache_lookup",
            { package_path = package_path }
        )
    end
    if found.ok then
        self.sound_cache[line_id] = found.value
    end
    return found
end

function VoiceDirector:get_root_component(actor)
    local component = self.ue:member(actor, "RootComponent", non_nil)
    if component.ok and self.ue:is_valid(component.value).ok then
        return Result.ok(
            component.value,
            "voice_root_component_member",
            "voice_root_component"
        )
    end
    return self.ue:method_object(actor, "K2_GetRootComponent")
end

function VoiceDirector:choose_line(event_name)
    local definition = self.catalog.events[event_name]
    local lines = definition and definition.lines or {}
    if #lines == 0 then
        return nil
    end
    local candidates = {}
    local previous = self.last_line_by_event[event_name]
    for _, line in ipairs(lines) do
        if #lines == 1 or line.id ~= previous then
            candidates[#candidates + 1] = line
        end
    end
    local index = math.floor(self:random_sample() * #candidates) + 1
    return candidates[index]
end

function VoiceDirector:spawn_line(actor, line)
    if actor == nil or not self.ue:is_valid(actor).ok then
        return Result.err(
            "voice_actor_unavailable",
            "Zoe actor is unavailable",
            "voice_spawn_line"
        )
    end
    local gameplay = self:get_gameplay_statics()
    local root_component = self:get_root_component(actor)
    local sound = self:get_sound(line.id)
    local attenuation = self:get_attenuation()
    local attach_name = self.ue:fname("None")
    if not sound.ok and sound.code == "voice_asset_not_ready" then
        return sound
    end
    if not attenuation.ok
        and attenuation.code == "voice_asset_not_ready"
    then
        return attenuation
    end
    if not gameplay.ok or not root_component.ok or not sound.ok
        or not attenuation.ok or not attach_name.ok
    then
        local failed = not gameplay.ok and gameplay
            or (not root_component.ok and root_component)
            or (not sound.ok and sound)
            or (not attenuation.ok and attenuation)
            or attach_name
        return Result.err(
            "voice_playback_dependency_unavailable",
            failed.message or failed.code,
            "voice_spawn_line",
            { dependency = failed }
        )
    end

    return self.ue:method(
        gameplay.value,
        "SpawnSoundAttached",
        non_nil,
        sound.value,
        root_component.value,
        attach_name.value,
        { X = 0.0, Y = 0.0, Z = 0.0 },
        { Pitch = 0.0, Yaw = 0.0, Roll = 0.0 },
        0,
        true,
        1.0,
        1.0,
        0.0,
        attenuation.value,
        nil,
        true
    )
end

function VoiceDirector:play_event(event_name, actor, now, metadata)
    local line = self:choose_line(event_name)
    if line == nil then
        return Result.err(
            "voice_line_unavailable",
            event_name,
            "voice_play_event"
        )
    end
    local spawned = self:spawn_line(actor, line)
    if not spawned.ok then
        if spawned.code == "voice_asset_not_ready" then
            self.root.voice.asset_not_ready_skips =
                self.root.voice.asset_not_ready_skips + 1
            self.root.voice.state = "READY"
            self.logger:emit("DEBUG", "voice_line_not_ready_skipped", {
                event = event_name,
                line_id = line.id,
            })
            return Result.ok(
                false,
                "voice_asset_not_ready_skipped",
                "voice_play_event"
            )
        end
        self.root.voice.failures = self.root.voice.failures + 1
        if spawned.code == "voice_playback_dependency_unavailable" then
            self.root.voice.asset_failures =
                self.root.voice.asset_failures + 1
        end
        self.logger:result("WARN", "voice_line_failed", spawned, {
            event = event_name,
            line_id = line.id,
        })
        return spawned
    end

    self.current_audio = spawned.value
    self.busy_until = now + (self.catalog.busy_fallback_seconds or 7)
    -- PalFacialComponent drives Zoe's real `mouth_open` morph target using the
    -- game's own NPC talk curve. A missing component must never block audio.
    self:start_talking_mouth(actor)
    self.last_event_at[event_name] = now
    self.last_line_by_event[event_name] = line.id
    self.last_spoke_at = now
    self.root.voice.last_event = event_name
    self.root.voice.last_line = line.id
    self.root.voice.plays = self.root.voice.plays + 1
    self.root.voice.events_played[event_name] =
        (self.root.voice.events_played[event_name] or 0) + 1
    self.root.voice.state = "PLAYING"
    self.logger:emit("INFO", "voice_line_played", {
        attached = true,
        event = event_name,
        event_age_ms = metadata and metadata.event_age_ms or 0,
        line_id = line.id,
        region = metadata
            and (metadata.region_row or metadata.zone_id) or "none",
        subtitles = false,
    })
    return Result.ok(line.id, "voice_line_played", "voice_play_event")
end

function VoiceDirector:event_allowed(event_name)
    if event_name == "recall" then
        return self.last_deployed == false
    end
    return self.last_deployed == true
end

function VoiceDirector:event_still_relevant(candidate, context)
    if not self:event_allowed(candidate.event) then
        return false
    end
    local metadata = candidate.metadata or {}
    if metadata.deployment_serial ~= nil
        and tonumber(metadata.deployment_serial)
            ~= tonumber(self.root.deployment_serial)
    then
        return false
    end
    if metadata.actor_generation ~= nil
        and tonumber(metadata.actor_generation)
            ~= tonumber(self.root.actor_generation)
    then
        return false
    end

    local target = type(self.root.combat) == "table"
        and self.root.combat.selected_target_address or nil
    if candidate.event == "combat_start"
        or candidate.event == "combat_taunt"
    then
        return target ~= nil
            and tostring(target) == tostring(metadata.target_address)
    end
    if candidate.event == "combat_end" then
        return target == nil
    end
    if candidate.event == "low_hp" then
        local parameter = type(context) == "table"
            and context.zoe_parameter or nil
        local ratio = self:read_hp_ratio(parameter)
        return ratio.ok and ratio.value
            <= (self.catalog.low_hp_threshold or 0.30)
    end
    return true
end

function VoiceDirector:play_candidates(context, now)
    local candidates = self.candidates
    self:clear_candidates()
    local busy = self:audio_busy(now)
    if #candidates == 0 then
        if busy then
            return Result.ok(false, "voice_audio_busy", "voice_play_candidates")
        end
        self.root.voice.state = "READY"
        return Result.ok(false, "voice_no_candidate", "voice_play_candidates")
    end
    if busy then
        self:record_dropped("busy", #candidates)
        return Result.ok(
            false,
            "voice_audio_busy_dropped",
            "voice_play_candidates"
        )
    end
    self.root.voice.state = "READY"
    if now - self.last_spoke_at
        < (self.catalog.global_cooldown_seconds or 0)
    then
        self:record_dropped("cooldown", #candidates)
        return Result.ok(
            false,
            "voice_global_cooldown_dropped",
            "voice_play_candidates"
        )
    end

    for index, candidate in ipairs(candidates) do
        local definition = self.catalog.events[candidate.event]
        local last = self.last_event_at[candidate.event] or NEGATIVE_TIME
        local cooldown = definition and definition.cooldown_seconds or 0
        if not self:event_still_relevant(candidate, context)
            or now - last < cooldown
        then
            if candidate.from_asset_pending == true then
                self.pending_asset_events[candidate.event] = nil
                self:update_queue_size()
            end
            self:record_dropped("stale", 1)
        else
            local actor = self:resolve_voice_actor(context)
            -- One observation may detect several gameplay edges. Only the
            -- highest-priority fresh edge is allowed to speak. Candidates exist
            -- only inside this observation and are never retained afterward.
            self:record_dropped("superseded", #candidates - index)
            local played = self:play_event(
                candidate.event,
                actor,
                now,
                candidate.metadata
            )
            if played.ok and played.value == false
                and played.code == "voice_asset_not_ready_skipped"
            then
                self:retain_asset_candidate(candidate, now)
            else
                self.pending_asset_events[candidate.event] = nil
                self:update_queue_size()
            end
            return played
        end
    end
    return Result.ok(false, "voice_no_relevant_candidate", "voice_play_candidates")
end

function VoiceDirector:snapshot_counters()
    self.last_missile_serial = counter(
        self.root.missile_salvo,
        "salvo_serial"
    )
    self.last_rolls_started = counter(
        self.root.dodge_counter,
        "rolls_started"
    )
    self.last_damage_callbacks = counter(
        self.root.dodge_counter,
        "damage_callbacks"
    )
    self.last_target_address = type(self.root.combat) == "table"
        and self.root.combat.selected_target_address or nil
end

function VoiceDirector:observe_lifecycle(now)
    -- Native Ride temporarily clears the holder's deployed slot. Treat the
    -- boarding/mounted/returning helicopter lifecycle as the same continuous
    -- Zoe presence so mounting never looks like recall to the voice director.
    local deployed = self:is_voice_available()
    if self.last_deployed == nil then
        self.last_deployed = deployed
        self:snapshot_counters()
        return true
    end
    if self.last_deployed == deployed then
        return false
    end

    self.last_deployed = deployed
    if deployed then
        self:stop_current("deployment_changed")
    else
        self:drop_owner_attached_references(
            "deployment_changed",
            tonumber(self.root.deployment_serial)
        )
    end
    self:clear_candidates()
    self.last_spoke_at = NEGATIVE_TIME
    self.combat_end_due_at = nil
    self.low_hp_latched = nil
    self.next_combat_taunt_at = nil
    self:snapshot_counters()
    local event_name = deployed and "summon" or "recall"
    if self:event_available(event_name) then
        self:offer_event(event_name, now, {
            actor_generation = self.root.actor_generation,
        })
    end
    return true
end

function VoiceDirector:observe_combat_counters(now)
    local missile_serial = counter(
        self.root.missile_salvo,
        "salvo_serial"
    )
    local rolls_started = counter(
        self.root.dodge_counter,
        "rolls_started"
    )
    local damage_callbacks = counter(
        self.root.dodge_counter,
        "damage_callbacks"
    )
    if self.last_missile_serial == nil then
        self.last_missile_serial = missile_serial
    elseif missile_serial > self.last_missile_serial then
        self:offer_event("missile_salvo", now, {
            serial = missile_serial,
        })
        self.last_missile_serial = missile_serial
    else
        self.last_missile_serial = missile_serial
    end

    local dodge_increased = self.last_rolls_started ~= nil
        and rolls_started > self.last_rolls_started
    local damage_increased = self.last_damage_callbacks ~= nil
        and damage_callbacks > self.last_damage_callbacks
    if dodge_increased then
        self:offer_event("dodge_counter", now, {
            rolls_started = rolls_started,
        })
    elseif damage_increased then
        self:offer_event("hurt", now, {
            damage_callbacks = damage_callbacks,
        })
    end
    self.last_rolls_started = rolls_started
    self.last_damage_callbacks = damage_callbacks
end

function VoiceDirector:schedule_next_taunt(now)
    self.next_combat_taunt_at = now + self:random_between(
        self.catalog.combat_taunt_min_seconds or 30,
        self.catalog.combat_taunt_max_seconds or 45
    )
end

function VoiceDirector:observe_combat_state(now)
    local current = type(self.root.combat) == "table"
        and self.root.combat.selected_target_address or nil
    local previous = self.last_target_address
    if previous == nil and current ~= nil then
        self:offer_event("combat_start", now, {
            target_address = tostring(current),
        })
        self.combat_end_due_at = nil
        self:schedule_next_taunt(now)
    elseif previous ~= nil and current == nil then
        self.combat_end_due_at = now
            + (self.catalog.combat_end_delay_seconds or 3)
        self.next_combat_taunt_at = nil
    elseif current ~= nil then
        self.combat_end_due_at = nil
    end
    self.last_target_address = current

    if current == nil and self.combat_end_due_at ~= nil
        and now >= self.combat_end_due_at
    then
        self:offer_event("combat_end", now, {})
        self.combat_end_due_at = nil
    end
    if current ~= nil and self.next_combat_taunt_at ~= nil
        and now >= self.next_combat_taunt_at
    then
        self:offer_event("combat_taunt", now, {
            target_address = tostring(current),
        })
        self:schedule_next_taunt(now)
    end
end

function VoiceDirector:read_hp_ratio(parameter)
    if parameter == nil or not self.ue:is_valid(parameter).ok then
        return Result.err(
            "voice_hp_parameter_unavailable",
            "Zoe parameter is unavailable",
            "voice_hp_ratio"
        )
    end
    local hp = self.ue:method(parameter, "GetHP", non_nil)
    local maximum = self.ue:method(parameter, "GetMaxHP", number)
    if not hp.ok or not maximum.ok or maximum.value <= 0 then
        return not hp.ok and hp or maximum
    end
    local hp_value = tonumber(hp.value)
    if hp_value == nil then
        local value_member = self.ue:member(hp.value, "Value", non_nil)
        if value_member.ok then
            hp_value = tonumber(value_member.value)
        end
    end
    if hp_value == nil then
        return Result.err(
            "voice_hp_value_unavailable",
            "GetHP().Value is unavailable",
            "voice_hp_ratio"
        )
    end

    local ratio = (hp_value / 1000.0) / maximum.value
    if ratio > 1.5 then
        ratio = hp_value / maximum.value
    end
    if ratio < 0 or ratio > 1.5 then
        return Result.err(
            "voice_hp_ratio_invalid",
            tostring(ratio),
            "voice_hp_ratio"
        )
    end
    ratio = math.min(1.0, ratio)
    return Result.ok(ratio, "voice_hp_ratio", "voice_hp_ratio")
end

function VoiceDirector:observe_hp(context, now)
    local ratio = self:read_hp_ratio(context.zoe_parameter)
    if not ratio.ok then
        return
    end
    if self.low_hp_latched == nil then
        self.low_hp_latched = ratio.value
            <= (self.catalog.low_hp_threshold or 0.30)
        return
    end
    if self.low_hp_latched ~= true
        and ratio.value <= (self.catalog.low_hp_threshold or 0.30)
    then
        self.low_hp_latched = true
        self:offer_event("low_hp", now, { hp_ratio = ratio.value })
    elseif self.low_hp_latched == true
        and ratio.value >= (self.catalog.low_hp_rearm_threshold or 0.65)
    then
        self.low_hp_latched = false
    end
end

function VoiceDirector:observe_hook_events(now)
    for _, event_name in ipairs({
        "capture_success",
        "capture_fail",
        "fishing_start",
    }) do
        local pending = self.pending_hook_events[event_name]
        self.pending_hook_events[event_name] = nil
        if type(pending) == "table"
            and pending.actor_generation == tonumber(self.root.actor_generation)
            and (pending.deployment_serial == nil
                or pending.deployment_serial
                    == tonumber(self.root.deployment_serial))
        then
            self:offer_event(event_name, now, {
                actor_generation = pending.actor_generation,
                deployment_serial = pending.deployment_serial,
                event_age_ms = math.max(
                    0,
                    math.floor((now - pending.requested_at) * 1000)
                ),
                source = pending.source,
                requested_at = pending.requested_at,
            })
        elseif pending ~= nil then
            self:record_dropped("stale", 1)
        end
    end
end

function VoiceDirector:trainer_idle_snapshot(trainer)
    if trainer == nil then
        return nil
    end
    local location = self.ue:method(trainer, "K2_GetActorLocation", non_nil)
    local rotation = self.ue:method(trainer, "K2_GetActorRotation", non_nil)
    if not location.ok or not rotation.ok then
        return nil
    end
    local snapshot = {
        x = scalar(location.value, "X", "x"),
        y = scalar(location.value, "Y", "y"),
        z = scalar(location.value, "Z", "z"),
        pitch = scalar(rotation.value, "Pitch", "pitch"),
        yaw = scalar(rotation.value, "Yaw", "yaw"),
        roll = scalar(rotation.value, "Roll", "roll"),
    }
    for _, field in ipairs({ "x", "y", "z", "pitch", "yaw", "roll" }) do
        if snapshot[field] == nil then
            return nil
        end
    end
    return snapshot
end

function VoiceDirector:idle_snapshot_changed(current)
    local previous = self.idle_snapshot
    if previous == nil or current == nil then
        return true
    end
    local dx = current.x - previous.x
    local dy = current.y - previous.y
    local dz = current.z - previous.z
    local movement = self.catalog.idle_movement_threshold or 25.0
    if dx * dx + dy * dy + dz * dz >= movement * movement then
        return true
    end
    local rotation = self.catalog.idle_rotation_threshold or 3.0
    return angle_delta(current.pitch, previous.pitch) >= rotation
        or angle_delta(current.yaw, previous.yaw) >= rotation
        or angle_delta(current.roll, previous.roll) >= rotation
end

function VoiceDirector:observe_idle(context, now)
    local target = type(self.root.combat) == "table"
        and self.root.combat.selected_target_address or nil
    if self:is_helicopter_voice_active() or target ~= nil then
        self:reset_idle(now, self:trainer_idle_snapshot(context.trainer))
        return
    end
    local snapshot = self:trainer_idle_snapshot(context.trainer)
    if snapshot == nil then
        self:reset_idle(now)
        return
    end
    if self.idle_snapshot == nil or self:idle_snapshot_changed(snapshot) then
        self:reset_idle(now, snapshot)
        return
    end
    self.idle_snapshot = snapshot
    if self.idle_due_at == nil then
        self:reset_idle(now, snapshot)
        return
    end
    if now >= self.idle_due_at then
        local offered = self:offer_event("idle", now, {
            actor_generation = tonumber(self.root.actor_generation),
            stationary_seconds = self.catalog.idle_delay_seconds or 15.0,
        })
        self.idle_due_at = now + (self.catalog.idle_repeat_seconds or 45.0)
        if offered.ok and offered.value == true then
            self.root.voice.idle_offers = self.root.voice.idle_offers + 1
        end
    end
end

function VoiceDirector:begin_observation(context, operation)
    if self.active ~= true then
        return nil, Result.ok(false, "voice_inactive", operation)
    end
    local deployment_serial = tonumber(self.root.deployment_serial)
    if deployment_serial ~= nil
        and deployment_serial ~= self.deployment_serial
    then
        self:drop_owner_attached_references(
            "deployment_serial_changed",
            deployment_serial
        )
        self:clear_candidates()
        self.pending_asset_events = {}
        self.pending_hook_events = {}
        self.pending_runtime_events = {}
        self.region_request = nil
        self:update_queue_size()
        if not self:is_voice_available() then
            return nil, Result.ok(
                false,
                "voice_deployment_stale_noop",
                operation
            )
        end
    end
    if type(self.root.is_external_voice_active) == "function"
        and self.root:is_external_voice_active()
    then
        self:stop_current("external_voice_pack_active")
        self:clear_candidates()
        self.pending_asset_events = {}
        self.pending_hook_events = {}
        self.pending_runtime_events = {}
        self.priority_request = nil
        self.region_request = nil
        self:update_queue_size()
        return nil, Result.ok(
            false,
            "voice_external_pack_active",
            operation
        )
    end
    local now = self:now()
    self:clear_candidates()
    local actor_generation = tonumber(self.root.actor_generation)
    if actor_generation ~= nil then
        if self.last_actor_generation ~= nil
            and actor_generation ~= self.last_actor_generation
        then
            self:drop_owner_attached_references(
                "actor_generation_changed",
                deployment_serial
            )
            self:clear_candidates()
            self.pending_asset_events = {}
            self.pending_hook_events = {}
            self.pending_runtime_events = {}
            self:update_queue_size()
        end
        self.last_actor_generation = actor_generation
    end
    local current_actor = self:resolve_voice_actor(context)
    if current_actor ~= nil then
        self.last_actor = current_actor
    end
    return now, nil
end

function VoiceDirector:finish_observation(context, now, operation, exact_work)
    if exact_work == true then
        self:restore_pending_asset_events(context, now)
        local region = self:play_region_request(context, now)
        if region.ok and (region.value ~= false or self.region_request ~= nil) then
            self:record_dropped("superseded", #self.candidates)
            self:clear_candidates()
            return Result.ok({
                code = region.code,
                played = region.value,
                queue_size = self.root.voice.queue_size,
            }, "voice_region_observed", operation)
        end
        local priority = self:play_priority_request(now)
        if priority.ok and priority.value ~= false then
            self:record_dropped("superseded", #self.candidates)
            self:clear_candidates()
            return Result.ok({
                code = priority.code,
                played = priority.value,
                queue_size = 0,
            }, "voice_priority_observed", operation)
        end
    end
    local played = self:play_candidates(context, now)
    if not played.ok then
        -- Voice is presentation-only. Missing or temporarily unavailable audio
        -- assets must be visible in voice metrics/logs without turning the
        -- combat observation tick into a failure.
        return Result.ok({
            code = played.code,
            played = false,
            queue_size = self.root.voice.queue_size,
        }, "voice_playback_skipped", operation, {
            playback_failure = played,
        })
    end
    return Result.ok({
        code = played.code,
        played = played.value,
        queue_size = self.root.voice.queue_size,
    }, "voice_observed", operation)
end

function VoiceDirector:observe_event(context)
    local now, inactive = self:begin_observation(context, "voice_event_observe")
    if inactive ~= nil then
        return inactive
    end
    if self.root.performance_metrics_enabled == true then
        self.root.voice.event_ticks = self.root.voice.event_ticks + 1
    end
    if self.event_only ~= true and self:is_voice_available() then
        self:observe_hook_events(now)
        self:observe_runtime_events(now)
    end
    return self:finish_observation(
        context,
        now,
        "voice_event_observe",
        true
    )
end

function VoiceDirector:observe_ambient(context)
    local now, inactive = self:begin_observation(
        context,
        "voice_ambient_observe"
    )
    if inactive ~= nil then
        return inactive
    end
    if self.root.performance_metrics_enabled == true then
        self.root.voice.ambient_ticks = self.root.voice.ambient_ticks + 1
    end
    local deployed = self.event_only ~= true
        and type(self.root.zoe) == "table"
        and self.root.zoe.deployment_active == true
        and type(context) == "table"
        and context.zoe_actor ~= nil
    if deployed then
        self:observe_hp(context, now)
        self:observe_idle(context, now)
    end
    return self:finish_observation(
        context,
        now,
        "voice_ambient_observe",
        false
    )
end

function VoiceDirector:observe_deadline(context)
    local now, inactive = self:begin_observation(
        context,
        "voice_deadline_observe"
    )
    if inactive ~= nil then
        return inactive
    end
    if self.root.performance_metrics_enabled == true then
        self.root.voice.deadline_ticks = self.root.voice.deadline_ticks + 1
    end
    if self.event_only ~= true and self:is_voice_available() then
        local current = type(self.root.combat) == "table"
            and self.root.combat.selected_target_address or nil
        if current == nil and self.combat_end_due_at ~= nil
            and now >= self.combat_end_due_at
        then
            self:offer_event("combat_end", now, {})
            self.combat_end_due_at = nil
        elseif current ~= nil then
            self.combat_end_due_at = nil
        end
        if current ~= nil and self.next_combat_taunt_at ~= nil
            and now >= self.next_combat_taunt_at
        then
            self:offer_event("combat_taunt", now, {
                target_address = tostring(current),
            })
            self:schedule_next_taunt(now)
        elseif current == nil then
            self.next_combat_taunt_at = nil
        end
    else
        self.combat_end_due_at = nil
        self.next_combat_taunt_at = nil
    end
    local result = self:finish_observation(
        context,
        now,
        "voice_deadline_observe",
        true
    )
    self:schedule_deadline(now)
    return result
end

-- Compatibility/full-observation entry point used by focused tests and local
-- diagnostics. Production runtime scheduling calls the three narrow methods
-- above, so this fan-out is never a steady-state polling path.
function VoiceDirector:observe(context)
    local now, inactive = self:begin_observation(context, "voice_observe")
    if inactive ~= nil then
        return inactive
    end
    if self.event_only ~= true then
        local lifecycle_changed = self:observe_lifecycle(now)
        if self.last_deployed == true and type(context) == "table" then
            if lifecycle_changed == true then
                self.pending_hook_events = {}
                self.pending_runtime_events = {}
                self:reset_idle(
                    now,
                    self:trainer_idle_snapshot(context.trainer)
                )
            else
                self:observe_hook_events(now)
                self:observe_runtime_events(now)
                self:observe_combat_counters(now)
                self:observe_combat_state(now)
                self:observe_hp(context, now)
                self:observe_idle(context, now)
            end
        elseif self.last_deployed ~= true then
            self.pending_hook_events = {}
            self.pending_runtime_events = {}
            self.idle_due_at = nil
            self.idle_snapshot = nil
        end
    end
    return self:finish_observation(context, now, "voice_observe", true)
end

return VoiceDirector
