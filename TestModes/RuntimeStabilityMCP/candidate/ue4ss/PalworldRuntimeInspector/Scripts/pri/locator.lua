local UE = require("pri.ue")

local Locator = {}

local HOLDER_CLASS = "/Game/Pal/Blueprint/Component/OtomoHolder/"
    .. "BP_OtomoPalHolderComponent.BP_OtomoPalHolderComponent_C"
local SHOOTER_COMPONENT_CLASS = "/Script/Pal.PalShooterComponent"

local function failure(code, message)
    return nil, { code = code, message = message }
end

local function read_character_id(parameter)
    local ok, character_id, call_error = UE.method(parameter, "GetCharacterID")
    if not ok then
        return nil, call_error
    end
    return UE.text(character_id), nil
end

local function choose_candidate(candidates)
    table.sort(candidates, function(left, right)
        if left.active ~= right.active then
            return left.active == true
        end
        return left.slot < right.slot
    end)
    return candidates[1]
end

function Locator.resolve_player_context()
    local trainer_ok, trainer, trainer_error = UE.find_first("PalPlayerCharacter")
    if not trainer_ok then
        return failure("world_not_ready", trainer_error)
    end
    local player_controller_ok, player_controller, controller_error =
        UE.object_method(trainer, "GetController")
    if player_controller_ok then
        return { trainer = trainer, player_controller = player_controller,
            controller_route = "trainer_controller" }, nil
    end

    -- Riding unpossesses the human pawn. Query engine local index 0, then
    -- independently prove locality, world and retained rider ownership.
    -- No global controller candidate or retained UObject cache is accepted.
    local statics_ok, statics = UE.static_find("/Script/Engine.Default__GameplayStatics")
    if not statics_ok then
        return failure("player_controller_unavailable", controller_error)
    end
    local local_ok, local_controller = UE.object_method(statics,
        "GetPlayerController", trainer, 0)
    if not local_ok then
        return failure("player_controller_unavailable", "Local player controller is unavailable")
    end
    local locality_ok, is_local = UE.method(local_controller, "IsLocalController")
    if locality_ok and is_local ~= true then
        return failure("player_controller_not_local", "Controller locality was not confirmed")
    elseif not locality_ok then
        local input_ok, input = UE.member(local_controller, "PlayerInput")
        if not input_ok or not UE.is_valid(input) then
            return failure("player_controller_not_local", "Controller locality was unavailable")
        end
    end
    local trainer_world_ok, trainer_world = UE.object_method(trainer, "GetWorld")
    local controller_world_ok, controller_world = UE.object_method(local_controller, "GetWorld")
    local trainer_world_address = trainer_world_ok and UE.stable_address(trainer_world) or nil
    local controller_world_address = controller_world_ok and UE.stable_address(controller_world) or nil
    if trainer_world_address == nil or trainer_world_address ~= controller_world_address then
        return failure("player_controller_world_mismatch", "Controller and player worlds did not match")
    end
    local rider_ok, rider = UE.object_method(local_controller, "GetRiderCharacter")
    local trainer_address = UE.stable_address(trainer)
    local rider_address = rider_ok and UE.stable_address(rider) or nil
    if trainer_address == nil or rider_address ~= trainer_address then
        return failure("player_controller_rider_mismatch", "Controller did not retain this exact human rider")
    end
    return { trainer = trainer, player_controller = local_controller,
        controller_route = "local_index_zero_verified_rider" }, nil
end

function Locator.resolve_party_context()
    local context, player_error = Locator.resolve_player_context()
    if context == nil then return nil, player_error end
    local player_controller = context.player_controller

    local holder_class_ok, holder_class, holder_class_error =
        UE.static_find(HOLDER_CLASS)
    if not holder_class_ok then
        return failure("party_holder_class_unavailable", holder_class_error)
    end
    local holder_ok, holder, holder_error = UE.object_method(
        player_controller,
        "GetComponentByClass",
        holder_class
    )
    if not holder_ok then
        return failure("party_holder_unavailable", holder_error)
    end
    context.party_holder = holder
    return context, nil
end

function Locator.locate(character_id)
    local context, player_error = Locator.resolve_party_context()
    if context == nil then return nil, player_error end
    context.character_id = character_id
    context.checks = {}
    local holder = context.party_holder

    local candidates = {}
    for slot = 0, 4 do
        local handle_ok, handle = UE.method(
            holder,
            "GetOtomoIndividualHandle",
            slot
        )
        if handle_ok and UE.is_valid(handle) then
            local parameter_ok, parameter = UE.method(
                handle,
                "TryGetIndividualParameter"
            )
            if parameter_ok and UE.is_valid(parameter) then
                local observed_id = read_character_id(parameter)
                if observed_id == character_id then
                    local actor_ok, actor = UE.method(
                        handle,
                        "TryGetIndividualActor"
                    )
                    if actor_ok and UE.is_valid(actor) then
                        local active_ok, active = UE.method(
                            actor,
                            "GetActiveActorFlag"
                        )
                        candidates[#candidates + 1] = {
                            active = active_ok and active == true,
                            actor = actor,
                            handle = handle,
                            parameter = parameter,
                            slot = slot,
                        }
                    end
                end
            end
        end
    end

    local selected = choose_candidate(candidates)
    if selected == nil then
        return failure(
            "party_character_not_found",
            "No spawned party actor matched character id " .. character_id
        )
    end
    context.actor = selected.actor
    context.handle = selected.handle
    context.parameter = selected.parameter
    context.party_slot = selected.slot
    context.active = selected.active

    local actor_controller_ok, actor_controller, actor_controller_error =
        UE.object_method(selected.actor, "GetController")
    context.checks.actor_controller = actor_controller_ok
    context.checks.actor_controller_error = actor_controller_error
    if actor_controller_ok then
        context.actor_controller = actor_controller
        local action_component_ok, action_component, action_component_error =
            UE.object_method(actor_controller, "GetAIActionComponent")
        context.checks.action_component = action_component_ok
        context.checks.action_component_error = action_component_error
        if action_component_ok then
            context.action_component = action_component

            local current_ok, current_action, current_error = UE.method(
                action_component,
                "GetCurrentAction_BP"
            )
            context.checks.current_action_query = current_ok
            context.checks.current_action_error = current_error
            if current_ok and UE.is_valid(current_action) then
                context.current_action = current_action
                local target_ok, target = UE.member(current_action, "TargetActor")
                context.checks.current_action_target_query = target_ok
                if target_ok and UE.is_valid(target) then
                    context.current_action_target = target
                end
            end

            local top_ok, top_action, top_error = UE.method(
                action_component,
                "GetCurrentTopParentAction_BP"
            )
            context.checks.top_action_query = top_ok
            context.checks.top_action_error = top_error
            if top_ok and UE.is_valid(top_action) then
                context.top_action = top_action
                if context.current_action_target == nil then
                    local target_ok, target = UE.member(top_action, "TargetActor")
                    if target_ok and UE.is_valid(target) then
                        context.top_action_target = target
                    end
                end
            end
        end
    end

    local shooter_class_ok, shooter_class, shooter_class_error =
        UE.static_find(SHOOTER_COMPONENT_CLASS)
    context.checks.shooter_class = shooter_class_ok
    context.checks.shooter_class_error = shooter_class_error
    if shooter_class_ok then
        local shooter_ok, shooter, shooter_error = UE.object_method(
            selected.actor,
            "GetComponentByClass",
            shooter_class
        )
        context.checks.shooter = shooter_ok
        context.checks.shooter_error = shooter_error
        if shooter_ok then
            context.shooter = shooter
            local weapon_ok, weapon, weapon_error = UE.method(
                shooter,
                "GetHasWeapon"
            )
            context.weapon_route = "GetHasWeapon"
            if not weapon_ok or not UE.is_valid(weapon) then
                weapon_ok, weapon, weapon_error = UE.method(shooter, "HasWeapon")
                context.weapon_route = "HasWeapon"
            end
            context.checks.weapon_query = weapon_ok
            context.checks.weapon_error = weapon_error
            if weapon_ok and UE.is_valid(weapon) then
                context.weapon = weapon
            end
        end
    end

    return context, nil
end

return Locator
