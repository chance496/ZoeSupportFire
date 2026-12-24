-- What a ride adds to Zoe: the ride marker and the aim the game steers for the rider.
local Constants = require("zsf.helicopter.constants")
local Support = require("zsf.helicopter.support")
local CONFIG = Constants.CONFIG
local spawn_transform = Support.spawn_transform

local RideLink = {}

local RIDE_MARKER_COMPONENT_CLASS =
    "/Script/Pal.PalRideMarkerComponent"

function RideLink:create_session_ride_marker()
    if not self:is_valid(self.zoe) then
        return nil
    end
    if self:is_valid(self.ride_marker) then
        return self.ride_marker
    end

    -- Reuse a marker supplied by the current game build or another compatible
    -- mod. Only create a transient marker when GrassBoss has none of its own.
    local existing = self:get_component(self.zoe, RIDE_MARKER_COMPONENT_CLASS)
    if self:is_valid(existing) then
        self.ride_marker = existing
        self.ride_marker_created = false
        return existing
    end

    local marker_class = self:get_component_class(RIDE_MARKER_COMPONENT_CLASS)
    if marker_class == nil then
        self.logger:emit("ERROR", "helicopter_ride_marker_class_unavailable", {})
        return nil
    end
    local transform = spawn_transform(
        {
            X = CONFIG.ride_marker_offset_x,
            Y = CONFIG.ride_marker_offset_y,
            Z = CONFIG.ride_marker_offset_z,
        },
        { Pitch = 0.0, Yaw = CONFIG.ride_marker_yaw, Roll = 0.0 }
    )
    local marker, created = self:add_component(self.zoe, marker_class, transform)
    if marker == nil then
        self.logger:result("ERROR", "helicopter_ride_marker_create_failed", created)
        return nil
    end
    local attached_to_main_mesh = false
    local configured = pcall(function()
        -- EPalRidePositionType::BiggerHorseRide selects the stock large-mount
        -- rider pose. The actor remains Zoe, so native movement, controller,
        -- rider state and camera all keep the normal Pal ownership chain.
        marker.RidePositionType = 2
        marker.bIsAdjustRotation = false
        marker.bIsFixScale = true
        marker.bDisableRide = false
        marker.bDisableLookAtByRide = false
        marker.bDisableFullBodyIK_UniqueRide = false
        marker:SetCollisionEnabled(0)
        marker:SetGenerateOverlapEvents(false)
    end)
    if not configured or not self:is_valid(marker) then
        self:destroy_component(marker)
        self.logger:emit("ERROR", "helicopter_ride_marker_configure_failed", {})
        return nil
    end
    local main_mesh = nil
    pcall(function() main_mesh = self.zoe:GetMainMesh() end)
    if self:is_valid(main_mesh) then
        local spine_socket = self.ue:fname("spine_03")
        if spine_socket.ok then
            pcall(function()
                attached_to_main_mesh = marker:K2_AttachToComponent(
                    main_mesh,
                    spine_socket.value,
                    2,
                    2,
                    2,
                    false
                ) ~= false
            end)
        end
    end
    local transform_set = pcall(function()
        marker:K2_SetRelativeTransform(transform, false, {}, true)
    end)
    if not transform_set then
        self:destroy_component(marker)
        self.logger:emit("ERROR", "helicopter_ride_marker_transform_failed", {})
        return nil
    end
    self.ride_marker = marker
    self.ride_marker_created = true
    self.logger:emit("INFO", "helicopter_transient_ride_marker_ready", {
        owner = "zoe_instance",
        ride_position_type = "BiggerHorseRide",
        socket = "spine_03",
        socket_attached = attached_to_main_mesh,
    })
    return marker
end

function RideLink:destroy_session_ride_marker()
    self:destroy_session_player_interact_sphere()
    local marker = self.ride_marker
    local created = self.ride_marker_created == true
    self.ride_marker = nil
    self.ride_marker_created = false
    if created and self:is_valid(marker) then
        -- Native GetOff owns the riding transition. Cleanup must not emit
        -- another SetRidingFlag event after the marker has lost its rider.
        -- Detach before destruction to avoid a remnant on recall/redeploy.
        pcall(function() marker:SetVisibility(false, false) end)
        pcall(function() marker:SetHiddenInGame(true, false) end)
        pcall(function()
            marker:K2_DetachFromComponent(1, 1, 1, false)
        end)
        local destroy_dispatched = pcall(function()
            marker:K2_DestroyComponent(marker)
        end)
        self.logger:emit("INFO", "helicopter_transient_ride_marker_destroyed", {
            destroy_dispatched = destroy_dispatched,
        })
    end
end

-- During a ride the game steers her aim through an override, and it leaves that switched on when the
-- player gets off (seen at every get-off): her rifle would go on hitting the helicopter's last target.
function RideLink:release_ride_aim()
    local parameter = self:cached_parameter(self.zoe, "zoe_parameter")
    if self.ue:member(parameter, "IsOverrideTarget").value ~= true then
        return
    end
    local released = self.ue:method(parameter, "SetIsOverrideTarget", nil, false)
    self.logger:result(
        released.ok and "INFO" or "WARN", "helicopter_ride_aim_released", released
    )
end

return RideLink
