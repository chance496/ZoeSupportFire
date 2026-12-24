-- Player settings that affect the helicopter.
local Constants = require("zsf.helicopter.constants")
local CONFIG = Constants.CONFIG
local MACHINEGUN_FIXED_DAMAGE = Constants.MACHINEGUN_FIXED_DAMAGE
local STATES = Constants.STATES

local UserOptions = {}

-- 사용자 설정 반영(0.9.0): CONFIG 필드를 갱신한다. 확률·피해는 매
-- 사용 시 재판독이라 즉시, 수집 반경은 다음 탑승부터, 속도는 탑승
-- 중이면 여기서 즉시 재기입한다(응결 배수 유지; 이동 모드·정지류
-- 꼬리는 건드리지 않아 비행 중 히치가 없다).
function UserOptions:apply_user_tuning(values)
    if type(values) ~= "table" then
        return false
    end
    if tonumber(values.flight_speed) ~= nil then
        CONFIG.flight_speed = tonumber(values.flight_speed)
    end
    if tonumber(values.sprint_speed) ~= nil then
        CONFIG.flight_sprint_speed = tonumber(values.sprint_speed)
    end
    if tonumber(values.rocket_chance) ~= nil then
        CONFIG.bonus_rocket_chance = tonumber(values.rocket_chance)
    end
    if tonumber(values.rocket_damage) ~= nil then
        CONFIG.bonus_rocket_damage = tonumber(values.rocket_damage)
    end
    local live_speeds = false
    if self.state == STATES.MOUNTED
        and self:is_valid(self.zoe)
    then
        local movement = self:movement_component(self.zoe)
        if self:is_valid(movement) then
            local flight_speed, sprint_speed = self:mounted_flight_speeds()
            live_speeds = pcall(function()
                movement.OverrideFlySpeed = flight_speed
                movement.OverrideFlySprintSpeed = sprint_speed
                movement.FlySpeed_Default = flight_speed
                movement.FlySprintSpeed_Default = sprint_speed
            end)
            pcall(function() movement.MaxFlySpeed = flight_speed end)
            pcall(function() movement.SprintMaxSpeed = sprint_speed end)
            self.root.helicopter.mounted_flight_speed = flight_speed
            self.root.helicopter.mounted_sprint_speed = sprint_speed
        end
    end
    self.logger:emit("INFO", "helicopter_user_tuning_applied", {
        flight_speed = CONFIG.flight_speed,
        live_speeds = live_speeds,
        machinegun_damage = MACHINEGUN_FIXED_DAMAGE,
        machinegun_damage_option = "removed",
        machinegun_stats_source = "blueprint_cdo_fixed",
        rocket_chance = CONFIG.bonus_rocket_chance,
        rocket_damage = CONFIG.bonus_rocket_damage,
        sprint_speed = CONFIG.flight_sprint_speed,
    })
    return true
end

return UserOptions
