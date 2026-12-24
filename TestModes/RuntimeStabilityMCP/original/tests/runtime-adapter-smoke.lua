package.path = "ue4ss/PalworldRuntimeInspector/Scripts/?.lua;"
    .. "ue4ss/PalworldRuntimeInspector/Scripts/?/init.lua;"
    .. package.path

local next_address = 1000
local class_object = nil

local function object(full_name, members)
    next_address = next_address + 1
    local value = members or {}
    value.__address = next_address
    value.__full_name = full_name
    value.IsValid = function() return true end
    value.GetAddress = function(self) return self.__address end
    value.GetFullName = function(self) return self.__full_name end
    value.GetClass = function() return class_object end
    return value
end

class_object = object("Class /Script/CoreUObject.Class")
class_object.GetClass = function() return class_object end

local holder_class = object("Class /Game/Test.Holder_C")
local shooter_class = object("Class /Script/Pal.PalShooterComponent")
local target = object("PalCharacter /Game/Test.Target")
local current_action = object("PalAIAction /Game/Test.CurrentAction", {
    TargetActor = target,
})
local top_action = object("PalAIAction /Game/Test.TopAction", {
    TargetActor = target,
})
local action_component = object("PalAIActionComponent /Game/Test.Actions", {
    GetCurrentAction_BP = function() return current_action end,
    GetCurrentTopParentAction_BP = function() return top_action end,
})
local attack_calls = 0
local ai_controller = object("BP_MonsterAIController_Otomo_C /Game/Test.Controller", {
    GetAIActionComponent = function() return action_component end,
    AttackForEnemy = function(_, observed_target)
        assert(observed_target == target)
        attack_calls = attack_calls + 1
    end,
})
local weapon = object("PalWeaponBase /Game/Test.Weapon", {
    GetRemainBulletCount = function() return 4 end,
})
local reload_calls = 0
local owner_action_calls = 0
local shooter = object("PalShooterComponent /Game/Test.Shooter", {
    bIsRequestPullTrigger = true,
    bIsHoldTrigger = false,
    bIsShootingHold = true,
    GetHasWeapon = function() return weapon end,
    IsShooting = function() return false end,
    IsReloading = function(self) return self.__reloading == true end,
    OnStartOwnerAction = function(_, observed_action)
        assert(observed_action == current_action)
        owner_action_calls = owner_action_calls + 1
    end,
    ReloadWeapon = function(self)
        reload_calls = reload_calls + 1
        self.__reloading = true
    end,
})
local actor = object("PalCharacter /Game/Test.Zoe", {
    GetActiveActorFlag = function() return true end,
    GetController = function() return ai_controller end,
    GetComponentByClass = function(_, requested_class)
        if requested_class == shooter_class then return shooter end
        return nil
    end,
})
local character_id = {
    ToString = function() return "GrassBoss" end,
}
local parameter = object("PalIndividualCharacterParameter /Game/Test.Parameter", {
    GetCharacterID = function() return character_id end,
})
local handle = object("PalIndividualCharacterHandle /Game/Test.Handle", {
    TryGetIndividualParameter = function() return parameter end,
    TryGetIndividualActor = function() return actor end,
})
local holder = object("BP_OtomoPalHolderComponent_C /Game/Test.Holder", {
    GetOtomoIndividualHandle = function(_, slot)
        if slot == 0 then return handle end
        return nil
    end,
})
local player_controller = object("PalPlayerController /Game/Test.PlayerController", {
    GetComponentByClass = function(_, requested_class)
        if requested_class == holder_class then return holder end
        return nil
    end,
})
local trainer = object("PalPlayerCharacter /Game/Test.Player", {
    GetController = function() return player_controller end,
})
local helicopter_proxy = object(
    "BP_ZSFHelicopterVisualProxy_C /Game/Test.PersistentLevel.HelicopterProxy",
    {
        FlightMode = 1,
        bArrived = false,
        IsActorTickEnabled = function() return true end,
        K2_GetActorLocation = function()
            return { X = 125.5, Y = -42.0, Z = 900.0 }
        end,
    }
)

FindFirstOf = function(class_name)
    assert(class_name == "PalPlayerCharacter")
    return trainer
end
FindAllOf = function(class_name)
    assert(class_name == "BP_ZSFHelicopterVisualProxy_C")
    return { helicopter_proxy }
end
StaticFindObject = function(path)
    if string.find(path, "BP_OtomoPalHolderComponent", 1, true) then
        return holder_class
    end
    if path == "/Script/Pal.PalShooterComponent" then
        return shooter_class
    end
    return nil
end

local Protocol = require("pri.protocol")
local payload = assert(Protocol.serialize({
    text = "조이 runtime",
    flag = true,
    count = 4,
}))
local parsed = assert(Protocol.parse(payload))
assert(parsed.text == "조이 runtime")
assert(parsed.flag == true)
assert(parsed.count == 4)

local Inspector = require("pri.inspector")
local inspected_actor = Inspector.inspect_actor(
    "BP_ZSFHelicopterVisualProxy_C",
    "FlightMode,bArrived"
)
assert(inspected_actor.success == true)
assert(inspected_actor["inspection.complete"] == true)
assert(inspected_actor["actor.address"] == tostring(helicopter_proxy.__address))
assert(inspected_actor["actor.candidate_count"] == 1)
assert(inspected_actor["location.x"] == 125.5)
assert(inspected_actor["location.y"] == -42.0)
assert(inspected_actor["location.z"] == 900.0)
assert(inspected_actor["tick.enabled.value"] == true)
assert(inspected_actor["properties.FlightMode.value"] == 1)
assert(inspected_actor["properties.bArrived.value"] == false)

local world = Inspector.inspect_world()
assert(world.success == true)
assert(world["world.ready"] == true)
assert(world["player.actor.address"] == tostring(trainer.__address))
assert(world["player.controller.address"] == tostring(player_controller.__address))

local inspected = Inspector.inspect("GrassBoss")
assert(inspected.success == true)
assert(inspected["character.actor.valid"] == true)
assert(inspected["ai.current_action.address"] == tostring(current_action.__address))
assert(inspected["ai.top_parent_action.address"] == tostring(top_action.__address))
assert(inspected["shooter.weapon.address"] == tostring(weapon.__address))
assert(inspected["shooter.remaining_bullets.value"] == 4)
assert(inspected["shooter.trigger.request_pull.value"] == true)

local reload = Inspector.call_method("GrassBoss", "ReloadWeapon", "current_action_target")
assert(reload.success == true)
assert(reload_calls == 1)
assert(reload["call.object_pre_valid"] == true)
assert(reload["call.object_post_valid"] == true)
assert(reload["call.return_present"] == false)
assert(reload["call.observed_effect"] == true)

local owner_action = Inspector.call_method(
    "GrassBoss",
    "OnStartOwnerAction",
    "current_action_target"
)
assert(owner_action.success == true)
assert(owner_action_calls == 1)

local attack = Inspector.call_method(
    "GrassBoss",
    "AttackForEnemy",
    "current_action_target"
)
assert(attack.success == true)
assert(attack_calls == 1)

local Runtime = require("pri.runtime")
local original_ensure_directory = Protocol.ensure_directory
Protocol.ensure_directory = function() return true end
local runtime = Runtime.new({
    adapter_version = "test",
    character_id = "GrassBoss",
    ipc_root = "unused-runtime-adapter-smoke-ipc",
    protocol_version = 1,
})
Protocol.ensure_directory = original_ensure_directory
runtime.write_response = function(self, _, fields)
    self.captured_response = fields
    return true
end
runtime.finish_request = function(self)
    self.request_busy = false
end

runtime:process_request({
    protocol_version = 1,
    request_id = "request-world",
    operation = "get_world_state",
})
assert(runtime.captured_response.success == true)
assert(runtime.captured_response["world.ready"] == true)

runtime:process_request({
    protocol_version = 1,
    request_id = "request-actor",
    operation = "inspect_actor",
    actor_class = "BP_ZSFHelicopterVisualProxy_C",
    property_names = "FlightMode,bArrived",
})
assert(runtime.captured_response.success == true)
assert(runtime.captured_response["properties.FlightMode.value"] == 1)
assert(runtime.captured_response["properties.bArrived.value"] == false)

runtime:process_request({
    protocol_version = 1,
    request_id = "request-one",
    operation = "call_method",
    character_id = "GrassBoss",
    method = "ReloadWeapon",
    target_selector = "current_action_target",
    idempotency_key = "same-logical-call",
})
assert(reload_calls == 2)
assert(runtime.captured_response["call.deduplicated"] == false)
assert(runtime.captured_response["call.invocation_performed_this_request"] == true)

runtime:process_request({
    protocol_version = 1,
    request_id = "request-two",
    operation = "call_method",
    character_id = "GrassBoss",
    method = "ReloadWeapon",
    target_selector = "current_action_target",
    idempotency_key = "same-logical-call",
})
assert(reload_calls == 2)
assert(runtime.captured_response["call.deduplicated"] == true)
assert(runtime.captured_response["call.invocation_performed_this_request"] == false)
assert(runtime.captured_response["call.original_request_id"] == "request-one")

print("Runtime adapter Lua smoke test passed")
