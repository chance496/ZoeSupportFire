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

-- Mounted pawn ownership is resolved afresh; an unrelated local controller,
-- remote controller, old world or missing rider must never be accepted.
local Locator = require("pri.locator")
local ordinary_controller_getter = trainer.GetController
local original_static_find = StaticFindObject
local test_world = object("World /Game/Test.World")
local other_world = object("World /Game/Other.World")
local wrong_rider = object("PalPlayerCharacter /Game/Test.OtherPlayer")
trainer.GetWorld = function() return test_world end
player_controller.GetWorld = function() return test_world end
player_controller.GetRiderCharacter = function() return trainer end
player_controller.IsLocalController = function() return true end
local statics = object("GameplayStatics /Script/Engine.Default__GameplayStatics", {
    GetPlayerController = function(_, context, index)
        assert(context == trainer and index == 0)
        return player_controller
    end,
})
StaticFindObject = function(path)
    if path == "/Script/Engine.Default__GameplayStatics" then return statics end
    return original_static_find(path)
end
trainer.GetController = function() return nil end
local mounted = assert(Locator.resolve_player_context())
assert(mounted.player_controller == player_controller)
assert(mounted.controller_route == "local_index_zero_verified_rider")
assert(Inspector.inspect_world()["player.controller.address"] == tostring(player_controller.__address))
assert(Inspector.inspect("GrassBoss").success == true)
player_controller.GetRiderCharacter = function() return wrong_rider end
local wrong, wrong_error = Locator.resolve_player_context()
assert(wrong == nil and wrong_error.code == "player_controller_rider_mismatch")
player_controller.GetRiderCharacter = function() return trainer end
player_controller.GetWorld = function() return other_world end
local old_world, old_error = Locator.resolve_player_context()
assert(old_world == nil and old_error.code == "player_controller_world_mismatch")
player_controller.GetWorld = function() return test_world end
player_controller.IsLocalController = function() return false end
local remote, remote_error = Locator.resolve_player_context()
assert(remote == nil and remote_error.code == "player_controller_not_local")
player_controller.IsLocalController = nil
player_controller.PlayerInput = object("PlayerInput /Game/Test.Input")
assert(Locator.resolve_player_context().controller_route == "local_index_zero_verified_rider")
player_controller.PlayerInput = nil
assert(Locator.resolve_player_context() == nil)
player_controller.IsLocalController = function() return true end
trainer.GetController = ordinary_controller_getter
assert(Locator.resolve_player_context().controller_route == "trainer_controller")

-- Snapshot remains useful with no spawned Zoe. Forbidden selector methods
-- raise if accidentally called; all expected fields are direct settled reads.
local glider_parameter = object("PalIndividualCharacterParameter /Game/Test.GliderParameter", {
    GetCharacterID = function() return { ToString = function() return "Eagle" end } end,
})
local glider_actor = object("BP_Glider_Eagle_C /Game/Test.Glider")
local glider_class = object("Class /Game/Test.BP_Glider_Eagle_C")
trainer.K2_GetActorLocation = function() return {X=1,Y=2,Z=3} end
trainer.BP_GliderComponent = object("PalGliderComponent /Game/Test.GliderComponent", {
    CurrentGlider = glider_actor,
    CurrentGliderClass = glider_class,
    CurrentGliderIndividualParameter = glider_parameter,
    CurrentGliderPalID = { ToString = function() return "Eagle" end },
    bIsGliding = true,
    HasGliderPal = function() error("mutating selector forbidden") end,
    GetGliderPalIndividualHandle = function() error("mutating selector forbidden") end,
})
local saved_actor_getter = handle.TryGetIndividualActor
handle.TryGetIndividualActor = function() error("snapshot must not resolve spawned actors") end
local snapshot = Inspector.inspect_glider()
assert(snapshot.success and snapshot["inspection.complete"] and snapshot["inspection.read_only"])
assert(snapshot["glider.current_pal_id"] == "Eagle")
assert(snapshot["glider.parameter_character_id"] == "Eagle")
assert(snapshot["glider.is_gliding.value"] == true)
assert(snapshot["party.slot_0.character_id"] == "GrassBoss")
assert(snapshot["glider.CurrentGlider.address"] == tostring(glider_actor.__address))
runtime:process_request({protocol_version=1,request_id="request-glider",operation="inspect_glider"})
assert(runtime.captured_response["glider.current_pal_id"] == "Eagle")
handle.TryGetIndividualActor = saved_actor_getter
print("MOUNTED_LOCATOR_GLIDER PASS mounted=true exact_rider=true same_world=true remote_rejected=true locality_unknown_rejected=true ordinary_preserved=true snapshot_no_spawned_zoe=true snapshot_no_selector=true")

local pal_state_class = object("Class /Script/Pal.PalPlayerState")
local saved_static_for_owned = StaticFindObject
StaticFindObject = function(path)
    if path == "/Script/Pal.PalPlayerState" then return pal_state_class end
    return saved_static_for_owned(path)
end
local storage_reads, slot_reads = 0, 0
local count = 140
local owned_glider_handle = object("PalIndividualCharacterHandle /Game/Test.OwnedEagle", {
    TryGetIndividualParameter = function() return glider_parameter end,
})
local empty_slot = object("PalIndividualCharacterSlot /Game/Test.Empty", {
    IsEmpty = function() return true end,
    GetHandle = function() error("Empty slots must not query handles") end,
})
local owned_slots = {
    [0] = object("PalIndividualCharacterSlot /Game/Test.PartyZoe", {
        IsEmpty = function() return false end, GetHandle = function() return handle end,
    }),
    [64] = object("PalIndividualCharacterSlot /Game/Test.StoredEagle", {
        IsEmpty = function() return false end, GetHandle = function() return owned_glider_handle end,
    }),
}
local owned_container = object("PalIndividualCharacterContainer /Game/Test.Owned", {
    Num = function() return count end,
    GetSlots = function() error("Do not decode the full owned TArray") end,
})
local owned_storage = object("PalPlayerDataPalStorage /Game/Test.OwnedStorage", {
    TargetContainer = owned_container, PageNum = 5, SlotNumInPage = 30,
    GetSlotBySlotIndex = function(_, index)
        assert(index >= 0 and index < count)
        slot_reads = slot_reads + 1
        return owned_slots[index] or empty_slot
    end,
})
local local_state = object("PalPlayerState /Game/Test.LocalState", {
    IsA = function(_, requested_class) return requested_class == pal_state_class end,
    GetPlayerController = function() return player_controller end,
    GetPalStorage = function() storage_reads = storage_reads + 1; return owned_storage end,
})
player_controller.PlayerState = local_state
local first_page = Inspector.inspect_owned_roster(0, 64)
assert(first_page.success and first_page["inspection.complete"])
assert(first_page["owned.total_slots"] == 140 and first_page["owned.scanned_slots"] == 64)
assert(first_page["owned.has_more"] and first_page["owned.next_offset"] == 64)
assert(first_page["owned.slot_0.character_id"] == "GrassBoss")
assert(first_page["owned.slot_0.party_slot"] == 0)
assert(first_page["owned.PageNum"] == 5 and first_page["owned.SlotNumInPage"] == 30)
assert(slot_reads == 64)
local second_page = Inspector.inspect_owned_roster(64, 64)
assert(second_page["owned.slot_64.character_id"] == "Eagle")
assert(second_page["owned.slot_64.party_slot"] == -1)
local last_page = Inspector.inspect_owned_roster(128, 64)
assert(last_page["owned.scanned_slots"] == 12 and not last_page["owned.has_more"])
local before_bad = storage_reads
local_state.GetPlayerController = function() return ai_controller end
assert(Inspector.inspect_owned_roster()["error.code"] == "player_state_owner_mismatch")
assert(storage_reads == before_bad)
local_state.GetPlayerController = function() return player_controller end
local_state.IsA = function() return false end
assert(Inspector.inspect_owned_roster()["error.code"] == "pal_player_state_unverified")
local_state.IsA = function() return true end
player_controller.IsLocalController = function() return false end
assert(Inspector.inspect_owned_roster()["error.code"] == "player_controller_not_local")
player_controller.IsLocalController = function() return true end
assert(Inspector.inspect_owned_roster(0, 65)["error.code"] == "invalid_roster_range")
assert(Inspector.inspect_owned_roster(-1, 1)["error.code"] == "invalid_roster_range")
count = 5000
assert(Inspector.inspect_owned_roster()["error.code"] == "pal_storage_slot_count_unavailable")
count = 140
runtime:process_request({protocol_version=1,request_id="request-owned",operation="inspect_owned_roster",roster_offset=64,roster_limit=1})
assert(runtime.captured_response["owned.slot_64.character_id"] == "Eagle")
print("OWNED_ROSTER PASS exact_local_controller=true pal_state_type=true exact_state_owner=true bounded_slots=64 pagination=true scalar_count=true empty_no_handle=true oversized_count_error=true no_mutation=true")
