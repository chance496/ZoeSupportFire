local Api = require("zsf.api")
local AsyncRegistry = require("zsf.async_registry")
local Capabilities = require("zsf.capabilities")
local Commands = require("zsf.commands")
local CombatObserver = require("zsf.combat.observer")
local Diagnostics = require("zsf.diagnostics")
local HookRegistry = require("zsf.hook_registry")
local Logger = require("zsf.logger")
local Result = require("zsf.result")
local Runtime = require("zsf.runtime")
local UE = require("zsf.ue")
local ZoeObserver = require("zsf.zoe_observer")

local Bootstrap = {}

local OBSERVATION_INTERVAL_MS = 1000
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
    local root, previous_result = Runtime.acquire(environment, logger)

    logger:set_context_provider(function()
        return {
            actor_generation = root.actor_generation,
            runtime_generation = root.runtime_generation,
        }
    end)
    if not previous_result.ok then
        logger:result("ERROR", "previous_runtime_teardown_failed", previous_result)
    end

    root.capabilities = Capabilities.probe(api, logger)
    local hooks = HookRegistry.new(root, api, logger)
    local actions = AsyncRegistry.new(root, api, logger)
    local ue = UE.new(api)
    local observer = ZoeObserver.new(root, ue, logger)
    local combat_observer = CombatObserver.new(root, ue, logger)
    root:bind(actions, hooks, observer, combat_observer)
    combat_observer:start()

    local schedule_observation
    schedule_observation = function(delay_ms)
        if root.active ~= true then
            return Result.err("runtime_inactive", "cannot schedule", "schedule_observation")
        end
        local action_id = root:next_action_id()
        local token = root:make_token(action_id)
        return actions:schedule(OBSERVATION_KEY, delay_ms, token, function()
            local combat_token = combat_observer:validate_callback_token(token)
            if not combat_token.ok then
                logger:result("DEBUG", "combat_callback_noop", combat_token, {
                    action_id = token.action_id,
                })
                return Result.ok(false, "stale_combat_token_noop", "observer_tick")
            end
            local scan_result = observer:scan()
            if not scan_result.ok then
                logger:result("ERROR", "zoe_observation_failed", scan_result)
            end
            local context = type(scan_result.value) == "table"
                and scan_result.value or nil
            local combat_result = combat_observer:observe(context, token)
            if not combat_result.ok then
                logger:result("ERROR", "combat_observer_tick_failed", combat_result)
            end
            if root.active == true then
                local next_result = schedule_observation(OBSERVATION_INTERVAL_MS)
                if not next_result.ok then
                    logger:result("ERROR", "observer_reschedule_failed", next_result)
                end
            end
            return Result.combine("observer_tick", {
                scan_result,
                combat_result,
            })
        end)
    end

    function root:reset(reason)
        if self.active ~= true then
            return Result.err("runtime_inactive", "cannot reset", "runtime_reset")
        end
        local clear_result = actions:clear("reset")
        local combat_result = combat_observer:clear("reset")
        local observer_result = observer:clear("reset")
        self:advance_actor_generation()
        observer.state = "WAITING_FOR_WORLD"
        self.zoe.state = "WAITING_FOR_WORLD"
        local combat_start = combat_observer:start()

        local schedule_result = Result.ok(false, "observer_disabled", "runtime_reset")
        if self.capabilities.mandatory_ready == true then
            schedule_result = schedule_observation(0)
        end
        local combined = Result.combine("runtime_reset", {
            clear_result,
            combat_result,
            observer_result,
            combat_start,
            schedule_result,
        })
        logger:result(
            combined.ok and "INFO" or "ERROR",
            "runtime_reset",
            combined,
            { reason = reason or "unspecified" }
        )
        return combined
    end

    local command_result = Commands.install(root, api, hooks, logger)
    if not command_result.ok then
        logger:result("ERROR", "diagnostic_command_install_failed", command_result)
    end

    local observer_result = Result.ok(false, "observer_disabled", "bootstrap")
    if root.capabilities.mandatory_ready == true then
        observer_result = schedule_observation(0)
    else
        logger:emit("ERROR", "zoe_observer_disabled", {
            reason = "mandatory_capability_missing",
        })
    end
    if not observer_result.ok then
        logger:result("ERROR", "initial_observer_schedule_failed", observer_result)
    end

    Diagnostics.log_status(root, logger, "startup")
    logger:emit("INFO", "runtime_started", {
        automatic_revive_enabled = false,
        combat_control_enabled = false,
        combat_observation_enabled = true,
        gameplay_enabled = false,
        helicopter_enabled = false,
        mounting_enabled = false,
        p0_observation_only = false,
        p1a_observation_only = true,
        weapon_control_enabled = false,
    })
    return Result.ok(root, "runtime_started", "bootstrap")
end

return Bootstrap
