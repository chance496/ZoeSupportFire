local MockUE4SS = {}

local function object(fields)
    local value = fields or {}
    value.valid = true
    function value:IsValid()
        return self.valid == true
    end
    return value
end

local function typed_object(full_name, class_name, fields)
    local value = object(fields)
    local class = object()
    function class:GetFullName()
        return class_name
    end
    function value:GetFullName()
        return full_name
    end
    function value:GetClass()
        return class
    end
    return value
end

local function ufunction_proxy(callback)
    local proxy = object()
    function proxy:type()
        return "UFunction"
    end
    return setmetatable(proxy, {
        __call = function(_, ...)
            return callback(...)
        end,
    })
end

local function wrapped_parameter(value)
    local wrapper = object()
    function wrapper:get()
        return value
    end
    return wrapper
end

function MockUE4SS.new(options)
    local settings = options or {}
    local combat = settings.combat or {}
    local trigger_settings = settings.trigger_audit or {}
    local weapon_settings = settings.weapon or {}
    local state = {
        commands = {},
        delayed = {},
        hooks = {},
        hook_registration_counts = {},
        next_handle = 100,
        active_flag = settings.active_flag,
        active_flag_calls = 0,
        actor_available = settings.actor_available ~= false,
        world_ready = settings.world_ready ~= false,
        target_active = combat.target_active ~= false,
        target_dead = combat.target_dead == true,
        target_enemy = combat.target_enemy ~= false,
        target_friend = combat.target_friend == true,
        target_present = combat.target_present == true,
        route = combat.route,
        route_values = combat.route_values or {},
        route_values_enabled = combat.route_values ~= nil,
        weapon_change_requests = 0,
        weapon_equip_requests = 0,
        weapon_generation_requests = 0,
        shooter_firing = trigger_settings.shooter_firing == true,
        shooter_hold = trigger_settings.shooter_hold == true,
        shooter_request_pull = trigger_settings.shooter_request_pull == true,
        shooter_shooting_hold = trigger_settings.shooter_shooting_hold == true,
    }
    if state.active_flag == nil then
        state.active_flag = settings.deployed ~= false
    end

    local holder_class = object({ address = 7001 })
    function holder_class:GetAddress()
        return self.address
    end

    local shooter_class = object({ address = 7002 })
    function shooter_class:GetAddress()
        return self.address
    end

    local function make_weapon(address, weapon_type, identity_mode)
        local full_name = "BP_AssaultRifleBase_C /Mock/Weapon_"
            .. tostring(address)
        local class_name = "BlueprintGeneratedClass "
            .. "/Game/Pal/Blueprint/Weapon/BP_AssaultRifleBase."
            .. "BP_AssaultRifleBase_C"
        if weapon_type ~= 3 then
            full_name = "BP_Shotgun_NPC_C /Mock/Weapon_" .. tostring(address)
            class_name = "BlueprintGeneratedClass "
                .. "/Game/Pal/Blueprint/Weapon/NPCWeapon/BP_Shotgun_NPC."
                .. "BP_Shotgun_NPC_C"
        end
        local weapon = typed_object(full_name, class_name, { address = address })
        if identity_mode == "missing_full_name" then
            function weapon:GetFullName()
                return nil
            end
        elseif identity_mode == "missing_class_name" then
            local class_object = weapon:GetClass()
            function class_object:GetFullName()
                return nil
            end
        end
        function weapon:GetAddress()
            return self.address
        end
        if identity_mode ~= "missing" then
            weapon.WeaponType = identity_mode == "unknown"
                and "MockUnknownWeaponType" or weapon_type
        end
        return weapon
    end

    local initial_weapon = nil
    if weapon_settings.generator_weapon ~= nil then
        local initial_type = weapon_settings.generator_weapon_type or 3
        initial_weapon = make_weapon(
            weapon_settings.generator_weapon_address or 9301,
            initial_type,
            weapon_settings.generator_identity_mode
        )
    end
    state.generator_weapon = initial_weapon
    state.shooter_weapon = weapon_settings.shooter_weapon == "generator"
        and initial_weapon or nil

    local shooter = typed_object(
        "PalShooterComponent /Mock/ZoeShooter",
        "Class /Script/Pal.PalShooterComponent",
        { address = 9401 }
    )
    function shooter:GetAddress()
        return self.address
    end
    shooter.bIsShooting = state.shooter_firing
    shooter.bIsRequestPullTrigger = state.shooter_request_pull
    shooter.bIsHoldTrigger = state.shooter_hold
    shooter.bIsShootingHold = state.shooter_shooting_hold
    if weapon_settings.shooter_route ~= "missing" then
        function shooter:GetHasWeapon()
            if weapon_settings.shooter_route == "throws" then
                error("mock GetHasWeapon failure")
            end
            return state.shooter_weapon
        end
    end
    if weapon_settings.shooter_member_route == true then
        shooter.HasWeapon = state.shooter_weapon
    elseif weapon_settings.shooter_member_unavailable == true then
        shooter.HasWeapon = {}
    end
    function shooter:ChangeWeapon(weapon_value, skip_check)
        state.weapon_change_requests = state.weapon_change_requests + 1
        state.last_change_weapon = weapon_value
        state.last_change_skip_check = skip_check
        if weapon_settings.change_throws == true then
            error("mock ChangeWeapon failure")
        end
        if weapon_settings.change_updates_reference ~= false then
            state.shooter_weapon = weapon_value
            if weapon_settings.shooter_member_route == true then
                self.HasWeapon = weapon_value
            end
        end
    end

    local generator = typed_object(
        "PalNPCWeaponGenerator /Mock/ZoeWeaponGenerator",
        "Class /Script/Pal.PalNPCWeaponGenerator",
        { address = 9501 }
    )
    function generator:GetAddress()
        return self.address
    end
    generator.WeaponActorBP = initial_weapon
    function generator:GenerateWeapn(weapon_type, default_equip)
        state.weapon_generation_requests = state.weapon_generation_requests + 1
        state.last_generated_weapon_type = weapon_type
        state.last_generated_default_equip = default_equip
        if weapon_settings.generation_throws == true then
            error("mock GenerateWeapn failure")
        end
        if weapon_settings.generate_immediately == true then
            local generated_type = weapon_settings.generated_weapon_type or 3
            local generated = make_weapon(
                weapon_settings.generated_weapon_address or 9302,
                generated_type,
                weapon_settings.generated_identity_mode
            )
            state.generator_weapon = generated
            self.WeaponActorBP = generated
            if default_equip == true
                and weapon_settings.generation_auto_equips == true
            then
                state.shooter_weapon = generated
                if weapon_settings.shooter_member_route == true then
                    shooter.HasWeapon = generated
                end
            end
        end
    end
    function generator:EquipWeapon()
        state.weapon_equip_requests = state.weapon_equip_requests + 1
        if weapon_settings.equip_throws == true then
            error("mock EquipWeapon failure")
        end
        if weapon_settings.equip_updates_reference == true then
            state.shooter_weapon = state.generator_weapon
            if weapon_settings.shooter_member_route == true then
                shooter.HasWeapon = state.shooter_weapon
            end
        end
    end

    local character_id = object()
    function character_id:ToString()
        return settings.character_id or "GrassBoss"
    end

    local active_flag_member = settings.active_flag_member or "function"
    local function make_actor(address)
        local actor = typed_object(
            "BP_NPC_GrassBoss_C /Mock/Zoe_" .. tostring(address),
            "BlueprintGeneratedClass /Mock/BP_NPC_GrassBoss_C",
            { address = address }
        )
        function actor:GetAddress()
            return self.address
        end

        local function read_active_flag()
            state.active_flag_calls = state.active_flag_calls + 1
            if active_flag_member == "throws" then
                error("mock GetActiveActorFlag dispatch failure")
            elseif active_flag_member == "nil_return" then
                return nil
            elseif active_flag_member == "nonboolean" then
                return "active"
            end
            return state.active_flag
        end

        if active_flag_member == "function"
            or active_flag_member == "throws"
            or active_flag_member == "nil_return"
            or active_flag_member == "nonboolean"
        then
            function actor:GetActiveActorFlag()
                return read_active_flag()
            end
        elseif active_flag_member == "callable_table" then
            actor.GetActiveActorFlag = ufunction_proxy(function()
                return read_active_flag()
            end)
        elseif active_flag_member == "noncallable" then
            actor.GetActiveActorFlag = {}
        elseif active_flag_member ~= "missing" then
            error("unsupported mock active_flag_member: " .. active_flag_member)
        end
        function actor:GetController()
            return state.zoe_controller
        end
        function actor:GetComponentByClass(class_value)
            if class_value == shooter_class
                and weapon_settings.shooter_missing ~= true
            then
                return shooter
            end
            return nil
        end
        if weapon_settings.generator_missing ~= true then
            actor.WeaponGenerator = generator
        end
        return actor
    end
    local actor = make_actor(settings.actor_address or 9001)

    local parameter = object()
    function parameter:GetCharacterID()
        return character_id
    end

    local handle = object({ address = 8001 })
    function handle:GetAddress()
        return self.address
    end
    function handle:TryGetIndividualParameter()
        return parameter
    end
    function handle:TryGetIndividualActor()
        if state.actor_available == false then
            return nil
        end
        return state.objects.actor
    end

    local holder = object()
    function holder:GetOtomoIndividualHandle(slot_index)
        if slot_index == 0 and settings.party_zoe ~= false then
            return handle
        end
        if slot_index == 1 then
            return state.active_party_handle
        end
        return nil
    end

    local controller = typed_object(
        "PalPlayerController /Mock/PlayerController",
        "Class /Script/Pal.PalPlayerController",
        { address = 6001 }
    )
    function controller:GetAddress()
        return self.address
    end
    function controller:GetComponentByClass(class_value)
        if class_value == holder_class then
            return holder
        end
        return nil
    end

    local invalid_controller = typed_object(
        "PalPlayerController /Mock/InvalidController",
        "Class /Script/Pal.PalPlayerController",
        { address = 6002 }
    )
    invalid_controller.valid = false

    local trainer = typed_object(
        "PalPlayerCharacter /Mock/PlayerCharacter",
        "Class /Script/Pal.PalPlayerCharacter",
        { address = 5001 }
    )
    function trainer:GetAddress()
        return self.address
    end

    local controller_member = settings.controller_member or "function"
    local controller_return = controller
    if controller_member == "nil_return" then
        controller_return = nil
    elseif controller_member == "invalid_return" then
        controller_return = invalid_controller
    end
    state.controller_return = controller_return
    if controller_member == "function"
        or controller_member == "nil_return"
        or controller_member == "invalid_return"
    then
        function trainer:GetController()
            return state.controller_return
        end
    elseif controller_member == "callable_table" then
        trainer.GetController = ufunction_proxy(function()
            return state.controller_return
        end)
    elseif controller_member == "noncallable" then
        trainer.GetController = {}
    elseif controller_member ~= "missing" then
        error("unsupported mock controller_member: " .. controller_member)
    end

    local function evidence(mode, value, label)
        if mode == "throws" then
            error("mock " .. label .. " dispatch failure")
        elseif mode == "nil_return" then
            return nil
        elseif mode == "nonboolean" then
            return label
        end
        return value
    end

    state.target_address = combat.target_address or 9101
    state.target_address_reads = 0
    state.target_address_change_at = combat.target_address_change_at
    state.target_address_changed = combat.target_address_changed or 9102
    local target_parameter = object()
    local dead_mode = combat.dead_mode or "function"
    if dead_mode ~= "missing" then
        function target_parameter:IsDead()
            return evidence(dead_mode, state.target_dead, "dead")
        end
    end

    local target = typed_object(
        "PalCharacter /Mock/Target",
        "Class /Script/Pal.PalCharacter",
        {}
    )
    function target:GetAddress()
        state.target_address_reads = state.target_address_reads + 1
        if state.target_address_change_at ~= nil
            and state.target_address_reads >= state.target_address_change_at
        then
            return state.target_address_changed
        end
        return state.target_address
    end
    local target_active_mode = combat.active_mode or "function"
    if target_active_mode ~= "missing" then
        function target:GetActiveActorFlag()
            return evidence(
                target_active_mode,
                state.target_active,
                "active"
            )
        end
    end
    local parameter_mode = combat.parameter_mode or "function"
    if parameter_mode ~= "missing" then
        function target:GetCharacterParameterComponent()
            if parameter_mode == "throws" then
                error("mock parameter dispatch failure")
            elseif parameter_mode == "nil_return" then
                return nil
            elseif parameter_mode == "component_missing" then
                return nil
            end
            return target_parameter
        end
    end

    local parameter_component_class = object()
    function parameter_component_class:GetAddress()
        return 7301
    end
    function target:GetComponentByClass(class_value)
        if class_value == parameter_component_class
            and parameter_mode ~= "component_missing"
        then
            return target_parameter
        end
        return nil
    end

    local utility = object()
    local friend_mode = combat.friend_mode or "function"
    local enemy_mode = combat.enemy_mode or "function"
    if friend_mode ~= "missing" then
        function utility:IsFriend()
            return evidence(friend_mode, state.target_friend, "friend")
        end
    end
    if enemy_mode ~= "missing" then
        function utility:IsEnemy()
            return evidence(enemy_mode, state.target_enemy, "enemy")
        end
    end
    local utility_class = object()
    function utility_class:GetCDO()
        return utility
    end

    local candidate_sources = combat.candidate_sources or {}
    local unstable_target = object()
    local owner_actions = {}
    local owner_controllers = {}

    local function configured_route_value(source, route)
        if state.route_values_enabled == true then
            local routes = state.route_values[source] or {}
            local configured = routes[route]
            if configured == true or configured == "target" then
                return target
            elseif configured == "unstable" then
                return unstable_target
            elseif configured == false or configured == "none" then
                return nil
            elseif configured ~= nil then
                return configured
            end
            return nil
        end
        if state.target_present ~= true or candidate_sources[source] ~= true then
            return nil
        end
        if route == "current_action.TargetActor"
            and (state.route == nil or state.route == "target_member")
        then
            return target
        end
        if route == "current_action.FindTrainerKillEnemy"
            and state.route == "trainer_enemy"
        then
            return target
        end
        if route == "current_action.CombatModule.GetTargetActor"
            and state.route == "combat_module"
        then
            return target
        end
        return nil
    end

    local function make_action(source, action_route)
        local action = typed_object(
            "PalAIAction /Mock/" .. source .. "/" .. action_route,
            "Class /Script/Pal.PalAIActionBase",
            {}
        )
        action.TargetActor = nil
        function action:FindTrainerKillEnemy()
            return configured_route_value(
                source,
                action_route .. ".FindTrainerKillEnemy"
            )
        end
        local combat_module = object()
        function combat_module:GetTargetActor()
            return configured_route_value(
                source,
                action_route .. ".CombatModule.GetTargetActor"
            )
        end
        action.CombatModule = combat_module
        return action
    end

    local function make_action_component(source)
        local current = make_action(source, "current_action")
        local top = make_action(source, "top_action")
        local component = object()
        function component:GetCurrentAction_BP()
            return current
        end
        function component:GetCurrentTopParentAction_BP()
            return top
        end
        owner_actions[source] = {
            current_action = current,
            top_action = top,
        }
        return component
    end

    local trainer_action_component = make_action_component("trainer")
    local zoe_action_component = make_action_component("zoe_native_action")
    local active_action_component = make_action_component("active_party_pal")
    function controller:GetAIActionComponent()
        return trainer_action_component
    end
    controller.R1AttackTarget = nil
    owner_controllers.trainer = controller

    local zoe_controller = object({ address = 6201 })
    function zoe_controller:GetAddress()
        return self.address
    end
    function zoe_controller:GetAIActionComponent()
        return zoe_action_component
    end
    zoe_controller.R1AttackTarget = nil
    state.zoe_controller = zoe_controller
    owner_controllers.zoe_native_action = zoe_controller

    local active_party_actor = typed_object(
        "PalCharacter /Mock/ActivePartyPal",
        "Class /Script/Pal.PalCharacter",
        { address = 9201 }
    )
    function active_party_actor:GetAddress()
        return self.address
    end
    function active_party_actor:GetActiveActorFlag()
        return true
    end
    local active_controller = object({ address = 6202 })
    function active_controller:GetAddress()
        return self.address
    end
    function active_controller:GetAIActionComponent()
        return active_action_component
    end
    active_controller.R1AttackTarget = nil
    owner_controllers.active_party_pal = active_controller
    function active_party_actor:GetController()
        return active_controller
    end

    if combat.include_active_party_pal == true then
        local active_character_id = object()
        function active_character_id:ToString()
            return "SheepBall"
        end
        local active_parameter = object()
        function active_parameter:GetCharacterID()
            return active_character_id
        end
        local active_handle = object({ address = 8002 })
        function active_handle:GetAddress()
            return self.address
        end
        function active_handle:TryGetIndividualParameter()
            return active_parameter
        end
        function active_handle:TryGetIndividualActor()
            return active_party_actor
        end
        state.active_party_handle = active_handle
    end

    function state:update_target_routes()
        for source, actions in pairs(owner_actions) do
            for _, action_route in ipairs({ "current_action", "top_action" }) do
                actions[action_route].TargetActor = configured_route_value(
                    source,
                    action_route .. ".TargetActor"
                )
            end
            owner_controllers[source].R1AttackTarget = configured_route_value(
                source,
                "controller.R1AttackTarget"
            )
        end
    end
    state:update_target_routes()

    state.objects = {
        active_party_actor = active_party_actor,
        active_party_controller = active_controller,
        actor = actor,
        controller = controller,
        generator = generator,
        handle = handle,
        holder = holder,
        invalid_controller = invalid_controller,
        pal_utility = utility,
        pal_utility_class = utility_class,
        parameter_component = target_parameter,
        parameter_component_class = parameter_component_class,
        target = target,
        trainer = trainer,
        shooter = shooter,
        shooter_class = shooter_class,
        weapon = initial_weapon,
        zoe_controller = zoe_controller,
    }

    function state:set_active_flag(value)
        self.active_flag = value
    end

    function state:set_actor_available(value)
        self.actor_available = value == true
    end

    function state:set_controller_valid(value)
        if value == true then
            self.controller_return = self.objects.controller
        else
            self.controller_return = self.objects.invalid_controller
        end
    end

    function state:replace_actor(address)
        local replacement = make_actor(address)
        self.objects.actor = replacement
        return replacement
    end

    function state:set_generator_weapon(
        weapon_type,
        address,
        identity_mode
    )
        if weapon_type == nil then
            self.generator_weapon = nil
            self.objects.generator.WeaponActorBP = nil
            self.objects.weapon = nil
            return nil
        end
        local replacement = make_weapon(
            address or 9302,
            weapon_type,
            identity_mode
        )
        self.generator_weapon = replacement
        self.objects.generator.WeaponActorBP = replacement
        self.objects.weapon = replacement
        return replacement
    end

    function state:set_shooter_weapon(weapon_value)
        self.shooter_weapon = weapon_value
        if weapon_settings.shooter_member_route == true then
            self.objects.shooter.HasWeapon = weapon_value
        end
    end

    function state:set_fire_state(firing, request_pull, hold, shooting_hold)
        self.shooter_firing = firing == true
        self.shooter_request_pull = request_pull == true
        self.shooter_hold = hold == true
        self.shooter_shooting_hold = shooting_hold == true
        self.objects.shooter.bIsShooting = self.shooter_firing
        self.objects.shooter.bIsRequestPullTrigger = self.shooter_request_pull
        self.objects.shooter.bIsHoldTrigger = self.shooter_hold
        self.objects.shooter.bIsShootingHold = self.shooter_shooting_hold
    end

    function state:make_weapon(address, weapon_type, identity_mode)
        return make_weapon(address, weapon_type or 3, identity_mode)
    end

    function state:set_target_present(value)
        self.target_present = value == true
        self:update_target_routes()
    end

    function state:set_route(route)
        self.route = route
        self.route_values_enabled = false
        self:update_target_routes()
    end

    function state:set_route_value(source, route, value)
        self.route_values_enabled = true
        self.route_values[source] = self.route_values[source] or {}
        self.route_values[source][route] = value
        self:update_target_routes()
    end

    function state:clear_route_values()
        self.route_values_enabled = true
        self.route_values = {}
        self:update_target_routes()
    end

    function state:set_target_active(value)
        self.target_active = value
    end

    function state:set_target_dead(value)
        self.target_dead = value
    end

    function state:set_target_relation(friend, enemy)
        self.target_friend = friend
        self.target_enemy = enemy
    end

    function state:set_target_address_change_at(read_count, changed_address)
        self.target_address_change_at = read_count
        self.target_address_changed = changed_address or self.target_address_changed
    end

    local api = {}
    function api.ExecuteInGameThreadWithDelay(delay_ms, callback)
        state.next_handle = state.next_handle + 1
        local action_handle = state.next_handle
        state.delayed[action_handle] = {
            callback = callback,
            delay_ms = delay_ms,
        }
        return action_handle
    end
    function api.CancelDelayedAction(action_handle)
        state.delayed[action_handle] = nil
        return true
    end
    function api.FindFirstOf(class_name)
        if state.world_ready and class_name == "PalPlayerCharacter" then
            return trainer
        end
        return nil
    end
    function api.StaticFindObject(path)
        if path == "/Script/Pal.PalShooterComponent:PullTrigger"
            or path == "/Script/Pal.PalShooterComponent:ReleaseTrigger"
            or path == "/Script/Pal.PalShooterComponent:SetShootingHold"
            or path == "/Script/Pal.PalShooterComponent:OnShootBullet"
            or path == "/Script/Pal.PalMonsterEquipWeaponBase:ShootOneBullet"
        then
            if trigger_settings.missing_paths ~= nil
                and trigger_settings.missing_paths[path] == true
            then
                return nil
            end
            return object({ path = path })
        end
        if path:find("BP_OtomoPalHolderComponent", 1, true) then
            return holder_class
        end
        if path == "/Script/Pal.PalUtility"
            and combat.pal_utility_missing ~= true
        then
            return utility_class
        end
        if path == "/Script/Pal.PalCharacterParameterComponent"
            and combat.parameter_class_missing ~= true
        then
            return parameter_component_class
        end
        if path == "/Script/Pal.PalShooterComponent" then
            return shooter_class
        end
        return nil
    end
    function api.RegisterHook(path, before, after)
        state.next_handle = state.next_handle + 1
        local before_id = state.next_handle
        state.next_handle = state.next_handle + 1
        local after_id = state.next_handle
        state.hooks[path] = {
            after = after,
            after_id = after_id,
            before = before,
            before_id = before_id,
        }
        state.hook_registration_counts[path] =
            (state.hook_registration_counts[path] or 0) + 1
        return before_id, after_id
    end
    function api.UnregisterHook(path)
        state.hooks[path] = nil
        return true
    end
    function api.RegisterConsoleCommandHandler(name, handler)
        if state.commands[name] ~= nil then
            return false
        end
        state.commands[name] = handler
        return true
    end
    function api.UnregisterConsoleCommandHandler(name)
        state.commands[name] = nil
        return true
    end

    function state:count(table_value)
        local total = 0
        for _ in pairs(table_value) do
            total = total + 1
        end
        return total
    end

    function state:current_action()
        for action_handle, action in pairs(self.delayed) do
            return action_handle, action
        end
        return nil, nil
    end

    function state:invoke(action_handle)
        local action = self.delayed[action_handle]
        assert(action ~= nil, "mock action is not registered")
        self.delayed[action_handle] = nil
        return action.callback()
    end


    function state:invoke_hook(path, phase, receiver, ...)
        local hook = self.hooks[path]
        assert(hook ~= nil, "mock hook is not registered: " .. tostring(path))
        local callback = phase == "after" and hook.after or hook.before
        assert(callback ~= nil, "mock hook phase is unavailable: " .. tostring(phase))
        local arguments = table.pack(...)
        local wrapped = {}
        for index = 1, arguments.n do
            wrapped[index] = wrapped_parameter(arguments[index])
        end
        return callback(
            wrapped_parameter(receiver),
            table.unpack(wrapped, 1, arguments.n)
        )
    end

    return api, state
end

return MockUE4SS
