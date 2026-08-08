local Result = require("zsf.result")

local NativeTargetObserver = {}
NativeTargetObserver.__index = NativeTargetObserver

NativeTargetObserver.BOUNDARIES = {
    {
        key = "p2_zoe_otomo_battle_target_boundary",
        path = "/Game/Pal/Blueprint/Controller/AIAction/Otomo/"
            .. "BP_AIAction_OtomoDefault."
            .. "BP_AIAction_OtomoDefault_C:FindTrainerBattleEnemy",
        phase = "after",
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

function NativeTargetObserver:schedule_director()
    -- Replacing the regular observer timer is intentional: the older timer
    -- was created before this target epoch and must never run with stale
    -- target identity. The immediate full tick also preserves the one-owner
    -- ordering of scan -> safety -> weapon director.
    return self.root:schedule_observation(0)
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
    if self.root.zoe.state ~= "PARTY_ZOE_DEPLOYED"
        or self.root.zoe.deployment_baseline_committed ~= true
        or self.root.zoe.deployment_active ~= true
    then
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

    -- AttackForEnemy's post-hook is not emitted reliably by the live game.
    -- Reserve the action in the pre-hook, but defer every weapon mutation
    -- until the immediate observer callback runs after the native call body.
    -- This preserves the native attack command that must resume assault-rifle
    -- control after the missile volley.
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
                phase = "before",
                route = boundary.route,
                target_address = accepted.value.target_address,
                weapon_director_state = self.root.weapon_director.state,
            })
        else
            self.logger:emit("DEBUG", "native_target_missile_reservation_skipped", {
                phase = "before",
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
    return self:ensure_hooks()
end

function NativeTargetObserver:observe(context)
    if self.active ~= true then
        return Result.err(
            "native_target_observer_inactive",
            "observer is inactive",
            "native_target_observe"
        )
    end
    if type(context) == "table" and context.zoe_actor ~= nil then
        self.context = context
        self.context_actor_generation = self.root.actor_generation
    else
        self.context = nil
        self.context_actor_generation = nil
    end
    return self:ensure_hooks()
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
    self.active = false
    self.registered = {}
    self.context = nil
    self.context_actor_generation = nil
    self.last_boundary_status = {}
    return Result.combine("native_target_clear", results)
end

return NativeTargetObserver
