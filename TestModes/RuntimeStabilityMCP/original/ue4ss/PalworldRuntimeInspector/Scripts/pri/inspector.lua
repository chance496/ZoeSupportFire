local Locator = require("pri.locator")
local Protocol = require("pri.protocol")
local UE = require("pri.ue")

local Inspector = {}

local function put_object(fields, prefix, object)
    local description = UE.describe(object)
    fields[prefix .. ".present"] = object ~= nil
    fields[prefix .. ".valid"] = description.valid == true
    if description.address ~= nil then
        fields[prefix .. ".address"] = description.address
    end
    if description.full_name ~= nil then
        fields[prefix .. ".full_name"] = description.full_name
    end
    if description.class ~= nil then
        fields[prefix .. ".class"] = description.class
    end
end

local function read_boolean_method(fields, prefix, object, method_name)
    local ok, value, call_error = UE.method(object, method_name)
    local available = ok and type(value) == "boolean"
    fields[prefix .. ".available"] = available
    if available then
        fields[prefix .. ".value"] = value
    elseif call_error ~= nil then
        fields[prefix .. ".error"] = call_error
    end
    return available
end

local function read_boolean_member(fields, prefix, object, member_name)
    local ok, value, read_error = UE.member(object, member_name)
    local available = ok and type(value) == "boolean"
    fields[prefix .. ".available"] = available
    if available then
        fields[prefix .. ".value"] = value
    elseif read_error ~= nil then
        fields[prefix .. ".error"] = read_error
    end
    return available
end

local function inspection_failure(character_id, code, message)
    return {
        success = false,
        operation = "inspect_character",
        character_id = character_id,
        ["inspection.complete"] = false,
        ["inspection.partial"] = false,
        ["error.code"] = code,
        ["error.message"] = message,
    }, nil
end

local function actor_failure(class_name, code, message)
    return {
        success = false,
        operation = "inspect_actor",
        actor_class = class_name,
        ["inspection.complete"] = false,
        ["error.code"] = code,
        ["error.message"] = message,
    }
end

local function split_property_names(csv)
    local names = {}
    local seen = {}
    for name in string.gmatch(tostring(csv or ""), "[^,]+") do
        if string.match(name, "^[A-Za-z_][A-Za-z0-9_]*$") == nil
            or #name > 80
        then
            return nil, "Invalid property identifier: " .. tostring(name)
        end
        if not seen[name] then
            names[#names + 1] = name
            seen[name] = true
            if #names > 16 then
                return nil, "At most 16 properties may be inspected"
            end
        end
    end
    return names, nil
end

local function put_scalar_property(fields, object, property_name)
    local prefix = "properties." .. property_name
    local read_ok, raw_value, read_error = UE.member(object, property_name)
    if not read_ok then
        fields[prefix .. ".available"] = false
        fields[prefix .. ".error"] = read_error or "property read failed"
        return false
    end

    local scalar_ok, value, scalar_error = UE.scalar(raw_value)
    fields[prefix .. ".available"] = scalar_ok
    if not scalar_ok then
        fields[prefix .. ".error"] = scalar_error
        return false
    end
    fields[prefix .. ".kind"] = value == nil and "nil" or type(value)
    fields[prefix .. ".value"] = value == nil and Protocol.NULL or value
    return true
end

local function read_location(fields, actor)
    local location_ok, location, location_error = UE.method(
        actor,
        "K2_GetActorLocation"
    )
    if not location_ok or location == nil then
        fields["location.available"] = false
        fields["location.error"] = location_error or "location unavailable"
        return false
    end
    local x_ok, x = UE.scalar(location.X)
    local y_ok, y = UE.scalar(location.Y)
    local z_ok, z = UE.scalar(location.Z)
    local available = x_ok and y_ok and z_ok
        and type(x) == "number"
        and type(y) == "number"
        and type(z) == "number"
    fields["location.available"] = available
    if available then
        fields["location.x"] = x
        fields["location.y"] = y
        fields["location.z"] = z
    else
        fields["location.error"] = "Actor location was not a numeric vector"
    end
    return available
end

local function read_tick_enabled(fields, actor)
    local tick_ok, tick_enabled, tick_error = UE.method(
        actor,
        "IsActorTickEnabled"
    )
    local scalar_ok, tick_value = UE.scalar(tick_enabled)
    local available = tick_ok and scalar_ok and type(tick_value) == "boolean"
    fields["tick.enabled.available"] = available
    if available then
        fields["tick.enabled.value"] = tick_value
    else
        fields["tick.enabled.error"] = tick_error
            or "IsActorTickEnabled did not return a boolean"
    end
    return available
end

function Inspector.inspect_actor(class_name, property_names_csv)
    if type(class_name) ~= "string"
        or string.match(class_name, "^[A-Za-z_][A-Za-z0-9_]*$") == nil
        or #class_name > 120
    then
        return actor_failure(
            tostring(class_name or ""),
            "invalid_actor_class",
            "actor_class must be a simple Unreal class identifier"
        )
    end
    local property_names, property_error = split_property_names(
        property_names_csv
    )
    if property_names == nil then
        return actor_failure(
            class_name,
            "invalid_property_names",
            property_error
        )
    end

    local found, candidates, find_error = UE.find_all(class_name)
    if not found then
        return actor_failure(
            class_name,
            "actor_not_found",
            find_error
        )
    end

    local selected = nil
    for _, candidate in ipairs(candidates) do
        local description = UE.describe(candidate)
        local full_name = tostring(description.full_name or "")
        if not string.find(full_name, "Default__", 1, true) then
            selected = candidate
            break
        end
    end
    selected = selected or candidates[1]

    local fields = {
        success = true,
        operation = "inspect_actor",
        actor_class = class_name,
        ["actor.candidate_count"] = #candidates,
    }
    put_object(fields, "actor", selected)
    local complete = read_location(fields, selected)
    if not read_tick_enabled(fields, selected) then
        complete = false
    end
    for _, property_name in ipairs(property_names) do
        if not put_scalar_property(fields, selected, property_name) then
            complete = false
        end
    end
    fields["inspection.complete"] = complete
    fields["inspection.partial"] = not complete
    fields["inspection.property_count"] = #property_names
    return fields
end

function Inspector.inspect_world()
    local trainer_ok, trainer, trainer_error = UE.find_first(
        "PalPlayerCharacter"
    )
    if not trainer_ok then
        return {
            success = false,
            operation = "get_world_state",
            ["world.ready"] = false,
            ["error.code"] = "world_not_ready",
            ["error.message"] = trainer_error,
        }
    end

    local fields = {
        success = true,
        operation = "get_world_state",
        ["world.ready"] = true,
    }
    put_object(fields, "player.actor", trainer)
    local controller_ok, controller, controller_error = UE.object_method(
        trainer,
        "GetController"
    )
    fields["player.controller.present"] = controller_ok == true
    if controller_ok then
        put_object(fields, "player.controller", controller)
    elseif controller_error ~= nil then
        fields["player.controller.error"] = controller_error
    end
    return fields
end

function Inspector.inspect(character_id)
    local context, locate_error = Locator.locate(character_id)
    if context == nil then
        return inspection_failure(
            character_id,
            locate_error.code,
            locate_error.message
        )
    end

    local fields = {
        success = true,
        operation = "inspect_character",
        character_id = character_id,
        ["character.active"] = context.active == true,
        ["character.party_slot"] = context.party_slot,
    }
    put_object(fields, "character.actor", context.actor)
    put_object(fields, "character.controller", context.actor_controller)
    put_object(fields, "ai.action_component", context.action_component)
    put_object(fields, "ai.current_action", context.current_action)
    put_object(fields, "ai.top_parent_action", context.top_action)
    put_object(fields, "ai.current_action_target", context.current_action_target)
    put_object(fields, "ai.top_action_target", context.top_action_target)
    put_object(fields, "shooter.component", context.shooter)
    put_object(fields, "shooter.weapon", context.weapon)
    fields["shooter.weapon_reference_route"] = context.weapon_route
        or "unavailable"

    local complete_checks = {}
    complete_checks[#complete_checks + 1] = context.checks.action_component == true
    complete_checks[#complete_checks + 1] = context.checks.current_action_query == true
    complete_checks[#complete_checks + 1] = context.checks.top_action_query == true
    complete_checks[#complete_checks + 1] = context.checks.shooter == true
    complete_checks[#complete_checks + 1] = context.checks.weapon_query == true

    local ammo_available = false
    if context.weapon ~= nil then
        local ammo_ok, ammo, ammo_error = UE.method(
            context.weapon,
            "GetRemainBulletCount"
        )
        ammo_available = ammo_ok and type(ammo) == "number"
        fields["shooter.remaining_bullets.available"] = ammo_available
        if ammo_available then
            fields["shooter.remaining_bullets.value"] = ammo
        elseif ammo_error ~= nil then
            fields["shooter.remaining_bullets.error"] = ammo_error
        end
    else
        fields["shooter.remaining_bullets.available"] = false
        fields["shooter.remaining_bullets.reason"] = "weapon_reference_absent"
    end

    complete_checks[#complete_checks + 1] = read_boolean_method(
        fields,
        "shooter.is_shooting",
        context.shooter,
        "IsShooting"
    )
    complete_checks[#complete_checks + 1] = read_boolean_method(
        fields,
        "shooter.is_reloading",
        context.shooter,
        "IsReloading"
    )
    complete_checks[#complete_checks + 1] = read_boolean_member(
        fields,
        "shooter.trigger.request_pull",
        context.shooter,
        "bIsRequestPullTrigger"
    )
    complete_checks[#complete_checks + 1] = read_boolean_member(
        fields,
        "shooter.trigger.hold",
        context.shooter,
        "bIsHoldTrigger"
    )
    complete_checks[#complete_checks + 1] = read_boolean_member(
        fields,
        "shooter.trigger.shooting_hold",
        context.shooter,
        "bIsShootingHold"
    )

    local complete = true
    for _, check in ipairs(complete_checks) do
        if check ~= true then
            complete = false
            break
        end
    end
    fields["inspection.complete"] = complete
    fields["inspection.partial"] = not complete
    fields["inspection.weapon_present"] = context.weapon ~= nil
    fields["inspection.ammo_available"] = ammo_available
    return fields, context
end

local function call_failure(method, character_id, code, message, pre_fields)
    local fields = {
        success = false,
        operation = "call_method",
        method = method,
        character_id = character_id,
        ["call.dispatch_executed"] = false,
        ["call.game_thread"] = true,
        ["call.invocation_attempted"] = false,
        ["call.object_pre_valid"] = false,
        ["call.gameplay_success"] = "not_proven",
        ["error.code"] = code,
        ["error.message"] = message,
    }
    if pre_fields ~= nil then
        Protocol.copy_prefixed(fields, "pre.", pre_fields)
    end
    return fields
end

local function observable_effect(method, pre_fields, post_fields)
    if post_fields == nil or post_fields.success ~= true then
        return false, "post_snapshot_unavailable"
    end
    if method == "ReloadWeapon" then
        local before = pre_fields["shooter.is_reloading.value"]
        local after = post_fields["shooter.is_reloading.value"]
        local before_ammo = pre_fields["shooter.remaining_bullets.value"]
        local after_ammo = post_fields["shooter.remaining_bullets.value"]
        return (before ~= true and after == true) or before_ammo ~= after_ammo,
            "reload_state_or_ammo_delta"
    end
    if method == "OnStartOwnerAction" then
        return pre_fields["ai.current_action.address"]
                ~= post_fields["ai.current_action.address"],
            "current_action_address_delta"
    end
    if method == "AttackForEnemy" then
        return pre_fields["ai.current_action_target.address"]
                ~= post_fields["ai.current_action_target.address"],
            "current_action_target_delta"
    end
    return false, "no_effect_probe"
end

function Inspector.call_method(character_id, method, target_selector)
    local pre_fields, context = Inspector.inspect(character_id)
    if pre_fields.success ~= true or context == nil then
        return call_failure(
            method,
            character_id,
            "pre_inspection_failed",
            pre_fields["error.message"] or "Character inspection failed",
            pre_fields
        )
    end

    local call_object = nil
    local argument = nil
    if method == "OnStartOwnerAction" then
        call_object = context.shooter
        argument = context.current_action
        if not UE.is_valid(argument) then
            return call_failure(
                method,
                character_id,
                "current_action_unavailable",
                "OnStartOwnerAction requires the current AI action",
                pre_fields
            )
        end
    elseif method == "ReloadWeapon" then
        call_object = context.shooter
    elseif method == "AttackForEnemy" then
        if target_selector ~= "current_action_target" then
            return call_failure(
                method,
                character_id,
                "target_selector_not_allowed",
                "AttackForEnemy accepts only current_action_target",
                pre_fields
            )
        end
        call_object = context.actor_controller
        argument = context.current_action_target
        if not UE.is_valid(argument) then
            return call_failure(
                method,
                character_id,
                "current_action_target_unavailable",
                "AttackForEnemy requires a valid current action target",
                pre_fields
            )
        end
    else
        return call_failure(
            method,
            character_id,
            "method_not_allowlisted",
            "Method is not in the runtime allowlist",
            pre_fields
        )
    end

    local call_address, address_error = UE.stable_address(call_object)
    if call_address == nil then
        return call_failure(
            method,
            character_id,
            "call_object_invalid",
            address_error,
            pre_fields
        )
    end
    local argument_address = nil
    if argument ~= nil then
        argument_address, address_error = UE.stable_address(argument)
        if argument_address == nil then
            return call_failure(
                method,
                character_id,
                "call_argument_invalid",
                address_error,
                pre_fields
            )
        end
    end

    local dispatched, return_value, dispatch_error
    if argument ~= nil then
        dispatched, return_value, dispatch_error = UE.method(
            call_object,
            method,
            argument
        )
    else
        dispatched, return_value, dispatch_error = UE.method(
            call_object,
            method
        )
    end

    local object_post_valid = UE.is_valid(call_object)
    local argument_post_valid = argument == nil or UE.is_valid(argument)
    local post_fields = nil
    local post_context = nil
    post_fields, post_context = Inspector.inspect(character_id)

    local fields = {
        success = dispatched == true
            and object_post_valid
            and argument_post_valid
            and post_context ~= nil,
        operation = "call_method",
        method = method,
        character_id = character_id,
        ["call.call_object_address"] = call_address,
        ["call.dispatch_executed"] = dispatched == true,
        ["call.game_thread"] = true,
        ["call.invocation_attempted"] = true,
        ["call.object_pre_valid"] = true,
        ["call.object_post_valid"] = object_post_valid,
        ["call.argument_pre_valid"] = argument == nil or argument_address ~= nil,
        ["call.argument_post_valid"] = argument_post_valid,
        ["call.return_present"] = return_value ~= nil,
        ["call.return_kind"] = return_value == nil
            and "nil_or_void" or type(return_value),
        ["call.gameplay_success"] = "not_proven",
    }
    if argument_address ~= nil then
        fields["call.argument_address"] = argument_address
    end
    if return_value ~= nil then
        local return_type = type(return_value)
        if return_type == "string"
            or return_type == "number"
            or return_type == "boolean"
        then
            fields["call.return_value"] = return_value
        else
            fields["call.return_value"] = tostring(return_value)
        end
    end
    if not dispatched then
        fields["error.code"] = "method_dispatch_failed"
        fields["error.message"] = dispatch_error or "UE method dispatch failed"
    elseif not object_post_valid or not argument_post_valid then
        fields["error.code"] = "post_call_object_invalid"
        fields["error.message"] = "A validated object became invalid immediately after dispatch"
    elseif post_context == nil then
        fields["error.code"] = "post_inspection_failed"
        fields["error.message"] = post_fields["error.message"]
            or "Post-call character inspection failed"
    end

    local changed, basis = observable_effect(method, pre_fields, post_fields)
    fields["call.observed_effect"] = changed
    fields["call.observed_effect_basis"] = basis
    fields["call.observed_effect_is_gameplay_proof"] = false
    Protocol.copy_prefixed(fields, "pre.", pre_fields)
    Protocol.copy_prefixed(fields, "post.", post_fields)
    return fields
end

return Inspector
