local Result = require("zsf.result")

local MotorcycleService = {}
MotorcycleService.__index = MotorcycleService

MotorcycleService.STATES = {
    ABSENT = "ABSENT",
    MOUNTING = "MOUNTING",
    MOUNTED = "MOUNTED",
    DISMOUNTING = "DISMOUNTING",
}

MotorcycleService.DEFAULTS = {
    drive_speed = 1600.0,
    sprint_speed = 2500.0,
}

local TICK_KEY = "zsf_motorcycle_tick"
-- CharacterMovement consumes its pending input every engine frame. A 50 ms
-- producer left two or three frames with no input and produced the observed
-- stop/start tremor. Sixteen milliseconds keeps the native CalcVelocity path
-- continuously fed without using an unsafe self-cancellable native loop.
local TICK_MS = 16
local TICK_SECONDS = TICK_MS / 1000.0
local MAX_STEERING_DELTA_SECONDS = 0.05
local TELEMETRY_SECONDS = 0.5
local LOW_SPEED_THRESHOLD_CM_S = 50.0
local LOW_SPEED_DISMOUNT_SECONDS = 2.0
local JUMP_DEBOUNCE_SECONDS = 0.20
local SPACE_KEY_NAME = "SpaceBar"
local LEFT_KEY_NAME = "A"
local RIGHT_KEY_NAME = "D"
local ACCELERATE_KEY_NAME = "W"
local BRAKE_KEY_NAME = "S"
local VISUAL_ROOT_SCALE = 0.75
local WHEEL_RADIUS_CM = 32.80875
local MAX_STEER_DEGREES = 25.0
local TURN_RATE_DEGREES_PER_SECOND = 120.0
local MODEL_FORWARD_YAW_DEGREES = -90.0
local VISUAL_ROOT_Z_CM = -86.0
local WHEEL_ROLL_SIGN = -1.0
local AUTO_DRIVE_INPUT_SCALE = 1.0
local DRIVE_CONTRACT_REVISION = "character_movement_frame_cadence_v2"

local PROXY_PACKAGE =
    "/Game/Mods/ZoeSupportFire/Motorcycle/BP_ZSFMotorcycleVisualProxy"
local PROXY_CLASS = "BP_ZSFMotorcycleVisualProxy_C"
local GAMEPLAY_STATICS_DEFAULT =
    "/Script/Engine.Default__GameplayStatics"
local PAL_UTILITY_DEFAULT = "/Script/Pal.Default__PalUtility"
local SCENE_COMPONENT_CLASS = "/Script/Engine.SceneComponent"
local JETPACK_GLIDER_COMPONENT_CLASS =
    "/Script/Pal.PalJetpackGliderComponent"
local MOVEMENT_FLAG_NAME = "ZSFMotorcycle"
local DEFERRED_MOUNT_KEY = "zsf_motorcycle_deferred_mount"
local DEFERRED_MOUNT_MS = 1
local STOCK_GLIDER_SUPPRESS_KEY = "zsf_motorcycle_suppress_stock_glider"

local CAN_GLIDING_HOOK = {
    key = "zsf_motorcycle_can_gliding",
    path = "/Script/Pal.PalGliderComponent:CanGliding",
}
local START_GLIDING_HOOK = {
    key = "zsf_motorcycle_start_gliding",
    path = "/Script/Pal.PalGliderComponent:StartGliding",
}
local BP_GLIDER_COMPONENT_PACKAGE =
    "/Game/Pal/Blueprint/Component/Glider/BP_GliderComponent"
local BP_START_GLIDING_HOOK = {
    key = "zsf_motorcycle_bp_on_start_gliding",
    path = "/Game/Pal/Blueprint/Component/Glider/BP_GliderComponent.BP_GliderComponent_C:OnStartGliding",
}
local PLAYER_JUMP_HOOK = {
    key = "zsf_motorcycle_player_jump",
    path = "/Script/Pal.PalPlayerController:OnJump",
}
local SHOT_OBSERVER_KEY = "zsf_motorcycle_player_shot"

local function unwrap(value)
    if value == nil then
        return nil
    end
    local getter = nil
    local readable = pcall(function()
        getter = value.get
    end)
    if readable and getter ~= nil then
        local ok, unwrapped = pcall(function()
            return value:get()
        end)
        if ok then
            return unwrapped
        end
    end
    return value
end

local function numeric(value)
    value = unwrap(value)
    local direct = tonumber(value)
    if direct ~= nil then
        return direct
    end
    if value ~= nil then
        local converted = nil
        pcall(function()
            converted = value.Value
        end)
        return tonumber(unwrap(converted))
    end
    return nil
end

local function vector(value)
    value = unwrap(value)
    if value == nil then
        return nil
    end
    local result = nil
    pcall(function()
        result = {
            X = tonumber(unwrap(value.X or value.x)) or 0.0,
            Y = tonumber(unwrap(value.Y or value.y)) or 0.0,
            Z = tonumber(unwrap(value.Z or value.z)) or 0.0,
        }
    end)
    return result
end

local function horizontal_speed(velocity)
    if velocity == nil then
        return 0.0
    end
    return math.sqrt(
        velocity.X * velocity.X + velocity.Y * velocity.Y
    )
end

local function clamp(value, minimum, maximum)
    return math.max(minimum, math.min(maximum, value))
end

local function normalize_degrees(value)
    return ((value + 180.0) % 360.0) - 180.0
end

local function sanitize(value)
    if type(value) == "boolean" then
        return value and "true" or "false"
    end
    local text = tostring(value == nil and "nil" or value)
    text = text:gsub("[\r\n|]", "/")
    return text
end

local function reflected_text(value)
    local current = unwrap(value)
    if current == nil then
        return nil
    end
    if type(current) == "string" then
        return current
    end
    local converted, text = pcall(function()
        return current:ToString()
    end)
    if converted and text ~= nil then
        return tostring(text)
    end
    local stringified, fallback = pcall(tostring, current)
    return stringified and fallback or nil
end

local function spawn_transform(location, yaw)
    local half_yaw = math.rad((yaw or 0.0) * 0.5)
    return {
        Rotation = {
            X = 0.0,
            Y = 0.0,
            Z = math.sin(half_yaw),
            W = math.cos(half_yaw),
        },
        Translation = {
            X = location.X,
            Y = location.Y,
            Z = location.Z,
        },
        Scale3D = { X = 1.0, Y = 1.0, Z = 1.0 },
    }
end

function MotorcycleService.new(root, ue, logger, hooks, actions, options)
    local settings = type(options) == "table" and options or {}
    local service = setmetatable({
        root = root,
        ue = ue,
        logger = logger,
        hooks = hooks,
        actions = actions,
        clock = settings.clock or os.clock,
        monitor_sink = settings.monitor_sink or print,
        visual_factory = settings.visual_factory,
        service_started = false,
        hooks_installed = false,
        state = MotorcycleService.STATES.ABSENT,
        player = nil,
        player_controller = nil,
        zoe_handle = nil,
        zoe_parameter = nil,
        glider_component = nil,
        movement = nil,
        movement_snapshot = nil,
        applied_target_speed = nil,
        player_parameter = nil,
        visual_actor = nil,
        rear_wheel_pivot = nil,
        front_wheel_pivot = nil,
        front_steer_pivot = nil,
        driver_seat_anchor = nil,
        passenger_seat_anchor = nil,
        visual_class = nil,
        jetpack_glider_class = nil,
        gameplay_statics = nil,
        pal_utility = nil,
        movement_flag = nil,
        drive_speed = MotorcycleService.DEFAULTS.drive_speed,
        sprint_speed = MotorcycleService.DEFAULTS.sprint_speed,
        low_speed_seconds = 0.0,
        telemetry_seconds = 0.0,
        wheel_angle = 0.0,
        last_steer = 0.0,
        last_tick_time = nil,
        ignore_jump_until = 0.0,
        input_keys = {},
        space_was_down = false,
        space_release_observed = false,
        tick_driver = "stopped",
        move_input_suppressed = false,
        eligible = false,
        eligibility_reason = "context_unavailable",
        net_mode = "unknown",
        fall_guard_failure_reported = false,
        component_failure_reported = false,
        drive_input_failure_reported = false,
        steering_failure_reported = false,
        last_visual_reused = false,
        last_throttle = 0.0,
        last_input_source = "none",
        last_drive_mode = "cruise",
        last_control_signature = nil,
        mount_serial = 0,
        session_weapon_shots = 0,
        shot_observer_bound = false,
        stock_glider_suppressed_serial = 0,
    }, MotorcycleService)

    root.motorcycle = root.motorcycle or {
        state = MotorcycleService.STATES.ABSENT,
        active = false,
        eligible = false,
        eligibility_reason = "runtime_created",
        speed_cm_s = 0.0,
        low_speed_seconds = 0.0,
        drive_speed = service.drive_speed,
        sprint_speed = service.sprint_speed,
        mount_attempts = 0,
        mount_count = 0,
        dismount_count = 0,
        forced_low_speed_dismounts = 0,
        fall_guard_refreshes = 0,
        fall_guard_failures = 0,
        wheel_updates = 0,
        drive_input_updates = 0,
        drive_input_failures = 0,
        steering_updates = 0,
        steering_failures = 0,
        actor_yaw = 0.0,
        visual_spawn_count = 0,
        visual_reuse_count = 0,
        visual_deactivation_count = 0,
        visual_pooled = false,
        seat_anchors_ready = false,
        steer_input = 0.0,
        throttle_input = 0.0,
        input_source = "none",
        drive_mode = "cruise",
        drive_route = "character_movement_add_input_vector",
        drive_contract_revision = DRIVE_CONTRACT_REVISION,
        native_move_suppressed = false,
        direction_yaw = 0.0,
        telemetry_samples = 0,
        last_reason = "runtime_created",
        tick_driver = "stopped",
        weapon_mode = "player_native_preserved",
        weapon_shots = 0,
    }
    return service
end

function MotorcycleService:monitor(event, fields)
    local details = {
        event = event,
        state = self.state,
        mount_serial = self.mount_serial,
        runtime_generation = self.root.runtime_generation or 0,
    }
    for key, value in pairs(fields or {}) do
        details[key] = value
    end
    local keys = {}
    for key in pairs(details) do
        keys[#keys + 1] = key
    end
    table.sort(keys)
    local parts = { "ZSFMOTO" }
    for _, key in ipairs(keys) do
        parts[#parts + 1] = key .. "=" .. sanitize(details[key])
    end
    local line = table.concat(parts, "|")
    pcall(self.monitor_sink, line)
end

function MotorcycleService:monitor_mount_stage(stage, source, fields)
    local details = {
        stage = stage or "unknown",
        source = source or "unknown",
    }
    for key, value in pairs(fields or {}) do
        details[key] = value
    end
    self:monitor("mount_stage", details)
end

function MotorcycleService:is_valid(object)
    object = unwrap(object)
    return object ~= nil and self.ue:is_valid(object).ok
end

function MotorcycleService:address(object)
    object = unwrap(object)
    if object == nil then
        return nil
    end
    local address = self.ue:address(object)
    return address.ok and tostring(address.value) or nil
end

function MotorcycleService:is_same(left, right)
    left = unwrap(left)
    right = unwrap(right)
    if not self:is_valid(left) or not self:is_valid(right) then
        return false
    end
    local left_address = self:address(left)
    local right_address = self:address(right)
    return left_address ~= nil and left_address == right_address
end

function MotorcycleService:now_seconds()
    if self:is_valid(self.gameplay_statics)
        and self:is_valid(self.player)
    then
        local ok, value = pcall(function()
            return self.gameplay_statics:GetRealTimeSeconds(self.player)
        end)
        value = ok and numeric(value) or nil
        if value ~= nil then
            return value
        end
    end
    local ok, value = pcall(self.clock)
    value = ok and tonumber(value) or nil
    return value or 0.0
end

function MotorcycleService:set_state(state, reason)
    self.state = state
    local root_state = self.root.motorcycle
    root_state.state = state
    root_state.active = state == MotorcycleService.STATES.MOUNTED
        or state == MotorcycleService.STATES.MOUNTING
    root_state.last_reason = reason or "unspecified"
end

function MotorcycleService:gameplay_statics_default()
    if self:is_valid(self.gameplay_statics) then
        return self.gameplay_statics
    end
    local found = self.ue:static_find(GAMEPLAY_STATICS_DEFAULT)
    self.gameplay_statics = found.ok and found.value or nil
    return self.gameplay_statics
end

function MotorcycleService:pal_utility_default()
    if self:is_valid(self.pal_utility) then
        return self.pal_utility
    end
    local found = self.ue:static_find(PAL_UTILITY_DEFAULT)
    self.pal_utility = found.ok and found.value or nil
    return self.pal_utility
end

function MotorcycleService:movement_component(player)
    player = unwrap(player)
    if not self:is_valid(player) then
        return nil
    end
    local ok, movement = pcall(function()
        return player:GetCharacterMovement()
    end)
    movement = ok and unwrap(movement) or nil
    if self:is_valid(movement) then
        return movement
    end
    pcall(function()
        movement = unwrap(player.CharacterMovement)
    end)
    return self:is_valid(movement) and movement or nil
end

function MotorcycleService:actor_location(actor)
    if not self:is_valid(actor) then
        return nil
    end
    local ok, location = pcall(function()
        return actor:K2_GetActorLocation()
    end)
    return ok and vector(location) or nil
end

function MotorcycleService:actor_rotation(actor)
    if not self:is_valid(actor) then
        return nil
    end
    local ok, rotation = pcall(function()
        return actor:K2_GetActorRotation()
    end)
    rotation = ok and unwrap(rotation) or nil
    if rotation == nil then
        return nil
    end
    local result = nil
    pcall(function()
        result = {
            Pitch = tonumber(unwrap(rotation.Pitch)) or 0.0,
            Yaw = tonumber(unwrap(rotation.Yaw)) or 0.0,
            Roll = tonumber(unwrap(rotation.Roll)) or 0.0,
        }
    end)
    return result
end

function MotorcycleService:player_root_component()
    if not self:is_valid(self.player) then
        return nil
    end
    local root = nil
    pcall(function() root = unwrap(self.player:GetRootComponent()) end)
    if not self:is_valid(root) then
        pcall(function() root = unwrap(self.player:GetCapsuleComponent()) end)
    end
    if not self:is_valid(root) then
        pcall(function() root = unwrap(self.player.RootComponent) end)
    end
    return self:is_valid(root) and root or nil
end

function MotorcycleService:owner_of(component)
    component = unwrap(component)
    if not self:is_valid(component) then
        return nil
    end
    local ok, owner = pcall(function()
        return component:GetOwner()
    end)
    owner = ok and unwrap(owner) or nil
    return self:is_valid(owner) and owner or nil
end

function MotorcycleService:object_name(object)
    object = unwrap(object)
    if not self:is_valid(object) then
        return "unavailable"
    end
    local ok, name = pcall(function()
        return unwrap(object:GetName())
    end)
    if ok and name ~= nil then
        return tostring(name)
    end
    return self:address(object) or "unavailable"
end

function MotorcycleService:read_boolean_method(object, method_name)
    object = unwrap(object)
    if not self:is_valid(object) then
        return nil
    end
    local ok, value = pcall(function()
        return unwrap(object[method_name](object))
    end)
    if ok and type(value) == "boolean" then
        return value
    end
    return nil
end

function MotorcycleService:jetpack_glider_component()
    if not self:is_valid(self.player) then
        return nil
    end
    local component = nil
    pcall(function()
        component = unwrap(self.player.PalJetpackGlider)
    end)
    if self:is_valid(component) then
        return component
    end
    if not self:is_valid(self.jetpack_glider_class) then
        local found = self.ue:static_find(JETPACK_GLIDER_COMPONENT_CLASS)
        self.jetpack_glider_class = found.ok and found.value or nil
    end
    if self:is_valid(self.jetpack_glider_class) then
        pcall(function()
            component = unwrap(
                self.player:GetComponentByClass(self.jetpack_glider_class)
            )
        end)
    end
    return self:is_valid(component) and component or nil
end

function MotorcycleService:probe_glider_equipment(glider_component)
    local component = unwrap(glider_component)
    local probe = {
        allowed = false,
        reason = "ordinary_glider_component_unavailable",
        ordinary_glider = "unreadable",
        wingpack = "unreadable",
        current_glider = "unavailable",
    }
    if not self:is_valid(component) then
        return probe
    end
    if not self:is_same(self:owner_of(component), self.player) then
        probe.reason = "foreign_glider_component"
        return probe
    end

    local ordinary = self:read_boolean_method(component, "IsEquipGlider")
    if ordinary ~= nil then
        probe.ordinary_glider = ordinary
    end
    local current = nil
    pcall(function()
        current = unwrap(component:GetCurrentGliderObject())
    end)
    if not self:is_valid(current) then
        pcall(function()
            current = unwrap(component.CurrentGliderObject)
        end)
    end
    probe.current_glider = self:object_name(current)

    local jetpack = self:jetpack_glider_component()
    local wingpack = self:read_boolean_method(
        jetpack,
        "IsEquipJetpackGlider"
    )
    if wingpack ~= nil then
        probe.wingpack = wingpack
    end
    if wingpack == true then
        probe.reason = "wingpack_equipped"
        return probe
    end
    if ordinary ~= true then
        probe.reason = ordinary == false
            and "ordinary_glider_not_equipped"
            or "ordinary_glider_state_unreadable"
        return probe
    end
    -- Fail closed if the Wingpack state cannot be read. An ordinary glider is
    -- replaced only when both sides of the equipment contract are proven.
    if wingpack == nil then
        probe.reason = "wingpack_state_unreadable"
        return probe
    end
    probe.allowed = true
    probe.reason = "ordinary_glider_equipped"
    return probe
end

local function equipment_monitor_fields(probe)
    probe = type(probe) == "table" and probe or {}
    local function value_or(value, fallback)
        return value == nil and fallback or value
    end
    return {
        ordinary_glider = value_or(probe.ordinary_glider, "unreadable"),
        wingpack = value_or(probe.wingpack, "unreadable"),
        current_glider = value_or(probe.current_glider, "unavailable"),
        equipment_reason = value_or(probe.reason, "unavailable"),
    }
end

function MotorcycleService:is_falling(movement)
    movement = unwrap(movement)
    if not self:is_valid(movement) then
        return false
    end
    local ok, falling = pcall(function()
        return unwrap(movement:IsFalling())
    end)
    if ok and type(falling) == "boolean" then
        return falling
    end
    local mode = nil
    pcall(function() mode = numeric(movement.MovementMode) end)
    return mode == 3
end

function MotorcycleService:read_net_mode()
    local utility = self:pal_utility_default()
    if self:is_valid(utility) and self:is_valid(self.player) then
        local ok, mode = pcall(function()
            return utility:GetNetMode(self.player)
        end)
        if ok and mode ~= nil then
            -- PalUtility:GetNetMode returns an FString in the current build.
            -- Raw tostring only exposes the wrapper address; ToString yields
            -- the actual Standalone/Client/Server value.
            local text = string.lower(reflected_text(mode) or "")
            if text:find("standalone", 1, true) then
                return true, text
            end
            if text:find("client", 1, true)
                or text:find("server", 1, true)
            then
                return false, text
            end
        end
    end
    if self:is_valid(self.player) then
        local ok, mode = pcall(function()
            return self.player:GetNetMode()
        end)
        if ok then
            mode = unwrap(mode)
            local number = tonumber(mode)
            local text = string.lower(reflected_text(mode) or "")
            if number == 0 or text:find("standalone", 1, true) then
                return true, text
            end
            if number ~= nil or text:find("client", 1, true)
                or text:find("server", 1, true)
            then
                return false, text
            end
        end
    end
    return false, "unknown"
end

function MotorcycleService:is_zoe_alive()
    if (tonumber(self.root.zoe and self.root.zoe.handle_count) or 0) <= 0
        or not self:is_valid(self.zoe_handle)
        or not self:is_valid(self.zoe_parameter)
    then
        return false, "zoe_not_owned"
    end
    local ok, dead = pcall(function()
        return unwrap(self.zoe_parameter:IsDead())
    end)
    if not ok or type(dead) ~= "boolean" then
        return false, "zoe_health_unreadable"
    end
    return dead ~= true, dead and "zoe_dead" or "zoe_alive"
end

function MotorcycleService:update_eligibility(reason)
    local alive, alive_reason = self:is_zoe_alive()
    local eligible = self.service_started == true
        and self.root.active == true
        and self.root.map_loading ~= true
        and self:is_valid(self.player)
        and self:is_valid(self.player_controller)
        and alive == true
    local next_reason = eligible and "ready" or alive_reason
    if not self:is_valid(self.player) then
        next_reason = "player_unavailable"
    elseif not self:is_valid(self.player_controller) then
        next_reason = "controller_unavailable"
    elseif self.root.map_loading == true then
        next_reason = "map_loading"
    end
    local changed = self.eligible ~= eligible
        or self.eligibility_reason ~= next_reason
    self.eligible = eligible
    self.eligibility_reason = next_reason
    self.root.motorcycle.eligible = eligible
    self.root.motorcycle.eligibility_reason = next_reason
    if changed then
        self:monitor("eligibility", {
            eligible = eligible,
            reason = next_reason,
            source = reason or "unspecified",
            zoe_handle_count = self.root.zoe and self.root.zoe.handle_count or 0,
        })
    end
    return eligible, next_reason
end

function MotorcycleService:observe(context)
    if type(context) ~= "table" then
        self.actions:cancel(
            DEFERRED_MOUNT_KEY,
            "party_context_cleared"
        )
        if self.state == MotorcycleService.STATES.MOUNTED then
            self:dismount("party_context_cleared")
        end
        -- UObject wrappers must never survive a partner/world lifecycle
        -- boundary. A later mount reacquires the class by canonical path.
        self.visual_class = nil
        self.input_keys = {}
        self.space_was_down = false
        self.space_release_observed = false
        self.player = nil
        self.player_controller = nil
        self.zoe_handle = nil
        self.zoe_parameter = nil
        self:update_eligibility("context_cleared")
        return Result.ok(false, "motorcycle_context_cleared", "motorcycle_observe")
    end

    local next_player = unwrap(context.trainer)
    if not self:is_same(self.player, next_player) then
        self.actions:cancel(
            DEFERRED_MOUNT_KEY,
            "player_context_changed"
        )
        if self.state == MotorcycleService.STATES.MOUNTED then
            self:dismount("player_context_changed")
        end
        self.visual_class = nil
        self.input_keys = {}
        self.space_was_down = false
        self.space_release_observed = false
    end
    self.player = self:is_valid(next_player) and next_player or nil
    local controller = unwrap(context.controller)
    self.player_controller = self:is_valid(controller) and controller or nil
    self.zoe_handle = unwrap(context.zoe_handle)
    self.zoe_parameter = unwrap(context.zoe_parameter)
    local eligible, eligibility_reason =
        self:update_eligibility("party_observer")
    if not eligible then
        self.actions:cancel(DEFERRED_MOUNT_KEY, eligibility_reason)
    end
    if self.state == MotorcycleService.STATES.MOUNTED and not eligible then
        self:dismount(eligibility_reason)
    end
    return Result.ok(
        eligible,
        eligible and "motorcycle_ready" or eligibility_reason,
        "motorcycle_observe"
    )
end

function MotorcycleService:ensure_movement_flag()
    if self.movement_flag ~= nil then
        return self.movement_flag
    end
    local flag = self.ue:fname(MOVEMENT_FLAG_NAME)
    if flag.ok then
        self.movement_flag = flag.value
    end
    return self.movement_flag
end

function MotorcycleService:snapshot_movement(movement)
    local snapshot = {}
    for _, field in ipairs({
        "MaxWalkSpeed",
        "MaxAcceleration",
        "SprintMaxSpeed",
        "SprintMaxAcceleration",
    }) do
        pcall(function() snapshot[field] = unwrap(movement[field]) end)
    end
    return snapshot
end

function MotorcycleService:write_speed_properties(target_speed)
    if not self:is_valid(self.movement) then
        return false
    end
    local movement = self.movement
    local drive = self.drive_speed
    local sprint = math.max(self.drive_speed, self.sprint_speed)
    local target = clamp(tonumber(target_speed) or drive, drive, sprint)
    local success = pcall(function()
        movement.MaxWalkSpeed = target
        movement.SprintMaxSpeed = sprint
        local acceleration = math.max(target * 4.0, 4000.0)
        movement.MaxAcceleration = acceleration
        movement.SprintMaxAcceleration = math.max(sprint * 4.0, acceleration)
    end)
    if success then
        self.applied_target_speed = target
    end
    return success
end

function MotorcycleService:set_movement_flags(enabled)
    if not self:is_valid(self.movement) then
        return false
    end
    local flag = self:ensure_movement_flag()
    if flag == nil then
        return false
    end
    local movement = self.movement
    local success = true
    local function apply(method_name, value)
        local ok = pcall(function()
            movement[method_name](movement, flag, value)
        end)
        success = ok and success
    end
    apply("SetJumpDisableFlag", enabled == true)
    apply("SetGliderDisbleFlag", enabled == true)
    return success
end

function MotorcycleService:set_native_move_suppressed(enabled)
    local suppress = enabled == true
    if self.move_input_suppressed == suppress then
        self.root.motorcycle.native_move_suppressed = suppress
        return true
    end
    if not self:is_valid(self.player_controller) then
        if not suppress then
            self.move_input_suppressed = false
            self.root.motorcycle.native_move_suppressed = false
            return true
        end
        return false
    end
    local applied = pcall(function()
        self.player_controller:SetIgnoreMoveInput(suppress)
    end)
    if applied then
        self.move_input_suppressed = suppress
        self.root.motorcycle.native_move_suppressed = suppress
    elseif not suppress then
        -- The controller can disappear during world teardown. Do not retain a
        -- logical lock after the native object is already gone.
        self.move_input_suppressed = false
        self.root.motorcycle.native_move_suppressed = false
    end
    return applied
end

function MotorcycleService:restore_movement()
    local movement = self.movement
    if not self:is_valid(movement) then
        self.movement_snapshot = nil
        self.applied_target_speed = nil
        return false
    end
    self:set_movement_flags(false)
    local snapshot = self.movement_snapshot or {}
    for field, value in pairs(snapshot) do
        if value ~= nil then
            pcall(function() movement[field] = value end)
        end
    end
    self.movement_snapshot = nil
    self.applied_target_speed = nil
    return true
end

function MotorcycleService:player_individual_parameter()
    if not self:is_valid(self.player) then
        return nil
    end
    local component = nil
    pcall(function()
        component = unwrap(self.player:GetCharacterParameterComponent())
    end)
    if not self:is_valid(component) then
        return nil
    end
    local parameter = nil
    pcall(function()
        parameter = unwrap(component:GetIndividualParameter())
    end)
    return self:is_valid(parameter) and parameter or nil
end

function MotorcycleService:refresh_fall_guard(reason)
    if not self:is_valid(self.player_parameter) then
        self.player_parameter = self:player_individual_parameter()
    end
    if not self:is_valid(self.player_parameter) then
        self.root.motorcycle.fall_guard_failures =
            self.root.motorcycle.fall_guard_failures + 1
        if not self.fall_guard_failure_reported then
            self.fall_guard_failure_reported = true
            self:monitor("fall_guard_failed", {
                reason = reason or "parameter_unavailable",
            })
        end
        return false
    end
    local applied = pcall(function()
        self.player_parameter:SetNoFallDamageHeightLastJumpedLocation()
    end)
    if applied then
        self.root.motorcycle.fall_guard_refreshes =
            self.root.motorcycle.fall_guard_refreshes + 1
        return true
    end
    self.root.motorcycle.fall_guard_failures =
        self.root.motorcycle.fall_guard_failures + 1
    if not self.fall_guard_failure_reported then
        self.fall_guard_failure_reported = true
        self:monitor("fall_guard_failed", {
            reason = reason or "dispatch_failed",
        })
    end
    return false
end

function MotorcycleService:reset_ground_fall_marker()
    if self:is_valid(self.player_parameter) then
        pcall(function()
            self.player_parameter:ResetLastJumpedLocation()
        end)
    end
end

function MotorcycleService:ensure_visual_class(source)
    -- Never inspect a class wrapper retained by a previous motorcycle actor.
    -- UE4SS wrappers can outlive their UObject after partner recall, and even
    -- IsValid on that stale wrapper can cross an invalid native address.
    self.visual_class = nil
    local object_path = PROXY_PACKAGE .. "." .. PROXY_CLASS
    local mount_source = source or "visual_spawn"
    self:monitor_mount_stage("visual_class_lookup_begin", mount_source, {
        object_path = object_path,
    })
    local found = self.ue:static_find(object_path)
    local found_valid = found.ok and self:is_valid(found.value)
    self:monitor_mount_stage("visual_class_lookup_complete", mount_source, {
        visual_class_valid = found_valid,
    })
    if found_valid then
        return found.value
    end
    self:monitor_mount_stage("visual_class_load_begin", mount_source, {
        object_path = PROXY_PACKAGE,
    })
    local loaded = self.ue:load_blueprint_class(PROXY_PACKAGE, PROXY_CLASS)
    local loaded_valid = loaded.ok and self:is_valid(loaded.value)
    self:monitor_mount_stage("visual_class_load_complete", mount_source, {
        visual_class_valid = loaded_valid,
    })
    if loaded_valid then
        return loaded.value
    end
    return nil
end

function MotorcycleService:find_named_component(actor, name)
    local component = nil
    pcall(function() component = unwrap(actor[name]) end)
    if self:is_valid(component) then
        return component
    end
    local component_class = self.ue:static_find(SCENE_COMPONENT_CLASS)
    if not component_class.ok or not self:is_valid(component_class.value) then
        return nil
    end
    local queried = nil
    pcall(function()
        queried = unwrap(actor:K2_GetComponentsByClass(component_class.value))
    end)
    local function consider(candidate)
        candidate = unwrap(candidate)
        if not self:is_valid(candidate) or component ~= nil then
            return
        end
        local ok, candidate_name = pcall(function()
            return candidate:GetName()
        end)
        candidate_name = ok and tostring(unwrap(candidate_name)) or ""
        if candidate_name == name or candidate_name:find(name, 1, true) == 1 then
            component = candidate
        end
    end
    if queried ~= nil then
        local iterated = pcall(function()
            if type(queried) == "table" and type(queried.ForEach) ~= "function" then
                for _, candidate in ipairs(queried) do
                    consider(candidate)
                end
            else
                queried:ForEach(function(_, candidate)
                    consider(candidate)
                end)
            end
        end)
        if not iterated then
            return nil
        end
    end
    return component
end

function MotorcycleService:attach_visual(actor)
    local root = self:player_root_component()
    if not self:is_valid(actor) or not self:is_valid(root) then
        return false
    end
    local none = self.ue:fname("None")
    if not none.ok then
        return false
    end
    local attached_ok, attached = pcall(function()
        return actor:K2_AttachToComponent(
            root,
            none.value,
            2,
            2,
            2,
            false
        )
    end)
    if not attached_ok or attached == false then
        return false
    end
    local visual_root = nil
    pcall(function() visual_root = unwrap(actor:GetRootComponent()) end)
    if not self:is_valid(visual_root) then
        pcall(function() visual_root = unwrap(actor.RootComponent) end)
    end
    if not self:is_valid(visual_root) then
        return false
    end
    local transformed = pcall(function()
        -- Imported FBX forward is +Y and its dimensions were authored in
        -- metres. SCS owns the x100 import correction and the final 0.75
        -- compact-bike scale; this transform aligns +Y to Palworld's +X and
        -- puts the tyre contact patch at the player's feet.
        visual_root:K2_SetRelativeLocation(
            { X = 0.0, Y = 0.0, Z = VISUAL_ROOT_Z_CM },
            false,
            {},
            true
        )
        visual_root:K2_SetRelativeRotation(
            {
                Pitch = 0.0,
                Yaw = MODEL_FORWARD_YAW_DEGREES,
                Roll = 0.0,
            },
            false,
            {},
            true
        )
    end)
    return transformed
end

function MotorcycleService:spawn_visual(source)
    if self:is_valid(self.visual_actor) then
        local pooled = self.visual_actor
        local configured = pcall(function()
            pooled:SetActorEnableCollision(false)
            pooled:SetActorHiddenInGame(false)
        end)
        local attached = type(self.visual_factory) == "function"
            or self:attach_visual(pooled)
        if configured and attached then
            self.last_visual_reused = true
            self.root.motorcycle.visual_reuse_count =
                (self.root.motorcycle.visual_reuse_count or 0) + 1
            self.root.motorcycle.visual_pooled = false
            return pooled
        end
        self.visual_actor = nil
        self.rear_wheel_pivot = nil
        self.front_wheel_pivot = nil
        self.front_steer_pivot = nil
        self.driver_seat_anchor = nil
        self.passenger_seat_anchor = nil
    end
    self.last_visual_reused = false
    if type(self.visual_factory) == "function" then
        local ok, actor = pcall(self.visual_factory, self)
        actor = ok and unwrap(actor) or nil
        if self:is_valid(actor) then
            self.root.motorcycle.visual_spawn_count =
                (self.root.motorcycle.visual_spawn_count or 0) + 1
            return actor
        end
        return nil
    end
    local class = self:ensure_visual_class(source)
    local statics = self:gameplay_statics_default()
    local location = self:actor_location(self.player)
    local rotation = self:actor_rotation(self.player) or { Yaw = 0.0 }
    if not self:is_valid(class) or not self:is_valid(statics)
        or location == nil
    then
        return nil
    end
    local transform = spawn_transform(location, rotation.Yaw)
    local owner = self:is_valid(self.player_controller)
        and self.player_controller or self.player
    local begun = self.ue:method_object(
        statics,
        "BeginDeferredActorSpawnFromClass",
        self.player,
        class,
        transform,
        1,
        owner
    )
    if not begun.ok then
        return nil
    end
    local finished = self.ue:method_object(
        statics,
        "FinishSpawningActor",
        begun.value,
        transform
    )
    if not finished.ok then
        pcall(function() begun.value:K2_DestroyActor() end)
        return nil
    end
    local actor = finished.value
    local configured = pcall(function()
        actor:SetActorEnableCollision(false)
        actor:SetActorHiddenInGame(false)
        actor:SetActorTickEnabled(false)
        actor:SetReplicateMovement(false)
        actor:SetLifeSpan(0.0)
        actor:SetOwner(owner)
        actor.bCanBeDamaged = false
    end)
    if not configured or not self:attach_visual(actor) then
        pcall(function()
            actor:SetActorHiddenInGame(true)
            actor:SetActorEnableCollision(false)
            actor:K2_DestroyActor()
        end)
        return nil
    end
    self.root.motorcycle.visual_spawn_count =
        (self.root.motorcycle.visual_spawn_count or 0) + 1
    return actor
end

function MotorcycleService:cache_visual_components()
    self.rear_wheel_pivot = self:find_named_component(
        self.visual_actor,
        "RearWheelPivot"
    )
    self.front_wheel_pivot = self:find_named_component(
        self.visual_actor,
        "FrontWheelPivot"
    )
    self.front_steer_pivot = self:find_named_component(
        self.visual_actor,
        "FrontSteerPivot"
    )
    self.driver_seat_anchor = self:find_named_component(
        self.visual_actor,
        "DriverSeatAnchor"
    )
    self.passenger_seat_anchor = self:find_named_component(
        self.visual_actor,
        "PassengerSeatAnchor"
    )
    local complete = self:is_valid(self.rear_wheel_pivot)
        and self:is_valid(self.front_wheel_pivot)
        and self:is_valid(self.front_steer_pivot)
    local seats_ready = self:is_valid(self.driver_seat_anchor)
        and self:is_valid(self.passenger_seat_anchor)
    self.root.motorcycle.seat_anchors_ready = seats_ready
    self.root.motorcycle.visual_root_scale = VISUAL_ROOT_SCALE
    self.root.motorcycle.wheel_radius_cm = WHEEL_RADIUS_CM
    self:monitor("visual_components", {
        complete = complete,
        rear_wheel = self:is_valid(self.rear_wheel_pivot),
        front_wheel = self:is_valid(self.front_wheel_pivot),
        steering = self:is_valid(self.front_steer_pivot),
        driver_seat = self:is_valid(self.driver_seat_anchor),
        passenger_seat = self:is_valid(self.passenger_seat_anchor),
        model_forward_axis = "+Y",
        game_forward_axis = "+X",
        model_root_yaw = MODEL_FORWARD_YAW_DEGREES,
        visual_root_z_cm = VISUAL_ROOT_Z_CM,
        visual_root_scale = VISUAL_ROOT_SCALE,
        wheel_radius_cm = WHEEL_RADIUS_CM,
    })
    if not complete and not self.component_failure_reported then
        self.component_failure_reported = true
        self:monitor("visual_component_missing", {
            rear_wheel = self:is_valid(self.rear_wheel_pivot),
            front_wheel = self:is_valid(self.front_wheel_pivot),
            steering = self:is_valid(self.front_steer_pivot),
        })
    end
    return complete
end

function MotorcycleService:deactivate_visual()
    local actor = self.visual_actor
    -- Never manually destroy the proxy during ordinary dismount. Destroying a
    -- Blueprint actor from inside its own movement callback left deferred UE
    -- cleanup holding stale component pointers. The world owns final teardown;
    -- this service only hides and reuses the actor for the current world.
    self.visual_class = nil
    self.root.motorcycle.seat_anchors_ready = false
    if not self:is_valid(actor) then
        self.visual_actor = nil
        self.rear_wheel_pivot = nil
        self.front_wheel_pivot = nil
        self.front_steer_pivot = nil
        self.driver_seat_anchor = nil
        self.passenger_seat_anchor = nil
        self.root.motorcycle.visual_pooled = false
        return true
    end
    local dispatched = pcall(function()
        actor:SetActorHiddenInGame(true)
        actor:SetActorEnableCollision(false)
    end)
    if dispatched then
        self.root.motorcycle.visual_deactivation_count =
            (self.root.motorcycle.visual_deactivation_count or 0) + 1
        self.root.motorcycle.visual_pooled = true
    end
    return dispatched
end

function MotorcycleService:release_visual_reference()
    local released = self:deactivate_visual()
    self.visual_actor = nil
    self.rear_wheel_pivot = nil
    self.front_wheel_pivot = nil
    self.front_steer_pivot = nil
    self.driver_seat_anchor = nil
    self.passenger_seat_anchor = nil
    self.visual_class = nil
    self.root.motorcycle.visual_pooled = false
    return released
end

function MotorcycleService:input_key(name)
    if self.input_keys[name] ~= nil then
        return self.input_keys[name]
    end
    local fname = self.ue:fname(name)
    if not fname.ok then
        return nil
    end
    local key = { KeyName = fname.value }
    self.input_keys[name] = key
    return key
end

function MotorcycleService:key_down(name)
    if not self:is_valid(self.player_controller) then
        return false
    end
    local key = self:input_key(name)
    if key == nil then
        return false
    end
    local ok, value = pcall(function()
        return self.player_controller:IsInputKeyDown(key)
    end)
    return ok and unwrap(value) == true
end

function MotorcycleService:poll_space_dismount()
    local down = self:key_down(SPACE_KEY_NAME)
    if not down then
        self.space_was_down = false
        self.space_release_observed = true
        return false
    end

    local rising_edge = not self.space_was_down
    self.space_was_down = true
    if not rising_edge or not self.space_release_observed then
        return false
    end

    local now = self:now_seconds()
    if now < self.ignore_jump_until then
        self:monitor("jump_debounced", {
            source = "controller_poll",
            remaining_ms = math.floor(
                (self.ignore_jump_until - now) * 1000.0 + 0.5
            ),
        })
        return false
    end
    self:monitor("space_dismount_input", {
        source = "controller_poll",
        release_observed = true,
    })
    self:dismount("spacebar")
    return true
end

function MotorcycleService:drive_inputs()
    if not self:is_valid(self.player_controller) then
        return 0.0, 0.0, "none"
    end

    -- Pal's GetKeyboardMoveValue axis layout is rotated for a non-Pal pawn.
    -- Read the physical keys so A/D can never leak into forward locomotion and
    -- W/S can never be mistaken for steering.
    local steer = (self:key_down(RIGHT_KEY_NAME) and 1.0 or 0.0)
        - (self:key_down(LEFT_KEY_NAME) and 1.0 or 0.0)
    local throttle = (self:key_down(ACCELERATE_KEY_NAME) and 1.0 or 0.0)
        - (self:key_down(BRAKE_KEY_NAME) and 1.0 or 0.0)
    if math.abs(steer) + math.abs(throttle) > 0.001 then
        return steer, throttle, "keyboard"
    end

    local ok, value = pcall(function()
        return self.player_controller:GetControllerLeftStickValue()
    end)
    value = ok and unwrap(value) or nil
    local x, y = 0.0, 0.0
    pcall(function()
        x = tonumber(unwrap(value.X or value.x)) or 0.0
        y = tonumber(unwrap(value.Y or value.y)) or 0.0
    end)
    x = clamp(x, -1.0, 1.0)
    y = clamp(y, -1.0, 1.0)
    local source = math.abs(x) + math.abs(y) > 0.001
        and "gamepad"
        or "none"
    return x, y, source
end

function MotorcycleService:apply_steering(steer, dt)
    local rotation = self:actor_rotation(self.player)
    if rotation == nil then
        return nil, false
    end
    local input = clamp(tonumber(steer) or 0.0, -1.0, 1.0)
    local direction_yaw = normalize_degrees(
        rotation.Yaw + input * TURN_RATE_DEGREES_PER_SECOND * dt
    )
    local applied = true
    if math.abs(input) > 0.001 then
        local ok, result = pcall(function()
            return self.player:K2_SetActorRotation(
                {
                    Pitch = rotation.Pitch,
                    Yaw = direction_yaw,
                    Roll = rotation.Roll,
                },
                false
            )
        end)
        applied = ok and unwrap(result) ~= false
    end
    if applied then
        self.root.motorcycle.actor_yaw = direction_yaw
        if math.abs(input) > 0.001 then
            self.root.motorcycle.steering_updates =
                (self.root.motorcycle.steering_updates or 0) + 1
        end
        return direction_yaw, true
    end

    self.root.motorcycle.steering_failures =
        (self.root.motorcycle.steering_failures or 0) + 1
    if not self.steering_failure_reported then
        self.steering_failure_reported = true
        self:monitor("steering_rotation_failed", {
            actor_yaw = string.format("%.1f", rotation.Yaw),
            requested_yaw = string.format("%.1f", direction_yaw),
            steer = string.format("%.2f", input),
        })
    end
    self.root.motorcycle.actor_yaw = rotation.Yaw
    return rotation.Yaw, false
end

function MotorcycleService:drive_direction(direction_yaw)
    direction_yaw = tonumber(direction_yaw)
    if direction_yaw == nil then
        return nil, nil
    end
    local yaw = math.rad(direction_yaw)
    return {
        X = math.cos(yaw),
        Y = math.sin(yaw),
        Z = 0.0,
    }, normalize_degrees(direction_yaw)
end

function MotorcycleService:apply_auto_drive(direction_yaw, throttle)
    if not self:is_valid(self.player) or not self:is_valid(self.movement) then
        return false, "unavailable", self.drive_speed
    end
    local direction, normalized_yaw = self:drive_direction(direction_yaw)
    if direction == nil then
        return false, "unavailable", self.drive_speed
    end

    local input = clamp(tonumber(throttle) or 0.0, -1.0, 1.0)
    local drive_mode = "cruise"
    local target_speed = self.drive_speed
    local drive_scale = AUTO_DRIVE_INPUT_SCALE
    if input > 0.001 then
        drive_mode = "boost"
        target_speed = math.max(self.drive_speed, self.sprint_speed)
    elseif input < -0.001 then
        -- A motorcycle does not reverse at road speed. S owns braking and
        -- removes the automatic forward input; CharacterMovement performs the
        -- actual ground deceleration and the 50 cm/s rule handles a full stop.
        drive_mode = "brake"
        drive_scale = 0.0
    end
    if self.applied_target_speed ~= target_speed
        and not self:write_speed_properties(target_speed)
    then
        return false, drive_mode, target_speed
    end

    -- Native WASD is suppressed while mounted. Feed the movement component
    -- directly because PalPlayerCharacter:AddMovementInput returns normally but
    -- is discarded while SetIgnoreMoveInput is active. PawnMovementComponent's
    -- forced AddInputVector bypasses that controller gate and leaves collision,
    -- slopes, grounding and CalcVelocity in native CharacterMovement.
    local applied = true
    if drive_scale > 0.0 then
        applied = pcall(function()
            self.movement:AddInputVector({
                X = direction.X * drive_scale,
                Y = direction.Y * drive_scale,
                Z = 0.0,
            }, true)
        end)
    end
    if applied then
        self.root.motorcycle.drive_input_updates =
            self.root.motorcycle.drive_input_updates + 1
        self.root.motorcycle.direction_yaw = normalized_yaw
        self.root.motorcycle.drive_mode = drive_mode
        self.root.motorcycle.drive_route =
            "character_movement_add_input_vector"
        return true, drive_mode, target_speed
    end

    self.root.motorcycle.drive_input_failures =
        self.root.motorcycle.drive_input_failures + 1
    if not self.drive_input_failure_reported then
        self.drive_input_failure_reported = true
        self:monitor("drive_input_failed", {
            direction_yaw = string.format("%.1f", normalized_yaw),
            drive_route = "character_movement_add_input_vector",
            drive_contract_revision = DRIVE_CONTRACT_REVISION,
        })
    end
    return false, drive_mode, target_speed
end

function MotorcycleService:velocity()
    if not self:is_valid(self.movement) then
        return nil
    end
    local ok, velocity = pcall(function()
        return self.movement:GetVelocity()
    end)
    if ok then
        return vector(velocity)
    end
    pcall(function() velocity = self.movement.Velocity end)
    return vector(velocity)
end

function MotorcycleService:signed_speed(speed, velocity)
    if speed <= 0.0 or velocity == nil then
        return speed
    end
    local rotation = self:actor_rotation(self.player)
    if rotation == nil then
        return speed
    end
    local yaw = math.rad(rotation.Yaw)
    local dot = velocity.X * math.cos(yaw) + velocity.Y * math.sin(yaw)
    return dot < 0.0 and -speed or speed
end

function MotorcycleService:update_visual(speed, velocity, dt, steer)
    local signed = self:signed_speed(speed, velocity)
    self.wheel_angle = normalize_degrees(
        self.wheel_angle
            + signed * WHEEL_ROLL_SIGN
                / WHEEL_RADIUS_CM * dt * 57.295779513
    )
    local rotation = {
        Pitch = 0.0,
        Yaw = 0.0,
        Roll = self.wheel_angle,
    }
    local updated = false
    for _, pivot in ipairs({ self.rear_wheel_pivot, self.front_wheel_pivot }) do
        if self:is_valid(pivot) then
            local ok = pcall(function()
                pivot:K2_SetRelativeRotation(rotation, false, {}, true)
            end)
            updated = ok or updated
        end
    end
    if self:is_valid(self.front_steer_pivot) then
        local steer_angle = (tonumber(steer) or 0.0) * MAX_STEER_DEGREES
        pcall(function()
            self.front_steer_pivot:K2_SetRelativeRotation(
                { Pitch = 0.0, Yaw = steer_angle, Roll = 0.0 },
                false,
                {},
                true
            )
        end)
    end
    if updated then
        self.root.motorcycle.wheel_updates =
            self.root.motorcycle.wheel_updates + 1
    end
end

function MotorcycleService:invalid_terrain_reason()
    if not self:is_valid(self.movement) then
        return "movement_lost"
    end
    for _, probe in ipairs({
        { method = "IsSwimming", reason = "water" },
        { method = "IsEnteredWater", reason = "water" },
        { method = "IsClimbing", reason = "climbing" },
    }) do
        local ok, value = pcall(function()
            return unwrap(self.movement[probe.method](self.movement))
        end)
        if ok and value == true then
            return probe.reason
        end
    end
    return nil
end

function MotorcycleService:tick_delta()
    local now = self:now_seconds()
    local dt = TICK_SECONDS
    if self.last_tick_time ~= nil and now > self.last_tick_time then
        dt = now - self.last_tick_time
    end
    self.last_tick_time = now
    if dt <= 0.0 then
        dt = TICK_SECONDS
    end
    return dt, now
end

function MotorcycleService:tick()
    if self.state ~= MotorcycleService.STATES.MOUNTED then
        return Result.ok(false, "motorcycle_tick_idle", "motorcycle_tick")
    end
    if not self:is_valid(self.player)
        or not self:is_valid(self.movement)
        or not self:is_valid(self.visual_actor)
    then
        self:dismount("runtime_object_lost")
        return Result.ok(true, "motorcycle_object_loss_dismount", "motorcycle_tick")
    end
    if self:poll_space_dismount() then
        return Result.ok(true, "motorcycle_space_dismount", "motorcycle_tick")
    end
    local alive, alive_reason = self:is_zoe_alive()
    if not alive then
        self:dismount(alive_reason)
        return Result.ok(true, "motorcycle_zoe_loss_dismount", "motorcycle_tick")
    end
    local terrain_reason = self:invalid_terrain_reason()
    if terrain_reason ~= nil then
        self:dismount("invalid_terrain_" .. terrain_reason)
        return Result.ok(true, "motorcycle_terrain_dismount", "motorcycle_tick")
    end

    local dt = self:tick_delta()
    self:refresh_fall_guard("mounted_tick")
    local steer, throttle, input_source = self:drive_inputs()
    self.last_steer = steer
    self.last_throttle = throttle
    self.last_input_source = input_source
    self.root.motorcycle.steer_input = steer
    self.root.motorcycle.throttle_input = throttle
    self.root.motorcycle.input_source = input_source
    local steering_dt = math.min(dt, MAX_STEERING_DELTA_SECONDS)
    local actor_yaw, steering_applied =
        self:apply_steering(steer, steering_dt)
    local drive_input_applied, drive_mode, target_speed =
        self:apply_auto_drive(actor_yaw, throttle)
    self.last_drive_mode = drive_mode
    local control_signature = string.format(
        "%.2f|%.2f|%s|%s",
        steer,
        throttle,
        input_source,
        drive_mode
    )
    if control_signature ~= self.last_control_signature then
        self.last_control_signature = control_signature
        self:monitor("control_input", {
            steer = string.format("%.2f", steer),
            throttle = string.format("%.2f", throttle),
            input_source = input_source,
            drive_mode = drive_mode,
            target_speed_cm_s = target_speed,
            native_move_suppressed = self.move_input_suppressed,
            drive_route = "character_movement_add_input_vector",
            drive_contract_revision = DRIVE_CONTRACT_REVISION,
        })
    end
    local velocity = self:velocity() or { X = 0.0, Y = 0.0, Z = 0.0 }
    local speed = horizontal_speed(velocity)
    self.root.motorcycle.speed_cm_s = speed
    if speed < LOW_SPEED_THRESHOLD_CM_S then
        self.low_speed_seconds = self.low_speed_seconds + dt
    else
        self.low_speed_seconds = 0.0
    end
    self.root.motorcycle.low_speed_seconds = self.low_speed_seconds
    self:update_visual(speed, velocity, dt, steer)

    self.telemetry_seconds = self.telemetry_seconds + dt
    if self.telemetry_seconds >= TELEMETRY_SECONDS then
        self.telemetry_seconds = self.telemetry_seconds - TELEMETRY_SECONDS
        self.root.motorcycle.telemetry_samples =
            self.root.motorcycle.telemetry_samples + 1
        self:monitor("sample", {
            speed_cm_s = string.format("%.1f", speed),
            low_ms = math.floor(self.low_speed_seconds * 1000.0 + 0.5),
            falling = self:is_falling(self.movement),
            drive_speed = self.drive_speed,
            sprint_speed = self.sprint_speed,
            wheel_degrees = string.format("%.1f", self.wheel_angle),
            wheel_roll_sign = WHEEL_ROLL_SIGN,
            steer = string.format("%.2f", steer),
            throttle = string.format("%.2f", throttle),
            input_source = input_source,
            drive_mode = drive_mode,
            target_speed_cm_s = target_speed,
            native_move_suppressed = self.move_input_suppressed,
            drive_route = "character_movement_add_input_vector",
            drive_contract_revision = DRIVE_CONTRACT_REVISION,
            actor_yaw = string.format("%.1f", actor_yaw or 0.0),
            steering_applied = steering_applied,
            turn_rate_degrees_s = TURN_RATE_DEGREES_PER_SECOND,
            direction_yaw = string.format(
                "%.1f",
                self.root.motorcycle.direction_yaw or 0.0
            ),
            auto_drive = drive_input_applied,
            weapon_mode = "player_native_preserved",
        })
    end

    if self.low_speed_seconds >= LOW_SPEED_DISMOUNT_SECONDS then
        self.root.motorcycle.forced_low_speed_dismounts =
            self.root.motorcycle.forced_low_speed_dismounts + 1
        self:monitor("low_speed_limit", {
            speed_cm_s = string.format("%.1f", speed),
            low_ms = math.floor(self.low_speed_seconds * 1000.0 + 0.5),
            threshold_cm_s = LOW_SPEED_THRESHOLD_CM_S,
            limit_ms = LOW_SPEED_DISMOUNT_SECONDS * 1000,
        })
        self:dismount("low_speed_2s")
        return Result.ok(true, "motorcycle_low_speed_dismount", "motorcycle_tick")
    end
    return Result.ok(true, "motorcycle_tick_complete", "motorcycle_tick")
end

function MotorcycleService:schedule_one_shot_tick()
    local token = self.root:make_runtime_token(self.root:next_action_id())
    return self.actions:schedule_unique(
        TICK_KEY,
        TICK_MS,
        token,
        function()
            local result = self:tick()
            if self.state == MotorcycleService.STATES.MOUNTED
                and self.tick_driver == "one_shot"
            then
                self:schedule_one_shot_tick()
            end
            return result
        end
    )
end

function MotorcycleService:start_tick_driver()
    -- A looping native action can be cancelled from inside its own callback
    -- when the 2 s low-speed rule dismounts. That self-cancellation corrupted
    -- the engine callback during later shutdown. One-shot chaining removes
    -- that re-entrant cancellation boundary.
    self.tick_driver = "one_shot"
    self.root.motorcycle.tick_driver = self.tick_driver
    local scheduled = self:schedule_one_shot_tick()
    if not scheduled.ok then
        self.tick_driver = "stopped"
        self.root.motorcycle.tick_driver = self.tick_driver
    end
    return scheduled
end

function MotorcycleService:stop_tick_driver(reason)
    self.actions:cancel(TICK_KEY, reason or "motorcycle_stop")
    self.tick_driver = "stopped"
    self.root.motorcycle.tick_driver = self.tick_driver
end

function MotorcycleService:apply_rider_animation_flag(enabled)
    if not self:is_valid(self.player) then
        return false
    end
    local flag = self:ensure_movement_flag()
    if flag == nil then
        return false
    end
    local mesh = nil
    local anim = nil
    pcall(function() mesh = unwrap(self.player:GetMesh()) end)
    if self:is_valid(mesh) then
        pcall(function() anim = unwrap(mesh:GetAnimInstance()) end)
    end
    if not self:is_valid(anim) then
        return false
    end
    return pcall(function()
        -- This flag only changes the riding animation's lower-body branch. It
        -- deliberately leaves the real player Shooter and weapon input intact.
        anim:SetUseUpperBodyOnlyWhileRidingFlag(flag, enabled == true)
    end)
end

function MotorcycleService:on_player_weapon_shot(shooter, shooter_address)
    if self.state ~= MotorcycleService.STATES.MOUNTED then
        return Result.ok(false, "motorcycle_shot_outside_mount", "motorcycle_shot")
    end
    if not self:is_same(self:owner_of(shooter), self.player) then
        return Result.ok(false, "motorcycle_foreign_shooter", "motorcycle_shot")
    end
    self.session_weapon_shots = self.session_weapon_shots + 1
    self.root.motorcycle.weapon_shots =
        self.root.motorcycle.weapon_shots + 1
    if self.session_weapon_shots == 1 then
        self:monitor("weapon_shot", {
            shooter = shooter_address or self:address(shooter) or "unavailable",
            session_shots = self.session_weapon_shots,
            weapon_mode = "player_native_preserved",
        })
    end
    return Result.ok(true, "motorcycle_player_shot_observed", "motorcycle_shot")
end

function MotorcycleService:bind_shot_observer()
    if self.shot_observer_bound then
        return Result.ok(
            false,
            "motorcycle_shot_observer_already_bound",
            "motorcycle_shot_observer"
        )
    end
    local observer = self.root.shot_observer_service
    if observer == nil or type(observer.add_shot_observer) ~= "function" then
        return Result.err(
            "shot_observer_unavailable",
            "the actual-shot boundary is unavailable",
            "motorcycle_shot_observer"
        )
    end
    local bound = observer:add_shot_observer(
        SHOT_OBSERVER_KEY,
        function(shooter, shooter_address)
            return self:on_player_weapon_shot(shooter, shooter_address)
        end,
        function()
            return self.state == MotorcycleService.STATES.MOUNTED
        end,
        true
    )
    self.shot_observer_bound = bound.ok == true
    return bound
end

function MotorcycleService:unbind_shot_observer()
    local observer = self.root.shot_observer_service
    local was_bound = self.shot_observer_bound
    self.shot_observer_bound = false
    if observer == nil or type(observer.remove_shot_observer) ~= "function" then
        return Result.ok(
            false,
            "motorcycle_shot_observer_action_absent",
            "motorcycle_shot_observer"
        )
    end
    local removed = observer:remove_shot_observer(SHOT_OBSERVER_KEY)
    if not was_bound and removed.ok then
        return Result.ok(
            false,
            "motorcycle_shot_observer_not_bound",
            "motorcycle_shot_observer"
        )
    end
    return removed
end

function MotorcycleService:can_mount(glider_component, equipment_probe, source)
    local mount_source = source or "unknown"
    self:monitor_mount_stage("state_gate", mount_source, {
        current_state = self.state,
    })
    if self.state ~= MotorcycleService.STATES.ABSENT then
        return false, "already_mounted"
    end
    self:monitor_mount_stage("eligibility_begin", mount_source)
    local eligible, reason = self:update_eligibility("glider_request")
    self:monitor_mount_stage("eligibility_complete", mount_source, {
        eligible = eligible,
        reason = reason,
    })
    if not eligible then
        return false, reason
    end
    self:monitor_mount_stage("helicopter_gate_begin", mount_source)
    if type(self.root.is_helicopter_session_active) == "function"
        and self.root:is_helicopter_session_active()
    then
        return false, "helicopter_session_active"
    end
    self:monitor_mount_stage("helicopter_gate_complete", mount_source, {
        active = false,
    })
    local owner = self:owner_of(glider_component)
    local owner_matches = self:is_same(owner, self.player)
    self:monitor_mount_stage("owner_probe_complete", mount_source, {
        owner_matches = owner_matches,
    })
    if not owner_matches then
        return false, "foreign_glider_component"
    end
    local equipment = type(equipment_probe) == "table"
        and equipment_probe or self:probe_glider_equipment(glider_component)
    local equipment_fields = equipment_monitor_fields(equipment)
    self:monitor_mount_stage(
        "equipment_probe_complete",
        mount_source,
        equipment_fields
    )
    if equipment.allowed ~= true then
        return false, equipment.reason, equipment
    end
    local movement = self:movement_component(self.player)
    local movement_valid = self:is_valid(movement)
    local falling = movement_valid and self:is_falling(movement) or false
    self:monitor_mount_stage("movement_probe_complete", mount_source, {
        movement_valid = movement_valid,
        falling = falling,
    })
    if not movement_valid or not falling then
        return false, "player_not_falling", equipment
    end
    self:monitor_mount_stage("net_mode_begin", mount_source)
    local standalone, mode = self:read_net_mode()
    self.net_mode = mode
    self:monitor_mount_stage("net_mode_complete", mount_source, {
        standalone = standalone,
        net_mode = mode,
    })
    if not standalone then
        return false, "singleplayer_only_" .. tostring(mode), equipment
    end
    if type(self.visual_factory) ~= "function" then
        self:monitor_mount_stage("visual_class_begin", mount_source)
        local visual_class = self:ensure_visual_class(mount_source)
        local visual_class_valid = self:is_valid(visual_class)
        self:monitor_mount_stage("visual_class_complete", mount_source, {
            visual_class_valid = visual_class_valid,
        })
        if not visual_class_valid then
            return false, "visual_class_unavailable", equipment
        end
    end
    return true, "ready", equipment
end

function MotorcycleService:mount(glider_component, source, equipment_probe)
    local mount_source = source or "glider"
    self.root.motorcycle.mount_attempts =
        self.root.motorcycle.mount_attempts + 1
    self:monitor_mount_stage("mount_begin", mount_source, {
        component = self:address(glider_component) or "unavailable",
    })
    local allowed, reason, equipment = self:can_mount(
        glider_component,
        equipment_probe,
        mount_source
    )
    if not allowed then
        local fields = equipment_monitor_fields(equipment)
        fields.reason = reason
        fields.source = mount_source
        self:monitor("mount_rejected", fields)
        return Result.ok(false, reason, "motorcycle_mount")
    end

    self:monitor_mount_stage("can_mount_complete", mount_source, {
        allowed = true,
    })
    self:set_state(MotorcycleService.STATES.MOUNTING, mount_source)
    self:monitor_mount_stage("snapshot_begin", mount_source)
    self.movement = self:movement_component(self.player)
    self.movement_snapshot = self:snapshot_movement(self.movement)
    self.player_parameter = self:player_individual_parameter()
    self.glider_component = unwrap(glider_component)
    self:monitor_mount_stage("snapshot_complete", mount_source, {
        movement_valid = self:is_valid(self.movement),
        player_parameter_valid = self:is_valid(self.player_parameter),
    })
    self:monitor_mount_stage("visual_spawn_begin", mount_source)
    self.visual_actor = self:spawn_visual(mount_source)
    self:monitor_mount_stage("visual_spawn_complete", mount_source, {
        visual_valid = self:is_valid(self.visual_actor),
    })
    if not self:is_valid(self.visual_actor) then
        self:set_state(MotorcycleService.STATES.ABSENT, "visual_spawn_failed")
        self.movement = nil
        self.movement_snapshot = nil
        self.applied_target_speed = nil
        self.player_parameter = nil
        self.glider_component = nil
        self:monitor("mount_failed", { reason = "visual_spawn_failed" })
        return Result.err(
            "visual_spawn_failed",
            "motorcycle visual could not be spawned",
            "motorcycle_mount"
        )
    end
    self:monitor_mount_stage("visual_components_begin", mount_source)
    self:cache_visual_components()
    self:monitor_mount_stage("visual_components_complete", mount_source)
    self:monitor_mount_stage("movement_setup_begin", mount_source)
    local movement_ready = self:write_speed_properties()
        and self:set_movement_flags(true)
        and self:set_native_move_suppressed(true)
    self:monitor_mount_stage("movement_setup_complete", mount_source, {
        movement_ready = movement_ready,
    })
    if not movement_ready then
        self:set_native_move_suppressed(false)
        self:restore_movement()
        self:deactivate_visual()
        self:set_state(MotorcycleService.STATES.ABSENT, "movement_setup_failed")
        self.movement = nil
        self.player_parameter = nil
        self.glider_component = nil
        self:monitor("mount_failed", { reason = "movement_setup_failed" })
        return Result.err(
            "movement_setup_failed",
            "motorcycle movement ownership could not be acquired",
            "motorcycle_mount"
        )
    end

    self:monitor_mount_stage("rider_setup_begin", mount_source)
    self:apply_rider_animation_flag(true)
    self:refresh_fall_guard("mount")
    self:monitor_mount_stage("rider_setup_complete", mount_source)
    self.mount_serial = self.mount_serial + 1
    self.low_speed_seconds = 0.0
    self.telemetry_seconds = 0.0
    self.wheel_angle = 0.0
    self.last_steer = 0.0
    self.last_throttle = 0.0
    self.last_input_source = "none"
    self.last_drive_mode = "cruise"
    self.last_control_signature = nil
    self.session_weapon_shots = 0
    self.last_tick_time = self:now_seconds()
    self.ignore_jump_until = self.last_tick_time + JUMP_DEBOUNCE_SECONDS
    -- The Space press that opened the glider can still be held when the 1 ms
    -- deferred mount completes. Require a release before accepting a new edge.
    self.space_was_down = true
    self.space_release_observed = false
    self:set_state(MotorcycleService.STATES.MOUNTED, mount_source)
    self:monitor_mount_stage("tick_driver_begin", mount_source)
    local scheduled = self:start_tick_driver()
    self:monitor_mount_stage("tick_driver_complete", mount_source, {
        scheduled = scheduled.ok,
        tick_driver = self.tick_driver,
    })
    if not scheduled.ok then
        self:dismount("tick_driver_failed")
        return scheduled
    end
    self.root.motorcycle.mount_count = self.root.motorcycle.mount_count + 1
    local mounted_fields = equipment_monitor_fields(equipment)
    mounted_fields.source = mount_source
    mounted_fields.drive_speed = self.drive_speed
    mounted_fields.sprint_speed = self.sprint_speed
    mounted_fields.net_mode = self.net_mode
    mounted_fields.fall_guard = true
    mounted_fields.weapon_mode = "player_native_preserved"
    mounted_fields.weapon_observer = self.shot_observer_bound
    mounted_fields.visual = PROXY_CLASS
    mounted_fields.ordinary_glider_required = true
    mounted_fields.wingpack_excluded = true
    mounted_fields.model_forward_axis = "+Y"
    mounted_fields.game_forward_axis = "+X"
    mounted_fields.model_root_yaw = MODEL_FORWARD_YAW_DEGREES
    mounted_fields.wheel_roll_sign = WHEEL_ROLL_SIGN
    mounted_fields.wheel_radius_cm = WHEEL_RADIUS_CM
    mounted_fields.visual_root_scale = VISUAL_ROOT_SCALE
    mounted_fields.auto_drive = true
    mounted_fields.input_contract = "A_D_steer_W_boost_S_brake_auto_cruise"
    mounted_fields.native_move_suppressed = self.move_input_suppressed
    mounted_fields.drive_route = "character_movement_add_input_vector"
    mounted_fields.drive_contract_revision = DRIVE_CONTRACT_REVISION
    mounted_fields.turn_rate_degrees_s = TURN_RATE_DEGREES_PER_SECOND
    mounted_fields.tick_driver = self.tick_driver
    mounted_fields.visual_root_z_cm = VISUAL_ROOT_Z_CM
    mounted_fields.visual_reused = self.last_visual_reused
    mounted_fields.visual_pooling = true
    mounted_fields.seat_anchors_ready =
        self.root.motorcycle.seat_anchors_ready == true
    self:monitor("mounted", mounted_fields)
    self:monitor_mount_stage("mount_complete", mount_source, {
        mounted = true,
    })
    return Result.ok(true, "motorcycle_mounted", "motorcycle_mount")
end

function MotorcycleService:dismount(reason)
    self.actions:cancel(
        DEFERRED_MOUNT_KEY,
        reason or "motorcycle_dismount"
    )
    if self.state == MotorcycleService.STATES.ABSENT then
        return Result.ok(false, "motorcycle_already_absent", "motorcycle_dismount")
    end
    local dismount_reason = reason or "unspecified"
    self:set_state(MotorcycleService.STATES.DISMOUNTING, dismount_reason)
    self.actions:cancel(STOCK_GLIDER_SUPPRESS_KEY, dismount_reason)
    local falling = self:is_falling(self.movement)
    if falling then
        -- Keep the no-fall marker alive through the landing that follows an
        -- airborne manual or forced dismount.
        self:refresh_fall_guard("airborne_dismount")
    else
        self:reset_ground_fall_marker()
    end
    self:stop_tick_driver(dismount_reason)
    self:apply_rider_animation_flag(false)
    local native_move_restored = self:set_native_move_suppressed(false)
    local movement_restored = self:restore_movement()
    local visual_deactivated = self:deactivate_visual()
    self.movement = nil
    self.applied_target_speed = nil
    self.player_parameter = nil
    self.glider_component = nil
    self.low_speed_seconds = 0.0
    self.telemetry_seconds = 0.0
    self.last_steer = 0.0
    self.last_throttle = 0.0
    self.last_input_source = "none"
    self.last_drive_mode = "cruise"
    self.last_control_signature = nil
    self.last_tick_time = nil
    self.space_was_down = false
    self.space_release_observed = false
    self.root.motorcycle.speed_cm_s = 0.0
    self.root.motorcycle.low_speed_seconds = 0.0
    self.root.motorcycle.steer_input = 0.0
    self.root.motorcycle.throttle_input = 0.0
    self.root.motorcycle.input_source = "none"
    self.root.motorcycle.drive_mode = "cruise"
    self.root.motorcycle.dismount_count =
        self.root.motorcycle.dismount_count + 1
    self:set_state(MotorcycleService.STATES.ABSENT, dismount_reason)
    self:monitor("dismounted", {
        reason = dismount_reason,
        airborne = falling,
        fall_guard_carried_to_landing = falling,
        movement_restored = movement_restored,
        native_move_restored = native_move_restored,
        visual_deactivated = visual_deactivated,
        visual_destroyed = false,
        visual_pooled = self.root.motorcycle.visual_pooled == true,
        weapon_shots = self.session_weapon_shots,
    })
    self.session_weapon_shots = 0
    return Result.ok(true, "motorcycle_dismounted", "motorcycle_dismount")
end

function MotorcycleService:on_can_gliding(
    component_parameter,
    return_parameter
)
    local component = unwrap(component_parameter)
    if not self:is_same(self:owner_of(component), self.player) then
        return nil
    end
    local replacement = nil
    if self.state == MotorcycleService.STATES.MOUNTED
        or self.state == MotorcycleService.STATES.MOUNTING
    then
        replacement = false
    end
    if replacement ~= nil and return_parameter ~= nil then
        local changed = pcall(function()
            return_parameter:set(replacement)
        end)
        if not changed then
            self:monitor("can_gliding_override_failed", {
                requested = replacement,
            })
        end
    end
    return nil
end

function MotorcycleService:suppress_stock_glider(component, boundary)
    component = unwrap(component)
    if self.state ~= MotorcycleService.STATES.MOUNTED
        or not self:is_same(component, self.glider_component)
    then
        return Result.ok(false, "stock_glider_suppression_stale", "motorcycle_glider")
    end
    if self.stock_glider_suppressed_serial == self.mount_serial then
        return Result.ok(false, "stock_glider_already_suppressed", "motorcycle_glider")
    end
    local cancelled = pcall(function() component:CancelGliding() end)
    local hidden = pcall(function()
        component:SetGliderVisibility(false, true)
    end)
    if not cancelled and not hidden then
        self:monitor("stock_glider_suppression_failed", {
            boundary = boundary or "unknown",
            component = self:address(component) or "unavailable",
        })
        return Result.err(
            "stock_glider_suppression_failed",
            "stock glider cancellation and visibility dispatch both failed",
            "motorcycle_glider"
        )
    end
    self.stock_glider_suppressed_serial = self.mount_serial
    self:monitor("stock_glider_suppressed", {
        boundary = boundary or "unknown",
        cancelled = cancelled,
        hidden = hidden,
        component = self:address(component) or "unavailable",
    })
    return Result.ok(true, "stock_glider_suppressed", "motorcycle_glider")
end

function MotorcycleService:schedule_stock_glider_suppression(component, boundary)
    local token = self.root:make_runtime_token(self.root:next_action_id())
    local scheduled = self.actions:schedule_unique(
        STOCK_GLIDER_SUPPRESS_KEY,
        1,
        token,
        function()
            return self:suppress_stock_glider(component, boundary)
        end
    )
    if not scheduled.ok then
        self.logger:result(
            "WARN",
            "motorcycle_glider_suppression_schedule_failed",
            scheduled,
            { boundary = boundary or "unknown" }
        )
    end
    return scheduled
end

function MotorcycleService:dispatch_deferred_mount(component, source)
    local mount_source = source or "glider"
    self:monitor("mount_deferred_dispatch", {
        source = mount_source,
        component = self:address(component) or "unavailable",
        defer_ms = DEFERRED_MOUNT_MS,
    })
    if self.state == MotorcycleService.STATES.MOUNTED
        and self:is_same(component, self.glider_component)
    then
        self:schedule_stock_glider_suppression(component, mount_source)
        return Result.ok(
            false,
            "motorcycle_deferred_mount_already_active",
            "motorcycle_glider"
        )
    end

    local equipment = self:probe_glider_equipment(component)
    local probe_fields = equipment_monitor_fields(equipment)
    probe_fields.source = mount_source
    probe_fields.component = self:address(component) or "unavailable"
    self:monitor("mount_deferred_probe", probe_fields)
    local mounted = self:mount(component, mount_source, equipment)
    if not mounted.ok then
        self.logger:result("WARN", "motorcycle_mount_failed", mounted, {
            source = mount_source,
        })
    elseif mounted.value == true then
        self:schedule_stock_glider_suppression(component, mount_source)
    end
    return mounted
end

function MotorcycleService:schedule_deferred_mount(component, source)
    local mount_source = source or "glider"
    local token = self.root:make_runtime_token(self.root:next_action_id())
    local scheduled = self.actions:schedule_unique(
        DEFERRED_MOUNT_KEY,
        DEFERRED_MOUNT_MS,
        token,
        function()
            return self:dispatch_deferred_mount(component, mount_source)
        end
    )
    self:monitor("mount_deferred", {
        source = mount_source,
        component = self:address(component) or "unavailable",
        defer_ms = DEFERRED_MOUNT_MS,
        -- A real AsyncRegistry schedule returns the native delayed-action
        -- handle as value; only the coalesced duplicate uses boolean false.
        accepted = scheduled.ok == true and scheduled.value ~= false,
        result = scheduled.code or "unknown",
    })
    if not scheduled.ok then
        self.logger:result(
            "WARN",
            "motorcycle_mount_defer_failed",
            scheduled,
            { source = mount_source }
        )
    end
    return scheduled
end

function MotorcycleService:on_glider_start_boundary(component_parameter, source)
    local component = unwrap(component_parameter)
    local equipment = self:probe_glider_equipment(component)
    local fields = equipment_monitor_fields(equipment)
    fields.source = source or "unknown"
    fields.component = self:address(component) or "unavailable"
    self:monitor("glider_boundary", fields)

    if self.state == MotorcycleService.STATES.MOUNTED
        and self:is_same(component, self.glider_component)
    then
        self:schedule_stock_glider_suppression(component, source)
        return nil
    end
    -- The 0.9.10 user session stopped after glider_boundary and before the
    -- first mount result. That proves a reflected call in mount() re-entered
    -- the BP script pre-hook dispatcher. Keep this hook read-only after the
    -- already completed equipment probe: Zoe/net-mode/asset/spawn/movement
    -- work starts only after OnStartGliding has returned to the game.
    self:schedule_deferred_mount(component, source or "glider")
    return nil
end

function MotorcycleService:on_start_gliding(component_parameter)
    return self:on_glider_start_boundary(
        component_parameter,
        "native_start_gliding"
    )
end

function MotorcycleService:on_blueprint_start_gliding(component_parameter)
    return self:on_glider_start_boundary(
        component_parameter,
        "bp_on_start_gliding"
    )
end

function MotorcycleService:on_start_gliding_after(component_parameter)
    self:suppress_stock_glider(
        unwrap(component_parameter),
        "native_start_gliding_post"
    )
    return nil
end

function MotorcycleService:on_player_jump(
    controller_parameter,
    movement_parameter
)
    if self.state ~= MotorcycleService.STATES.MOUNTED then
        return nil
    end
    local controller = unwrap(controller_parameter)
    local movement = unwrap(movement_parameter)
    if not self:is_same(controller, self.player_controller)
        or not self:is_same(movement, self.movement)
    then
        return nil
    end
    local now = self:now_seconds()
    if now < self.ignore_jump_until then
        self:monitor("jump_debounced", {
            source = "player_jump_hook",
            remaining_ms = math.floor(
                (self.ignore_jump_until - now) * 1000.0 + 0.5
            ),
        })
        return nil
    end
    self:monitor("space_dismount_input", {
        source = "player_jump_hook",
        release_observed = self.space_release_observed,
    })
    self:dismount("spacebar")
    return nil
end

function MotorcycleService:install_hooks()
    if self.hooks_installed then
        return Result.ok(false, "motorcycle_hooks_current", "motorcycle_hooks")
    end
    if type(self.ue.load_asset) == "function" then
        self.ue:load_asset(
            BP_GLIDER_COMPONENT_PACKAGE .. ".BP_GliderComponent"
        )
    end
    local results = {
        self.hooks:register_hook(
            CAN_GLIDING_HOOK.key,
            CAN_GLIDING_HOOK.path,
            nil,
            function(...)
                return self:on_can_gliding(...)
            end
        ),
        self.hooks:register_hook(
            START_GLIDING_HOOK.key,
            START_GLIDING_HOOK.path,
            function(...)
                return self:on_start_gliding(...)
            end,
            function(...)
                return self:on_start_gliding_after(...)
            end
        ),
        self.hooks:register_hook(
            BP_START_GLIDING_HOOK.key,
            BP_START_GLIDING_HOOK.path,
            function(...)
                return self:on_blueprint_start_gliding(...)
            end,
            nil
        ),
        self.hooks:register_hook(
            PLAYER_JUMP_HOOK.key,
            PLAYER_JUMP_HOOK.path,
            nil,
            function(...)
                return self:on_player_jump(...)
            end
        ),
    }
    local combined = Result.combine("motorcycle_hooks", results)
    self.hooks_installed = combined.ok == true
    self:monitor("hooks", {
        can_gliding = results[1].ok == true,
        start_gliding = results[2].ok == true,
        bp_on_start_gliding = results[3].ok == true,
        player_jump = results[4].ok == true,
    })
    return combined
end

function MotorcycleService:apply_user_tuning(values)
    local tuning = type(values) == "table" and values or {}
    local drive = tonumber(tuning.drive_speed) or self.drive_speed
    local sprint = tonumber(tuning.sprint_speed) or self.sprint_speed
    self.drive_speed = clamp(drive, 100.0, 20000.0)
    self.sprint_speed = clamp(sprint, 100.0, 25000.0)
    self.root.motorcycle.drive_speed = self.drive_speed
    self.root.motorcycle.sprint_speed = self.sprint_speed
    if self.state == MotorcycleService.STATES.MOUNTED then
        self:write_speed_properties()
    end
    self:monitor("config", {
        drive_speed = self.drive_speed,
        sprint_speed = self.sprint_speed,
    })
    return Result.ok(true, "motorcycle_tuning_applied", "motorcycle_tuning")
end

function MotorcycleService:start()
    if self.service_started then
        return Result.ok(false, "motorcycle_already_started", "motorcycle_start")
    end
    self.service_started = true
    self:set_state(MotorcycleService.STATES.ABSENT, "service_start")
    local hooks = self:install_hooks()
    local shot_observer = self:bind_shot_observer()
    local started = Result.combine(
        "motorcycle_start",
        { hooks, shot_observer }
    )
    if not started.ok then
        self.service_started = false
        return started
    end
    self:monitor("service_started", {
        low_speed_threshold_cm_s = LOW_SPEED_THRESHOLD_CM_S,
        low_speed_limit_ms = LOW_SPEED_DISMOUNT_SECONDS * 1000,
        tick_ms = TICK_MS,
        tick_driver = "one_shot",
        turn_rate_degrees_s = TURN_RATE_DEGREES_PER_SECOND,
        visual_root_z_cm = VISUAL_ROOT_Z_CM,
        visual_root_scale = VISUAL_ROOT_SCALE,
        wheel_radius_cm = WHEEL_RADIUS_CM,
        visual_pooling = true,
        input_contract = "A_D_steer_W_boost_S_brake_auto_cruise",
        native_move_suppression = "controller_ignore_move_input",
        drive_route = "character_movement_add_input_vector",
        drive_contract_revision = DRIVE_CONTRACT_REVISION,
        singleplayer_only = true,
        ordinary_glider_required = true,
        wingpack_excluded = true,
        fall_damage = "disabled_while_active_and_next_airborne_landing",
    })
    return Result.ok(true, "motorcycle_started", "motorcycle_start")
end

function MotorcycleService:clear(reason)
    local clear_reason = reason or "motorcycle_clear"
    self.actions:cancel(DEFERRED_MOUNT_KEY, clear_reason)
    local shot_observer = self:unbind_shot_observer()
    if self.state ~= MotorcycleService.STATES.ABSENT then
        self:dismount(clear_reason)
    else
        self:stop_tick_driver(clear_reason)
    end
    self:release_visual_reference()
    self.service_started = false
    self.player = nil
    self.player_controller = nil
    self.zoe_handle = nil
    self.zoe_parameter = nil
    self.glider_component = nil
    self.movement = nil
    self.movement_snapshot = nil
    self.applied_target_speed = nil
    self.player_parameter = nil
    self.move_input_suppressed = false
    self.root.motorcycle.native_move_suppressed = false
    self.last_control_signature = nil
    self.visual_class = nil
    self.input_keys = {}
    self.space_was_down = false
    self.space_release_observed = false
    self.jetpack_glider_class = nil
    self.gameplay_statics = nil
    self.pal_utility = nil
    self.movement_flag = nil
    self.eligible = false
    self.eligibility_reason = "cleared"
    self.root.motorcycle.eligible = false
    self.root.motorcycle.eligibility_reason = "cleared"
    self:set_state(MotorcycleService.STATES.ABSENT, clear_reason)
    self:monitor("service_cleared", { reason = clear_reason })
    return Result.ok(
        true,
        "motorcycle_cleared",
        "motorcycle_clear",
        { shot_observer = shot_observer }
    )
end

return MotorcycleService
