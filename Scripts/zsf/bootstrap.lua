local Api = require("zsf.api")
local AssetWarmup = require("zsf.asset_warmup")
local AsyncRegistry = require("zsf.async_registry")
local Capabilities = require("zsf.capabilities")
local CombatObserver = require("zsf.combat.observer")
local DodgeCounter = require("zsf.combat.dodge_counter")
local HookRegistry = require("zsf.hook_registry")
local HelicopterService = require("zsf.helicopter.service")
local Logger = require("zsf.logger")
local LifecycleDispatcher = require("zsf.lifecycle_dispatcher")
local NativeTargetObserver = require("zsf.combat.native_target_observer")
local Profiler = require("zsf.profiler")
local Result = require("zsf.result")
local Runtime = require("zsf.runtime")
local UE = require("zsf.ue")
local UserConfig = require("zsf.user_config")
local ChatCommands = require("zsf.chat_commands")
local ModOptionsBridge = require("zsf.mod_options_bridge")
local VoiceDirector = require("zsf.voice.director")
local MissileSalvo = require("zsf.combat.missile_salvo")
local ShotObserver = require("zsf.combat.shot_observer")
local ZoeObserver = require("zsf.zoe_observer")

local Bootstrap = {}
local COMBAT_ACTION_INTERVAL_MS = 100
local TARGET_PROBE_INTERVAL_MS = 5000
local PARTY_RECOVERY_INTERVAL_MS = 500
local PARTY_RECOVERY_LIMIT = 10
local VOICE_INTERVAL_MS = 1000
local OBSERVATION_KEY = "zoe_party_observer"

local function default_sink(line)
    print(line)
end

function Bootstrap.start(options)
    local settings = options or {}
    local environment = settings.environment or _G
    local api = settings.api or Api.capture(environment)
    local log_level = settings.log_level
    if log_level == nil then
        log_level = settings.diagnostics_enabled == false and "OFF" or "INFO"
    end
    local logger = Logger.new(
        settings.sink or default_sink,
        log_level
    )
    -- CP0 계측. 기본값은 off 이며 로그 레벨과 무관하게 동작한다.
    -- 측정을 마치면 performance_profiler_enabled 를 다시 false 로 되돌린다.
    Profiler.configure({
        enabled = settings.performance_profiler_enabled == true,
        gc_probe = settings.performance_profiler_gc_probe == true,
        report_seconds = settings.performance_profiler_report_seconds,
        sink = settings.sink or default_sink,
    })
    local root, previous = Runtime.acquire(environment, logger)
    if not previous.ok then
        logger:result("ERROR", "previous_runtime_teardown_failed", previous)
        return previous
    end
    local configured = root:configure_features(settings)
    if not configured.ok then
        root:teardown("feature_configuration_failed")
        return configured
    end
    logger:set_context_provider(function()
        return {
            actor_generation = root.actor_generation,
            runtime_generation = root.runtime_generation,
        }
    end)

    root.capabilities = Capabilities.probe(api, logger)
    local hooks = HookRegistry.new(root, api, logger)
    local actions = AsyncRegistry.new(root, api, logger)
    local ue = UE.new(api)
    local observer = ZoeObserver.new(root, ue, logger)
    local helicopter = HelicopterService.new(
        root,
        ue,
        logger,
        hooks,
        actions,
        {
            bridge_scope = environment,
            random = settings.helicopter_random,
        }
    )
    local asset_warmup = nil
    if settings.asset_warmup_enabled == true then
        asset_warmup = AssetWarmup.new(root, ue, logger, actions)
    end
    local combat = CombatObserver.new(root, ue, logger)
    local dodge_counter = DodgeCounter.new(
        root,
        ue,
        logger,
        hooks,
        actions,
        {
            combat = combat,
            clock = settings.clock,
            applicability_fallback_enabled =
                settings.dodge_applicability_fallback_enabled,
            grenade_diagnostics = settings.grenade_diagnostics,
            random = settings.dodge_random,
            safety = combat.safety,
        }
    )
    local shot_observer = ShotObserver.new(
        root,
        ue,
        logger,
        hooks,
        { bridge_scope = environment }
    )
    local missile_salvo = MissileSalvo.new(
        root,
        ue,
        logger,
        settings.clock,
        hooks
    )
    local native_target = NativeTargetObserver.new(
        root,
        ue,
        logger,
        hooks,
        combat,
        missile_salvo
    )
    local voice = VoiceDirector.new(root, ue, logger, {
        clock = settings.voice_clock or settings.clock,
        event_only = settings.voice_event_only == true,
        hooks = hooks,
        random = settings.voice_random,
    })
    local lifecycle = LifecycleDispatcher.new(
        root,
        ue,
        logger,
        hooks,
        observer
    )
    lifecycle:add_listener(
        "helicopter",
        function(event)
            return helicopter:on_zoe_lifecycle_changing(event)
        end,
        function(event)
            helicopter:on_zoe_lifecycle_changed(event)
            return helicopter:observe_partner_after_lifecycle(event)
        end
    )
    lifecycle:add_listener(
        "native_target",
        nil,
        function(event)
            return native_target:on_zoe_lifecycle_event(event)
        end
    )
    lifecycle:add_listener(
        "voice",
        nil,
        function(event)
            return voice:on_zoe_lifecycle_event(event)
        end
    )
    root:bind({
        actions = actions,
        asset_warmup = asset_warmup,
        combat_action_interval_ms = COMBAT_ACTION_INTERVAL_MS,
        target_probe_interval_ms = TARGET_PROBE_INTERVAL_MS,
        party_recovery_interval_ms = PARTY_RECOVERY_INTERVAL_MS,
        party_recovery_limit = PARTY_RECOVERY_LIMIT,
        voice_interval_ms = VOICE_INTERVAL_MS,
        combat_observer = combat,
        dodge_counter = dodge_counter,
        hooks = hooks,
        helicopter = helicopter,
        lifecycle_dispatcher = lifecycle,
        native_target_observer = native_target,
        observation_key = OBSERVATION_KEY,
        observer = observer,
        voice_director = voice,
        missile_salvo = missile_salvo,
        shot_observer = shot_observer,
    })

    local map_hooks = root:install_map_lifecycle_hooks(api, environment)
    if not map_hooks.ok then
        logger:result("ERROR", "map_lifecycle_hook_install_failed", map_hooks)
        root:teardown("map_lifecycle_hook_install_failed")
        return map_hooks
    end

    local started = root:start_services()
    if not started.ok then
        root:teardown("service_start_failed")
        return started
    end
    -- 사용자 설정(0.9.0): 파일 로드(부재 시 기본값 생성) -> 적용 ->
    -- 채팅 명령 설치. 어떤 실패도 부팅을 막지 않는다(fail-open).
    local user_config = UserConfig.new(root, api, logger, {
        io_open = settings.user_config_io_open,
        os_remove = settings.user_config_os_remove,
        os_rename = settings.user_config_os_rename,
        path = settings.user_config_path,
    })
    root.user_config = user_config
    local config_started = Result.call(
        "user_config_start",
        function()
            return user_config:start()
        end
    )
    if not config_started.ok then
        logger:result("WARN", "user_config_start_failed", config_started)
    end
    local chat_commands = ChatCommands.new(
        root,
        ue,
        logger,
        hooks,
        user_config
    )
    root.chat_commands = chat_commands
    local chat_started = Result.call(
        "chat_commands_start",
        function()
            return chat_commands:start()
        end
    )
    if not chat_started.ok then
        logger:result("WARN", "chat_commands_start_failed", chat_started)
    end
    -- Mod Options Framework 선택 연동(0.9.1): 설치돼 있으면 ESC 메뉴
    -- 설정 페이지, 없으면 위의 파일+채팅이 그대로 전부다(fail-open).
    local mod_options = ModOptionsBridge.new(root, logger, user_config, {
        client = settings.mod_options_client,
        clock = settings.clock,
    })
    root.mod_options_bridge = mod_options
    local mod_options_started = Result.call(
        "mod_options_start",
        function()
            return mod_options:start()
        end
    )
    if not mod_options_started.ok then
        logger:result("WARN", "mod_options_start_failed",
            mod_options_started)
    end
    if settings.diagnostics_enabled ~= false then
        local Commands = require("zsf.commands")
        local commands = Commands.install(root, api, hooks, logger)
        if not commands.ok then
            logger:result("ERROR", "diagnostic_command_install_failed", commands)
        end
    end
    local scheduled = Result.ok(false, "observer_disabled", "bootstrap")
    if root.capabilities.mandatory_ready == true then
        scheduled = root:wake_party_recovery(
            "lua_startup",
            PARTY_RECOVERY_LIMIT
        )
    else
        logger:emit("ERROR", "zoe_observer_disabled", {
            reason = "mandatory_capability_missing",
        })
    end
    if not scheduled.ok then
        logger:result("ERROR", "initial_observer_schedule_failed", scheduled)
        root:teardown("initial_observer_schedule_failed")
        return scheduled
    end

    if settings.diagnostics_enabled ~= false then
        local Diagnostics = require("zsf.diagnostics")
        Diagnostics.log_status(root, logger, "startup")
    end
    logger:emit("INFO", "runtime_started", {
        combat_control_enabled = root.features.combat_control_enabled,
        firing_enabled = root.features.firing_enabled,
        gameplay_scope = root.features.gameplay_scope,
        helicopter_enabled = root.features.helicopter_enabled,
        movement_control_enabled = root.features.movement_control_enabled,
        mounting_enabled = root.features.mounting_enabled,
        native_ai_suppression_enabled = false,
        reload_control_enabled = false,
        runtime_mode = root.features.runtime_mode,
        voice_enabled = root.features.voice_enabled,
        weapon_control_enabled = root.features.weapon_control_enabled,
        missile_salvo_enabled = root.features.missile_salvo_enabled,
        shot_observer_enabled = root.features.shot_observer_enabled,
        weapon_fire_enabled = root.features.weapon_fire_enabled,
        party_watchdog_profile = root.party_watchdog_profile,
    })
    return Result.ok(root, "runtime_started", "bootstrap")
end

return Bootstrap
