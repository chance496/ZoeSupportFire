-- Steering, speed and heading of the mounted helicopter.
local Constants = require("zsf.helicopter.constants")
local Support = require("zsf.helicopter.support")
local CONFIG = Constants.CONFIG
local STATIC_PARAMETER_COMPONENT_CLASS =
    Constants.STATIC_PARAMETER_COMPONENT_CLASS
local reflected_call = Support.reflected_call
local reflected_value_text = Support.reflected_value_text
local unwrap = Support.unwrap

local Flight = {}

function Flight:apply_mounted_aim_speed_override()
    if type(self.ride_aim_speed_rate_snapshot) == "table" then
        return true
    end
    local setting = self:pal_game_setting_default()
    if not self:is_valid(setting) then
        return false
    end
    local original = nil
    local read_ok = pcall(function()
        original = tonumber(unwrap(setting.AimingSpeedRateInRide))
    end)
    if not read_ok or original == nil then
        return false
    end
    local changed = pcall(function()
        setting.AimingSpeedRateInRide = 1.0
    end)
    if not changed then
        return false
    end
    self.ride_aim_speed_rate_snapshot = {
        object = setting,
        value = original,
    }
    self.logger:emit("INFO", "helicopter_mounted_aim_speed_unrestricted", {
        original_rate = original,
        mounted_rate = 1.0,
    })
    return true
end

function Flight:restore_mounted_aim_speed_override(reason)
    local snapshot = self.ride_aim_speed_rate_snapshot
    self.ride_aim_speed_rate_snapshot = nil
    if type(snapshot) ~= "table" or snapshot.value == nil then
        return false
    end
    -- This setting belongs to the shared game CDO. A different riding mod can
    -- take it over during our session; only undo the value we still own.
    local readable, current = pcall(function()
        if not self:is_valid(snapshot.object) then return nil end
        return tonumber(unwrap(snapshot.object.AimingSpeedRateInRide))
    end)
    if not readable or current ~= 1.0 then
        self.logger:emit("INFO", "helicopter_mounted_aim_speed_restore_skipped", {
            reason = reason or "unspecified",
            ownership = readable and current ~= nil
                and "external_value" or "unreadable",
        })
        return false
    end
    local restored = self:is_valid(snapshot.object) and pcall(function()
        snapshot.object.AimingSpeedRateInRide = snapshot.value
    end)
    self.logger:emit(
        restored and "INFO" or "WARN",
        restored and "helicopter_mounted_aim_speed_restored"
            or "helicopter_mounted_aim_speed_restore_failed",
        {
            rate = snapshot.value,
            reason = reason or "unspecified",
        }
    )
    return restored
end

function Flight:snapshot_zoe_flight(movement, static_parameter)
    -- 이전 복원이 아직 소비하지 못한 스냅샷이 있으면 덮어쓰지 않는다.
    -- 재탑승 시점의 관찰값은 이미 비행 상태(MovementType=Fly, mode=5)일 수
    -- 있고, 그걸 원본으로 저장하면 복원이 '비행'을 충실히 복원해 조이가
    -- 영구 체공한다 (2026-08-17 보고: 공중 고착 + 마지막 조준점 사격).
    if type(self.zoe_movement_snapshot) == "table" then
        self.logger:emit("WARN", "helicopter_zoe_flight_snapshot_preserved", {
            reason = "previous_restore_not_consumed",
        })
        return
    end
    local snapshot = {}
    pcall(function() snapshot.movement_type = static_parameter.MovementType end)
    pcall(function() snapshot.override_fly_speed = movement.OverrideFlySpeed end)
    pcall(function()
        snapshot.override_fly_sprint_speed = movement.OverrideFlySprintSpeed
    end)
    -- PalCharacterMovementComponent::SetupDatabaseSpeed copies the Pal data
    -- table values into these two fields during Ride(). GetMaxSpeed reads the
    -- copied values on the current game build, not OverrideFlySpeed directly.
    pcall(function() snapshot.fly_speed_default = movement.FlySpeed_Default end)
    pcall(function()
        snapshot.fly_sprint_speed_default = movement.FlySprintSpeed_Default
    end)
    pcall(function()
        snapshot.descent_multiplier = movement.FlyingRideDescentSpeedMultiplier
    end)
    pcall(function()
        snapshot.orient_to_movement = movement.bOrientRotationToMovement
    end)
    pcall(function() snapshot.max_fly_speed = movement.MaxFlySpeed end)
    pcall(function() snapshot.sprint_max_speed = movement.SprintMaxSpeed end)
    pcall(function() snapshot.max_acceleration = movement.MaxAcceleration end)
    pcall(function()
        snapshot.sprint_max_acceleration = movement.SprintMaxAcceleration
    end)
    pcall(function()
        snapshot.braking_deceleration_flying =
            movement.BrakingDecelerationFlying
    end)
    pcall(function() snapshot.movement_mode = movement.MovementMode end)
    pcall(function()
        snapshot.custom_movement_mode = movement.CustomMovementMode
    end)
    -- 이 스냅샷을 만든 세션의 표식. finish_session 의 하차 복원 게이트가
    -- "이번 세션이 실제로 만든" 스냅샷과 이전 세션에서 보존된 스냅샷을
    -- 구분하는 데 쓴다.
    snapshot.owner_session_token = tostring(self.session_token)
    self.zoe_movement_snapshot = snapshot
end

function Flight:configure_zoe_as_flying_mount(
    movement,
    static_parameter
)
    if not self:is_valid(movement) or not self:is_valid(static_parameter) then
        return false
    end
    self:snapshot_zoe_flight(movement, static_parameter)
    -- EPalMonsterMovementType::Fly. From this point PalPlayerController and
    -- BP_ActionRideBase own every movement axis, landing/takeoff transition,
    -- and the normal ride camera. We never force Flying again from a timer.
    local movement_type_ok = pcall(function()
        static_parameter.MovementType = 1
    end)
    if not movement_type_ok then
        -- 스냅샷이 방금 만든 것이면 아무것도 안 바뀐 상태의 되쓰기라
        -- 무해하고, 이전 세션에서 보존된 것이면 미해결 오염을 여기서
        -- 되돌린다. 폐기하면 원본이 영구 소실된다.
        self:restore_zoe_flight()
        return false
    end
    local mode_ok = pcall(function()
        movement:StopMovementImmediately()
        movement:SetMovementMode(5, 0)
    end)
    if not mode_ok then
        self:restore_zoe_flight()
        return false
    end
    return true
end

function Flight:read_condensation_level()
    local parameter = self:cached_parameter(self.zoe, "zoe_parameter")
    if not self:is_valid(parameter) then
        return 0
    end
    local individual = nil
    for _, method_name in ipairs({
        "GetIndividualParameter",
        "TryGetIndividualParameter",
    }) do
        local ok, value = reflected_call(parameter, method_name)
        value = unwrap(value)
        if ok and self:is_valid(value) then
            individual = value
            break
        end
    end
    if not self:is_valid(individual) then
        return 0
    end
    local ok, rank = reflected_call(individual, "GetRank")
    if not ok then
        return 0
    end
    rank = tonumber(unwrap(rank))
    if rank == nil then
        return 0
    end
    return math.max(
        0,
        math.min(
            CONFIG.condensation_max_level,
            math.floor(rank) - 1
        )
    )
end

function Flight:mounted_flight_speeds()
    local level = self:read_condensation_level()
    local multiplier = 1.0 + CONFIG.condensation_speed_rate * level
    return math.floor(CONFIG.flight_speed * multiplier + 0.5),
        math.floor(CONFIG.flight_sprint_speed * multiplier + 0.5),
        level
end

function Flight:apply_zoe_flight_tuning(movement)
    if not self:is_valid(movement) then
        return false
    end
    local flight_speed, sprint_speed, condensation_level =
        self:mounted_flight_speeds()
    self.root.helicopter.condensation_level = condensation_level
    self.root.helicopter.mounted_flight_speed = flight_speed
    self.root.helicopter.mounted_sprint_speed = sprint_speed
    -- Ride() initializes the Pal movement action and may refresh its cached
    -- database speeds. Apply the helicopter caps exactly once *after* native
    -- Ride has been confirmed, so they cannot be overwritten during boarding.
    local required_ok = pcall(function()
        movement.OverrideFlySpeed = flight_speed
        movement.OverrideFlySprintSpeed = sprint_speed
        -- Ride() just refreshed these database-backed runtime caches (420/500
        -- for GrassBoss in the current build). Update them once here so native
        -- GetMaxSpeed resolves the rank-scaled values without a timer.
        movement.FlySpeed_Default = flight_speed
        movement.FlySprintSpeed_Default = sprint_speed
        movement.FlyingRideDescentSpeedMultiplier =
            CONFIG.flight_descent_multiplier
        -- The proxy root ignores Zoe rotation, so stock landing/ride code may
        -- freely change the Pal root without snapping the helicopter visual.
        movement.bOrientRotationToMovement = false
    end)
    if not required_ok then
        return false
    end
    -- Keep CharacterMovement acceleration and braking instead of driving
    -- velocity from Lua. MaxFlySpeed/SprintMaxSpeed are engine-level fallbacks
    -- for paths that do not consult Pal's OverrideFly* values.
    pcall(function() movement.MaxFlySpeed = flight_speed end)
    pcall(function() movement.SprintMaxSpeed = sprint_speed end)
    pcall(function() movement.MaxAcceleration = CONFIG.flight_acceleration end)
    pcall(function()
        movement.SprintMaxAcceleration = CONFIG.flight_sprint_acceleration
    end)
    pcall(function()
        movement.BrakingDecelerationFlying =
            CONFIG.flight_braking_deceleration
    end)

    -- Ride() can put the Pal back into MOVE_Walking after the pre-Ride setup.
    -- Confirm MOVE_Flying once, here, after Ride has succeeded. Landing later
    -- remains entirely vanilla; no tick or watchdog ever forces this again.
    local mode_ok = pcall(function()
        movement:StopMovementImmediately()
        movement:SetMovementMode(5, 0)
    end)
    if not mode_ok then
        return false
    end

    local observed = {
        braking = "<unavailable>",
        max_acceleration = "<unavailable>",
        max_speed = "<unavailable>",
        fly_speed_default = "<unavailable>",
        fly_sprint_speed_default = "<unavailable>",
        override_speed = "<unavailable>",
        override_sprint_speed = "<unavailable>",
        sprint_acceleration = "<unavailable>",
        movement_mode = "<unavailable>",
        walk_speed_multiplier = "<unavailable>",
    }
    pcall(function() observed.max_speed = movement:GetMaxSpeed() end)
    pcall(function()
        observed.walk_speed_multiplier = movement:GetWalkSpeedMultiplier()
    end)
    pcall(function()
        observed.max_acceleration = movement:GetMaxAcceleration()
    end)
    pcall(function()
        observed.braking = movement:GetMaxBrakingDeceleration()
    end)
    pcall(function() observed.override_speed = movement.OverrideFlySpeed end)
    pcall(function()
        observed.override_sprint_speed = movement.OverrideFlySprintSpeed
    end)
    pcall(function() observed.fly_speed_default = movement.FlySpeed_Default end)
    pcall(function()
        observed.fly_sprint_speed_default = movement.FlySprintSpeed_Default
    end)
    pcall(function()
        observed.sprint_acceleration = movement.SprintMaxAcceleration
    end)
    pcall(function()
        observed.movement_mode = reflected_value_text(movement.MovementMode)
    end)
    observed.condensation_level = condensation_level
    observed.expected_normal_speed = flight_speed
    observed.expected_sprint_speed = sprint_speed
    self.logger:emit("INFO", "helicopter_flight_tuning_applied", observed)
    local observed_max_speed = tonumber(unwrap(observed.max_speed))
    -- The slowdown of an aim that ended with the block of her weapon can still show here.
    local slowdown = math.min(
        1.0, tonumber(unwrap(observed.walk_speed_multiplier)) or 1.0
    )
    if observed_max_speed == nil
        or observed_max_speed < flight_speed * slowdown - 0.5
    then
        -- Keep this diagnostic non-fatal so a binding/readback problem never
        -- ejects an otherwise valid rider. The cache fields above are the
        -- authoritative fix; the motion sampler provides a second live proof.
        self.logger:emit("WARN", "helicopter_flight_tuning_readback_mismatch", {
            expected_normal_speed = flight_speed,
            observed_max_speed = observed.max_speed,
            observed_movement_mode = observed.movement_mode,
        })
    end
    return true
end

-- Zoe's component with her way of moving, looked for again when the known one is gone.
function Flight:zoe_static_parameter()
    if not self:is_valid(self.static_parameter) then
        self.static_parameter =
            self:get_component(self.zoe, STATIC_PARAMETER_COMPONENT_CLASS)
    end
    return self.static_parameter
end

function Flight:restore_zoe_flight()
    local snapshot = self.zoe_movement_snapshot
    if type(snapshot) ~= "table" then
        return false
    end
    local movement = self:movement_component(self.zoe)
    local static_parameter = self:zoe_static_parameter()
    -- 가드를 통과하기 전에는 스냅샷을 소비하지 않는다. 먼저 지우면
    -- 일시적으로 무효한 컴포넌트 때문에 복원 기회가 영구히 사라져 조이가
    -- 비행 모드에 갇힌 채 체공·저속낙하한다 (2026-08-17 보고).
    if not self:is_valid(movement) or not self:is_valid(static_parameter) then
        self.logger:emit("WARN", "helicopter_zoe_flight_restore_deferred", {
            movement_valid = self:is_valid(movement) == true,
            static_parameter_valid = self:is_valid(static_parameter) == true,
        })
        return false
    end
    self.zoe_movement_snapshot = nil
    local restored = true
    local function restore(callback)
        if not pcall(callback) then
            restored = false
        end
    end
    -- 소독: 조이는 지상 인간 NPC 라 '비행'이 올바른 원본일 수 없다.
    -- 복원이 어긋난 세션의 관찰값이 스냅샷에 섞여 들어와도(비행 타입,
    -- 비행 모드) 여기서 지상값으로 바로잡는다.
    local restore_type = snapshot.movement_type
    if restore_type ~= nil then
        local type_text = tostring(restore_type)
        if restore_type == 1 or type_text == "1"
            or type_text:find("Fly") ~= nil
        then
            restore_type = 0
        end
    end
    local restore_mode = snapshot.movement_mode
    if restore_mode ~= nil then
        local mode_text = tostring(restore_mode)
        if restore_mode == 5 or mode_text == "5"
            or mode_text:find("Flying") ~= nil
        then
            restore_mode = 1
        end
    end
    if restore_type ~= nil then
        restore(function()
            static_parameter.MovementType = restore_type
        end)
    end
    if snapshot.override_fly_speed ~= nil then
        restore(function()
            movement.OverrideFlySpeed = snapshot.override_fly_speed
        end)
    end
    if snapshot.override_fly_sprint_speed ~= nil then
        restore(function()
            movement.OverrideFlySprintSpeed = snapshot.override_fly_sprint_speed
        end)
    end
    if snapshot.fly_speed_default ~= nil then
        restore(function()
            movement.FlySpeed_Default = snapshot.fly_speed_default
        end)
    end
    if snapshot.fly_sprint_speed_default ~= nil then
        restore(function()
            movement.FlySprintSpeed_Default = snapshot.fly_sprint_speed_default
        end)
    end
    if snapshot.descent_multiplier ~= nil then
        restore(function()
            movement.FlyingRideDescentSpeedMultiplier = snapshot.descent_multiplier
        end)
    end
    if snapshot.orient_to_movement ~= nil then
        restore(function()
            movement.bOrientRotationToMovement = snapshot.orient_to_movement
        end)
    end
    if snapshot.max_fly_speed ~= nil then
        restore(function() movement.MaxFlySpeed = snapshot.max_fly_speed end)
    end
    if snapshot.sprint_max_speed ~= nil then
        restore(function() movement.SprintMaxSpeed = snapshot.sprint_max_speed end)
    end
    if snapshot.max_acceleration ~= nil then
        restore(function() movement.MaxAcceleration = snapshot.max_acceleration end)
    end
    if snapshot.sprint_max_acceleration ~= nil then
        restore(function()
            movement.SprintMaxAcceleration = snapshot.sprint_max_acceleration
        end)
    end
    if snapshot.braking_deceleration_flying ~= nil then
        restore(function()
            movement.BrakingDecelerationFlying =
                snapshot.braking_deceleration_flying
        end)
    end
    restore(function()
        movement:SetMovementMode(
            restore_mode or 1,
            snapshot.custom_movement_mode or 0
        )
    end)
    self.logger:emit(restored and "INFO" or "WARN",
        "helicopter_zoe_flight_restored", {
            complete = restored,
            movement_mode = restore_mode or 1,
            movement_mode_sanitized = restore_mode ~= snapshot.movement_mode
                or restore_type ~= snapshot.movement_type,
        })
    return restored
end

return Flight
