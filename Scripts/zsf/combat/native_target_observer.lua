local Result = require("zsf.result")

local NativeTargetObserver = {}
NativeTargetObserver.__index = NativeTargetObserver

local ZOE_CHARACTER_ID = "GrassBoss"
local LIFECYCLE_BOUNDARY = {
    key = "zsf_zoe_active_changed_boundary",
    path = "/Script/Pal.PalOtomoHolderComponentBase:OnChangeOtomoActive",
    route = "PalOtomoHolderComponentBase.OnChangeOtomoActive",
}

NativeTargetObserver.BOUNDARIES = {
    {
        key = "p2_zoe_otomo_battle_target_boundary",
        path = "/Game/Pal/Blueprint/Controller/AIAction/Otomo/"
            .. "BP_AIAction_OtomoDefault."
            .. "BP_AIAction_OtomoDefault_C:FindTrainerBattleEnemy",
        phase = "after",
        direct_reservation = true,
        route = "otomo_default.FindTrainerBattleEnemy",
        owner_methods = { "GetCharacter" },
    },
    {
        key = "p2_zoe_otomo_attack_command_boundary",
        path = "/Game/Pal/Blueprint/Controller/Monster/"
            .. "BP_MonsterAIController_Otomo."
            .. "BP_MonsterAIController_Otomo_C:AttackForEnemy",
        phase = "before",
        direct_reservation = true,
        route = "otomo_controller.AttackForEnemy",
        owner_methods = { "K2_GetPawn", "GetPawn" },
    },
    {
        key = "p2_zoe_npc_kill_target_boundary",
        path = "/Game/Pal/Blueprint/Controller/AIAction/NPCOtomo/"
            .. "BP_AIAction_NPCOtomoFollow."
            .. "BP_AIAction_NPCOtomoFollow_C:FindTrainerKillEnemy",
        phase = "after",
        direct_reservation = true,
        route = "npc_otomo.FindTrainerKillEnemy",
        owner_methods = { "GetCharacter" },
    },
}

-- Retained as aliases for older test helpers and diagnostics.
NativeTargetObserver.HOOK_KEY = NativeTargetObserver.BOUNDARIES[3].key
NativeTargetObserver.HOOK_PATH = NativeTargetObserver.BOUNDARIES[3].path
NativeTargetObserver.ROUTE = NativeTargetObserver.BOUNDARIES[3].route

local function stable_address(ue, object)
    local valid = ue:is_valid(object)
    if not valid.ok then
        return Result.err(
            "object_invalid",
            valid.message or valid.code,
            "native_target_stable_address"
        )
    end
    local first = ue:address(object)
    local second = ue:address(object)
    if not first.ok or not second.ok
        or tostring(first.value) ~= tostring(second.value)
    then
        return Result.err(
            "object_address_unstable",
            "object address changed or could not be read twice",
            "native_target_stable_address"
        )
    end
    return Result.ok(
        tostring(first.value),
        "object_address_stable",
        "native_target_stable_address"
    )
end

local function unwrap_object(ue, value)
    local unwrapped = ue:unwrap_once(value)
    if unwrapped.ok and unwrapped.value ~= value then
        local valid = ue:is_valid(unwrapped.value)
        if valid.ok then
            return Result.ok(
                unwrapped.value,
                "wrapped_uobject",
                "native_target_unwrap"
            )
        end
    end
    local direct = ue:is_valid(value)
    if direct.ok then
        return Result.ok(value, "direct_uobject", "native_target_unwrap")
    end
    return Result.err(
        "native_target_parameter_invalid",
        unwrapped.message or direct.message or direct.code,
        "native_target_unwrap"
    )
end

local function has_deployed_zoe(root, context)
    return type(context) == "table"
        and context.zoe_actor ~= nil
        and type(root.zoe) == "table"
        and root.zoe.state == "PARTY_ZOE_DEPLOYED"
        and root.zoe.deployment_baseline_committed == true
        and root.zoe.deployment_active == true
end

local function exact_boolean(value)
    return type(value) == "boolean", "expected an exact boolean"
end

local function non_nil(value)
    return value ~= nil, "expected a value"
end

local function unwrap_boolean(ue, value)
    if type(value) == "boolean" then
        return Result.ok(value, "direct_boolean", "native_lifecycle_boolean")
    end
    local unwrapped = ue:unwrap_once(value)
    if unwrapped.ok and type(unwrapped.value) == "boolean" then
        return Result.ok(
            unwrapped.value,
            "wrapped_boolean",
            "native_lifecycle_boolean"
        )
    end
    return Result.err(
        "native_lifecycle_boolean_invalid",
        unwrapped.message or "active flag is not boolean",
        "native_lifecycle_boolean"
    )
end

function NativeTargetObserver.new(
    root,
    ue,
    logger,
    hooks,
    combat_observer,
    weapon_director
)
    return setmetatable({
        root = root,
        ue = ue,
        logger = logger,
        hooks = hooks,
        combat_observer = combat_observer,
        weapon_director = weapon_director,
        active = false,
        registered = {},
        context = nil,
        context_actor_generation = nil,
        last_boundary_status = {},
    }, NativeTargetObserver)
end

function NativeTargetObserver:validate_context(context)
    if type(context) ~= "table" or context.zoe_actor == nil then
        return Result.err(
            "native_target_context_missing",
            "deployed Zoe context is unavailable",
            "native_target_validate_context"
        )
    end
    if self.context_actor_generation ~= self.root.actor_generation then
        return Result.err(
            "stale_actor_generation",
            "native target context actor generation differs",
            "native_target_validate_context"
        )
    end
    local address = stable_address(self.ue, context.zoe_actor)
    if not address.ok
        or address.value ~= tostring(self.root.zoe.actor_address)
    then
        return Result.err(
            "native_target_zoe_changed",
            address.message or "deployed Zoe address differs",
            "native_target_validate_context"
        )
    end
    return Result.ok(address.value, "native_target_context_current",
        "native_target_validate_context")
end

function NativeTargetObserver:ensure_boundary(boundary)
    if self.registered[boundary.key] == true then
        return Result.ok(false, "native_target_hook_current",
            "native_target_ensure_boundary")
    end

    local found = self.ue:static_find(boundary.path)
    if not found.ok then
        local signature = tostring(found.code)
        if self.last_boundary_status[boundary.key] ~= signature then
            self.last_boundary_status[boundary.key] = signature
            self.logger:emit("DEBUG", "native_target_boundary_waiting", {
                path = boundary.path,
                reason = found.code,
                route = boundary.route,
            })
        end
        return Result.ok(false, "native_target_boundary_waiting",
            "native_target_ensure_boundary")
    end

    local before = nil
    local after = nil
    local callback = function(owner_parameter, target_parameter)
        return self:on_native_target(
            owner_parameter,
            target_parameter,
            boundary
        )
    end
    if boundary.phase == "before" then
        before = callback
    else
        after = callback
    end
    local registered = self.hooks:register_hook(
        boundary.key,
        boundary.path,
        before,
        after
    )
    if not registered.ok then
        local message = tostring(registered.message or "")
        if registered.code == "dispatch_failed"
            and string.find(message, "UFunction::Func:%s*0x0") ~= nil
        then
            local signature = "ufunction_not_ready"
            if self.last_boundary_status[boundary.key] ~= signature then
                self.last_boundary_status[boundary.key] = signature
                self.logger:emit("WARN", "native_target_boundary_waiting", {
                    path = boundary.path,
                    reason = signature,
                    route = boundary.route,
                })
            end
            return Result.ok(
                false,
                "native_target_boundary_waiting",
                "native_target_ensure_boundary"
            )
        end
        return registered
    end
    self.registered[boundary.key] = true
    self.last_boundary_status[boundary.key] = "registered"
    self.logger:emit("INFO", "native_target_hook_registered", {
        path = boundary.path,
        phase = boundary.phase,
        route = boundary.route,
    })
    return Result.ok(true, "native_target_hook_registered",
        "native_target_ensure_boundary")
end

function NativeTargetObserver:ensure_hooks()
    if self.active ~= true then
        return Result.err(
            "native_target_observer_inactive",
            "observer is inactive",
            "native_target_ensure_hooks"
        )
    end
    local results = {}
    for _, boundary in ipairs(NativeTargetObserver.BOUNDARIES) do
        results[#results + 1] = self:ensure_boundary(boundary)
    end
    return Result.combine("native_target_ensure_hooks", results)
end

function NativeTargetObserver:all_target_hooks_registered()
    for _, boundary in ipairs(NativeTargetObserver.BOUNDARIES) do
        if self.registered[boundary.key] ~= true then
            return false
        end
    end
    return true
end

function NativeTargetObserver:schedule_director()
    -- Native events wake a short weapon-transition tick. There is no idle
    -- party scan to preserve or replace.
    return self.root:schedule_service_observation(0)
end

function NativeTargetObserver:is_zoe_actor(actor)
    local component = self.ue:method_object(
        actor,
        "GetCharacterParameterComponent"
    )
    if not component.ok then
        return component
    end
    local parameter = self.ue:method_object(
        component.value,
        "GetIndividualParameter"
    )
    if not parameter.ok then
        return parameter
    end
    local character_id = self.ue:method(
        parameter.value,
        "GetCharacterID",
        non_nil
    )
    if not character_id.ok then
        return character_id
    end
    local text = self.ue:text(character_id.value)
    if not text.ok then
        return text
    end
    return Result.ok(
        text.value == ZOE_CHARACTER_ID,
        text.value == ZOE_CHARACTER_ID
                and "native_lifecycle_actor_is_zoe"
            or "native_lifecycle_actor_is_not_zoe",
        "native_lifecycle_identity"
    )
end

function NativeTargetObserver:build_lifecycle_context(holder, actor)
    local trainer = self.ue:method_object(
        holder,
        "TryGetOwnerControlledCharacter"
    )
    if not trainer.ok then
        local cached = self.context or self.root.observation_context
        if type(cached) ~= "table" or cached.trainer == nil then
            return trainer
        end
        trainer = Result.ok(
            cached.trainer,
            "cached_trainer",
            "native_lifecycle_context"
        )
    end
    local controller = self.ue:method_object(
        trainer.value,
        "GetController"
    )
    return Result.ok({
        controller = controller.ok and controller.value or nil,
        holder = holder,
        trainer = trainer.value,
        zoe_actor = actor,
        zoe_candidates = {},
    }, "native_lifecycle_context_ready", "native_lifecycle_context")
end

function NativeTargetObserver:on_zoe_lifecycle(
    holder_parameter,
    actor_parameter,
    active_parameter
)
    if self.active ~= true or self.root.active ~= true then
        return nil
    end
    local holder = unwrap_object(self.ue, holder_parameter)
    local actor = unwrap_object(self.ue, actor_parameter)
    local active = unwrap_boolean(self.ue, active_parameter)
    if not holder.ok or not actor.ok or not active.ok then
        return nil
    end
    local zoe = self:is_zoe_actor(actor.value)
    if not zoe.ok or zoe.value ~= true then
        return nil
    end
    local context = self:build_lifecycle_context(holder.value, actor.value)
    if not context.ok then
        self.logger:result("WARN", "zoe_lifecycle_context_failed", context, {
            route = LIFECYCLE_BOUNDARY.route,
        })
        return nil
    end
    local accepted = self.root.observer:accept_lifecycle_context(
        context.value,
        active.value
    )
    if not accepted.ok then
        self.logger:result("WARN", "zoe_lifecycle_event_rejected", accepted, {
            route = LIFECYCLE_BOUNDARY.route,
        })
        return nil
    end
    self.context = context.value
    self.context_actor_generation = self.root.actor_generation
    if active.value == true then
        local hooks = self:ensure_hooks()
        if not hooks.ok then
            self.logger:result(
                "WARN",
                "native_target_hook_install_on_deploy_failed",
                hooks,
                { route = LIFECYCLE_BOUNDARY.route }
            )
        end
    end
    self.logger:emit("INFO", "zoe_lifecycle_event", {
        active = active.value,
        route = LIFECYCLE_BOUNDARY.route,
        zoe_address = self.root.zoe.actor_address,
    })
    local scheduled = self:schedule_director()
    if not scheduled.ok then
        self.logger:result(
            "WARN",
            "zoe_lifecycle_tick_schedule_failed",
            scheduled,
            { route = LIFECYCLE_BOUNDARY.route }
        )
    end
    if active.value == true
        and type(self.root.schedule_voice_observation) == "function"
    then
        local voice = self.root:schedule_voice_observation(0)
        if not voice.ok then
            self.logger:result(
                "WARN",
                "zoe_lifecycle_voice_schedule_failed",
                voice,
                { route = LIFECYCLE_BOUNDARY.route }
            )
        end
    end
    return nil
end

function NativeTargetObserver:ensure_lifecycle_hook()
    if self.registered[LIFECYCLE_BOUNDARY.key] == true then
        return Result.ok(
            false,
            "zoe_lifecycle_hook_current",
            "zoe_lifecycle_hook"
        )
    end
    local found = self.ue:static_find(LIFECYCLE_BOUNDARY.path)
    if not found.ok then
        self.logger:emit("WARN", "zoe_lifecycle_hook_unavailable", {
            path = LIFECYCLE_BOUNDARY.path,
            reason = found.code,
        })
        return Result.ok(
            false,
            "zoe_lifecycle_hook_unavailable",
            "zoe_lifecycle_hook"
        )
    end
    local registered = self.hooks:register_hook(
        LIFECYCLE_BOUNDARY.key,
        LIFECYCLE_BOUNDARY.path,
        nil,
        function(holder, actor, active)
            return self:on_zoe_lifecycle(holder, actor, active)
        end
    )
    if not registered.ok then
        return registered
    end
    self.registered[LIFECYCLE_BOUNDARY.key] = true
    self.logger:emit("INFO", "zoe_lifecycle_hook_registered", {
        path = LIFECYCLE_BOUNDARY.path,
        route = LIFECYCLE_BOUNDARY.route,
    })
    return Result.ok(
        true,
        "zoe_lifecycle_hook_registered",
        "zoe_lifecycle_hook"
    )
end

function NativeTargetObserver:is_lifecycle_hook_registered()
    return self.registered[LIFECYCLE_BOUNDARY.key] == true
end

function NativeTargetObserver:resolve_owner_actor(
    owner_parameter,
    boundary
)
    local owner = unwrap_object(self.ue, owner_parameter)
    if not owner.ok then
        return owner
    end
    local failures = {}
    for _, method_name in ipairs(boundary.owner_methods) do
        local actor = self.ue:method_object(owner.value, method_name)
        if actor.ok then
            return actor
        end
        failures[#failures + 1] = method_name .. ":"
            .. tostring(actor.code)
    end
    return Result.err(
        "native_target_owner_actor_unavailable",
        table.concat(failures, ","),
        "native_target_resolve_owner_actor"
    )
end

function NativeTargetObserver:validate_owner(
    owner_parameter,
    boundary,
    context_current
)
    local actor = self:resolve_owner_actor(owner_parameter, boundary)
    if not actor.ok then
        return actor
    end
    local actor_address = stable_address(self.ue, actor.value)
    if not actor_address.ok then
        return actor_address
    end
    if actor_address.value ~= context_current.value then
        return Result.err(
            "native_target_foreign_owner",
            "boundary is not owned by deployed Zoe",
            "native_target_validate_owner",
            {
                observed_character_address = actor_address.value,
                route = boundary.route,
                zoe_address = context_current.value,
            }
        )
    end
    return Result.ok(
        actor.value,
        "native_target_owner_is_zoe",
        "native_target_validate_owner"
    )
end

function NativeTargetObserver:on_native_target(
    owner_parameter,
    target_parameter,
    boundary
)
    if self.active ~= true or self.root.active ~= true then
        return nil
    end

    local context = self.context
    local context_current = self:validate_context(context)
    if not context_current.ok then
        self.logger:result("DEBUG", "native_target_callback_noop",
            context_current, { route = boundary.route })
        return nil
    end

    local actor = self:validate_owner(
        owner_parameter,
        boundary,
        context_current
    )
    if not actor.ok then
        self.logger:result(
            "DEBUG",
            "native_target_callback_noop",
            actor,
            { route = boundary.route }
        )
        return nil
    end

    -- A native target event can also be the first event seen after a hot
    -- reload. Confirm the owning actor directly and let that event establish
    -- the current deployment state without restarting a party scan.
    local deployed = self.ue:method(
        actor.value,
        "GetActiveActorFlag",
        exact_boolean
    )
    if not deployed.ok or deployed.value ~= true then
        self.logger:result(
            "DEBUG",
            "native_target_callback_noop",
            deployed,
            { route = boundary.route }
        )
        return nil
    end
    if self.root.zoe.state ~= "PARTY_ZOE_DEPLOYED"
        or self.root.zoe.deployment_active ~= true
    then
        local lifecycle = self.root.observer:accept_lifecycle_context(
            context,
            true
        )
        if not lifecycle.ok then
            self.logger:result(
                "DEBUG",
                "native_target_callback_noop",
                lifecycle,
                { route = boundary.route }
            )
            return nil
        end
        self.context_actor_generation = self.root.actor_generation
    end

    if type(self.root.halt_target_probe) == "function" then
        self.root:halt_target_probe("native_target_event")
    end

    local accepted = self.combat_observer:accept_native_target(
        target_parameter,
        boundary.route,
        context
    )
    if not accepted.ok then
        self.logger:result("WARN", "native_target_rejected", accepted, {
            route = boundary.route,
        })
        return nil
    end
    if type(accepted.value) ~= "table"
        or accepted.value.accepted ~= true
    then
        return nil
    end
    if accepted.value.changed == false then
        return nil
    end

    -- Every boundary supplies the target chosen by vanilla AI.  The two
    -- search functions are post-hooks, while AttackForEnemy is a pre-hook.
    -- Reserving only changes director ownership; all weapon mutation remains
    -- deferred to the immediate observer callback.  This lets the rocket
    -- transition win before ordinary assault-rifle fire without replacing
    -- vanilla target selection, aiming, or the native attack command body.
    if boundary.direct_reservation == true
        and self.weapon_director ~= nil
    then
        local reserved =
            self.weapon_director:reserve_automatic_missile(context)
        if not reserved.ok then
            self.logger:result(
                "ERROR",
                "native_target_missile_reservation_failed",
                reserved,
                { route = boundary.route }
            )
        elseif reserved.value ~= false then
            self.logger:emit("INFO", "native_target_missile_reservation", {
                phase = boundary.phase,
                route = boundary.route,
                target_address = accepted.value.target_address,
                weapon_director_state = self.root.weapon_director.state,
            })
        else
            self.logger:emit("DEBUG", "native_target_missile_reservation_skipped", {
                phase = boundary.phase,
                reason = reserved.code,
                route = boundary.route,
                target_address = accepted.value.target_address,
            })
        end
    end

    local scheduled = self:schedule_director()
    if not scheduled.ok then
        self.logger:result(
            "ERROR",
            "native_target_director_schedule_failed",
            scheduled,
            { route = boundary.route }
        )
    end
    return nil
end

function NativeTargetObserver:start()
    if self.active == true then
        return Result.ok(false, "already_started", "native_target_start")
    end
    self.active = true
    return Result.combine("native_target_start", {
        self:ensure_hooks(),
        self:ensure_lifecycle_hook(),
    })
end

function NativeTargetObserver:probe_current_action_target(context)
    local director = self.root.weapon_director
    local weapon_action = self.root.weapon_action
    local dodge = self.root.dodge_counter
    if not has_deployed_zoe(self.root, context)
        or type(director) ~= "table"
        or director.action_id ~= nil
        or director.owner_count ~= 0
        or (type(weapon_action) == "table"
            and weapon_action.owner_count ~= 0)
        or (type(dodge) == "table" and dodge.owner_count ~= 0)
    then
        return Result.ok(false, "current_action_probe_not_ready",
            "native_target_current_action_probe")
    end

    local clock = self.weapon_director:current_time()
    if not clock.ok then
        return clock
    end
    self.weapon_director:update_cooldowns(clock.value)
    if director.missile_cooldown_remaining_seconds > 0 then
        return Result.ok(false, "missile_cooldown_active",
            "native_target_current_action_probe")
    end
    if director.missile_retry_backoff_remaining_seconds > 0 then
        return Result.ok(false, "missile_retry_backoff_active",
            "native_target_current_action_probe")
    end

    local current = self:validate_context(context)
    if not current.ok then
        return Result.ok(false, current.code,
            "native_target_current_action_probe")
    end
    local controller = self.ue:method_object(
        context.zoe_actor,
        "GetController"
    )
    if not controller.ok then
        return Result.ok(false, "zoe_controller_unavailable",
            "native_target_current_action_probe")
    end
    local action_component = self.ue:method_object(
        controller.value,
        "GetAIActionComponent"
    )
    if not action_component.ok then
        return Result.ok(false, "zoe_action_component_unavailable",
            "native_target_current_action_probe")
    end
    local action = self.ue:method_object(
        action_component.value,
        "GetCurrentAction_BP"
    )
    if not action.ok then
        return Result.ok(false, "zoe_current_action_unavailable",
            "native_target_current_action_probe")
    end
    local target = self.ue:member(action.value, "TargetActor", nil)
    if not target.ok or target.value == nil then
        return Result.ok(false, "zoe_current_action_target_empty",
            "native_target_current_action_probe")
    end

    local accepted = self.combat_observer:accept_native_target(
        target.value,
        "current_action.TargetActor",
        context
    )
    if not accepted.ok then
        if accepted.code == "native_target_unstable"
            or accepted.code == "native_target_identity_unavailable"
        then
            return Result.ok(false, accepted.code,
                "native_target_current_action_probe")
        end
        return accepted
    end
    if type(accepted.value) ~= "table"
        or accepted.value.accepted ~= true
    then
        return accepted
    end
    if accepted.value.changed == false then
        return Result.ok(
            false,
            "native_target_event_merged",
            "native_target_current_action_probe"
        )
    end
    local reserved = self.weapon_director:reserve_automatic_missile(context)
    if reserved.ok and reserved.value ~= false then
        self.logger:emit("INFO", "current_action_target_missile_reservation", {
            route = "current_action.TargetActor",
            target_address = accepted.value.target_address,
            weapon_director_state = director.state,
        })
    end
    return reserved
end

function NativeTargetObserver:observe(context)
    if self.active ~= true then
        return Result.err(
            "native_target_observer_inactive",
            "observer is inactive",
            "native_target_observe"
        )
    end
    if has_deployed_zoe(self.root, context) then
        self.context = context
        self.context_actor_generation = self.root.actor_generation
    else
        self.context = nil
        self.context_actor_generation = nil
    end
    local cached = Result.ok(
        self.context ~= nil,
        self.context ~= nil
                and "native_target_context_cached"
            or "native_target_context_waiting",
        "native_target_observe"
    )
    local results = { cached }
    if not self:all_target_hooks_registered() then
        results[#results + 1] = self:ensure_hooks()
    end
    results[#results + 1] = self:probe_current_action_target(context)
    return Result.combine("native_target_observe", results)
end

function NativeTargetObserver:clear(reason)
    local results = {}
    for _, boundary in ipairs(NativeTargetObserver.BOUNDARIES) do
        if self.registered[boundary.key] == true and self.hooks ~= nil then
            results[#results + 1] = self.hooks:unregister(
                boundary.key,
                reason or "clear"
            )
        end
    end
    if self.registered[LIFECYCLE_BOUNDARY.key] == true
        and self.hooks ~= nil
    then
        results[#results + 1] = self.hooks:unregister(
            LIFECYCLE_BOUNDARY.key,
            reason or "clear"
        )
    end
    self.active = false
    self.registered = {}
    self.context = nil
    self.context_actor_generation = nil
    self.last_boundary_status = {}
    return Result.combine("native_target_clear", results)
end

return NativeTargetObserver
