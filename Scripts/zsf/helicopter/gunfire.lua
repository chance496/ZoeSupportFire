-- Firing the mounted machine gun: the fire key, the aim and the shots.
local Constants = require("zsf.helicopter.constants")
local Support = require("zsf.helicopter.support")
local CONFIG = Constants.CONFIG
local MACHINEGUN_FIRE_KEY = Constants.MACHINEGUN_FIRE_KEY
local MACHINEGUN_FIXED_DAMAGE = Constants.MACHINEGUN_FIXED_DAMAGE
local STATES = Constants.STATES
local direction_transform = Support.direction_transform
local normalized_direction = Support.normalized_direction
local subtract = Support.subtract

local GunFire = {}

-- The loop turns more often than the gun shoots. That keeps the rhythm of the shots at any frame
-- rate, and after a late turn one missed shot is made up for.
local POLL_MS = 20
local SHOTS_PER_TURN = 2
-- Two clock readings of the same moment may differ by this much.
local CLOCK_TOLERANCE = 0.002
local FAILURE_LIMIT = 3

-- Turns the hidden muzzle towards the point the middle of the screen shows.
function GunFire:update_mounted_machinegun_aim()
    local aim_mesh = self.mounted_machinegun_aim_mesh
    if not self:is_valid(aim_mesh) then
        return false, "machinegun_aim_mesh_unavailable"
    end
    local muzzle = self:machinegun_guide_location()
    local view = self:capture_view_snapshot()
    local direction = nil
    if muzzle ~= nil and view ~= nil then
        view.aim_point, view.aim_point_source = self:trace_machinegun_aim_point(view)
        direction = normalized_direction(subtract(view.aim_point, muzzle))
    end
    if direction == nil then
        return false, "machinegun_aim_direction_unavailable"
    end
    local turned = self.ue:method(
        aim_mesh, "K2_SetWorldTransform", nil,
        direction_transform(muzzle, direction), false, {}, true
    )
    return turned.ok, turned.ok and direction or turned.code
end

-- The trigger, once per tick of the helicopter. The shots have their own loop.
function GunFire:update_mounted_machinegun_input(now)
    local fire = self.gun_fire
    if not self:mounted_machinegun_fire_input_down(now) then
        self.gun_jammed = false
        if fire ~= nil then
            self:stop_mounted_machinegun_fire("input_released")
        end
        return false
    end
    if self.gun_jammed then
        return false
    end
    local session = self.mounted_session
    if type(session) ~= "table" or session.combat_context_ready ~= true then
        if fire ~= nil then
            self:stop_mounted_machinegun_fire("combat_context_unavailable")
        end
        return false
    end
    if fire == nil then
        return self:start_mounted_machinegun_fire(now)
    end
    if now + CLOCK_TOLERANCE >= fire.next_rocket_at then
        fire.next_rocket_at = now + CONFIG.bonus_rocket_trial_interval
        self:try_bonus_rocket()
    end
    return true
end

-- Everything about one pull of the trigger is in one table. The loop has its own reference to it
-- and so notices at once when it belongs to a trigger that was released.
function GunFire:start_mounted_machinegun_fire(now)
    local component = self.mounted_machinegun_component
    if not self:is_valid(component) or not self:update_mounted_machinegun_aim() then
        return false
    end
    local fire = {
        component = component,
        failures = 0,
        next_rocket_at = now + CONFIG.bonus_rocket_trial_interval,
        next_shot_at = now + CONFIG.machinegun_shoot_interval,
        session = self.mounted_session,
        shots = 0,
        started_at = now,
    }
    self.gun_fire = fire
    local loop = self.actions:schedule_loop(
        MACHINEGUN_FIRE_KEY,
        POLL_MS,
        self.root:make_actor_token(self.root:next_action_id()),
        function() self:run_machinegun_turn(fire) end
    )
    if not loop.ok or loop.value == false then
        self:jam_machinegun("machinegun_fire_loop_schedule_failed", loop.code)
        return false
    end
    local sound = self:start_machinegun_sound()
    local view = self.view_snapshot or {}
    self.logger:emit("INFO", "helicopter_machinegun_trigger_pulled", {
        aim_point_source = view.aim_point_source,
        aim_rotation_source = view.rotation_source,
        component_address = self:address(component),
        damage = MACHINEGUN_FIXED_DAMAGE,
        poll_interval_ms = POLL_MS,
        rocket_trial_interval = CONFIG.bonus_rocket_trial_interval,
        shoot_interval = CONFIG.machinegun_shoot_interval,
        sound_started = sound.ok,
    })
    return true
end

function GunFire:is_gun_firing(fire)
    local session = fire.session
    return self.gun_fire == fire
        and fire.retired ~= true
        and self.state == STATES.MOUNTED
        and self.mounted_session == session
        and session.phase == STATES.MOUNTED
        and self.mounted_machinegun_component == fire.component
end

-- One turn of the fire loop.
function GunFire:run_machinegun_turn(fire)
    if self.gun_fire ~= fire or fire.retired then
        return
    end
    if not self:is_gun_firing(fire) then
        self:stop_mounted_machinegun_fire("fire_loop_context_stale")
        return
    end
    local now = self:clock_now()
    if now + CLOCK_TOLERANCE < fire.next_shot_at then
        return
    end
    if not self:mounted_machinegun_fire_input_down(now) then
        self:stop_mounted_machinegun_fire("input_released")
        return
    end
    if not self:update_mounted_machinegun_aim() then
        self:stop_mounted_machinegun_fire("aim_unavailable")
        return
    end
    for _ = 1, SHOTS_PER_TURN do
        -- A shot can end the ride.
        if not self:is_gun_firing(fire) or not self:shoot_machinegun(fire) then
            return
        end
        fire.next_shot_at = fire.next_shot_at + CONFIG.machinegun_shoot_interval
        if now + CLOCK_TOLERANCE < fire.next_shot_at then
            return
        end
    end
    fire.next_shot_at = now + CONFIG.machinegun_shoot_interval
end

function GunFire:shoot_machinegun(fire)
    local shot = self.ue:method(fire.component, "ShootBullet", nil)
    if shot.ok then
        fire.failures = 0
        fire.shots = fire.shots + 1
        return true
    end
    fire.failures = fire.failures + 1
    if fire.failures == 1 then
        self.logger:emit("WARN", "helicopter_machinegun_shootbullet_failed", {
            code = shot.code,
            failure_limit = FAILURE_LIMIT,
        })
    end
    if fire.failures >= FAILURE_LIMIT then
        self:jam_machinegun("shootbullet_dispatch_failed", shot.code)
    end
    return false
end

-- The gun does not work. It is not tried again until the key is released.
function GunFire:jam_machinegun(reason, code)
    self.gun_jammed = true
    self.logger:emit("WARN", "helicopter_machinegun_jammed", { code = code, reason = reason })
    self:stop_mounted_machinegun_fire(reason)
end

function GunFire:stop_mounted_machinegun_fire(reason)
    local fire = self.gun_fire
    self.gun_fire = nil
    if fire ~= nil then
        self.actions:cancel(MACHINEGUN_FIRE_KEY, reason)
    end
    local component = self.mounted_machinegun_component
    if self:is_valid(component) then
        self.ue:method(component, "ReleaseTrigger", nil)
    end
    self:stop_machinegun_sound(reason)
    if fire ~= nil then
        self.logger:emit("INFO", "helicopter_machinegun_trigger_released", {
            reason = reason,
            seconds = self:clock_now() - fire.started_at,
            shots = fire.shots,
        })
    end
end

return GunFire
