-- Putting the player and Zoe back as they were before the ride, whatever way it ended.
local Support = require("zsf.helicopter.support")
local unwrap = Support.unwrap

local Passengers = {}

-- In this order. `ride` tells how far it came:
--   "off"       the game has confirmed that the player is off,
--   "seated"    it never did: what the player still sits on is left alone,
--   "rejected"  the ride never started, so the game has not put Zoe down either.
local STEPS = {
    function(self) self:restore_mounted_sp_session(self.mounted_session) end,
    function(self, _, reason) self:restore_mounted_aim_speed_override(reason) end,
    function(self, _, reason) self:release_mounted_machinegun_context(reason) end,
    function(self, _, reason) self:release_weapon("player", reason) end,
    function(self) self:restore_mounted_camera_framing() end,
    function(self) self:restore_zoe_camera_collision() end,
    function(self) self:show_player() end,
    function(self, ride)
        if ride == "seated" then
            self:destroy_session_player_interact_sphere()
        else
            self:destroy_session_ride_marker()
        end
    end,
    function(self) self:restore_zoe_flight() end,
    -- After a ride the game's own collision result stays. While she is recalled the game keeps
    -- her switched off, and at the next summon it brings back her body and collision itself:
    -- doing it here would leave a second, solid Zoe standing in the air. Knocked out, she would
    -- stand up again.
    function(self, ride, reason)
        self:restore_zoe_state(ride ~= "rejected")
        if self.recalled == true or self:is_zoe_knocked_out() then
            return
        end
        if ride ~= "rejected" then
            self:restore_native_zoe_dismount_collision()
        end
        if ride == "off" then
            self:normalize_zoe_dismount_physics(reason)
        end
    end,
    function(self)
        if self.recalled == true then
            self.zoe_visual_snapshot = nil
        else
            self:show_zoe()
        end
    end,
    -- Her weapon last: a trigger her AI still holds would fire during the get-off, and before her
    -- aim is her own again it would hit the helicopter's last target.
    function(self, _, reason)
        self:release_ride_aim()
        self:release_weapon("zoe", reason)
    end,
    function(self, _, reason) self:quiesce_all_zoe_shooter_triggers(reason) end,
    function(self) self:restore_zoe_damage_rate() end,
}

-- What the ride never changed has nothing to put back, so this is right at any point of it.
-- Every step calls into the game, which can end this session in the middle of it; then the rest
-- is no longer ours and the result is false.
function Passengers:put_passengers_back(ride, reason)
    local context = self:capture_shooter_operation_context()
    for _, step in ipairs(STEPS) do
        step(self, ride, reason)
        if not self:is_shooter_operation_context_current(context) then
            return false
        end
    end
    self.boarding_destination = nil
    self.view_snapshot = nil
    self.pending_boarding = nil
    self.native_ride_lost_since = nil
    return true
end

function Passengers:restore_zoe_damage_rate()
    local rate = self.zoe_receive_damage_rate_snapshot
    self.zoe_receive_damage_rate_snapshot = nil
    self.mounted_damage_mode = nil
    if rate == nil then
        return
    end
    local parameter = self:cached_parameter(self.zoe, "zoe_parameter")
    if self:is_valid(parameter) then
        pcall(function() parameter.AdditionalEnemyReceiveDamageRate = rate end)
    end
end

-- When a ride is over, her movement must not be that of a flying Pal any more: the partner AI
-- would lift her again, and hanging in the air she only shoots where she aimed last. She walks
-- by nature, so a value for flying is never right, whatever was noted before the ride.
function Passengers:ground_zoe(reason)
    if not self:is_valid(self.zoe) then
        return
    end
    -- The last attempt, if her component was not available at the get-off. What still cannot be
    -- put back is kept for the next ride.
    self:restore_zoe_flight()
    local flying = self:movement_mode(self.zoe)
    if flying == "5" or flying:find("Flying") ~= nil then
        local forced = pcall(function()
            self:movement_component(self.zoe):SetMovementMode(1, 0)
        end)
        self.logger:emit("INFO", "helicopter_zoe_flight_failsafe_grounded", {
            forced = forced == true,
            previous_mode = flying,
            reason = reason,
        })
    end
    local parameter = self:zoe_static_parameter()
    local read, movement_type = pcall(function()
        return tostring(unwrap(parameter.MovementType))
    end)
    if read and (movement_type == "1" or movement_type:find("Fly") ~= nil) then
        local forced = pcall(function() parameter.MovementType = 0 end)
        self.logger:emit("INFO", "helicopter_zoe_movement_type_failsafe_grounded", {
            forced = forced == true,
            previous_type = movement_type,
            reason = reason,
        })
    end
end

return Passengers
