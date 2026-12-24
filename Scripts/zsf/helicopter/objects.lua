-- Safe access to engine objects: validity, location, components, class and asset lookup.
local Constants = require("zsf.helicopter.constants")
local Support = require("zsf.helicopter.support")
local CAPSULE_COMPONENT_CLASS = Constants.CAPSULE_COMPONENT_CLASS
local add, copy_vector = Support.add, Support.copy_vector
local distance, reflected_call = Support.distance, Support.reflected_call
local scaled, unwrap = Support.scaled, Support.unwrap
local spawn_transform = Support.spawn_transform

local Objects = {}

local MOVEMENT_COMPONENT_CLASS =
    "/Script/Engine.CharacterMovementComponent"

function Objects:is_valid(object)
    return self.ue:is_valid(object).ok
end

function Objects:address(object)
    local result = self.ue:address(object)
    if not result.ok then
        return nil
    end
    return tostring(result.value)
end

-- Where the game has no object to give, UE4SS hands over one at address 0, not nil. An object that
-- is gone keeps its address: it is no more valid than that one, but it was there.
function Objects:is_nothing(object)
    return object == nil or self:address(object) == "0"
end

function Objects:is_same(left, right)
    if not self:is_valid(left) or not self:is_valid(right) then
        return false
    end
    return self:address(left) == self:address(right)
end

function Objects:get_location(actor)
    if not self:is_valid(actor) then
        return nil
    end
    local ok, value = pcall(function()
        return actor:K2_GetActorLocation()
    end)
    return ok and copy_vector(value) or nil
end

function Objects:get_rotation(actor)
    if not self:is_valid(actor) then
        return nil
    end
    local ok, value = pcall(function()
        return actor:K2_GetActorRotation()
    end)
    if not ok or value == nil then
        return nil
    end
    return {
        Pitch = value.Pitch,
        Yaw = value.Yaw,
        Roll = value.Roll,
    }
end

function Objects:teleport(actor, location, rotation)
    if not self:is_valid(actor) or location == nil or rotation == nil then
        return false
    end
    local teleported_ok, teleported = pcall(function()
        return actor:K2_TeleportTo(location, rotation)
    end)
    if teleported_ok and teleported == true then
        return true
    end

    -- Pal's Character-derived actors can reject K2_TeleportTo even with actor
    -- collision disabled. The ordinary Actor transform node is the proven
    -- fallback on this build. No sweep is intentional during the collisionless
    -- summon approach; bTeleport preserves velocity/state cleanly.
    local hit_result = {}
    local moved_ok, moved = pcall(function()
        return actor:K2_SetActorLocationAndRotation(
            location,
            rotation,
            false,
            hit_result,
            true
        )
    end)
    if moved_ok and moved == true then
        return true
    end

    -- Some UE4SS bindings expose an out-only wrapper and return nil even when
    -- the transform was applied. Verify the authoritative actor location rather
    -- than treating the wrapper's missing Boolean as a failure.
    local actual = self:get_location(actor)
    return actual ~= nil and distance(actual, location) <= 5.0
end

function Objects:get_component(actor, class_path)
    if not self:is_valid(actor) then
        return nil
    end
    local class = self:get_component_class(class_path)
    if class == nil then
        return nil
    end
    local component = self.ue:method_object(
        actor,
        "GetComponentByClass",
        class
    )
    return component.ok and component.value or nil
end

-- Classes are remembered, components are not: the game replaces some of them during a ride.
function Objects:get_component_class(class_path)
    local class = self.component_class_cache[class_path]
    if not self:is_valid(class) then
        local found = self.ue:static_find(class_path)
        class = found.ok and found.value or nil
        self.component_class_cache[class_path] = class
    end
    return class
end

local ORIGIN = { X = 0.0, Y = 0.0, Z = 0.0 }

-- Returns nil when the game did not make it. The result says why.
function Objects:add_component(actor, class, transform)
    local created = self.ue:method_object(
        actor,
        "AddComponentByClass",
        class,
        false,
        transform or spawn_transform(ORIGIN),
        false
    )
    return created.ok and created.value or nil, created
end

function Objects:destroy_component(component)
    if self:is_valid(component) then
        pcall(function() component:K2_DestroyComponent(component) end)
    end
end

function Objects:get_components(actor, class_path)
    local class = self:is_valid(actor) and self:get_component_class(class_path) or nil
    if class == nil then
        return {}
    end
    local components, seen = {}, {}
    local function collect(component)
        component = unwrap(component)
        local address = self:is_valid(component) and self:address(component) or nil
        if address ~= nil and not seen[address] then
            seen[address] = true
            components[#components + 1] = component
        end
    end
    local queried = self.ue:method(actor, "K2_GetComponentsByClass", nil, class)
    pcall(function()
        if type(queried.value) == "table" and type(queried.value.ForEach) ~= "function" then
            for _, component in ipairs(queried.value) do collect(component) end
        else
            queried.value:ForEach(function(_, element) collect(element) end)
        end
    end)
    if #components == 0 then
        collect(self:get_component(actor, class_path))
    end
    return components
end

function Objects:capsule_component(actor)
    if not self:is_valid(actor) then
        return nil
    end
    local ok, component = pcall(function()
        return actor:GetCapsuleComponent()
    end)
    if ok and self:is_valid(component) then
        return component
    end
    return self:get_component(actor, CAPSULE_COMPONENT_CLASS)
end

function Objects:get_property(object, name)
    if not self:is_valid(object) then
        return nil
    end
    local ok, value = pcall(function()
        return object[name]
    end)
    if ok and self:is_valid(value) then
        return value
    end
    return nil
end

-- The game's function libraries and settings, each found once.
for method, library in pairs({
    ak_gameplay_statics_default = { "ak_gameplay_statics", "/Script/AkAudio.Default__AkGameplayStatics" },
    gameplay_statics_default = { "gameplay_statics", Constants.GAMEPLAY_STATICS_DEFAULT },
    kismet_system_default = { "kismet_system", "/Script/Engine.Default__KismetSystemLibrary" },
    pal_game_setting_default = { "pal_game_setting", "/Script/Pal.Default__PalGameSetting" },
    pal_utility_default = { "pal_utility", "/Script/Pal.Default__PalUtility" },
}) do
    local field, path = library[1], library[2]
    Objects[method] = function(self)
        if not self:is_valid(self[field]) then
            local found = self.ue:static_find(path)
            self[field] = found.ok and found.value or nil
        end
        return self[field]
    end
end

-- The game's own time: it stands still while the game is paused.
function Objects:clock_now()
    if self:is_valid(self.player) then
        local statics = self:gameplay_statics_default()
        local ok, seconds = pcall(function() return statics:GetTimeSeconds(self.player) end)
        if ok and type(seconds) == "number" then
            return seconds
        end
    end
    return os.clock()
end

function Objects:load_class(package_name, class_name)
    local class = self.ue:static_find(package_name .. "." .. class_name)
    if not class.ok then
        class = self.ue:load_blueprint_class(package_name, class_name)
    end
    return class.ok and class.value or nil
end

function Objects:load_object(object_path)
    local object = self.ue:static_find(object_path)
    if not object.ok then
        self.ue:load_asset(object_path)
        object = self.ue:static_find(object_path)
    end
    return object.ok and object.value or nil
end

function Objects:world()
    if not self:is_valid(self.player) then
        return nil
    end
    local ok, world = pcall(function()
        return self.player:GetWorld()
    end)
    world = ok and unwrap(world) or nil
    return ok and self:is_valid(world) and world or nil
end

function Objects:movement_component(actor)
    if self:is_valid(actor) then
        local ok, component = pcall(function()
            return actor:GetCharacterMovement()
        end)
        if ok and self:is_valid(component) then
            return component
        end
        -- Cooked BlueprintGeneratedClass instances do not always publish the
        -- native accessor through UE4SS, but Character exposes the inherited
        -- component as a reflected property. The authored SCS/native name is
        -- kept as a second alias for this exact dedicated Blueprint.
        component = self:get_property(actor, "CharacterMovement")
            or self:get_property(actor, "CharMoveComp")
        if self:is_valid(component) then
            return component
        end
    end
    return self:get_component(actor, MOVEMENT_COMPONENT_CLASS)
end

function Objects:root_component(actor)
    local root = self:get_property(actor, "RootComponent")
    if self:is_valid(root) then
        return root
    end
    return self:capsule_component(actor)
end

function Objects:component_location(component)
    if not self:is_valid(component) then
        return nil
    end
    local ok, location = pcall(function()
        return component:K2_GetComponentLocation()
    end)
    return ok and copy_vector(location) or nil
end

function Objects:component_local_location(component, local_location)
    if not self:is_valid(component) or type(local_location) ~= "table" then
        return nil
    end
    local origin = self:component_location(component)
    local ok, forward, right, up = pcall(function()
        return copy_vector(component:GetForwardVector()),
            copy_vector(component:GetRightVector()),
            copy_vector(component:GetUpVector())
    end)
    if not ok or origin == nil or forward == nil or right == nil or up == nil then
        return nil
    end
    local x = tonumber(local_location.X)
    local y = tonumber(local_location.Y)
    local z = tonumber(local_location.Z)
    if x == nil or y == nil or z == nil then
        return nil
    end
    return add(
        origin,
        add(
            scaled(forward, x),
            add(scaled(right, y), scaled(up, z))
        )
    )
end

function Objects:attach_to_component(actor, component)
    if not self:is_valid(actor) or not self:is_valid(component) then
        return false
    end
    local none = self.ue:fname("None")
    if not none.ok then
        return false
    end
    local ok, attached = pcall(function()
        return actor:K2_AttachToComponent(
            component,
            none.value,
            2,
            2,
            2,
            false
        )
    end)
    return ok and attached ~= false
end

function Objects:detach(actor)
    if not self:is_valid(actor) then
        return true
    end
    local actor_detached = pcall(function()
        actor:K2_DetachFromActor(1, 1, 1)
    end)
    local component_detached = false
    local root = self:root_component(actor)
    if self:is_valid(root) then
        component_detached = pcall(function()
            root:K2_DetachFromComponent(1, 1, 1, false)
        end)
    end
    local observed, parent = reflected_call(actor, "GetAttachParentActor")
    parent = unwrap(parent)
    if observed then
        return not self:is_valid(parent)
    end
    return actor_detached or component_detached
end

function Objects:is_local_authority(player, controller)
    player = unwrap(player) or self.player
    controller = unwrap(controller) or self.player_controller
    if not self:is_valid(player) or not self:is_valid(controller) then
        return false
    end
    local authority_ok, authority = pcall(function()
        return player:HasAuthority()
    end)
    if not authority_ok or unwrap(authority) ~= true then
        return false
    end

    -- Listen-server/standalone controllers are both authoritative and local.
    -- A dedicated server also has authority over remote players, so authority
    -- alone is not permission to mutate a remote companion instance.
    local local_ok, local_controller = pcall(function()
        return controller:IsLocalController()
    end)
    if local_ok then
        return unwrap(local_controller) == true
    end

    -- Some UE4SS builds do not expose IsLocalController. Only the local
    -- controller owns PlayerInput, which is a safe fail-closed fallback on the
    -- settled game-thread preparation path.
    local input_ok, player_input = pcall(function()
        return unwrap(controller.PlayerInput)
    end)
    return input_ok and self:is_valid(player_input)
end

return Objects
