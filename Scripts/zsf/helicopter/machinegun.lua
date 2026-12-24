-- The gun of the helicopter: a copy of the stock rapid-fire component on Zoe, and a hidden mesh
-- that gives it the muzzle of the stock helicopter. Firing it is in gunfire.lua.
local Constants = require("zsf.helicopter.constants")
local Support = require("zsf.helicopter.support")
local CONFIG = Constants.CONFIG
local GUN_MESH = Constants.HELICOPTER_MACHINE_GUN_MESH_ASSET
local GUN_MUZZLE_SOCKET = Constants.HELICOPTER_MACHINE_GUN_MUZZLE_SOCKET
local GUN_CLASS = Constants.HELICOPTER_RAPID_WEAPON_CLASS
local GUN_CLASS_NAME = Constants.HELICOPTER_RAPID_WEAPON_CLASS_NAME
local GUN_PACKAGE = Constants.HELICOPTER_RAPID_WEAPON_PACKAGE
local MACHINEGUN_FIXED_DAMAGE = Constants.MACHINEGUN_FIXED_DAMAGE
local copy_vector, same_vector = Support.copy_vector, Support.same_vector
local non_nil, unwrap = Support.non_nil, Support.unwrap

local MachineGun = {}

local AIM_MESH_CLASS = "/Script/Engine.StaticMeshComponent"
-- Where the socket sits in the stock mesh.
local MUZZLE_OFFSET = { X = 346.2220925094973, Y = 0.0, Z = 0.000002342849256819825 }
local MUZZLE_TOLERANCE = 1.0
local COMPONENT_SPACE = 2

function MachineGun:load_machinegun_static_mesh()
    if not self:is_valid(self.machinegun_static_mesh) then
        self.machinegun_static_mesh = self:load_object(GUN_MESH)
    end
    return self.machinegun_static_mesh
end

-- A mesh component without its mesh answers with its own origin, and the bullets would start
-- inside the fuselage. So the socket has to be where the stock mesh has it.
function MachineGun:verify_machinegun_muzzle_socket(aim_mesh)
    local name = self.ue:fname(GUN_MUZZLE_SOCKET)
    if not name.ok then
        return false
    end
    local exists = self.ue:method(aim_mesh, "DoesSocketExist", nil, name.value)
    if not exists.ok or unwrap(exists.value) ~= true then
        return false
    end
    local socket = self.ue:method(
        aim_mesh, "GetSocketTransform", non_nil, name.value, COMPONENT_SPACE
    )
    local ok, offset = pcall(function() return copy_vector(socket.value.Translation) end)
    return ok and same_vector(offset, MUZZLE_OFFSET, MUZZLE_TOLERANCE)
end

-- Damage and rhythm are baked into the Blueprint. Another version of it must not fire.
function MachineGun:has_fixed_gun_values(gun)
    local expected = {
        Const_BulletAngle = CONFIG.machinegun_bullet_angle,
        Const_BulletSpeed = CONFIG.machinegun_bullet_speed,
        Const_ShootInterval = CONFIG.machinegun_shoot_interval,
        Const_WeaponDamage = MACHINEGUN_FIXED_DAMAGE,
    }
    return pcall(function()
        for name, value in pairs(expected) do
            assert(math.abs(tonumber(unwrap(gun[name])) - value) < 0.000001, name)
        end
    end)
end

-- Returns both components, as far as they were made, and what went wrong.
function MachineGun:build_machinegun()
    local gun_class = self:load_class(GUN_PACKAGE, GUN_CLASS_NAME)
    local aim_class = self:get_component_class(AIM_MESH_CLASS)
    local mesh = self:load_machinegun_static_mesh()
    if gun_class == nil or aim_class == nil or mesh == nil then
        return nil, nil, "machinegun_parts_not_loaded"
    end
    local aim_mesh = self:add_component(self.zoe, aim_class)
    if aim_mesh == nil then
        return nil, nil, "machinegun_aim_mesh_create_failed"
    end
    local hidden = pcall(function()
        aim_mesh:SetStaticMesh(mesh)
        aim_mesh:SetVisibility(false, true)
        aim_mesh:SetHiddenInGame(true, true)
        aim_mesh:SetCollisionEnabled(0)
        aim_mesh:SetGenerateOverlapEvents(false)
        aim_mesh:SetComponentTickEnabled(false)
    end)
    if not hidden then
        return aim_mesh, nil, "machinegun_aim_mesh_configure_failed"
    end
    if not self:verify_machinegun_muzzle_socket(aim_mesh) then
        return aim_mesh, nil, "machinegun_muzzle_socket_invalid"
    end
    local gun = self:add_component(self.zoe, gun_class)
    if gun == nil then
        return aim_mesh, nil, "machinegun_component_create_failed"
    end
    local ready = pcall(function()
        gun:SetGunMesh(aim_mesh)
        gun:ReleaseTrigger()
    end)
    if not ready then
        return aim_mesh, gun, "machinegun_component_configure_failed"
    end
    if not self:has_fixed_gun_values(gun) then
        return aim_mesh, gun, "machinegun_blueprint_stats_mismatch"
    end
    return aim_mesh, gun
end

function MachineGun:ensure_mounted_machinegun_component()
    if not self:is_valid(self.zoe) or not self:is_valid(self.helicopter_visual) then
        return false, "machinegun_owner_or_visual_unavailable"
    end
    if self:is_valid(self.mounted_machinegun_component)
        and self:is_valid(self.mounted_machinegun_aim_mesh)
    then
        return true, "machinegun_component_reused"
    end
    self:release_mounted_machinegun_context("machinegun_component_recreate")
    local aim_mesh, gun, failure = self:build_machinegun()
    if failure ~= nil then
        self:destroy_component(gun)
        self:destroy_component(aim_mesh)
        -- Tried again twice a second, but reported once.
        if self.machinegun_failure ~= failure then
            self.machinegun_failure = failure
            self.logger:emit("ERROR", "helicopter_machinegun_unavailable", { reason = failure })
        end
        return false, failure
    end
    self.mounted_machinegun_component = gun
    self.mounted_machinegun_aim_mesh = aim_mesh
    self.gun_jammed = false
    self.next_rocket_muzzle_index = 1
    self.logger:emit("INFO", "helicopter_machinegun_component_ready", {
        component_address = self:address(gun),
        component_class = GUN_CLASS,
        damage = MACHINEGUN_FIXED_DAMAGE,
        muzzle_mesh = GUN_MESH,
        shoot_interval = CONFIG.machinegun_shoot_interval,
    })
    return true, "machinegun_component_created"
end

-- Everything is let go of first. So nothing here touches an old object or a new ride, should one
-- of the calls into the game end this one.
function MachineGun:release_mounted_machinegun_context(reason)
    local context = self:capture_shooter_operation_context()
    self:stop_mounted_machinegun_fire(reason)
    if not self:is_shooter_operation_context_current(context) then
        return
    end
    local gun, aim_mesh = self.mounted_machinegun_component, self.mounted_machinegun_aim_mesh
    self.mounted_machinegun_component = nil
    self.mounted_machinegun_aim_mesh = nil
    local session = self.mounted_session
    if type(session) == "table" then
        session.combat_context_ready = false
    end
    self:destroy_component(gun)
    if self:is_shooter_operation_context_current(context) then
        self:destroy_component(aim_mesh)
    end
end

return MachineGun
