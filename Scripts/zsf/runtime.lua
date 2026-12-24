local Result = require("zsf.result")
local VoiceFrameworkClient = require("VoiceFrameworkClient")

local Runtime = {}

Runtime.ROOT_NAME = "ZoeSupportFireRuntimeV1"
Runtime.ABI_VERSION = 1
Runtime.MAP_BRIDGE_NAME = "ZoeSupportFireMapLifecycleBridgeV1"
-- Both profiles share one runtime implementation. The production entrypoint
-- explicitly uses CONTROL's existing 500ms observer with the roster hook off.
-- The bounded profile remains the omitted-options/library test-harness fallback.
Runtime.PARTY_WATCHDOG_PROFILES = {
    CONTROL = "CONTROL",
    IDLE_AFTER_INITIAL_RECOVERY = "IDLE_AFTER_INITIAL_RECOVERY",
}

local VOICE_FRAMEWORK_EVENTS = {
    missile_salvo = true,
    dodge_counter = true,
    helicopter_boarding = true,
}

-- These callbacks can run at 10 Hz while a weapon transition is active and at
-- 1-4 Hz while voice work is pending. Reuse their idle results and return the
-- first real failure directly instead of allocating Result.combine input and
-- failure tables on every successful tick.
local TRANSITION_IDLE_RESULT = Result.ok(
    false,
    "transition_idle",
    "transition_reschedule"
)
local VOICE_EVENT_IDLE_RESULT = Result.ok(
    false,
    "voice_event_idle",
    "voice_event_reschedule"
)
local VOICE_AMBIENT_IDLE_RESULT = Result.ok(
    false,
    "voice_ambient_idle",
    "voice_ambient_reschedule"
)
local VOICE_ASSET_RETRY_IDLE_RESULT = Result.ok(
    false,
    "voice_asset_retry_idle",
    "voice_asset_retry"
)

local MAP_RESUME_RETRY_KEY = "zsf_map_resume_retry"
local MAP_RESUME_RETRY_LIMIT = 3

-- Teardown is best-effort across independent owners. A Lua exception in one
-- service must not prevent every later service from retiring its callbacks.
local function service_result(service, method, ...)
    local dispatched, result = pcall(service[method], service, ...)
    if not dispatched then
        return Result.err("service_dispatch_failed", tostring(result), method)
    end
    if type(result) ~= "table" or type(result.ok) ~= "boolean" then
        return Result.err("service_result_invalid", "service returned no Result", method)
    end
    return result
end

local function registry_count(registry)
    if type(registry) == "table" and type(registry.count) == "function" then
        return registry:count()
    end
    return 0
end

local function party_recovery_clock(root)
    if type(root.party_recovery_clock) ~= "function" then
        return nil
    end
    local ok, value = pcall(root.party_recovery_clock)
    value = ok and tonumber(value) or nil
    if value == nil or value ~= value or value < 0 or value == math.huge then
        return nil
    end
    return value
end

local function new_root(generation, logger)
    local root = {
        abi_version = Runtime.ABI_VERSION,
        runtime_generation = generation,
        actor_generation = 0,
        -- A Zoe actor address can survive deploy -> recall -> redeploy while
        -- every attached component/action wrapper from the previous
        -- deployment is already dead.  Keep a separate scalar lifetime fence
        -- and stamp actor-scoped callbacks with it.
        deployment_serial = 0,
        zoe_lifecycle_serial = 0,
        next_action_sequence = 0,
        active = true,
        map_hooks_registered = false,
        map_loading = false,
        map_cleanup_complete = false,
        map_resume_blocked = false,
        -- This capability is open only for the synchronous LoadMapPre cleanup
        -- call. It lets services discard old-world leases without touching
        -- their UObject wrappers, while a later map-resume failure that leaves
        -- map_loading=true cannot accidentally retire live new-world state.
        map_retirement_active = false,
        map_retirement_epoch = nil,
        map_transition_serial = 0,
        map_post_events = 0,
        map_post_received = false,
        map_resume_retry_count = 0,
        map_pre_events = 0,
        teardown_complete = false,
        logger = logger,
        observation_context = nil,
        party_recovery_attempts = 0,
        party_recovery_clock = os.clock,
        party_last_scan_at = nil,
        party_scan_has_run = false,
        party_observation_in_progress = false,
        party_roster_dirty = false,
        party_roster_recovery_active = false,
        party_scan_count = 0,
        party_watchdog_halt_count = 0,
        party_watchdog_halted = false,
        party_watchdog_discovery_degraded = false,
        party_watchdog_profile =
            Runtime.PARTY_WATCHDOG_PROFILES.IDLE_AFTER_INITIAL_RECOVERY,
        party_lifecycle_hook_ready = false,
        party_watchdog_degraded = false,
        party_watchdog_degraded_interval_ms = 10000,
        party_watchdog_wake_count = 0,
        party_watchdog_last_wake_reason = "runtime_created",
        party_context_initialized = false,
        party_context_signature = nil,
        party_context_dispatch_count = 0,
        performance_metrics_enabled = false,
        target_probe_active = false,
        target_probe_backoff_index = 1,
        target_probe_count = 0,
        target_probe_halt_count = 0,
        target_probe_wake_count = 0,
        transition_tick_count = 0,
        voice_tick_count = 0,
        voice_ambient_tick_count = 0,
        voice_deadline_tick_count = 0,
        voice_event_tick_count = 0,
        voice_wake_count = 0,
        voice_last_wake_reason = "runtime_created",
        voice_framework_sequence = tonumber(
            VoiceFrameworkClient.sequence
                and VoiceFrameworkClient.sequence.zoe_support_fire
        ) or 0,
        capabilities = {},
        features = {
            aim_control_enabled = false,
            aiming_enabled = false,
            automatic_revive_enabled = false,
            combat_control_enabled = false,
            combat_observation_enabled = true,
            gameplay_enabled = false,
            gameplay_scope = "OBSERVATION_ONLY",
            firing_enabled = false,
            helicopter_enabled = false,
            movement_control_enabled = false,
            mounting_enabled = false,
            reload_control_enabled = false,
            runtime_mode = "P1A_TARGET_OBSERVATION_ONLY",
            native_ai_suppression_enabled = false,
            voice_enabled = false,
            voice_event_only = false,
            weapon_control_enabled = false,
            weapon_fire_enabled = false,
            missile_salvo_enabled = false,
            shot_observer_enabled = false,
            dodge_counter_enabled = false,
        },
        zoe = {
            state = "WAITING_FOR_WORLD",
            handles = {},
            handle_count = 0,
            primary_handle = nil,
            primary_slot = nil,
            actor_address = nil,
            deployment_serial = 0,
            deployment_active = nil,
            deployment_baseline_committed = false,
            deployment_baseline_reset_reason = "runtime_created",
            deployment_route = nil,
            probe_inconclusive_count = 0,
            probe_inconclusive_streak = 0,
            probe_last_inconclusive_reason = nil,
            probe_recoveries = 0,
            probe_retry_pending = false,
            context_authorized = false,
            context_quarantined = false,
            context_quarantine_count = 0,
            context_quarantine_id = 0,
            context_quarantine_applied_id = 0,
            context_quarantine_reason = nil,
            context_quarantine_pending_reason = nil,
            context_quarantine_actor_generation = nil,
        },
    }

    function root:next_action_id()
        self.next_action_sequence = self.next_action_sequence + 1
        return self.next_action_sequence
    end

    function root:advance_actor_generation()
        self.actor_generation = self.actor_generation + 1
        if type(self.actions) == "table"
            and type(self.actions.retire_stale_actor_callbacks)
                == "function"
        then
            self.actions:retire_stale_actor_callbacks(
                self.actor_generation
            )
        end
        return self.actor_generation
    end

    function root:advance_deployment_serial(active, reason)
        self.deployment_serial = (self.deployment_serial or 0) + 1
        -- Compatibility alias for diagnostics and lifecycle consumers that
        -- describe the same boundary as a lifecycle serial.
        self.zoe_lifecycle_serial = self.deployment_serial
        if type(self.zoe) == "table" then
            self.zoe.deployment_serial = self.deployment_serial
            self.zoe.deployment_serial_reason = reason or "unspecified"
            if type(active) == "boolean" then
                self.zoe.deployment_active = active
            end
        end
        if type(self.actions) == "table"
            and type(self.actions.retire_stale_deployment_callbacks)
                == "function"
        then
            self.actions:retire_stale_deployment_callbacks(
                self.deployment_serial
            )
        end
        return self.deployment_serial
    end

    -- UNKNOWN party reflection is not a recall: deployment_active and its
    -- serial remain untouched.  It is nevertheless an ownership boundary for
    -- cached UObjects and actor-scoped work.  All methods called here are
    -- pure-Lua retirement paths; native cancellation happens only afterwards.
    function root:quarantine_party_context(reason)
        local zoe = self.zoe or {}
        local quarantine_id = tonumber(zoe.context_quarantine_id) or 0
        if quarantine_id <=
            (tonumber(zoe.context_quarantine_applied_id) or 0)
        then
            return Result.ok(false, "party_context_already_quarantined",
                "party_context_quarantine")
        end
        local event = {
            deployment_serial = tonumber(self.deployment_serial),
            reason = reason or zoe.context_quarantine_pending_reason
                or zoe.context_quarantine_reason
                or "party_probe_unknown",
        }
        local results = {}
        self.observation_context = nil
        if type(self.dodge_counter_service) == "table"
            and type(self.dodge_counter_service.on_context_quarantined)
                == "function"
        then
            results[#results + 1] =
                self.dodge_counter_service:on_context_quarantined(event)
        end
        if type(self.missile_salvo_service) == "table"
            and type(self.missile_salvo_service.on_context_quarantined)
                == "function"
        then
            results[#results + 1] =
                self.missile_salvo_service:on_context_quarantined(event)
        end
        local native_target = self.native_target_observer
        if type(native_target) == "table" then
            native_target.context = nil
            native_target.context_actor_generation = nil
            native_target.action_class_counts = nil
            native_target.montage_class_counts = nil
            native_target.last_observed_montage = nil
            if type(native_target.clear_melee_montage_assets) == "function" then
                native_target:clear_melee_montage_assets()
            end
        end
        local combat_observer = self.combat_observer
        if type(combat_observer) == "table" then
            combat_observer.last_context = nil
            combat_observer.native_candidate = nil
            combat_observer.candidate_cache = {}
            combat_observer.presence_by_address = {}
            combat_observer.route_cache = {}
            combat_observer.verdict_cache = {}
        end
        if type(self.combat) == "table" then
            self.combat.selected_target_object = nil
            self.combat.selected_target_address = nil
            self.combat.selected_target_presence_epoch = nil
            self.combat.selected_target_route = nil
            self.combat.selected_target_source = nil
            self.combat.target_action_id = nil
            self.combat.target_actor_generation = nil
            self.combat.target_deployment_serial = nil
            self.combat.target_runtime_generation = nil
            self.combat.target_verdict = "UNKNOWN"
            self.combat.verdict_reason = "ZOE_CONTEXT_QUARANTINED"
            self.combat.target_epoch =
                (tonumber(self.combat.target_epoch) or 0) + 1
        end
        if type(self.voice_director_service) == "table"
            and type(self.voice_director_service
                .drop_owner_attached_references) == "function"
        then
            self.voice_director_service:drop_owner_attached_references(
                event.reason,
                event.deployment_serial
            )
        end
        if tonumber(zoe.context_quarantine_actor_generation)
            ~= tonumber(self.actor_generation)
        then
            self:advance_actor_generation()
        end
        if type(self.actions) == "table"
            and type(self.actions.cancel_stale_lifetime_actions)
                == "function"
        then
            results[#results + 1] =
                self.actions:cancel_stale_lifetime_actions(event.reason)
        end
        zoe.context_quarantine_applied_id = quarantine_id
        zoe.context_quarantine_pending_reason = nil
        zoe.context_quarantine_actor_generation = nil
        if #results == 0 then
            return Result.ok(true, "party_context_quarantined",
                "party_context_quarantine")
        end
        return Result.combine("party_context_quarantine", results)
    end

    function root:authorize_party_context(context)
        if type(context) ~= "table" or context.zoe_actor == nil
            or type(self.zoe) ~= "table"
            or self.zoe.context_authorized ~= true
            or self.zoe.context_quarantined == true
            or self.zoe.deployment_active ~= true
        then
            return Result.ok(false, "party_context_not_authorized",
                "party_context_authorize")
        end
        local results = {}
        if type(self.dodge_counter_service) == "table"
            and type(self.dodge_counter_service.authorize_context)
                == "function"
        then
            results[#results + 1] =
                self.dodge_counter_service:authorize_context(context)
        end
        if type(self.missile_salvo_service) == "table"
            and type(self.missile_salvo_service.authorize_context)
                == "function"
        then
            results[#results + 1] =
                self.missile_salvo_service:authorize_context(context)
        end
        if #results == 0 then
            return Result.ok(true, "party_context_authorized",
                "party_context_authorize")
        end
        return Result.combine("party_context_authorize", results)
    end

    function root:make_token(action_id)
        local token = {
            runtime_generation = self.runtime_generation,
            actor_generation = self.actor_generation,
            deployment_serial = self.deployment_serial,
            action_id = action_id,
        }
        if type(self.combat) == "table" then
            token.target_epoch = self.combat.target_epoch
            token.target_address = self.combat.selected_target_address or "none"
        end
        return token
    end

    -- Actor-scoped work must survive transient combat-target replacement while
    -- still becoming stale when the runtime or the deployed Zoe actor changes.
    -- Keep this separate from make_token so ordinary combat callbacks retain
    -- their target-epoch safety boundary.
    function root:make_actor_token(action_id)
        return {
            runtime_generation = self.runtime_generation,
            actor_generation = self.actor_generation,
            deployment_serial = self.deployment_serial,
            action_id = action_id,
        }
    end

    function root:make_runtime_token(action_id)
        return {
            runtime_generation = self.runtime_generation,
            action_id = action_id,
        }
    end

    function root:validate_token(token)
        if self.active ~= true then
            return Result.err("runtime_inactive", "runtime is not active", "validate_token")
        end
        if type(token) ~= "table" then
            return Result.err("token_missing", "callback token is missing", "validate_token")
        end
        if token.runtime_generation ~= self.runtime_generation then
            return Result.err("stale_runtime_generation", "runtime generation differs", "validate_token")
        end
        if token.actor_generation ~= nil
            and token.actor_generation ~= self.actor_generation
        then
            return Result.err("stale_actor_generation", "actor generation differs", "validate_token")
        end
        if token.deployment_serial ~= nil
            and token.deployment_serial ~= self.deployment_serial
        then
            return Result.err(
                "stale_deployment_serial",
                "Zoe deployment lifetime differs",
                "validate_token"
            )
        end
        if type(token.action_id) ~= "number" then
            return Result.err("action_id_missing", "action id is missing", "validate_token")
        end
        if token.target_epoch ~= nil then
            if type(self.combat) ~= "table"
                or token.target_epoch ~= self.combat.target_epoch
            then
                return Result.err(
                    "stale_target_epoch",
                    "target epoch differs",
                    "validate_token"
                )
            end
            local current_address = self.combat.selected_target_address or "none"
            if token.target_address ~= current_address then
                return Result.err(
                    "stale_target_address",
                    "target address differs",
                    "validate_token"
                )
            end
        end
        return Result.ok(true, "token_current", "validate_token")
    end

    function root:configure_features(settings)
        local options = settings or {}
        local watchdog_profile = options.party_watchdog_profile
            or Runtime.PARTY_WATCHDOG_PROFILES.IDLE_AFTER_INITIAL_RECOVERY
        if watchdog_profile ~= Runtime.PARTY_WATCHDOG_PROFILES.CONTROL
            and watchdog_profile ~=
                Runtime.PARTY_WATCHDOG_PROFILES.IDLE_AFTER_INITIAL_RECOVERY
        then
            return Result.err(
                "invalid_party_watchdog_profile",
                "unsupported party watchdog profile: "
                    .. tostring(watchdog_profile),
                "runtime_features"
            )
        end
        local helicopter_enabled = options.helicopter_enabled == true
        local voice_enabled = options.voice_enabled == true
        local voice_event_only = voice_enabled
            and options.voice_event_only == true
        local missile_enabled = options.missile_salvo_enabled
        if missile_enabled == nil then
            missile_enabled = true
        end
        missile_enabled = missile_enabled == true
        local dodge_enabled = options.dodge_counter_enabled
        if dodge_enabled == nil then
            dodge_enabled = missile_enabled
        end

        self.features.gameplay_enabled = helicopter_enabled
            or missile_enabled or dodge_enabled == true
        self.features.gameplay_scope = missile_enabled
            and "P2_AUTOMATIC_ASSAULT_MISSILE"
            or "OBSERVATION_ONLY"
        self.features.runtime_mode = missile_enabled
            and "P2_AUTOMATIC_ASSAULT_MISSILE"
            or "P1A_TARGET_OBSERVATION_ONLY"
        self.features.combat_control_enabled = missile_enabled
        self.features.combat_observation_enabled = true
        self.features.firing_enabled = missile_enabled or helicopter_enabled
        self.features.helicopter_enabled = helicopter_enabled
        self.features.mounting_enabled = helicopter_enabled
        self.features.movement_control_enabled = helicopter_enabled
        self.features.voice_enabled = voice_enabled
        self.features.voice_event_only = voice_event_only
        self.features.weapon_control_enabled = false
        self.features.missile_salvo_enabled = missile_enabled
        -- OnShootBullet 경계 소비자: 헬기 보너스 로켓 판정 + 장착 살보의
        -- 실제 발사 확인을 한 경계에서 중계한다.
        self.features.shot_observer_enabled = helicopter_enabled
            or missile_enabled
        self.features.dodge_counter_enabled = dodge_enabled == true
        self.features.weapon_fire_enabled = missile_enabled
        self.party_watchdog_profile = watchdog_profile
        self.performance_metrics_enabled =
            options.performance_metrics_enabled == true
        return Result.ok({
            missile_enabled = missile_enabled,
            dodge_enabled = dodge_enabled == true,
            helicopter_enabled = helicopter_enabled,
            party_watchdog_profile = watchdog_profile,
            voice_enabled = voice_enabled,
            voice_event_only = voice_event_only,
        }, "features_configured", "runtime_features")
    end

    function root:bind(services)
        local bound = services or {}
        self.actions = bound.actions
        self.asset_warmup_service = bound.asset_warmup
        self.partner_icon_service = bound.partner_icon
        self.partner_data = bound.partner_data
        self.partner_world_ready = bound.partner_world_ready
        self.hooks = bound.hooks
        self.helicopter_service = bound.helicopter
        self.lifecycle_dispatcher = bound.lifecycle_dispatcher
        self.observer = bound.observer
        self.combat_observer = bound.combat_observer
        self.native_target_observer = bound.native_target_observer
        self.missile_salvo_service = bound.missile_salvo
        self.shot_observer_service = bound.shot_observer
        self.dodge_counter_service = bound.dodge_counter
        self.voice_director_service = bound.voice_director
        self.combat_action_interval_ms =
            bound.combat_action_interval_ms or 100
        self.target_probe_interval_ms =
            bound.target_probe_interval_ms or 5000
        self.target_probe_key = bound.target_probe_key
            or "zoe_target_fallback_probe"
        self.party_recovery_interval_ms =
            bound.party_recovery_interval_ms or 500
        self.party_recovery_limit = bound.party_recovery_limit or 10
        self.party_watchdog_degraded_interval_ms =
            bound.party_watchdog_degraded_interval_ms or 10000
        self.voice_interval_ms = bound.voice_interval_ms or 1000
        self.voice_retry_interval_ms = bound.voice_retry_interval_ms or 250
        self.observation_key = bound.observation_key or "zoe_party_observer"
        self.transition_key = bound.transition_key
            or "zoe_combat_transition"
        self.voice_key = bound.voice_key or "zoe_voice_observer"
        self.voice_ambient_key = bound.voice_ambient_key
            or "zoe_voice_ambient"
        self.voice_deadline_key = bound.voice_deadline_key
            or "zoe_voice_deadline"
        return Result.ok(true, "services_bound", "runtime_bind")
    end

    function root:set_party_lifecycle_hook_ready(ready, reason)
        self.party_lifecycle_hook_ready = ready == true
        self.party_watchdog_degraded = ready ~= true
        self.party_watchdog_last_wake_reason = reason
            or (ready == true and "lifecycle_hook_ready"
                or "lifecycle_hook_unavailable")
        return Result.ok(
            self.party_lifecycle_hook_ready,
            self.party_lifecycle_hook_ready
                    and "party_lifecycle_hook_ready"
                or "party_lifecycle_hook_degraded",
            "party_lifecycle_hook"
        )
    end

    function root:party_context_key(context)
        local has_actor = type(context) == "table"
            and context.zoe_actor ~= nil
        return table.concat({
            has_actor and tostring(self.zoe.actor_address or "unknown")
                or "none",
            tostring(self.actor_generation or 0),
            tostring(self.zoe.deployment_active),
            tostring(self.zoe.state or "unknown"),
            tostring(self.zoe.context_authorized == true),
            tostring(self.zoe.context_quarantine_id or 0),
        }, ":")
    end

    function root:sync_voice_context(context, reason)
        if self.features.voice_enabled ~= true
            or self.voice_director_service == nil
        then
            return Result.ok(false, "voice_director_disabled",
                "voice_context_sync")
        end
        if self.features.voice_event_only == true then
            return self:halt_voice_periodic(
                reason or "voice_event_only_context"
            )
        end
        local initialized = type(self.voice_director_service.initialize_context)
                == "function"
            and self.voice_director_service:initialize_context(context)
            or self.voice_director_service:observe(context)
        if not initialized.ok then
            return initialized
        end
        if not self:is_zoe_deployed(context) then
            local halted = self:halt_voice_periodic(
                reason or "voice_context_inactive"
            )
            return Result.combine("voice_context_sync", {
                initialized,
                halted,
            })
        end
        local scheduled = self:schedule_voice_observation(
            self.voice_interval_ms,
            false,
            reason or "voice_context_active"
        )
        return Result.combine("voice_context_sync", {
            initialized,
            scheduled,
        })
    end

    -- A party scan may discover a world or repair a missed lifecycle event,
    -- but unrelated services are notified only when the cached party state
    -- actually changes. This replaces the old 5 s integrated fan-out.
    function root:dispatch_party_context(context, reason, force)
        local context_current = self:is_zoe_deployed(context)
        local safe_context = context_current and context or nil
        local key = self:party_context_key(context)
        if force ~= true and self.party_context_initialized == true
            and self.party_context_signature == key
        then
            return Result.ok(
                false,
                "party_context_unchanged",
                "party_context_dispatch"
            )
        end
        self.party_context_initialized = true
        self.party_context_signature = key
        self.party_context_dispatch_count =
            self.party_context_dispatch_count + 1

        local results = {}
        if self.features.helicopter_enabled == true
            and self.helicopter_service ~= nil
        then
            results[#results + 1] =
                self.helicopter_service:observe(safe_context)
        end
        if self.features.missile_salvo_enabled == true
            and self.native_target_observer ~= nil
        then
            results[#results + 1] =
                self.native_target_observer:observe(safe_context)
            if context_current then
                results[#results + 1] = self:wake_target_probe(
                    reason or "party_context_changed"
                )
            else
                results[#results + 1] = self:halt_target_probe(
                    reason or "party_context_cleared"
                )
            end
        end
        if self.features.combat_observation_enabled == true
            and self.combat_observer ~= nil
            and (context_current or self.zoe.deployment_active ~= true)
        then
            local callback_token = self:make_token(self:next_action_id())
            results[#results + 1] = self.combat_observer:observe(
                safe_context,
                callback_token
            )
        end
        local weapon_result = nil
        if context_current or self.zoe.deployment_active ~= true then
            weapon_result = self:observe_weapon_service(
                safe_context,
                reason or "party_context_changed"
            )
        else
            weapon_result = Result.ok(false, "weapon_context_quarantined",
                reason or "party_context_changed")
        end
        results[#results + 1] = weapon_result
        if self.active == true and weapon_result.ok
            and self:is_transition_active()
        then
            results[#results + 1] = self:schedule_service_observation(
                self.combat_action_interval_ms
            )
        end
        if self.features.voice_enabled == true then
            results[#results + 1] = self:sync_voice_context(
                safe_context,
                reason or "party_context_changed"
            )
        end
        if #results == 0 then
            return Result.ok(
                true,
                "party_context_dispatched",
                "party_context_dispatch",
                { reason = reason or "unspecified" }
            )
        end
        return Result.combine("party_context_dispatch", results)
    end

    function root:start_services()
        -- Bootstrap and world-resume callers run on the game thread. Resolve
        -- both tables again for each world; never keep row wrappers across maps.
        -- No listener may create a partner component until its two rows exist.
        if self.features.helicopter_enabled == true and self.partner_data then
            local dispatched, ready, reason = pcall(
                self.partner_data.ensure_ready, self.partner_data
            )
            if not dispatched or ready ~= true then
                local failure = Result.err("partner_data_not_ready",
                    tostring(dispatched and reason or ready),
                    "runtime_start_services")
                self.logger:result("WARN", "partner_data_not_ready", failure)
                return failure
            end
        end
        local entries = {
            {
                name = "lifecycle_dispatcher",
                enabled = self.lifecycle_dispatcher ~= nil,
                service = self.lifecycle_dispatcher,
                stop = "clear",
            },
            {
                name = "helicopter",
                enabled = self.features.helicopter_enabled == true,
                service = self.helicopter_service,
                stop = "clear",
            },
            {
                name = "asset_warmup",
                enabled = self.asset_warmup_service ~= nil,
                service = self.asset_warmup_service,
                stop = "clear",
            },
            {
                name = "partner_icon",
                enabled = self.features.helicopter_enabled == true,
                service = self.partner_icon_service,
                stop = "clear",
            },
            {
                name = "combat_observer",
                enabled = self.features.combat_observation_enabled == true,
                service = self.combat_observer,
                stop = "clear",
            },
            {
                name = "native_target_observer",
                enabled = self.features.missile_salvo_enabled == true,
                service = self.native_target_observer,
                stop = "clear",
            },
            {
                name = "dodge_counter",
                enabled = self.features.dodge_counter_enabled == true,
                service = self.dodge_counter_service,
                stop = "clear",
            },
            {
                name = "shot_observer",
                enabled = self.features.shot_observer_enabled == true,
                service = self.shot_observer_service,
                stop = "clear",
            },
            {
                name = "missile_salvo",
                enabled = self.features.missile_salvo_enabled == true,
                service = self.missile_salvo_service,
                stop = "clear",
            },
            {
                name = "voice_director",
                enabled = self.features.voice_enabled == true,
                service = self.voice_director_service,
                stop = "clear",
            },
        }
        local results = {}
        local started = {}
        for _, entry in ipairs(entries) do
            if entry.enabled and entry.service ~= nil then
                local dispatched, result = pcall(function()
                    return entry.service:start()
                end)
                if not dispatched then
                    result = Result.err(
                        "service_start_dispatch_failed",
                        result,
                        "runtime_start_services",
                        { service = entry.name }
                    )
                end
                results[#results + 1] = result
                if type(result) ~= "table" or result.ok ~= true then
                    local rollback = {}
                    local current_stopped, current_stop_result = pcall(
                        function()
                            return entry.service[entry.stop](
                                entry.service,
                                "startup_rollback"
                            )
                        end
                    )
                    rollback[#rollback + 1] = current_stopped
                            and current_stop_result
                        or Result.err(
                            "service_rollback_dispatch_failed",
                            current_stop_result,
                            "runtime_start_services",
                            { service = entry.name }
                        )
                    for index = #started, 1, -1 do
                        local prior = started[index]
                        local stopped, stop_result = pcall(function()
                            return prior.service[prior.stop](
                                prior.service,
                                "startup_rollback"
                            )
                        end)
                        rollback[#rollback + 1] = stopped and stop_result
                            or Result.err(
                                "service_rollback_dispatch_failed",
                                stop_result,
                                "runtime_start_services",
                                { service = prior.name }
                            )
                    end
                    local rollback_result = Result.combine(
                        "runtime_start_services_rollback",
                        rollback
                    )
                    return Result.err(
                        "runtime_service_start_failed",
                        entry.name,
                        "runtime_start_services",
                        { cause = result, rollback = rollback_result }
                    )
                end
                if result.value ~= false then
                    started[#started + 1] = entry
                end
            end
        end
        local lifecycle_ready = type(self.lifecycle_dispatcher) == "table"
            and type(self.lifecycle_dispatcher.is_registered) == "function"
            and self.lifecycle_dispatcher:is_registered()
        self:set_party_lifecycle_hook_ready(
            lifecycle_ready,
            lifecycle_ready and "service_start" or "service_start_degraded"
        )
        return Result.combine("runtime_start_services", results)
    end

    function root:is_helicopter_session_active()
        local state = type(self.helicopter_service) == "table"
            and self.helicopter_service.state or nil
        if type(state) ~= "string" and type(self.helicopter) == "table" then
            state = self.helicopter.state
        end
        return type(state) == "string" and state ~= "ABSENT"
    end

    -- E1' 이후 무기 인계는 존재하지 않는다. 소총과 CurrentWeapon 은 AI 가
    -- 영구 소유하고, 미사일은 비장착 직접 생성이라 헬기 소환이 기다릴 무기
    -- 트랜잭션 자체가 없다. 탑승 게이트·접근 유예의 소비자를 위해 계약만
    -- 남기고 항상 false 를 돌려준다.
    function root:is_helicopter_weapon_handoff_active()
        return false
    end

    -- 100 ms 관찰 루프의 유지 조건. 살보 기록이 살아 있는 동안만 세대
    -- 검증 회수(observe)를 굴린다. 발사 자체는 one-shot 콜백이 굴린다.
    function root:is_transition_active()
        local service = self.missile_salvo_service
        return type(service) == "table"
            and type(service.has_active_salvo) == "function"
            and service:has_active_salvo() == true
    end

    function root:is_zoe_deployed(context)
        return self.zoe.state == "PARTY_ZOE_DEPLOYED"
            and self.zoe.deployment_active == true
            and self.zoe.context_authorized == true
            and self.zoe.context_quarantined ~= true
            and type(context) == "table"
            and context.zoe_actor ~= nil
    end

    function root:is_zoe_voice_available(context)
        if self:is_zoe_deployed(context) then
            return true
        end
        local state = type(self.helicopter_service) == "table"
            and self.helicopter_service.state or nil
        if type(state) ~= "string" and type(self.helicopter) == "table" then
            state = self.helicopter.state
        end
        -- Native Ride removes Zoe from the holder's active slot. Keep the voice
        -- observer alive across that stock transition and its return cleanup.
        return state == "BOARDING" or state == "MOUNTED" or state == "RETURNING"
    end

    -- Service callbacks get their owner token at execution time. This keeps a
    -- coalesced wake valid when a same-frame native target event changes the
    -- salvo action after the delayed callback was registered.
    function root:observe_weapon_service(context, stage)
        -- 헬기 세션 중에는 살보 관찰을 통째로 유예한다. E1' 이후 세션이
        -- 완료를 기다릴 무기 트랜잭션이 없으므로 예외 경로도 없다.
        if self:is_helicopter_session_active() then
            return Result.ok(
                false,
                "weapon_service_suspended_for_helicopter",
                stage or "weapon_service"
            )
        end
        if self.asset_warmup_service ~= nil
            and type(self.asset_warmup) == "table"
            and self.asset_warmup.core_ready ~= true
            and self.asset_warmup.warmup_failed ~= true
            and self.asset_warmup.discovery_dormant ~= true
        then
            return Result.ok(
                false,
                "core_assets_warming",
                stage or "weapon_service"
            )
        end
        local weapon_result = nil
        if self.features.missile_salvo_enabled == true
            and self.missile_salvo_service ~= nil
        then
            local callback_token = self:make_actor_token(self:next_action_id())
            self.missile_salvo_service:decorate_callback_token(callback_token)
            local current = self.missile_salvo_service:validate_callback_token(
                callback_token
            )
            if current.ok then
                weapon_result = self.missile_salvo_service:observe(context)
            else
                weapon_result = Result.ok(
                    false,
                    "stale_missile_salvo_callback_noop",
                    stage or "weapon_service"
                )
            end
        else
            weapon_result = Result.ok(
                false,
                "missile_salvo_disabled",
                stage or "weapon_service"
            )
        end
        if not weapon_result.ok then
            self.logger:result("ERROR", "weapon_tick_failed", weapon_result, {
                stage = stage or "weapon_service",
            })
        end
        return weapon_result
    end

    function root:observe_voice_service(context, stage)
        if self.features.voice_enabled ~= true
            or self.voice_director_service == nil
        then
            return Result.ok(
                false,
                "voice_director_disabled",
                stage or "voice_service"
            )
        end
        local voice_result = self.voice_director_service:observe(context)
        if not voice_result.ok then
            self.logger:result(
                "ERROR",
                "voice_director_tick_failed",
                voice_result,
                { stage = stage or "voice_service" }
            )
        end
        return voice_result
    end

    function root:observe_voice_profile(context, profile, stage)
        if self.features.voice_enabled ~= true
            or self.voice_director_service == nil
        then
            return Result.ok(false, "voice_director_disabled",
                stage or "voice_service")
        end
        local method_name = profile == "ambient" and "observe_ambient"
            or (profile == "deadline" and "observe_deadline"
                or "observe_event")
        local method = self.voice_director_service[method_name]
        local voice_result = type(method) == "function"
            and method(self.voice_director_service, context)
            or self.voice_director_service:observe(context)
        if not voice_result.ok then
            self.logger:result(
                "ERROR",
                "voice_director_tick_failed",
                voice_result,
                { profile = profile, stage = stage or "voice_service" }
            )
        end
        return voice_result
    end

    -- The 100 ms loop is intentionally narrow: it only advances cached weapon
    -- state. It never scans party slots, re-probes targets, or touches voice.
    function root:observe_transition_tick(_token)
        if self.performance_metrics_enabled == true then
            self.transition_tick_count = self.transition_tick_count + 1
        end
        local weapon_result = self:observe_weapon_service(
            self.observation_context,
            "transition_tick"
        )
        local scheduled = TRANSITION_IDLE_RESULT
        if self.active == true and weapon_result.ok
            and self:is_transition_active()
        then
            scheduled = self:schedule_service_observation(
                self.combat_action_interval_ms
            )
        end
        if not weapon_result.ok then
            return weapon_result
        end
        return scheduled
    end

    function root:schedule_service_observation(delay_ms)
        if self.active ~= true or self.map_loading == true then
            return Result.err(
                self.map_loading == true
                    and "map_loading" or "runtime_inactive",
                "cannot schedule during an inactive or loading world",
                "schedule_service_observation"
            )
        end
        local token = self:make_actor_token(self:next_action_id())
        return self.actions:schedule_unique(
            self.transition_key,
            delay_ms,
            token,
            function()
                return self:observe_transition_tick(token)
            end
        )
    end

    function root:voice_has_pending_asset_work()
        return self.voice_director_service ~= nil
            and type(self.voice_director_service.has_pending_asset_work)
                == "function"
            and self.voice_director_service:has_pending_asset_work()
    end

    function root:observe_voice_tick(_token)
        if self.performance_metrics_enabled == true then
            self.voice_tick_count = self.voice_tick_count + 1
            self.voice_event_tick_count = self.voice_event_tick_count + 1
        end
        local context = self.observation_context
        local voice_result = self:observe_voice_profile(
            context,
            "event",
            "voice_event_tick"
        )
        local scheduled = VOICE_EVENT_IDLE_RESULT
        if self.active == true and self:voice_has_pending_asset_work() then
            scheduled = self:schedule_voice_observation(
                self.voice_retry_interval_ms,
                true,
                "asset_retry"
            )
        end
        if not voice_result.ok then
            return voice_result
        end
        return scheduled
    end

    function root:observe_voice_ambient_tick(_token)
        if self.performance_metrics_enabled == true then
            self.voice_tick_count = self.voice_tick_count + 1
            self.voice_ambient_tick_count = self.voice_ambient_tick_count + 1
        end
        local context = self.observation_context
        local voice_result = self:observe_voice_profile(
            context,
            "ambient",
            "voice_ambient_tick"
        )
        local scheduled = VOICE_AMBIENT_IDLE_RESULT
        if self.active == true and self.features.voice_event_only ~= true
            and self:is_zoe_deployed(context)
        then
            scheduled = self:schedule_voice_observation(
                self.voice_interval_ms,
                false,
                "ambient_tick"
            )
        end
        local retry = VOICE_ASSET_RETRY_IDLE_RESULT
        if self.active == true and self:voice_has_pending_asset_work() then
            retry = self:schedule_voice_observation(
                self.voice_retry_interval_ms,
                true,
                "ambient_asset_retry"
            )
        end
        if not voice_result.ok then
            return voice_result
        end
        if not scheduled.ok then
            return scheduled
        end
        return retry
    end

    function root:observe_voice_deadline_tick(_token)
        if self.performance_metrics_enabled == true then
            self.voice_tick_count = self.voice_tick_count + 1
            self.voice_deadline_tick_count = self.voice_deadline_tick_count + 1
        end
        return self:observe_voice_profile(
            self.observation_context,
            "deadline",
            "voice_deadline_tick"
        )
    end

    function root:schedule_voice_observation(delay_ms, exact_event, reason)
        if self.active ~= true or self.map_loading == true then
            return Result.err(
                self.map_loading == true
                    and "map_loading" or "runtime_inactive",
                "cannot schedule during an inactive or loading world",
                "schedule_voice_observation"
            )
        end
        if self.features.voice_enabled ~= true then
            return Result.ok(
                false,
                "voice_director_disabled",
                "schedule_voice_observation"
            )
        end
        if self.features.voice_event_only == true and exact_event ~= true then
            return Result.ok(
                false,
                "voice_event_only_idle",
                "schedule_voice_observation"
            )
        end
        if exact_event ~= true
            and not self:is_zoe_deployed(self.observation_context)
        then
            return Result.ok(false, "voice_ambient_not_deployed",
                "schedule_voice_observation")
        end
        local token = self:make_actor_token(self:next_action_id())
        local key = exact_event == true
            and self.voice_key or self.voice_ambient_key
        local callback = exact_event == true
            and function()
                return self:observe_voice_tick(token)
            end
            or function()
                return self:observe_voice_ambient_tick(token)
            end
        local scheduled = self.actions:schedule_unique(
            key,
            delay_ms,
            token,
            callback
        )
        if scheduled.ok and scheduled.value ~= false
            and self.performance_metrics_enabled == true
        then
            self.voice_wake_count = self.voice_wake_count + 1
            self.voice_last_wake_reason = reason
                or (exact_event == true and "exact_event" or "ambient")
        end
        return scheduled
    end

    function root:schedule_voice_deadline(delay_ms, reason)
        if self.active ~= true or self.map_loading == true
            or self.features.voice_enabled ~= true
            or self.features.voice_event_only == true
            or not self:is_zoe_voice_available(self.observation_context)
        then
            return Result.ok(false, "voice_deadline_idle",
                "schedule_voice_deadline")
        end
        local token = self:make_actor_token(self:next_action_id())
        local scheduled = self.actions:schedule_unique(
            self.voice_deadline_key,
            delay_ms,
            token,
            function()
                return self:observe_voice_deadline_tick(token)
            end
        )
        if scheduled.ok and scheduled.value ~= false
            and self.performance_metrics_enabled == true
        then
            self.voice_wake_count = self.voice_wake_count + 1
            self.voice_last_wake_reason = reason or "deadline"
        end
        return scheduled
    end

    function root:halt_voice_deadline(reason)
        if self.actions == nil or type(self.actions.cancel) ~= "function" then
            return Result.ok(false, "voice_deadline_idle",
                "halt_voice_deadline")
        end
        return self.actions:cancel(
            self.voice_deadline_key,
            reason or "voice_deadline_halt"
        )
    end

    function root:halt_voice_periodic(reason)
        if self.actions == nil or type(self.actions.cancel) ~= "function" then
            return Result.ok(false, "voice_periodic_idle",
                "halt_voice_periodic")
        end
        return Result.combine("halt_voice_periodic", {
            self.actions:cancel(
                self.voice_ambient_key,
                reason or "voice_ambient_halt"
            ),
            self.actions:cancel(
                self.voice_deadline_key,
                reason or "voice_deadline_halt"
            ),
        })
    end

    function root:is_external_voice_active()
        local ok, active = pcall(
            VoiceFrameworkClient.is_active,
            "palworld.zoe"
        )
        return ok and active == true
    end

    function root:emit_external_voice_event(event_name, metadata, source)
        if VOICE_FRAMEWORK_EVENTS[event_name] ~= true then
            return Result.ok(
                false,
                "voice_framework_event_not_exported",
                "voice_framework_event"
            )
        end
        self.voice_framework_sequence =
            (self.voice_framework_sequence or 0) + 1
        local details = type(metadata) == "table" and metadata or {}
        local marker = details.mount_serial or details.serial
            or details.rolls_started or self.voice_framework_sequence
        local dedupe_key = table.concat({
            tostring(source or event_name),
            tostring(event_name),
            tostring(marker),
        }, ":")
        local dispatched, emitted, reason = pcall(
            VoiceFrameworkClient.emit,
            "palworld.zoe",
            event_name,
            "zoe_support_fire",
            self.voice_framework_sequence,
            dedupe_key
        )
        if dispatched and emitted == true then
            return Result.ok(
                true,
                "voice_framework_event_emitted",
                "voice_framework_event",
                { event = event_name }
            )
        end
        return Result.ok(
            false,
            "voice_framework_event_dropped",
            "voice_framework_event",
            { event = event_name, reason = tostring(reason or emitted) }
        )
    end

    function root:queue_voice_event(event_name, metadata, source)
        if self:is_external_voice_active() then
            if VOICE_FRAMEWORK_EVENTS[event_name] == true then
                return self:emit_external_voice_event(
                    event_name,
                    metadata,
                    source
                )
            end
            return Result.ok(
                false,
                "voice_runtime_event_external_pack_active",
                "voice_runtime_event"
            )
        end
        if self.features.voice_enabled ~= true
            or self.voice_director_service == nil
            or type(self.voice_director_service.queue_runtime_event)
                ~= "function"
        then
            return Result.ok(false, "voice_runtime_event_disabled",
                "voice_runtime_event")
        end
        return self.voice_director_service:queue_runtime_event(
            event_name,
            metadata,
            source
        )
    end

    function root:on_voice_target_changed(current, previous, source)
        if self:is_external_voice_active() then
            return Result.ok(
                false,
                "voice_combat_event_external_pack_active",
                "voice_combat_event"
            )
        end
        if self.features.voice_enabled ~= true
            or self.voice_director_service == nil
            or type(self.voice_director_service.on_combat_target_changed)
                ~= "function"
        then
            return Result.ok(false, "voice_combat_event_disabled",
                "voice_combat_event")
        end
        return self.voice_director_service:on_combat_target_changed(
            current,
            previous,
            source
        )
    end

    local TARGET_PROBE_BACKOFF_MS = { 1000, 2000, 5000, 10000 }

    function root:schedule_target_probe(delay_ms)
        if self.active ~= true or self.map_loading == true
            or self.target_probe_active ~= true
        then
            return Result.ok(
                false,
                "target_probe_idle",
                "target_probe_schedule"
            )
        end
        local token = self:make_actor_token(self:next_action_id())
        return self.actions:schedule_unique(
            self.target_probe_key,
            delay_ms,
            token,
            function()
                return self:observe_target_probe_tick(token)
            end
        )
    end

    function root:wake_target_probe(reason)
        if self.features.missile_salvo_enabled ~= true
            or self.native_target_observer == nil
        then
            return Result.ok(
                false,
                "target_probe_disabled",
                "target_probe_wake"
            )
        end
        self.target_probe_active = true
        self.target_probe_backoff_index = 1
        if self.performance_metrics_enabled == true then
            self.target_probe_wake_count = self.target_probe_wake_count + 1
            self.target_probe_last_wake_reason = reason or "unspecified"
        end
        return self:schedule_target_probe(TARGET_PROBE_BACKOFF_MS[1])
    end

    function root:halt_target_probe(reason)
        local was_active = self.target_probe_active == true
        self.target_probe_active = false
        if self.performance_metrics_enabled == true then
            self.target_probe_last_halt_reason = reason or "unspecified"
        end
        if was_active and self.performance_metrics_enabled == true then
            self.target_probe_halt_count = self.target_probe_halt_count + 1
        end
        if self.actions ~= nil and type(self.actions.cancel) == "function" then
            return self.actions:cancel(
                self.target_probe_key,
                reason or "target_probe_halt"
            )
        end
        return Result.ok(false, "target_probe_idle", "target_probe_halt")
    end

    function root:observe_target_probe_tick(_token)
        if self.performance_metrics_enabled == true then
            self.target_probe_count = self.target_probe_count + 1
        end
        local context = self.observation_context
        if not self:is_zoe_deployed(context) then
            self.target_probe_active = false
            return Result.ok(false, "target_probe_context_quarantined",
                "target_probe_tick")
        end
        local results = {}
        if self.native_target_observer ~= nil then
            results[#results + 1] = self.native_target_observer:observe(context)
        end
        if self.combat_observer ~= nil then
            results[#results + 1] = self.combat_observer:observe(
                context,
                self:make_token(self:next_action_id())
            )
        end

        -- AI 경계 훅(FindTrainerBattleEnemy 등)은 실전에서 발화가 극히
        -- 드물어 타깃 공급원이 되지 못한다 (2026-08-17 INFO 진단: 3분
        -- 전투에 1회). 훅이 모두 등록된 뒤에도 조이가 소환된 동안에는
        -- 현재 액션 타깃 프로브를 유지해야 자동 미사일이 쿨다운마다
        -- 발사된다. 프로브는 쿨다운 중 스스로 조기 반려하므로 유지 비용은
        -- 5초당 리플렉션 몇 회다. 회수 시 dispatch_party_context 가
        -- halt_target_probe 로 멈춘다.
        local hooks_ready = self.native_target_observer ~= nil
            and type(self.native_target_observer.all_target_hooks_registered)
                == "function"
            and self.native_target_observer:all_target_hooks_registered()
        if self.target_probe_active == true then
            if hooks_ready then
                results[#results + 1] = self:schedule_target_probe(
                    self.target_probe_interval_ms
                )
            else
                self.target_probe_backoff_index = math.min(
                    self.target_probe_backoff_index + 1,
                    #TARGET_PROBE_BACKOFF_MS
                )
                results[#results + 1] = self:schedule_target_probe(
                    TARGET_PROBE_BACKOFF_MS[self.target_probe_backoff_index]
                )
            end
        end
        if #results == 0 then
            return Result.ok(false, "target_probe_idle", "target_probe_tick")
        end
        return Result.combine("target_probe_tick", results)
    end

    -- A local diagnostic may observe the stock glider around Zoe's normal
    -- dispatch. It owns no timer or gameplay writes, and even a diagnostic
    -- exception must not interrupt the party observer or partner preparation.
    function root:sample_glider_probe(context, phase)
        if self.glider_probe_enabled ~= true or type(context) ~= "table"
            or type(self.glider_probe) ~= "table"
            or type(self.glider_probe.sample) ~= "function"
        then
            return
        end
        local sampled = Result.call("glider_probe_sample", function()
            return self.glider_probe:sample(context, phase)
        end)
        if not sampled.ok and self.glider_probe_failed ~= true then
            self.glider_probe_failed = true
            self.logger:result("WARN", "glider_probe_failed_open", sampled)
        end
    end

    -- The full observer is a finite discovery/recovery service after it has
    -- seen a settled holder state. A cold world can legitimately need longer
    -- than the initial five-second burst to create its holder; that unresolved
    -- state keeps a low-frequency retry until the lifecycle boundary is safe.
    function root:observe_tick(_token)
        self.party_last_scan_at = party_recovery_clock(self)
        self.party_scan_has_run = true
        self.party_roster_dirty = false
        -- Native Ride temporarily removes Zoe from the holder's ordinary
        -- deployed slot. Scanning that transient party state cannot repair the
        -- mounted session and can repeatedly fall back to the 500 ms recovery
        -- cadence. The helicopter service has its own mounted driver, so keep
        -- the cached context and defer this reflection-heavy watchdog instead.
        local helicopter = self.helicopter_service
        local native_ride_session_current = false
        if type(helicopter) == "table"
            and type(helicopter.is_native_ride_party_observation_current)
                == "function"
        then
            local checked, current = pcall(
                helicopter.is_native_ride_party_observation_current,
                helicopter
            )
            native_ride_session_current = checked and current == true
        end
        if native_ride_session_current then
            self.party_watchdog_halted = true
            -- halt 와 동일한 이유로, 검증이 멈추는 동안 UObject 참조를
            -- 들고 있지 않는다.
            if type(self.observer) == "table" then
                self.observer.cached_trainer = nil
            end
            return Result.ok(
                false,
                "native_ride_party_watchdog_idle",
                "observer_tick"
            )
        end

        if self.performance_metrics_enabled == true then
            self.party_scan_count = self.party_scan_count + 1
        end
        self.party_recovery_attempts = self.party_recovery_attempts + 1
        local previous_handle = self.zoe.primary_handle
        local previous_actor = self.zoe.actor_address
        local scan_result = self.observer:scan()
        -- A roster edit can arrive near the end of an existing recovery burst.
        -- Extend only for a *new observed Zoe identity*, never for a repeated
        -- native slot notification. A newly published actor needs one more
        -- stable sample; an unpublished actor retains publication + baseline.
        if self.party_roster_recovery_active == true
            and self.party_recovery_attempts >= self.party_recovery_limit
            and self.zoe.primary_handle ~= nil
            and (self.zoe.primary_handle ~= previous_handle
                or self.zoe.actor_address ~= previous_actor)
        then
            local remaining = self.zoe.actor_address == nil and 2 or 1
            self.party_recovery_attempts = self.party_recovery_limit - remaining
        end
        local quarantine_result = Result.ok(
            false,
            "party_context_not_quarantined",
            "party_context_quarantine"
        )
        if type(self.zoe) == "table"
            and ((tonumber(self.zoe.context_quarantine_id) or 0)
                > (tonumber(
                    self.zoe.context_quarantine_applied_id
                ) or 0))
        then
            quarantine_result = self:quarantine_party_context(
                self.zoe.context_quarantine_pending_reason
                    or self.zoe.context_quarantine_reason
            )
        end
        local scan_context = type(scan_result.value) == "table"
            and scan_result.value or nil
        self:sample_glider_probe(scan_context, "before_zoe_prepare")
        local partner_predeployment = Result.ok(
            false,
            "partner_predeployment_not_requested",
            "partner_predeployment"
        )
        local quarantine_settled = type(self.zoe) == "table"
            and self.zoe.context_quarantined ~= true
            and (tonumber(self.zoe.context_quarantine_id) or 0)
                <= (tonumber(self.zoe.context_quarantine_applied_id) or 0)
        local probe_conclusive = not (type(self.observer) == "table"
            and self.observer.scan_retry_pending == true)
        if scan_result.ok == true
            and quarantine_result.ok == true
            and quarantine_settled
            and probe_conclusive
            and type(scan_context) == "table"
            and type(self.zoe) == "table"
            and self.zoe.state == "PARTY_ZOE_RECALLED"
            and self.zoe.deployment_active == false
            and self.zoe.deployment_baseline_committed == true
            and self.features.helicopter_enabled == true
            and type(helicopter) == "table"
            and type(helicopter.prepare_partner_component_before_deploy)
                == "function"
        then
            local dispatched = Result.call(
                "partner_predeployment_dispatch",
                function()
                    return helicopter:prepare_partner_component_before_deploy(
                        scan_context
                    )
                end
            )
            local result = dispatched.ok and dispatched.value or nil
            if type(result) == "table" and result.ok == true then
                partner_predeployment = result
            else
                self.logger:emit("WARN", "partner_predeployment_failed_open", {
                    code = type(result) == "table" and result.code
                        or dispatched.code or "invalid_result",
                    message = type(result) == "table" and result.message
                        or dispatched.message,
                })
                -- UI predeployment is an accelerator. The existing settled
                -- 100 ms post-activation path remains the safe fallback, so a
                -- prime failure must never stop party observation.
                partner_predeployment = Result.ok(
                    false,
                    "partner_predeployment_failed_open",
                    "partner_predeployment"
                )
            end
        end
        local context = nil
        local authorization_result = Result.ok(
            false,
            "party_context_not_authorized",
            "party_context_authorize"
        )
        if self:is_zoe_deployed(scan_context)
        then
            authorization_result = self:authorize_party_context(scan_context)
            if authorization_result.ok then
                context = scan_context
                self.observation_context = context
            else
                self.observation_context = nil
            end
        elseif scan_result.ok then
            self.observation_context = nil
        else
            self.logger:result("ERROR", "zoe_observation_failed", scan_result)
        end
        local context_dispatch = self:dispatch_party_context(
            context,
            "party_scan_changed",
            false
        )
        self:sample_glider_probe(scan_context, "after_zoe_dispatch")
        if self.party_recovery ~= nil and scan_context ~= nil then
            local recovery = Result.call("party_recovery", function()
                return self.party_recovery:observe(scan_context)
            end)
            if not recovery.ok then
                self.logger:result("WARN", "party_recovery_failed_open", recovery)
            end
        end
        local watchdog_schedule = Result.ok(
            false,
            "watchdog_idle",
            "watchdog_reschedule"
        )
        local bounded = self.party_watchdog_profile ==
            Runtime.PARTY_WATCHDOG_PROFILES.IDLE_AFTER_INITIAL_RECOVERY
        local cache_ready = context ~= nil
            and self.zoe.deployment_baseline_committed == true
        local initial_budget_spent = self.party_recovery_attempts
            >= self.party_recovery_limit
        local observer_state = type(self.observer) == "table"
            and self.observer.state or nil
        local probe_retry_pending = type(self.observer) == "table"
            and self.observer.scan_retry_pending == true
        local probe_retry_streak = probe_retry_pending
            and (tonumber(self.observer.consecutive_inconclusive_scans) or 0)
            or 0
        local probe_retry_budget_spent = probe_retry_pending
            and probe_retry_streak >= self.party_recovery_limit
        local observation_settled =
            self.zoe.deployment_baseline_committed == true
            or observer_state == "NO_PARTY_ZOE"
        local discovery_pending = not observation_settled
        local partner_predeployment_pending =
            partner_predeployment.code
                == "partner_predeployment_retirement_pending"
            or partner_predeployment.code
                == "partner_predeployment_retry_pending"
        local should_halt = bounded
            and self.party_watchdog_degraded ~= true
            and self.party_roster_dirty ~= true
            and not probe_retry_pending
            and not partner_predeployment_pending
            and (cache_ready
                or (initial_budget_spent and observation_settled))
        if should_halt then
            if self.party_watchdog_halted ~= true then
                if self.performance_metrics_enabled == true then
                    self.party_watchdog_halt_count =
                        self.party_watchdog_halt_count + 1
                end
            end
            self.party_watchdog_halted = true
            self.party_watchdog_discovery_degraded = false
            self.party_roster_recovery_active = false
            -- 워치독이 멈추면 스캔이 캐시를 더 이상 검증하지 않는다.
            -- 검증 없는 UObject 참조는 GC 이후 IsValid 호출만으로도
            -- 네이티브 크래시를 낼 수 있으므로, halt 와 동시에 버린다.
            -- 다음 wake 의 첫 스캔이 전역 검색 1회로 다시 채운다.
            if type(self.observer) == "table" then
                self.observer.cached_trainer = nil
            end
        elseif self.active == true then
            local next_delay = self.party_recovery_interval_ms
            -- Lifecycle wakes retain both identity samples; roster wakes retain
            -- one extra sample for actor publication. Their global counter can
            -- therefore reach the limit only after that bounded burst. UNKNOWN
            -- probes own a separate bounded streak: every wake gets the normal
            -- 500 ms retry budget before repeated failures degrade to 10 s.
            -- CONTROL also backs off repeated inconclusive reads: quarantine
            -- drops the trainer cache, so each failed retry can otherwise run
            -- a global UObject search forever at 2 Hz. Normal CONTROL discovery
            -- stays at 500 ms; lifecycle wakes still get their fresh scan budget.
            local use_degraded_interval =
                self.party_roster_dirty ~= true and (
                (probe_retry_pending and probe_retry_budget_spent
                    and (bounded or initial_budget_spent))
                or (bounded and not probe_retry_pending
                    and initial_budget_spent
                    and (self.party_watchdog_degraded == true
                        or discovery_pending))
            )
            if use_degraded_interval
            then
                next_delay = self.party_watchdog_degraded_interval_ms
            end
            if discovery_pending and use_degraded_interval
                and self.party_watchdog_discovery_degraded ~= true
            then
                self.logger:emit("WARN", "party_discovery_retry_degraded", {
                    interval_ms = next_delay,
                    observer_state = observer_state or "unknown",
                    recovery_attempts = self.party_recovery_attempts,
                })
            end
            self.party_watchdog_discovery_degraded =
                discovery_pending and use_degraded_interval
            self.party_watchdog_halted = false
            watchdog_schedule = self:schedule_observation(next_delay)
        end
        return Result.combine("observer_tick", {
            scan_result,
            quarantine_result,
            partner_predeployment,
            authorization_result,
            context_dispatch,
            watchdog_schedule,
        })
    end

    function root:wake_asset_warmup(reason)
        if self.active ~= true or self.map_loading == true then
            return Result.err(
                self.map_loading == true
                    and "map_loading" or "runtime_inactive",
                "cannot wake asset warmup in an inactive or loading world",
                "asset_warmup_wake"
            )
        end
        if self.asset_warmup_service == nil then
            return Result.ok(
                false,
                "asset_warmup_disabled",
                "asset_warmup_wake"
            )
        end
        local dispatched = Result.call(
            "asset_warmup_wake_dispatch",
            function()
                return self.asset_warmup_service:wake(
                    reason or "unspecified"
                )
            end
        )
        local wake_result = dispatched.ok and dispatched.value or nil
        if not dispatched.ok or type(wake_result) ~= "table"
            or type(wake_result.ok) ~= "boolean"
        then
            local failure_reason = dispatched.ok
                and "asset warmup wake returned no Result"
                or (dispatched.message or dispatched.code)
            if type(self.asset_warmup) == "table" then
                self.asset_warmup.warmup_failed = true
                self.asset_warmup.failure_reason = tostring(failure_reason)
            end
            return Result.err(
                "asset_warmup_wake_exception",
                failure_reason,
                "asset_warmup_wake"
            )
        end
        return wake_result
    end

    function root:schedule_observation(delay_ms)
        if self.active ~= true or self.map_loading == true then
            return Result.err(
                self.map_loading == true
                    and "map_loading" or "runtime_inactive",
                "cannot schedule during an inactive or loading world",
                "schedule_observation"
            )
        end
        local token = self:make_actor_token(self:next_action_id())
        return self.actions:schedule_unique(
            self.observation_key,
            delay_ms,
            token,
            function()
                local map_serial = self.map_transition_serial
                self.party_observation_in_progress = true
                local observed = Result.call("party_observation_dispatch", function()
                    return self:observe_tick(token)
                end)
                self.party_observation_in_progress = false
                -- Preserve coalesced roster intent, but also recover when an
                -- ordinary polling scan throws without any roster event.
                -- Never wake a retired runtime or a different map.
                if not observed.ok
                    and self.active == true and self.map_loading ~= true
                    and token.runtime_generation == self.runtime_generation
                    and map_serial == self.map_transition_serial
                then
                    self.party_observation_exception_streak = math.min(
                        (self.party_observation_exception_streak or 0) + 1, 6)
                    if self.party_roster_dirty == true then
                        self:wake_party_roster_recovery(
                            "roster_after_observation_exception", 3)
                    else
                        -- Preserve the normal scan-rate floor; persistent
                        -- exceptions back off to the existing degraded rate.
                        -- No new loop, cached UObject, or old-map wake is kept.
                        local delay = math.min(
                            self.party_recovery_interval_ms
                                * 2 ^ (self.party_observation_exception_streak - 1),
                            self.party_watchdog_degraded_interval_ms)
                        self:schedule_observation(delay)
                    end
                elseif observed.ok then
                    self.party_observation_exception_streak = 0
                end
                return observed.ok and observed.value or observed
            end
        )
    end

    -- OnUpdateSlot is process-wide and can fire repeatedly without a party
    -- membership change. Keep its first useful wake prompt, but preserve an
    -- existing bounded scan and never run more than one roster-triggered scan
    -- per recovery interval. No UObject is unwrapped or inspected here.
    function root:wake_party_roster_recovery(reason, scan_budget)
        if self.active ~= true or self.map_loading == true then
            return Result.err(
                self.map_loading == true and "map_loading" or "runtime_inactive",
                "cannot wake roster recovery in an inactive or loading world",
                "party_roster_recovery_wake"
            )
        end
        self.party_roster_dirty = true
        self.party_roster_recovery_active = true
        if self.party_observation_in_progress == true then
            return Result.ok(false, "party_roster_wake_coalesced",
                "party_roster_recovery_wake")
        end
        local entries = type(self.actions) == "table" and self.actions.entries
        local pending = type(entries) == "table" and entries[self.observation_key]
        if type(pending) == "table" and type(pending.token) == "table"
            and pending.token.runtime_generation == self.runtime_generation
            and pending.token.actor_generation == self.actor_generation
            and pending.token.deployment_serial == self.deployment_serial
            and (tonumber(pending.delay_ms) or 0)
                <= self.party_recovery_interval_ms
        then
            return Result.ok(false, "party_roster_wake_coalesced",
                "party_roster_recovery_wake")
        end
        local delay_ms = self.party_scan_has_run == true
            and self.party_recovery_interval_ms or 0
        local now = party_recovery_clock(self)
        if self.party_last_scan_at ~= nil and now ~= nil then
            local elapsed_ms = math.max(0,
                (now - self.party_last_scan_at) * 1000)
            delay_ms = math.max(0, math.ceil(
                self.party_recovery_interval_ms - elapsed_ms))
        end
        return self:wake_party_recovery(reason, scan_budget, delay_ms)
    end

    function root:wake_party_recovery(reason, scan_budget, delay_ms)
        if self.active ~= true or self.map_loading == true then
            return Result.err(
                self.map_loading == true
                        and "map_loading" or "runtime_inactive",
                "cannot wake party recovery in an inactive or loading world",
                "party_recovery_wake"
            )
        end
        local budget = tonumber(scan_budget) or self.party_recovery_limit
        budget = math.max(1, math.min(self.party_recovery_limit,
            math.floor(budget)))
        self.party_recovery_attempts = self.party_recovery_limit - budget
        self.party_watchdog_halted = false
        self.party_watchdog_discovery_degraded = false
        if self.performance_metrics_enabled == true then
            self.party_watchdog_wake_count = self.party_watchdog_wake_count + 1
            self.party_watchdog_last_wake_reason = reason or "unspecified"
        end
        return self:schedule_observation(delay_ms or 0)
    end

    function root:clear_world_services(reason)
        local results = {}
        -- An ordinary helicopter clear can be the first owner of a native
        -- GetOff transaction.  Let it cross its later-tick confirmation fence
        -- before invalidating deployment identity, suspending lifecycle hooks,
        -- or clearing the shared action registry that drives that confirmation.
        -- Exact LoadMapPre retires state synchronously and must still visit
        -- every independent owner if one cleanup reports an error.
        local exact_map_retirement = self.map_loading == true
            and self.map_cleanup_complete ~= true
            and self.map_retirement_active == true
            and self.map_retirement_epoch == self.map_transition_serial
        local deployment_serial_advanced = false
        if exact_map_retirement then
            -- Preserve the existing LoadMapPre ordering: stale deployment
            -- callbacks are invalidated before services scalar-discard their
            -- old-world wrappers.  This capability is synchronous and cannot
            -- wait for another tick.
            self:advance_deployment_serial(
                false,
                reason or "world_clear"
            )
            deployment_serial_advanced = true
        end
        if self.helicopter_service then
            local helicopter_cleared = service_result(self.helicopter_service, "clear",
                reason or "world_clear"
            )
            if type(helicopter_cleared) ~= "table"
                or helicopter_cleared.ok ~= true
            then
                local pending = Result.err(
                    "runtime_helicopter_clear_pending",
                    "helicopter teardown retained its active confirmation owner",
                    "runtime_world_clear",
                    {
                        helicopter_code = type(helicopter_cleared) == "table"
                            and helicopter_cleared.code or "invalid_result",
                    }
                )
                if not exact_map_retirement then
                    return pending
                end
                -- The old world cannot deliver another GetOff confirmation.
                -- Keep the error, but retire all independent timers and cached
                -- references before leaving this synchronous LoadMapPre epoch.
            end
            results[#results + 1] = helicopter_cleared
        end

        -- Only a completed helicopter retirement authorizes invalidating every
        -- remaining deployment-scoped callback.
        if not deployment_serial_advanced then
            self:advance_deployment_serial(
                false,
                reason or "world_clear"
            )
        end
        if self.lifecycle_dispatcher then
            results[#results + 1] = service_result(self.lifecycle_dispatcher, "suspend",
                reason or "world_clear"
            )
        end
        if self.voice_director_service then
            results[#results + 1] = service_result(self.voice_director_service, "clear",
                reason or "world_clear"
            )
        end
        if self.dodge_counter_service then
            results[#results + 1] = service_result(self.dodge_counter_service, "clear",
                reason or "world_clear",
                { discard_uobjects = true }
            )
        end
        if self.partner_icon_service then
            results[#results + 1] = service_result(self.partner_icon_service, "clear",
                reason or "world_clear"
            )
        end
        if self.asset_warmup_service then
            results[#results + 1] = service_result(self.asset_warmup_service, "clear",
                reason or "world_clear"
            )
        end
        results[#results + 1] = service_result(self.actions, "clear", reason or "world_clear")
        if self.native_target_observer then
            results[#results + 1] =
                service_result(self.native_target_observer, "clear", reason or "world_clear")
        end
        if self.missile_salvo_service then
            results[#results + 1] =
                service_result(self.missile_salvo_service, "clear",
                    reason or "world_clear",
                    { discard_uobjects = true }
                )
        end
        results[#results + 1] = service_result(self.combat_observer, "clear",
            reason or "world_clear"
        )
        results[#results + 1] = service_result(self.observer, "clear",
            reason or "world_clear"
        )
        self.observation_context = nil
        self.party_context_initialized = false
        self.party_context_signature = nil
        self.target_probe_active = false
        self.target_probe_backoff_index = 1
        if self.party_watchdog_profile ==
            Runtime.PARTY_WATCHDOG_PROFILES.IDLE_AFTER_INITIAL_RECOVERY
        then
            self.party_recovery_attempts = 0
        end
        self.party_watchdog_halted = false
        self.party_watchdog_discovery_degraded = false
        self.party_last_scan_at = nil
        self.party_scan_has_run = false
        self.party_observation_in_progress = false
        self.party_roster_dirty = false
        self.party_roster_recovery_active = false
        self.party_lifecycle_hook_ready = false
        self.party_watchdog_degraded = false
        self:advance_actor_generation()
        self.observer.state = "WAITING_FOR_WORLD"
        self.zoe.state = "WAITING_FOR_WORLD"
        for index, result in ipairs(results) do
            if result.ok ~= true then
                self.logger:result("ERROR", "runtime_world_service_clear_failed",
                    result, { cleanup_index = index, reason = reason or "world_clear" })
            end
        end
        return Result.combine("runtime_world_clear", results)
    end

    function root:with_map_retirement(callback)
        if type(callback) ~= "function" then
            return Result.err(
                "map_retirement_callback_missing",
                "the LoadMapPre retirement callback is missing",
                "runtime_map_retirement"
            )
        end
        if self.map_loading ~= true or self.map_cleanup_complete == true then
            return Result.err(
                "map_retirement_boundary_invalid",
                "old-world retirement is only valid before LoadMapPre cleanup",
                "runtime_map_retirement"
            )
        end
        if self.map_retirement_active == true then
            return Result.err(
                "map_retirement_reentrant",
                "old-world retirement is already active",
                "runtime_map_retirement"
            )
        end

        self.map_retirement_active = true
        self.map_retirement_epoch = self.map_transition_serial
        local dispatched, result = pcall(callback)
        -- Close the scalar-only discard capability on every Result and Lua
        -- exception path before map-post or any rollback can run.
        self.map_retirement_active = false
        self.map_retirement_epoch = nil
        if not dispatched then
            return Result.err(
                "map_retirement_dispatch_failed",
                tostring(result),
                "runtime_map_retirement"
            )
        end
        if type(result) ~= "table" then
            return Result.err(
                "map_retirement_result_invalid",
                "old-world cleanup returned no Result",
                "runtime_map_retirement"
            )
        end
        return result
    end

    function root:resume_world_services(reason)
        local started = self:start_services()
        if not started.ok then
            self.logger:result(
                "ERROR",
                "runtime_world_resume_start_failed",
                started,
                { reason = reason or "unspecified" }
            )
            return started
        end
        local results = { started }
        local warmup = self:wake_asset_warmup(reason or "world_resume")
        if warmup.ok then
            results[#results + 1] = warmup
        else
            -- Asset warmup is a safety accelerator, not a runtime or
            -- helicopter boot prerequisite.  Its service publishes a failed
            -- state so dependent combat features can fail open safely.
            self.logger:result(
                "WARN",
                "asset_warmup_wake_failed",
                warmup,
                { reason = reason or "unspecified" }
            )
        end
        if self.capabilities.mandatory_ready == true then
            local scheduled = self:wake_party_recovery(
                reason or "world_resume",
                self.party_recovery_limit
            )
            results[#results + 1] = scheduled
            if not scheduled.ok then
                results[#results + 1] = self:clear_world_services(
                    "resume_schedule_failed"
                )
            end
        end
        local combined = Result.combine("runtime_world_resume", results)
        self.logger:result(
            combined.ok and "INFO" or "ERROR",
            "runtime_world_resumed",
            combined,
            { reason = reason or "unspecified" }
        )
        return combined
    end

    function root:reset(reason)
        if self.active ~= true then
            return Result.err("runtime_inactive", "cannot reset", "runtime_reset")
        end
        local cleared = self:clear_world_services(reason or "reset")
        local resumed = cleared.ok
            and self:resume_world_services(reason or "reset")
            or Result.err(
                "runtime_reset_clear_failed",
                "world services were not restarted",
                "runtime_reset"
            )
        local combined = Result.combine("runtime_reset", {
            cleared,
            resumed,
        })
        self.logger:result(
            combined.ok and "INFO" or "ERROR",
            "runtime_reset",
            combined,
            { reason = reason or "unspecified" }
        )
        return combined
    end

    -- UE4SS's load-map pre-hook fires while old-world UObjects are still
    -- valid. Clear every timer and cached UObject at that boundary; waiting
    -- for the 5 s watchdog after the player is destroyed can make even
    -- UObject:IsValid dereference freed memory in native code.
    function root:on_load_map_pre()
        if self.active ~= true
            or (self.map_loading == true and self.map_post_received ~= true)
        then
            return Result.ok(false, "map_pre_noop", "runtime_map_pre")
        end
        self.map_loading = true
        self.map_resume_blocked = false
        self.map_cleanup_complete = false
        self.map_post_received = false
        self.map_resume_retry_count = 0
        self.map_transition_serial = self.map_transition_serial + 1
        self.map_pre_events = self.map_pre_events + 1
        local cleared = self:with_map_retirement(function()
            return self:clear_world_services("load_map_pre")
        end)
        self.map_cleanup_complete = cleared.ok == true
        if not cleared.ok then
            self.map_resume_blocked = true
        end
        self.logger:result(
            cleared.ok and "INFO" or "ERROR",
            "runtime_map_pre",
            cleared,
            {
                action_count = registry_count(self.actions),
                map_pre_events = self.map_pre_events,
            }
        )
        return cleared
    end

    function root:schedule_map_resume_retry()
        if self.active ~= true or self.map_loading ~= true
            or self.map_cleanup_complete ~= true
            or self.map_post_received ~= true
        then
            return Result.ok(false, "map_resume_retry_unsafe", "runtime_map_post")
        end
        if self.map_resume_retry_count >= MAP_RESUME_RETRY_LIMIT then
            return Result.err("map_resume_retry_exhausted",
                "world resume still fails after bounded retries", "runtime_map_post")
        end
        if type(self.actions) ~= "table"
            or type(self.actions.schedule_unique) ~= "function"
        then
            return Result.err("map_resume_retry_unavailable",
                "no action registry is available", "runtime_map_post")
        end
        self.map_resume_retry_count = self.map_resume_retry_count + 1
        local map_serial = self.map_transition_serial
        local token = self:make_runtime_token(self:next_action_id())
        -- Runtime-scoped scalar work is allowed while normal world discovery
        -- is gated. Never retry old-world cleanup or reopen its capability.
        -- Lua exponentiation produces a float; UE4SS requires lua_isinteger.
        local retry_delay_ms = math.floor(250 * 2 ^ (self.map_resume_retry_count - 1))
        return self.actions:schedule_unique(MAP_RESUME_RETRY_KEY,
            retry_delay_ms, token, function()
                if self.map_transition_serial ~= map_serial
                    or self.map_post_received ~= true
                then
                    return Result.ok(false, "map_resume_retry_stale", "runtime_map_post")
                end
                return self:on_load_map_post()
            end)
    end

    function root:on_load_map_post()
        if self.active ~= true then
            return Result.ok(false, "map_post_inactive", "runtime_map_post")
        end
        if self.map_loading ~= true then
            return Result.ok(false, "map_post_without_pre", "runtime_map_post")
        end
        self.map_post_received = true
        if self.map_cleanup_complete ~= true then
            self.map_resume_blocked = true
            local blocked = Result.err(
                "map_pre_cleanup_failed",
                "world services remain suspended after failed cleanup",
                "runtime_map_post",
                { map_transition_serial = self.map_transition_serial }
            )
            self.logger:result("ERROR", "runtime_map_post", blocked)
            return blocked
        end
        -- A title-map post event does not authorize data registration. Keep
        -- gameplay retired and give a late player a bounded game-thread retry.
        -- A later map event opens a fresh retry window after title idling.
        if self.partner_data and self.partner_world_ready then
            local checked, ready = pcall(self.partner_world_ready)
            if not checked or ready ~= true then
                if self.map_resume_retry_count < MAP_RESUME_RETRY_LIMIT then
                    self:schedule_map_resume_retry()
                end
                return Result.ok(false, "waiting_for_player_world", "runtime_map_post")
            end
        end
        self.map_loading = false
        self.map_post_events = self.map_post_events + 1
        local resumed = service_result(self, "resume_world_services", "load_map_post")
        if not resumed.ok then
            self.map_loading = true
            self.map_resume_blocked = true
            local retry = self:schedule_map_resume_retry()
            self.logger:result(retry.ok and "WARN" or "ERROR",
                "runtime_map_resume_retry", retry,
                { attempt = self.map_resume_retry_count,
                    map_transition_serial = self.map_transition_serial })
        else
            self.map_cleanup_complete = false
            self.map_resume_blocked = false
            self.map_resume_retry_count = 0
        end
        self.logger:result(
            resumed.ok and "INFO" or "ERROR",
            "runtime_map_post",
            resumed,
            {
                map_post_events = self.map_post_events,
            }
        )
        return resumed
    end

    function root:install_map_lifecycle_hooks(api, scope)
        if self.map_hooks_registered == true then
            return Result.ok(
                false,
                "map_hooks_already_registered",
                "runtime_map_hooks"
            )
        end
        if type(api) ~= "table"
            or type(api.RegisterLoadMapPreHook) ~= "function"
            or type(api.RegisterLoadMapPostHook) ~= "function"
        then
            return Result.err(
                "map_hook_api_unavailable",
                "RegisterLoadMapPreHook/PostHook are required",
                "runtime_map_hooks"
            )
        end
        local bridge_scope = scope or _G
        local bridge = rawget(bridge_scope, Runtime.MAP_BRIDGE_NAME)
        if type(bridge) ~= "table" then
            bridge = {
                pre_installed = false,
                post_installed = false,
                callback_failures = 0,
            }
            rawset(bridge_scope, Runtime.MAP_BRIDGE_NAME, bridge)
        end
        local pre = Result.ok(false, "map_pre_bridge_reused", "runtime_map_hooks")
        if bridge.pre_installed ~= true then
            pre = Result.call("register_load_map_pre", function()
                local handle = api.RegisterLoadMapPreHook(function()
                    local current = bridge.root
                    if type(current) ~= "table" or current.active ~= true then
                        return nil
                    end
                    local ok, failure = pcall(function()
                        current:on_load_map_pre()
                    end)
                    if not ok then
                        bridge.callback_failures =
                            (bridge.callback_failures or 0) + 1
                        current.logger:emit("ERROR", "runtime_map_pre_callback_failed",
                            { error = tostring(failure) })
                    end
                    return nil
                end)
                bridge.pre_handle = handle
                bridge.pre_installed = true
                return handle
            end)
        end
        local post = Result.ok(false, "map_post_bridge_reused", "runtime_map_hooks")
        if bridge.post_installed ~= true then
            post = Result.call("register_load_map_post", function()
                local handle = api.RegisterLoadMapPostHook(function()
                    local current = bridge.root
                    if type(current) ~= "table" or current.active ~= true then
                        return nil
                    end
                    local ok, failure = pcall(function()
                        current:on_load_map_post()
                    end)
                    if not ok then
                        bridge.callback_failures =
                            (bridge.callback_failures or 0) + 1
                        current.logger:emit("ERROR", "runtime_map_post_callback_failed",
                            { error = tostring(failure) })
                    end
                    return nil
                end)
                bridge.post_handle = handle
                bridge.post_installed = true
                return handle
            end)
        end
        local combined = Result.combine("runtime_map_hooks", { pre, post })
        self.map_hooks_registered = combined.ok == true
        if combined.ok then
            bridge.root = self
            self.map_bridge = bridge
        elseif bridge.root == self then
            bridge.root = nil
        end
        return combined
    end

    function root:status()
        local deployment_active = nil
        if self.zoe ~= nil then
            deployment_active = self.zoe.deployment_active
        end
        return {
            abi_version = self.abi_version,
            action_count = registry_count(self.actions),
            actor_generation = self.actor_generation,
            deployment_serial = self.deployment_serial,
            active = self.active,
            map_hooks_registered = self.map_hooks_registered == true,
            map_cleanup_complete = self.map_cleanup_complete == true,
            map_loading = self.map_loading == true,
            map_resume_blocked = self.map_resume_blocked == true,
            map_post_events = self.map_post_events or 0,
            map_pre_events = self.map_pre_events or 0,
            map_transition_serial = self.map_transition_serial or 0,
            lifecycle_dispatcher_registered =
                self.lifecycle_dispatcher ~= nil
                    and self.lifecycle_dispatcher:is_registered() or false,
            lifecycle_deployment_hook_registered =
                self.lifecycle_dispatcher ~= nil
                    and self.lifecycle_dispatcher.registered == true or false,
            lifecycle_events = self.lifecycle
                and self.lifecycle.events or 0,
            lifecycle_foreign_events = self.lifecycle
                and self.lifecycle.foreign_events or 0,
            lifecycle_listener_failures = self.lifecycle
                and self.lifecycle.listener_failures or 0,
            lifecycle_object_unwraps = self.lifecycle
                and self.lifecycle.object_unwraps or 0,
            lifecycle_ownership_transitions = self.lifecycle
                and self.lifecycle.ownership_transitions or 0,
            lifecycle_roster_events = self.lifecycle
                and self.lifecycle.roster_events or 0,
            lifecycle_roster_hook_registered =
                self.lifecycle_dispatcher ~= nil
                    and self.lifecycle_dispatcher.roster_registered == true
                    or false,
            lifecycle_scan_events = self.lifecycle
                and self.lifecycle.scan_events or 0,
            lifecycle_zoe_identity_checks = self.lifecycle
                and self.lifecycle.zoe_identity_checks or 0,
            aim_control_enabled = self.features.aim_control_enabled,
            aiming_enabled = self.features.aiming_enabled,
            automatic_revive_enabled = self.features.automatic_revive_enabled,
            combat_control_enabled = self.features.combat_control_enabled,
            combat_observation_enabled = self.features.combat_observation_enabled,
            combat_state = self.combat and self.combat.state or "UNAVAILABLE",
            gameplay_mutation_count = self.combat
                and self.combat.gameplay_mutation_count or 0,
            party_recovery_attempts = self.party_recovery_attempts or 0,
            party_scan_count = self.party_scan_count or 0,
            party_watchdog_halt_count = self.party_watchdog_halt_count or 0,
            party_watchdog_halted = self.party_watchdog_halted == true,
            party_watchdog_discovery_degraded =
                self.party_watchdog_discovery_degraded == true,
            party_watchdog_degraded = self.party_watchdog_degraded == true,
            party_watchdog_last_wake_reason =
                self.party_watchdog_last_wake_reason,
            party_watchdog_profile = self.party_watchdog_profile,
            party_watchdog_wake_count = self.party_watchdog_wake_count or 0,
            party_lifecycle_hook_ready =
                self.party_lifecycle_hook_ready == true,
            party_context_dispatch_count =
                self.party_context_dispatch_count or 0,
            target_probe_active = self.target_probe_active == true,
            target_probe_backoff_index = self.target_probe_backoff_index or 1,
            target_probe_count = self.target_probe_count or 0,
            target_probe_halt_count = self.target_probe_halt_count or 0,
            target_probe_wake_count = self.target_probe_wake_count or 0,
            asset_warmup_active = self.asset_warmup
                and self.asset_warmup.active == true,
            asset_warmup_core_ready = self.asset_warmup
                and self.asset_warmup.core_ready == true,
            asset_warmup_discovery_dormant = self.asset_warmup
                and self.asset_warmup.discovery_dormant == true,
            asset_warmup_discovery_dormant_count = self.asset_warmup
                and self.asset_warmup.discovery_dormant_count or 0,
            asset_warmup_failure_reason = self.asset_warmup
                and self.asset_warmup.failure_reason or nil,
            asset_warmup_helper_class_loads = self.asset_warmup
                and self.asset_warmup.helper_class_loads or 0,
            asset_warmup_loaded_assets = self.asset_warmup
                and self.asset_warmup.loaded_assets or 0,
            asset_warmup_poll_count = self.asset_warmup
                and self.asset_warmup.poll_count or 0,
            asset_warmup_core_poll_count = self.asset_warmup
                and self.asset_warmup.core_poll_count or 0,
            asset_warmup_voice_poll_count = self.asset_warmup
                and self.asset_warmup.voice_poll_count or 0,
            asset_warmup_poll_elapsed_ms = self.asset_warmup
                and self.asset_warmup.poll_elapsed_ms or 0,
            asset_warmup_expected_loaded_assets = self.asset_warmup
                and self.asset_warmup.expected_loaded_assets or 0,
            asset_warmup_spawn_count = self.asset_warmup
                and self.asset_warmup.spawn_count or 0,
            asset_warmup_start_attempt_count = self.asset_warmup
                and self.asset_warmup.start_attempt_count or 0,
            asset_warmup_start_retry_count = self.asset_warmup
                and self.asset_warmup.start_retry_count or 0,
            asset_warmup_start_retry_delay_ms = self.asset_warmup
                and self.asset_warmup.start_retry_delay_ms or 0,
            asset_warmup_pre_world_retry_count = self.asset_warmup
                and self.asset_warmup.pre_world_retry_count or 0,
            asset_warmup_playable_world_confirmed = self.asset_warmup
                and self.asset_warmup.playable_world_confirmed == true,
            asset_warmup_playable_world_retry_count = self.asset_warmup
                and self.asset_warmup.playable_world_retry_count or 0,
            asset_warmup_synchronous_core_loads = self.asset_warmup
                and self.asset_warmup.synchronous_core_loads or 0,
            asset_warmup_voice_ready = self.asset_warmup
                and self.asset_warmup.voice_ready == true,
            asset_warmup_warmup_failed = self.asset_warmup
                and self.asset_warmup.warmup_failed == true,
            transition_tick_count = self.transition_tick_count or 0,
            voice_tick_count = self.voice_tick_count or 0,
            voice_ambient_tick_count = self.voice_ambient_tick_count or 0,
            voice_deadline_tick_count = self.voice_deadline_tick_count or 0,
            voice_event_tick_count = self.voice_event_tick_count or 0,
            voice_wake_count = self.voice_wake_count or 0,
            voice_last_wake_reason = self.voice_last_wake_reason,
            gameplay_enabled = self.features.gameplay_enabled,
            gameplay_scope = self.features.gameplay_scope,
            firing_enabled = self.features.firing_enabled,
            dodge_counter_enabled = self.features.dodge_counter_enabled,
            dodge_counter_action_id = self.dodge_counter
                and self.dodge_counter.action_id or "none",
            dodge_counter_damage_ignored = self.dodge_counter
                and self.dodge_counter.damage_ignored or 0,
            dodge_counter_damage_callbacks = self.dodge_counter
                and self.dodge_counter.damage_callbacks or 0,
            dodge_counter_defender_mismatches = self.dodge_counter
                and self.dodge_counter.defender_mismatches or 0,
            dodge_counter_grenade_failures = self.dodge_counter
                and self.dodge_counter.grenade_failures or 0,
            dodge_counter_grenade_begin_plays = self.dodge_counter
                and self.dodge_counter.grenade_begin_plays or 0,
            dodge_counter_grenade_fuses_observed = self.dodge_counter
                and self.dodge_counter.grenade_fuses_observed or 0,
            dodge_counter_grenade_detonations = self.dodge_counter
                and self.dodge_counter.grenade_detonations or 0,
            dodge_counter_grenade_damage_verified = self.dodge_counter
                and self.dodge_counter.grenade_damage_verified or 0,
            dodge_counter_grenade_direction_verified = self.dodge_counter
                and self.dodge_counter.grenade_direction_verified or 0,
            dodge_counter_grenade_lifecycle_verified = self.dodge_counter
                and self.dodge_counter.grenade_lifecycle_verified or 0,
            dodge_counter_grenade_visual_identity_verified =
                self.dodge_counter
                and self.dodge_counter.grenade_visual_identity_verified or 0,
            dodge_counter_grenade_visibility_verified = self.dodge_counter
                and self.dodge_counter.grenade_visibility_verified or 0,
            dodge_counter_grenades_scheduled = self.dodge_counter
                and self.dodge_counter.grenades_scheduled or 0,
            dodge_counter_grenades_spawned = self.dodge_counter
                and self.dodge_counter.grenades_spawned or 0,
            dodge_counter_grenade_monitor_registrations = self.dodge_counter
                and self.dodge_counter.grenade_monitor_registrations or 0,
            dodge_counter_grenade_diagnostics_enabled = self.dodge_counter
                and self.dodge_counter.grenade_diagnostics_enabled == true,
            dodge_counter_grenade_impact_schedules = self.dodge_counter
                and self.dodge_counter.grenade_impact_schedules or 0,
            dodge_counter_grenade_core_block_skips = self.dodge_counter
                and self.dodge_counter.grenade_core_block_skips or 0,
            dodge_counter_core_asset_blocked = self.dodge_counter
                and self.dodge_counter.core_asset_blocked == true,
            dodge_counter_core_asset_failures = self.dodge_counter
                and self.dodge_counter.core_asset_failures or 0,
            dodge_counter_last_terminal = self.dodge_counter
                and self.dodge_counter.last_terminal or "UNAVAILABLE",
            dodge_counter_owner_count = self.dodge_counter
                and self.dodge_counter.owner_count or 0,
            dodge_counter_rolls_started = self.dodge_counter
                and self.dodge_counter.rolls_started or 0,
            dodge_counter_nullified_without_roll = self.dodge_counter
                and self.dodge_counter.nullified_without_roll or 0,
            dodge_counter_rolls_skipped_cooldown = self.dodge_counter
                and self.dodge_counter.rolls_skipped_cooldown or 0,
            dodge_counter_state = self.dodge_counter
                and self.dodge_counter.state or "UNAVAILABLE",
            applicability_callbacks = self.dodge_counter
                and self.dodge_counter.applicability_callbacks or 0,
            applicability_original_false = self.dodge_counter
                and self.dodge_counter.applicability_original_false or 0,
            applicability_original_true = self.dodge_counter
                and self.dodge_counter.applicability_original_true or 0,
            applicability_exact_zoe = self.dodge_counter
                and self.dodge_counter.applicability_exact_zoe or 0,
            applicability_overrides = self.dodge_counter
                and self.dodge_counter.applicability_overrides or 0,
            applicability_pass_through = self.dodge_counter
                and self.dodge_counter.applicability_pass_through or 0,
            applicability_duplicate_checks = self.dodge_counter
                and self.dodge_counter.applicability_duplicate_checks or 0,
            applicability_active_roll_rejections = self.dodge_counter
                and self.dodge_counter.applicability_active_roll_rejections or 0,
            applicability_identity_failures = self.dodge_counter
                and self.dodge_counter.applicability_identity_failures or 0,
            applicability_source_failures = self.dodge_counter
                and self.dodge_counter.applicability_source_failures or 0,
            applicability_unwrap_failures = self.dodge_counter
                and self.dodge_counter.applicability_unwrap_failures or 0,
            applicability_boundary_proven = self.dodge_counter
                and self.dodge_counter.applicability_boundary_proven == true,
            applicability_boundary_proof_events = self.dodge_counter
                and self.dodge_counter.applicability_boundary_proof_events or 0,
            native_bridge_callbacks = self.dodge_counter
                and self.dodge_counter.native_bridge_callbacks or 0,
            native_bridge_route_callbacks = self.dodge_counter
                and self.dodge_counter.native_bridge_route_callbacks or 0,
            native_bridge_route_foreign = self.dodge_counter
                and self.dodge_counter.native_bridge_route_foreign or 0,
            native_bridge_route_zoe = self.dodge_counter
                and self.dodge_counter.native_bridge_route_zoe or 0,
            native_bridge_route_mounted_zoe = self.dodge_counter
                and self.dodge_counter.native_bridge_route_mounted_zoe or 0,
            native_bridge_full_lua_decisions = self.dodge_counter
                and self.dodge_counter.native_bridge_full_lua_decisions or 0,
            native_bridge_direct_callbacks = self.dodge_counter
                and self.dodge_counter.native_bridge_direct_callbacks or 0,
            native_bridge_filtered_callbacks = self.dodge_counter
                and self.dodge_counter.native_bridge_filtered_callbacks or 0,
            native_bridge_exact_zoe = self.dodge_counter
                and self.dodge_counter.native_bridge_exact_zoe or 0,
            native_bridge_rejections = self.dodge_counter
                and self.dodge_counter.native_bridge_rejections or 0,
            native_bridge_pass_through = self.dodge_counter
                and self.dodge_counter.native_bridge_pass_through or 0,
            native_bridge_duplicate_checks = self.dodge_counter
                and self.dodge_counter.native_bridge_duplicate_checks or 0,
            native_bridge_active_roll_rejections = self.dodge_counter
                and self.dodge_counter.native_bridge_active_roll_rejections or 0,
            native_bridge_identity_failures = self.dodge_counter
                and self.dodge_counter.native_bridge_identity_failures or 0,
            native_bridge_source_failures = self.dodge_counter
                and self.dodge_counter.native_bridge_source_failures or 0,
            native_bridge_errors = self.dodge_counter
                and self.dodge_counter.native_bridge_errors or 0,
            native_bridge_boundary_proven = self.dodge_counter
                and self.dodge_counter.native_bridge_boundary_proven == true,
            native_bridge_boundary_proof_events = self.dodge_counter
                and self.dodge_counter.native_bridge_boundary_proof_events or 0,
            native_bridge_ready = self.dodge_counter
                and self.dodge_counter.native_bridge_ready == true,
            native_bridge_ready_events = self.dodge_counter
                and self.dodge_counter.native_bridge_ready_events or 0,
            damage_popup_hook_active = self.dodge_counter
                and self.dodge_counter.damage_popup_hook_active == true,
            damage_popup_candidates = self.dodge_counter
                and self.dodge_counter.damage_popup_candidates or 0,
            damage_popup_detected = self.dodge_counter
                and self.dodge_counter.damage_popup_detected or 0,
            damage_popup_suppressed = self.dodge_counter
                and self.dodge_counter.damage_popup_suppressed or 0,
            damage_popup_tokens_consumed = self.dodge_counter
                and self.dodge_counter.damage_popup_tokens_consumed or 0,
            damage_popup_tokens_expired = self.dodge_counter
                and self.dodge_counter.damage_popup_tokens_expired or 0,
            applicability_fallback_active = self.dodge_counter
                and self.dodge_counter.applicability_fallback_active == true,
            applicability_fallback_activations = self.dodge_counter
                and self.dodge_counter.applicability_fallback_activations or 0,
            damage_process_probe_callbacks = self.dodge_counter
                and self.dodge_counter.damage_process_probe_callbacks or 0,
            damage_process_probe_after_callbacks = self.dodge_counter
                and self.dodge_counter.damage_process_probe_after_callbacks or 0,
            damage_process_probe_exact_zoe = self.dodge_counter
                and self.dodge_counter.damage_process_probe_exact_zoe or 0,
            damage_process_probe_hp_decreases = self.dodge_counter
                and self.dodge_counter.damage_process_probe_hp_decreases or 0,
            damage_process_probe_positive = self.dodge_counter
                and self.dodge_counter.damage_process_probe_positive or 0,
            damage_process_probe_timing_failures = self.dodge_counter
                and self.dodge_counter.damage_process_probe_timing_failures or 0,
            damage_process_probe_timing_pairs = self.dodge_counter
                and self.dodge_counter.damage_process_probe_timing_pairs or 0,
            damage_process_probe_identity_failures = self.dodge_counter
                and self.dodge_counter.damage_process_probe_identity_failures or 0,
            damage_process_probe_unwrap_failures = self.dodge_counter
                and self.dodge_counter.damage_process_probe_unwrap_failures or 0,
            damage_boundary_proven = self.dodge_counter
                and self.dodge_counter.damage_boundary_proven == true,
            damage_boundary_proof_events = self.dodge_counter
                and self.dodge_counter.damage_boundary_proof_events or 0,
            helicopter_enabled = self.features.helicopter_enabled,
            helicopter_state = self.helicopter
                and self.helicopter.state or "UNAVAILABLE",
            helicopter_partner_skill_ready = self.helicopter
                and self.helicopter.partner_skill_ready == true,
            helicopter_summon_attempts = self.helicopter
                and self.helicopter.summon_attempts or 0,
            helicopter_summon_successes = self.helicopter
                and self.helicopter.summon_successes or 0,
            helicopter_mount_count = self.helicopter
                and self.helicopter.mount_count or 0,
            helicopter_dismount_count = self.helicopter
                and self.helicopter.dismount_count or 0,
            helicopter_condensation_level = self.helicopter
                and self.helicopter.condensation_level or 0,
            helicopter_mounted_flight_speed = self.helicopter
                and self.helicopter.mounted_flight_speed or 0,
            helicopter_mounted_sprint_speed = self.helicopter
                and self.helicopter.mounted_sprint_speed or 0,
            helicopter_propeller_starts = self.helicopter
                and self.helicopter.propeller_starts or 0,
            helicopter_propeller_stops = self.helicopter
                and self.helicopter.propeller_stops or 0,
            helicopter_propeller_failures = self.helicopter
                and self.helicopter.propeller_failures or 0,
            helicopter_rocket_trials = self.helicopter
                and self.helicopter.rocket_trials or 0,
            helicopter_rocket_shots_queued = self.helicopter
                and self.helicopter.rocket_shots_queued or 0,
            helicopter_rocket_pending_shots = self.helicopter
                and self.helicopter.rocket_pending_shots or 0,
            helicopter_rocket_queue_drops = self.helicopter
                and self.helicopter.rocket_queue_drops or 0,
            helicopter_rockets_fired = self.helicopter
                and self.helicopter.rockets_fired or 0,
            helicopter_rocket_failures = self.helicopter
                and self.helicopter.rocket_failures or 0,
            helicopter_boarding_voice_requests = self.helicopter
                and self.helicopter.boarding_voice_requests or 0,
            helicopter_boarding_voice_deferred = self.helicopter
                and self.helicopter.boarding_voice_deferred_missing_asset or 0,
            helicopter_relay_hits = self.helicopter
                and self.helicopter.relay_hits or 0,
            helicopter_relay_damage = self.helicopter
                and self.helicopter.relay_damage or 0,
            helicopter_clearance_rejections = self.helicopter
                and self.helicopter.clearance_rejections or 0,
            helicopter_blocked_rejections = self.helicopter
                and self.helicopter.blocked_rejections or 0,
            helicopter_boarding_weapon_waits = self.helicopter
                and self.helicopter.boarding_weapon_waits or 0,
            helicopter_boarding_weapon_handoffs = self.helicopter
                and self.helicopter.boarding_weapon_handoffs or 0,
            helicopter_damage_reaction_hook_installed =
                self.helicopter_service
                and self.helicopter_service.mounted_damage_reaction_hook_installed
                    == true,
            helicopter_damage_reaction_hook_events = self.helicopter
                and self.helicopter.mounted_damage_reaction_hook_events or 0,
            helicopter_damage_reaction_hook_suppressions = self.helicopter
                and self.helicopter.mounted_damage_reaction_hook_suppressions
                    or 0,
            helicopter_damage_reaction_hook_failures = self.helicopter
                and self.helicopter.mounted_damage_reaction_hook_failures or 0,
            helicopter_tick_driver = self.helicopter
                and self.helicopter.tick_driver or "UNAVAILABLE",
            helicopter_tick_driver_fallbacks = self.helicopter
                and self.helicopter.tick_driver_fallbacks or 0,
            helicopter_tick_count = self.helicopter
                and self.helicopter.tick_count or 0,
            helicopter_tick_halt_count = self.helicopter
                and self.helicopter.tick_halt_count or 0,
            helicopter_tick_loop_registrations = self.helicopter
                and self.helicopter.tick_loop_registrations or 0,
            helicopter_tick_wake_count = self.helicopter
                and self.helicopter.tick_wake_count or 0,
            helicopter_component_class_cache_hits = self.helicopter
                and self.helicopter.component_class_cache_hits or 0,
            helicopter_component_class_cache_misses = self.helicopter
                and self.helicopter.component_class_cache_misses or 0,
            helicopter_ai_action_tick_isolated = self.helicopter
                and self.helicopter.ai_action_component_tick_isolated == true,
            helicopter_ai_action_tick_suspensions = self.helicopter
                and self.helicopter.ai_action_component_tick_suspensions or 0,
            helicopter_ai_action_tick_restores = self.helicopter
                and self.helicopter.ai_action_component_tick_restores or 0,
            helicopter_ai_action_tick_failures = self.helicopter
                and self.helicopter.ai_action_component_tick_failures or 0,
            retired_callback_count = self.actions
                and type(self.actions.retired_count) == "function"
                and self.actions:retired_count() or 0,
            retired_callback_prune_entries = self.actions
                and self.actions.retired_prune_entries or 0,
            retired_callback_prune_runs = self.actions
                and self.actions.retired_prune_runs or 0,
            retired_callback_prune_skips = self.actions
                and self.actions.retired_prune_skips or 0,
            retired_cap_evictions = self.actions
                and self.actions.retired_cap_evictions or 0,
            retired_callback_cap_evictions = self.actions
                and self.actions.retired_cap_evictions or 0,
            async_callback_noops = self.actions
                and self.actions.callback_noops or 0,
            async_actor_callback_releases = self.actions
                and self.actions.actor_callback_releases or 0,
            async_deployment_callback_releases = self.actions
                and self.actions.deployment_callback_releases or 0,
            stale_deployment_callback_noops = self.actions
                and self.actions.stale_deployment_callback_noops or 0,
            hook_count = self.hooks and self.hooks:count("hook") or 0,
            mounting_enabled = self.features.mounting_enabled,
            movement_control_enabled = self.features.movement_control_enabled,
            native_ai_suppression_enabled =
                self.features.native_ai_suppression_enabled,
            observer_action_count = registry_count(self.actions),
            registration_count = registry_count(self.hooks),
            reload_control_enabled = self.features.reload_control_enabled,
            runtime_generation = self.runtime_generation,
            runtime_mode = self.features.runtime_mode,
            selected_target_address = self.combat
                and self.combat.selected_target_address or "none",
            selected_target_presence_epoch = self.combat
                and self.combat.selected_target_presence_epoch or "none",
            selected_target_route = self.combat
                and self.combat.selected_target_route or "none",
            selected_target_source = self.combat
                and self.combat.selected_target_source or "none",
            target_action_id = self.combat
                and self.combat.target_action_id or "none",
            target_actor_generation = self.combat
                and self.combat.target_actor_generation or "none",
            target_deployment_serial = self.combat
                and self.combat.target_deployment_serial or "none",
            target_epoch = self.combat and self.combat.target_epoch or 0,
            native_target_events_merged = self.combat
                and self.combat.native_target_events_merged or 0,
            native_target_events_validated = self.combat
                and self.combat.native_target_events_validated or 0,
            target_verdict = self.combat
                and self.combat.target_verdict or "UNKNOWN",
            target_runtime_generation = self.combat
                and self.combat.target_runtime_generation or "none",
            verdict_reason = self.combat
                and self.combat.verdict_reason or "NOT_OBSERVED",
            weapon_control_enabled = self.features.weapon_control_enabled,
            weapon_fire_enabled = self.features.weapon_fire_enabled,
            missile_salvo_enabled = self.features.missile_salvo_enabled,
            missile_salvo_action_id = self.missile_salvo
                and self.missile_salvo.action_id or "none",
            missile_salvo_state = self.missile_salvo
                and self.missile_salvo.state or "UNAVAILABLE",
            missile_salvo_serial = self.missile_salvo
                and self.missile_salvo.salvo_serial or 0,
            missile_salvo_shots_fired_total = self.missile_salvo
                and self.missile_salvo.shots_fired_total or 0,
            missile_salvo_completed = self.missile_salvo
                and self.missile_salvo.salvos_completed or 0,
            missile_salvo_cancelled = self.missile_salvo
                and self.missile_salvo.salvos_cancelled or 0,
            missile_salvo_spawn_failures = self.missile_salvo
                and self.missile_salvo.spawn_failures or 0,
            missile_salvo_dodge_defers = self.missile_salvo
                and self.missile_salvo.dodge_defers or 0,
            missile_salvo_last_terminal = self.missile_salvo
                and self.missile_salvo.last_terminal or "NONE",
            missile_salvo_last_failure_reason = self.missile_salvo
                and self.missile_salvo.last_failure_reason or "none",
            missile_salvo_cooldown_seconds = self.missile_salvo
                and self.missile_salvo.missile_cooldown_remaining_seconds
                or 0,
            missile_salvo_cooldown_wake_count = self.missile_salvo
                and self.missile_salvo.missile_cooldown_wake_count or 0,
            shot_observer_enabled = self.features.shot_observer_enabled,
            shot_observer_count = self.shot_observer
                and self.shot_observer.shot_observer_count or 0,
            shot_observer_dispatches = self.shot_observer
                and self.shot_observer.shot_observer_dispatches or 0,
            shot_observer_hook_entries = self.shot_observer
                and self.shot_observer.shot_hook_entries or 0,
            voice_asset_failures = self.voice
                and self.voice.asset_failures or 0,
            voice_asset_not_ready_skips = self.voice
                and self.voice.asset_not_ready_skips or 0,
            voice_enabled = self.features.voice_enabled,
            voice_framework_external_active =
                self:is_external_voice_active(),
            voice_ambient_ticks = self.voice
                and self.voice.ambient_ticks or 0,
            voice_deadline_ticks = self.voice
                and self.voice.deadline_ticks or 0,
            voice_direct_events = self.voice
                and self.voice.direct_events or 0,
            voice_event_only = self.features.voice_event_only == true,
            voice_event_count = self.voice and self.voice.event_count or 0,
            voice_event_ticks = self.voice
                and self.voice.event_ticks or 0,
            voice_failures = self.voice and self.voice.failures or 0,
            voice_gameplay_hook_events = self.voice
                and self.voice.gameplay_hook_events or 0,
            voice_gameplay_hook_state = self.voice
                and self.voice.gameplay_hook_state or "UNAVAILABLE",
            voice_idle_offers = self.voice and self.voice.idle_offers or 0,
            voice_last_event = self.voice
                and self.voice.last_event or "none",
            voice_last_line = self.voice and self.voice.last_line or "none",
            voice_lifecycle_events = self.voice
                and self.voice.lifecycle_events or 0,
            voice_plays = self.voice and self.voice.plays or 0,
            voice_queue_size = self.voice and self.voice.queue_size or 0,
            voice_region_hook_events = self.voice
                and self.voice.region_hook_events or 0,
            voice_region_hook_state = self.voice
                and self.voice.region_hook_state or "UNAVAILABLE",
            voice_region_interruptions = self.voice
                and self.voice.region_interruptions or 0,
            voice_region_plays = self.voice and self.voice.region_plays or 0,
            voice_state = self.voice and self.voice.state or "UNAVAILABLE",
            voice_zone_entries = self.voice and self.voice.zone_entries or 0,
            zoe_deployment_active = deployment_active,
            zoe_deployment_baseline_committed = self.zoe
                and self.zoe.deployment_baseline_committed == true,
            zoe_deployment_baseline_reset_reason = self.zoe
                and self.zoe.deployment_baseline_reset_reason or nil,
            zoe_deployment_route = self.zoe
                and self.zoe.deployment_route or nil,
            zoe_handle_count = self.zoe and self.zoe.handle_count or 0,
            zoe_context_authorized = self.zoe
                and self.zoe.context_authorized == true,
            zoe_context_quarantined = self.zoe
                and self.zoe.context_quarantined == true,
            zoe_context_quarantine_count = self.zoe
                and self.zoe.context_quarantine_count or 0,
            zoe_context_quarantine_reason = self.zoe
                and self.zoe.context_quarantine_reason or nil,
            zoe_probe_inconclusive_count = self.zoe
                and self.zoe.probe_inconclusive_count or 0,
            zoe_probe_inconclusive_streak = self.zoe
                and self.zoe.probe_inconclusive_streak or 0,
            zoe_probe_last_inconclusive_reason = self.zoe
                and self.zoe.probe_last_inconclusive_reason or nil,
            zoe_probe_recoveries = self.zoe
                and self.zoe.probe_recoveries or 0,
            zoe_probe_retry_pending = self.zoe
                and self.zoe.probe_retry_pending == true,
            zoe_state = self.zoe and self.zoe.state or "UNAVAILABLE",
        }
    end

    function root:teardown(reason)
        if self.teardown_complete == true then
            return Result.ok(false, "already_torn_down", "runtime_teardown")
        end

        local results = {}
        if self.helicopter_service then
            local helicopter_cleared = self.helicopter_service:clear(
                reason or "teardown"
            )
            if type(helicopter_cleared) ~= "table"
                or helicopter_cleared.ok ~= true
            then
                -- A reload attempt is allowed to fail and be retried.  Keep the
                -- old root, stable tick, hooks, actions, and generations fully
                -- current until native GetOff is confirmed; Runtime.acquire
                -- will refuse to publish a replacement root for this result.
                return Result.err(
                    "runtime_helicopter_clear_pending",
                    "helicopter teardown retained its active confirmation owner",
                    "runtime_teardown",
                    {
                        helicopter_code = type(helicopter_cleared) == "table"
                            and helicopter_cleared.code or "invalid_result",
                    }
                )
            end
            results[#results + 1] = helicopter_cleared
        end
        self.active = false
        if self.voice_director_service then
            results[#results + 1] = self.voice_director_service:clear(
                reason or "teardown"
            )
        end
        if self.dodge_counter_service then
            results[#results + 1] = self.dodge_counter_service:clear(
                reason or "teardown",
                { discard_uobjects = true }
            )
        end
        if self.partner_icon_service then
            results[#results + 1] = service_result(self.partner_icon_service, "clear",
                reason or "teardown"
            )
        end
        if self.asset_warmup_service then
            results[#results + 1] = self.asset_warmup_service:clear(
                reason or "teardown"
            )
        end
        if self.actions then
            results[#results + 1] = self.actions:clear(reason or "teardown")
        end
        if self.missile_salvo_service then
            results[#results + 1] =
                self.missile_salvo_service:clear(
                    reason or "teardown",
                    { discard_uobjects = true }
                )
        end
        if self.shot_observer_service then
            results[#results + 1] = self.shot_observer_service:clear(
                reason or "teardown"
            )
        end
        if self.native_target_observer then
            results[#results + 1] = self.native_target_observer:clear(
                reason or "teardown"
            )
        end
        if self.combat_observer then
            results[#results + 1] = self.combat_observer:clear(
                reason or "teardown"
            )
        end
        if self.observer then
            results[#results + 1] = self.observer:clear(reason or "teardown")
        end
        if self.hooks then
            results[#results + 1] = self.hooks:clear(reason or "teardown")
        end
        self:advance_actor_generation()
        local combined = Result.combine("runtime_teardown", results)
        self.teardown_complete = combined.ok == true
        if type(self.map_bridge) == "table"
            and self.map_bridge.root == self
        then
            self.map_bridge.root = nil
        end
        self.map_hooks_registered = false
        self.logger:result(
            combined.ok and "INFO" or "ERROR",
            "runtime_torn_down",
            combined,
            {
                action_count = registry_count(self.actions),
                reason = reason or "unspecified",
                registration_count = registry_count(self.hooks),
            }
        )
        return combined
    end

    return root
end

local function copy_pending_salvo_move_release(pending)
    if type(pending) ~= "table" or rawget(pending, "move_owned") ~= true then
        return nil
    end
    local actor_address = rawget(pending, "actor_address")
    local movement_address = rawget(pending, "movement_address")
    if type(actor_address) ~= "string"
        or type(movement_address) ~= "string"
    then
        return nil
    end
    local reason = rawget(pending, "reason")
    return {
        actor_address = actor_address,
        movement_address = movement_address,
        move_owned = true,
        reason = type(reason) == "string" and reason or nil,
    }
end

function Runtime.acquire(environment, logger)
    local target = environment or _G
    local existing = target[Runtime.ROOT_NAME]
    local generation = 1
    local previous_result = Result.ok(false, "no_previous_runtime", "previous_teardown")
    local salvo_move_handoff = type(existing) == "table"
        and existing.abi_version == Runtime.ABI_VERSION
        and existing.map_loading ~= true
        and existing.map_retirement_active ~= true
    local previous_map_transition_serial = type(existing) == "table"
        and existing.map_transition_serial or nil

    if type(existing) == "table" then
        if type(existing.runtime_generation) == "number" then
            generation = existing.runtime_generation + 1
        end
        if type(existing.teardown) == "function" then
            previous_result = Result.call(
                "previous_teardown",
                function()
                    return existing:teardown("reload")
                end,
                function(value)
                    return type(value) == "table" and value.ok == true,
                        "previous teardown did not complete"
                end
            )
        else
            previous_result = Result.err(
                "incompatible_previous_root",
                "previous runtime has no teardown function",
                "previous_teardown"
            )
        end
    end

    if not previous_result.ok then
        return nil, previous_result
    end

    local root = new_root(generation, logger)
    if type(existing) == "table" then
        -- Teardown may create this scalar obligation while discarding cached
        -- UObjects. Transfer it only after successful same-world reload; the
        -- new salvo owner must reacquire and match both current addresses.
        if salvo_move_handoff and existing.map_loading ~= true
            and existing.map_retirement_active ~= true
            and existing.map_transition_serial == previous_map_transition_serial
        then
            root.pending_salvo_move_release = copy_pending_salvo_move_release(
                rawget(existing, "pending_salvo_move_release")
            )
        end
        existing.pending_salvo_move_release = nil
    end
    target[Runtime.ROOT_NAME] = root
    return root, previous_result
end

return Runtime
