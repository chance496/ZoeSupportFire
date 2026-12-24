-- Camera framing, view direction and attachment points.
local Constants = require("zsf.helicopter.constants")
local Support = require("zsf.helicopter.support")
local CONFIG = Constants.CONFIG
local MOUNTED_CAMERA_FLAG = Constants.MOUNTED_CAMERA_FLAG
local SHOOTER_SPRING_ARM_COMPONENT_CLASS =
    Constants.SHOOTER_SPRING_ARM_COMPONENT_CLASS
local add, copy_vector = Support.add, Support.copy_vector
local distance = Support.distance
local scaled, unwrap = Support.scaled, Support.unwrap

local View = {}

local CAMERA_COLLISION_CHANNEL = 4
local COLLISION_RESPONSE_IGNORE = 0

function View:read_view_rotation()
    if self:is_valid(self.player_controller) then
        local ok, rotation = pcall(function()
            return self.player_controller:GetControlRotation()
        end)
        if ok and rotation ~= nil
            and type(rotation.Pitch) == "number"
            and type(rotation.Yaw) == "number"
        then
            return {
                Pitch = rotation.Pitch,
                Yaw = rotation.Yaw,
                Roll = type(rotation.Roll) == "number" and rotation.Roll or 0.0,
            }
        end
    end
    local rotation = self:get_rotation(self.player)
        or self:get_rotation(self.zoe)
    if rotation == nil then
        return { Pitch = 0.0, Yaw = 0.0, Roll = 0.0 }
    end
    return {
        Pitch = type(rotation.Pitch) == "number" and rotation.Pitch or 0.0,
        Yaw = type(rotation.Yaw) == "number" and rotation.Yaw or 0.0,
        Roll = type(rotation.Roll) == "number" and rotation.Roll or 0.0,
    }
end

function View:view_yaw()
    return self:read_view_rotation().Yaw
end

-- Where the camera is and where it looks. What the player controls may point elsewhere.
function View:camera_view()
    local manager = self:get_property(self.player_controller, "PlayerCameraManager")
    if manager ~= nil then
        local ok, location, rotation = pcall(function()
            local turned = manager:GetCameraRotation()
            return copy_vector(manager:GetCameraLocation()),
                { Pitch = turned.Pitch, Yaw = turned.Yaw, Roll = turned.Roll or 0.0 }
        end)
        if ok and type(rotation.Pitch) == "number" and type(rotation.Yaw) == "number" then
            return location, rotation, "player_camera_manager"
        end
    end
    return self:get_location(self.player), self:read_view_rotation(),
        "controller_rotation_fallback"
end

-- Whether something stands between two points, and the game's record of it. nil when it did not tell.
function View:trace_line(from, to)
    local system = self:kismet_system_default()
    if system == nil then
        return nil
    end
    local ignored = {}
    for _, name in ipairs({ "player", "zoe", "controller_actor" }) do
        if self:is_valid(self[name]) then
            ignored[#ignored + 1] = self[name]
        end
    end
    local record = {}
    local ok, blocked = pcall(function()
        return system:LineTraceSingle(
            self.player,
            from,
            to,
            0,
            true,
            ignored,
            0,
            record,
            true,
            { R = 0, G = 255, B = 0, A = 255 },
            { R = 255, G = 0, B = 0, A = 255 },
            0.0
        )
    end)
    if not ok then
        return nil
    end
    return blocked == true, record
end

-- The first thing the view meets, or a point far away along it.
function View:trace_machinegun_aim_point(view)
    local far = view.aim_point
    local blocked, out_hit = self:trace_line(view.camera_location, far)
    if blocked == nil then
        return far, "camera_ray_trace_failed"
    end
    if blocked == true then
        local read, hit = pcall(function()
            return copy_vector(unwrap(out_hit.ImpactPoint) or unwrap(out_hit.Location))
        end)
        if read and hit ~= nil and type(hit.X) == "number"
            and distance(hit, view.camera_location) >= 100.0
        then
            return hit, "camera_visibility_trace_hit"
        end
    end
    return far, "camera_ray_no_hit"
end

function View:capture_view_snapshot()
    local location, rotation, source = self:camera_view()
    if location == nil then
        self.view_snapshot = nil
        return nil
    end
    local pitch, yaw = math.rad(rotation.Pitch), math.rad(rotation.Yaw)
    local direction = {
        X = math.cos(pitch) * math.cos(yaw),
        Y = math.cos(pitch) * math.sin(yaw),
        Z = math.sin(pitch),
    }
    self.view_snapshot = {
        aim_point = add(location, scaled(direction, CONFIG.camera_aim_distance)),
        camera_location = location,
        direction = direction,
        rotation = rotation,
        rotation_source = source,
    }
    return self.view_snapshot
end

function View:mounted_camera_candidates()
    local actors = { self.player, self.zoe }
    if self:is_valid(self.player_controller) then
        local ok, view_target = pcall(function()
            return unwrap(self.player_controller:GetViewTarget())
        end)
        if ok and self:is_valid(view_target) then
            actors[#actors + 1] = view_target
        end
    end
    local booms = {}
    local addresses = {}
    for _, actor in ipairs(actors) do
        local boom = self:get_component(
            actor,
            SHOOTER_SPRING_ARM_COMPONENT_CLASS
        )
        local address = self:is_valid(boom) and self:address(boom) or nil
        if address ~= nil and not addresses[address] then
            addresses[address] = true
            booms[#booms + 1] = boom
        end
    end
    return booms
end

function View:apply_mounted_camera_framing()
    self:restore_mounted_camera_framing()
    local booms = self:mounted_camera_candidates()
    if #booms == 0 then
        self.logger:emit("WARN", "helicopter_mounted_camera_boom_unavailable", {})
        return false
    end
    local flag = self.ue:fname(MOUNTED_CAMERA_FLAG)
    if not flag.ok then
        return false
    end
    local offset = {
        flagName = flag.value,
        Priority = CONFIG.mounted_camera_priority,
        CameraOffset = {
            ArmLength = CONFIG.mounted_camera_arm_length,
            CameraOffset = {
                X = 0.0,
                Y = 0.0,
                Z = CONFIG.mounted_camera_vertical_offset,
            },
            CameraInterpTime = CONFIG.mounted_camera_interp_seconds,
            EndCameraInterpTime = CONFIG.mounted_camera_interp_seconds,
        },
    }
    local applied_booms = {}
    for _, boom in ipairs(booms) do
        local applied = pcall(function()
            boom:RegisterAdditionalOffset(offset)
            boom:ResetCameraInterp()
        end)
        if applied then
            applied_booms[#applied_booms + 1] = boom
        end
    end
    if #applied_booms == 0 then
        return false
    end
    self.mounted_camera_booms = applied_booms
    self.mounted_camera_framing_active = true
    self.logger:emit("INFO", "helicopter_mounted_camera_framing_applied", {
        arm_length = CONFIG.mounted_camera_arm_length,
        boom_count = #applied_booms,
        vertical_offset = CONFIG.mounted_camera_vertical_offset,
    })
    return true
end

function View:restore_mounted_camera_framing()
    local booms = self.mounted_camera_booms or {}
    local active = self.mounted_camera_framing_active == true
    self.mounted_camera_booms = {}
    self.mounted_camera_framing_active = false
    if not active or #booms == 0 then
        return false
    end
    local flag = self.ue:fname(MOUNTED_CAMERA_FLAG)
    if not flag.ok then
        return false
    end
    local restored_count = 0
    for _, boom in ipairs(booms) do
        if self:is_valid(boom) then
            local restored = pcall(function()
                boom:UnregisterAdditionalOffset(flag.value)
                boom:ResetCameraInterp()
            end)
            if restored then
                restored_count = restored_count + 1
            end
        end
    end
    if restored_count > 0 then
        self.logger:emit("INFO", "helicopter_mounted_camera_framing_restored", {
            boom_count = restored_count,
        })
    end
    return restored_count > 0
end

function View:ignore_zoe_camera_collision()
    self:restore_zoe_camera_collision()
    local capsule = self:capsule_component(self.zoe)
    if not self:is_valid(capsule) then
        return false
    end
    local previous = nil
    local read_ok = pcall(function()
        previous = capsule:GetCollisionResponseToChannel(
            CAMERA_COLLISION_CHANNEL
        )
    end)
    if not read_ok or type(previous) ~= "number" then
        return false
    end
    if previous == COLLISION_RESPONSE_IGNORE then
        return true
    end
    local changed = pcall(function()
        capsule:SetCollisionResponseToChannel(
            CAMERA_COLLISION_CHANNEL,
            COLLISION_RESPONSE_IGNORE
        )
    end)
    if not changed then
        return false
    end
    self.zoe_camera_collision_snapshot = {
        component = capsule,
        response = previous,
    }
    return true
end

function View:restore_zoe_camera_collision()
    local snapshot = self.zoe_camera_collision_snapshot
    self.zoe_camera_collision_snapshot = nil
    if type(snapshot) ~= "table"
        or not self:is_valid(snapshot.component)
        or type(snapshot.response) ~= "number"
    then
        return false
    end
    return pcall(function()
        snapshot.component:SetCollisionResponseToChannel(
            CAMERA_COLLISION_CHANNEL,
            snapshot.response
        )
    end)
end

return View
