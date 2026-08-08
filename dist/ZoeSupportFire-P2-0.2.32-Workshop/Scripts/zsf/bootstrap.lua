local Api = require("zsf.api")
local AsyncRegistry = require("zsf.async_registry")
local Capabilities = require("zsf.capabilities")
local Commands = require("zsf.commands")
local CombatObserver = require("zsf.combat.observer")
local Diagnostics = require("zsf.diagnostics")
local DodgeCounter = require("zsf.combat.dodge_counter")
local HookRegistry = require("zsf.hook_registry")
local Logger = require("zsf.logger")
local NativeTargetObserver = require("zsf.combat.native_target_observer")
local Result = require("zsf.result")
local Runtime = require("zsf.runtime")
local UE = require("zsf.ue")
local WeaponDirector = require("zsf.combat.weapon_director")
local WeaponAction = require("zsf.combat.weapon_action")
local WeaponPreparation = require("zsf.combat.weapon_preparation")
local ZoeObserver = require("zsf.zoe_observer")

local Bootstrap = {}
local OBSERVATION_INTERVAL_MS = 1000
local COMBAT_ACTION_INTERVAL_MS = 100
local TARGET_ACQUISITION_INTERVAL_MS = 100
local OBSERVATION_KEY = "zoe_party_observer"

local function default_sink(line)
    print(line)
end

function Bootstrap.start(options)
    local settings = options or {}
    local environment = settings.environment or _G
    local api = settings.api or Api.capture(environment)
    local logger = Logger.new(
        settings.sink or default_sink,
        settings.log_level or "INFO"
    )
    local root, previous = Runtime.acquire(environment, logger)
    if not previous.ok then
        logger:result("ERROR", "previous_runtime_teardown_failed", previous)
    end
    local configured = root:configure_features(
        settings,
        WeaponPreparation.POLICIES.ALLOW_PREPARATION_MUTATIONS
    )
    if not configured.ok then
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
    local combat = CombatObserver.new(root, ue, logger)
    local preparation = WeaponPreparation.new(root, ue, logger, {
        policy = root.features.weapon_preparation_policy,
    })
    local dodge_counter = DodgeCounter.new(
        root,
        ue,
        logger,
        hooks,
        actions,
        { random = settings.dodge_random }
    )
    local weapon_action = WeaponAction.new(
        root,
        ue,
        logger,
        hooks,
        actions
    )
    local director = WeaponDirector.new(
        root,
        ue,
        logger,
        preparation,
        weapon_action,
        settings.clock
    )
    dodge_counter:bind_combat_owners(
        director,
        weapon_action,
        preparation
    )
    local native_target = NativeTargetObserver.new(
        root,
        ue,
        logger,
        hooks,
        combat,
        director
    )
    root:bind({
        actions = actions,
        combat_action_interval_ms = COMBAT_ACTION_INTERVAL_MS,
        target_acquisition_interval_ms = TARGET_ACQUISITION_INTERVAL_MS,
        combat_observer = combat,
        dodge_counter = dodge_counter,
        hooks = hooks,
        native_target_observer = native_target,
        observation_interval_ms = OBSERVATION_INTERVAL_MS,
        observation_key = OBSERVATION_KEY,
        observer = observer,
        weapon_director = director,
        weapon_action = weapon_action,
        weapon_preparation = preparation,
    })

    local started = root:start_services()
    if not started.ok then
        return started
    end
    local commands = Commands.install(root, api, hooks, logger)
    if not commands.ok then
        logger:result("ERROR", "diagnostic_command_install_failed", commands)
    end
    local scheduled = Result.ok(false, "observer_disabled", "bootstrap")
    if root.capabilities.mandatory_ready == true then
        scheduled = root:schedule_observation(0)
    else
        logger:emit("ERROR", "zoe_observer_disabled", {
            reason = "mandatory_capability_missing",
        })
    end
    if not scheduled.ok then
        logger:result("ERROR", "initial_observer_schedule_failed", scheduled)
    end

    Diagnostics.log_status(root, logger, "startup")
    logger:emit("INFO", "runtime_started", {
        combat_control_enabled = root.features.combat_control_enabled,
        firing_enabled = root.features.firing_enabled,
        gameplay_scope = root.features.gameplay_scope,
        helicopter_enabled = false,
        movement_control_enabled = false,
        mounting_enabled = false,
        native_ai_suppression_enabled = false,
        reload_control_enabled = false,
        runtime_mode = root.features.runtime_mode,
        weapon_control_enabled = root.features.weapon_control_enabled,
        weapon_director_enabled = root.features.weapon_director_enabled,
        weapon_fire_enabled = root.features.weapon_fire_enabled,
        weapon_preparation_enabled =
            root.features.weapon_preparation_enabled,
        weapon_preparation_policy =
            root.features.weapon_preparation_policy,
    })
    return Result.ok(root, "runtime_started", "bootstrap")
end

return Bootstrap
