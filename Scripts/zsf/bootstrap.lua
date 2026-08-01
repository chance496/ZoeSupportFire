local Api = require("zsf.api")
local AsyncRegistry = require("zsf.async_registry")
local Capabilities = require("zsf.capabilities")
local Commands = require("zsf.commands")
local CombatObserver = require("zsf.combat.observer")
local TriggerAudit = require("zsf.combat.trigger_audit")
local WeaponPreparation = require("zsf.combat.weapon_preparation")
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
    local weapon_preparation_enabled = settings.weapon_preparation_enabled
    if weapon_preparation_enabled == nil then
        weapon_preparation_enabled = true
    end
    local trigger_audit_enabled = settings.trigger_audit_enabled
    if trigger_audit_enabled == nil then
        trigger_audit_enabled = weapon_preparation_enabled
    end
    if trigger_audit_enabled then
        weapon_preparation_enabled = true
    end
    local preparation_policy = trigger_audit_enabled
        and WeaponPreparation.POLICIES.ADOPT_EXISTING_ONLY
        or WeaponPreparation.POLICIES.ALLOW_PREPARATION_MUTATIONS

    root.features.aim_control_enabled = false
    root.features.aiming_enabled = false
    root.features.automatic_revive_enabled = false
    root.features.combat_control_enabled = false
    root.features.combat_observation_enabled = true
    root.features.gameplay_enabled = weapon_preparation_enabled
        and not trigger_audit_enabled
    root.features.gameplay_scope = trigger_audit_enabled
        and "OBSERVATION_ONLY"
        or (weapon_preparation_enabled
            and "WEAPON_PREPARATION_ONLY" or "OBSERVATION_ONLY")
    root.features.firing_enabled = false
    root.features.helicopter_enabled = false
    root.features.movement_control_enabled = false
    root.features.mounting_enabled = false
    root.features.reload_control_enabled = false
    root.features.runtime_mode = trigger_audit_enabled
        and "P1C0_TRIGGER_OWNERSHIP_AUDIT"
        or (weapon_preparation_enabled
            and "P1B_WEAPON_PREPARATION_ONLY"
            or "P1A_TARGET_OBSERVATION_ONLY")
    root.features.native_ai_suppression_enabled = false
    root.features.trigger_audit_enabled = trigger_audit_enabled
    root.features.weapon_control_enabled = false
    root.features.weapon_equip_enabled = weapon_preparation_enabled
        and not trigger_audit_enabled
    root.features.weapon_fire_enabled = false
    root.features.weapon_generation_enabled = weapon_preparation_enabled
        and not trigger_audit_enabled
    root.features.weapon_preparation_enabled = weapon_preparation_enabled
    root.features.weapon_preparation_policy = preparation_policy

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
    local weapon_preparation = WeaponPreparation.new(root, ue, logger, {
        policy = preparation_policy,
    })
    local trigger_audit = TriggerAudit.new(root, ue, hooks, logger)
    root:bind(
        actions,
        hooks,
        observer,
        combat_observer,
        weapon_preparation,
        trigger_audit
    )
    combat_observer:start()
    if weapon_preparation_enabled then
        weapon_preparation:start()
    end
    local trigger_start = Result.ok(
        false,
        "trigger_audit_disabled",
        "bootstrap"
    )
    if trigger_audit_enabled then
        trigger_start = trigger_audit:start()
        if not trigger_start.ok then
            logger:result("ERROR", "trigger_audit_start_failed", trigger_start)
        end
    end

    local schedule_observation
    schedule_observation = function(delay_ms)
        if root.active ~= true then
            return Result.err("runtime_inactive", "cannot schedule", "schedule_observation")
        end
        local action_id = root:next_action_id()
        local token = root:make_token(action_id)
        if weapon_preparation_enabled then
            weapon_preparation:decorate_callback_token(token)
        end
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
            local trigger_result = Result.ok(
                false,
                "trigger_audit_disabled",
                "observer_tick"
            )
            if trigger_audit_enabled then
                trigger_result = trigger_audit:observe(context)
                if not trigger_result.ok then
                    logger:result(
                        "ERROR",
                        "trigger_audit_tick_failed",
                        trigger_result
                    )
                end
            end
            local weapon_result = Result.ok(
                false,
                "weapon_preparation_disabled",
                "observer_tick"
            )
            if weapon_preparation_enabled then
                local weapon_token = weapon_preparation:validate_callback_token(
                    token
                )
                if weapon_token.ok then
                    weapon_result = weapon_preparation:observe(context)
                else
                    weapon_result = weapon_preparation:callback_noop(weapon_token)
                end
                if not weapon_result.ok
                    and root.weapon.state ~= "FAILED"
                then
                    logger:result(
                        "ERROR",
                        "weapon_preparation_tick_failed",
                        weapon_result
                    )
                end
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
                trigger_result,
                weapon_result,
            })
        end)
    end

    function root:reset(reason)
        if self.active ~= true then
            return Result.err("runtime_inactive", "cannot reset", "runtime_reset")
        end
        local clear_result = actions:clear("reset")
        local trigger_reset = trigger_audit:reset("reset")
        local weapon_clear = weapon_preparation:clear("reset")
        local combat_result = combat_observer:clear("reset")
        local observer_result = observer:clear("reset")
        self:advance_actor_generation()
        observer.state = "WAITING_FOR_WORLD"
        self.zoe.state = "WAITING_FOR_WORLD"
        local combat_start = combat_observer:start()
        local weapon_start = Result.ok(
            false,
            "weapon_preparation_disabled",
            "runtime_reset"
        )
        if weapon_preparation_enabled then
            weapon_start = weapon_preparation:start()
        end

        local schedule_result = Result.ok(false, "observer_disabled", "runtime_reset")
        if self.capabilities.mandatory_ready == true then
            schedule_result = schedule_observation(0)
        end
        local combined = Result.combine("runtime_reset", {
            clear_result,
            trigger_reset,
            weapon_clear,
            combat_result,
            observer_result,
            combat_start,
            weapon_start,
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
        aim_control_enabled = false,
        aiming_enabled = false,
        automatic_revive_enabled = false,
        combat_control_enabled = false,
        combat_observation_enabled = true,
        gameplay_enabled = root.features.gameplay_enabled,
        gameplay_scope = root.features.gameplay_scope,
        firing_enabled = false,
        helicopter_enabled = false,
        movement_control_enabled = false,
        mounting_enabled = false,
        p0_observation_only = false,
        p1a_observation_only = not weapon_preparation_enabled,
        p1b_weapon_preparation_only = weapon_preparation_enabled
            and not trigger_audit_enabled,
        p1c0_trigger_ownership_audit = trigger_audit_enabled,
        reload_control_enabled = false,
        runtime_mode = root.features.runtime_mode,
        native_ai_suppression_enabled = false,
        trigger_audit_enabled = trigger_audit_enabled,
        weapon_control_enabled = false,
        weapon_equip_enabled = root.features.weapon_equip_enabled,
        weapon_fire_enabled = false,
        weapon_generation_enabled = root.features.weapon_generation_enabled,
        weapon_preparation_enabled = weapon_preparation_enabled,
        weapon_preparation_policy = preparation_policy,
    })
    return Result.ok(root, "runtime_started", "bootstrap")
end

return Bootstrap
