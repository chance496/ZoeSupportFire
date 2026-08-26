package.path = "./?.lua;./?/init.lua;" .. package.path

local MotorcycleService = require("zsf.motorcycle.service")
local Result = require("zsf.result")

local function assert_equal(actual, expected, message)
    if actual ~= expected then
        error((message or "values differ") .. ": expected="
            .. tostring(expected) .. " actual=" .. tostring(actual))
    end
end

local function assert_true(value, message)
    if value ~= true then
        error(message or "expected true")
    end
end

local function assert_near(actual, expected, epsilon, message)
    if math.abs(actual - expected) > epsilon then
        error((message or "values differ") .. ": expected="
            .. tostring(expected) .. " actual=" .. tostring(actual))
    end
end

local function object(address)
    return {
        address = address,
        valid = true,
        GetAddress = function(self) return self.address end,
        GetName = function(self) return self.address end,
        IsValid = function(self) return self.valid == true end,
    }
end

local function new_fixture()
    local now = 100.0
    local monitor = {}
    local root = {
        active = true,
        actor_generation = 1,
        runtime_generation = 1,
        map_loading = false,
        next_action_sequence = 0,
        zoe = { handle_count = 1 },
    }
    function root:next_action_id()
        self.next_action_sequence = self.next_action_sequence + 1
        return self.next_action_sequence
    end
    function root:make_runtime_token(action_id)
        return {
            runtime_generation = self.runtime_generation,
            action_id = action_id,
        }
    end
    function root:is_helicopter_session_active()
        return false
    end

    local shot_observer = { entries = {} }
    function shot_observer:add_shot_observer(
        key,
        observer,
        active_when,
        needs_shooter_address
    )
        self.entries[key] = {
            observer = observer,
            active_when = active_when,
            needs_shooter_address = needs_shooter_address,
        }
        return Result.ok(true, "shot_observer_bound", key)
    end
    function shot_observer:remove_shot_observer(key)
        local present = self.entries[key] ~= nil
        self.entries[key] = nil
        return Result.ok(present, "shot_observer_removed", key)
    end
    root.shot_observer_service = shot_observer

    local hooks = { entries = {} }
    function hooks:register_hook(key, path, before, after)
        self.entries[key] = {
            path = path,
            before = before,
            after = after,
        }
        return Result.ok(true, "hook_registered", key)
    end

    local actions = { entries = {}, loop_calls = 0 }
    function actions:schedule_loop(key, delay_ms, token, callback)
        self.loop_calls = self.loop_calls + 1
        self.entries[key] = {
            callback = callback,
            delay_ms = delay_ms,
            token = token,
            looping = true,
        }
        return Result.ok(true, "loop_scheduled", key)
    end
    function actions:schedule_unique(key, delay_ms, token, callback)
        if self.entries[key] ~= nil then
            return Result.ok(false, "already_scheduled", key)
        end
        self.entries[key] = {
            callback = callback,
            delay_ms = delay_ms,
            token = token,
        }
        -- Production AsyncRegistry returns a native handle, not boolean true.
        return Result.ok({ action_handle = key }, "scheduled", key)
    end
    function actions:cancel(key)
        local present = self.entries[key] ~= nil
        self.entries[key] = nil
        return Result.ok(present, "cancelled", key)
    end

    local proxy_class = object("proxy_class")
    local pal_utility = object("pal_utility")
    pal_utility.net_mode = "Standalone"
    function pal_utility:GetNetMode()
        local text = self.net_mode
        return {
            ToString = function() return text end,
        }
    end
    local ue = {}
    ue.stale_wrapper_checks = 0
    function ue:is_valid(value)
        if value ~= nil and value.poison == true then
            self.stale_wrapper_checks = self.stale_wrapper_checks + 1
            error("stale UObject wrapper was dereferenced")
        end
        if value ~= nil and value.valid ~= false then
            return Result.ok(true, "valid", "test")
        end
        return Result.err("invalid", "invalid", "test")
    end
    function ue:address(value)
        if value == nil then
            return Result.err("missing", "missing", "test")
        end
        return Result.ok(value.address, "address", "test")
    end
    function ue:fname(value)
        return Result.ok(value, "fname", "test")
    end
    function ue:static_find(path)
        if path == "/Script/Pal.Default__PalUtility" then
            return Result.ok(pal_utility, "utility", "test")
        end
        if path:find("BP_ZSFMotorcycleVisualProxy_C", 1, true) then
            return Result.ok(proxy_class, "proxy", "test")
        end
        return Result.err("missing", path, "test")
    end
    function ue:load_blueprint_class()
        return Result.ok(proxy_class, "proxy", "test")
    end
    function ue:method_object(value, method_name, ...)
        local method = value and value[method_name]
        if type(method) ~= "function" then
            return Result.err("missing", method_name, "test")
        end
        local ok, result = pcall(method, value, ...)
        if not ok or result == nil then
            return Result.err("dispatch_failed", result, "test")
        end
        return Result.ok(result, method_name, "test")
    end

    local movement = object("movement")
    movement.MaxWalkSpeed = 500.0
    movement.MaxAcceleration = 2048.0
    movement.SprintMaxSpeed = 800.0
    movement.SprintMaxAcceleration = 3000.0
    movement.velocity = { X = 0.0, Y = 0.0, Z = -300.0 }
    movement.input_vectors = {}
    movement.falling = true
    movement.flags = {}
    function movement:IsFalling() return self.falling end
    function movement:IsSwimming() return false end
    function movement:IsEnteredWater() return false end
    function movement:IsClimbing() return false end
    function movement:GetVelocity()
        return {
            X = self.velocity.X,
            Y = self.velocity.Y,
            Z = self.velocity.Z,
        }
    end
    function movement:AddInputVector(direction, force)
        self.input_vectors[#self.input_vectors + 1] = {
            X = direction.X,
            Y = direction.Y,
            Z = direction.Z,
            force = force,
        }
    end
    function movement:SetJumpDisableFlag(_, value)
        self.flags.jump = value
    end
    function movement:SetGliderDisbleFlag(_, value)
        self.flags.glider = value
    end
    function movement:SetDriveMoveFlag(_, value)
        self.flags.drive = value
    end
    function movement:SetOrientToVelocityFlag(_, value)
        self.flags.orient = value
    end

    local player_parameter = object("player_parameter")
    player_parameter.fall_guard_calls = 0
    player_parameter.reset_jump_calls = 0
    function player_parameter:SetNoFallDamageHeightLastJumpedLocation()
        self.fall_guard_calls = self.fall_guard_calls + 1
    end
    function player_parameter:ResetLastJumpedLocation()
        self.reset_jump_calls = self.reset_jump_calls + 1
    end
    local parameter_component = object("parameter_component")
    function parameter_component:GetIndividualParameter()
        return player_parameter
    end

    local anim = object("anim")
    anim.upper_body_flag = false
    function anim:SetUseUpperBodyOnlyWhileRidingFlag(_, value)
        self.upper_body_flag = value
    end
    local mesh = object("mesh")
    function mesh:GetAnimInstance() return anim end
    local player = object("player")
    player.movement_inputs = {}
    player.rotation = { Pitch = 0.0, Yaw = 0.0, Roll = 0.0 }
    player.rotation_updates = 0
    function player:GetCharacterMovement() return movement end
    function player:GetCharacterParameterComponent()
        return parameter_component
    end
    function player:GetMesh() return mesh end
    function player:GetNetMode() return 0 end
    function player:K2_GetActorLocation()
        return { X = 0.0, Y = 0.0, Z = 1000.0 }
    end
    function player:K2_GetActorRotation()
        return {
            Pitch = self.rotation.Pitch,
            Yaw = self.rotation.Yaw,
            Roll = self.rotation.Roll,
        }
    end
    function player:K2_SetActorRotation(rotation)
        self.rotation = {
            Pitch = rotation.Pitch,
            Yaw = rotation.Yaw,
            Roll = rotation.Roll,
        }
        self.rotation_updates = self.rotation_updates + 1
        return true
    end
    function player:AddMovementInput(direction, scale, force)
        self.movement_inputs[#self.movement_inputs + 1] = {
            X = direction.X,
            Y = direction.Y,
            Z = direction.Z,
            scale = scale,
            force = force,
        }
    end
    local jetpack_glider = object("jetpack_glider")
    jetpack_glider.equipped = false
    function jetpack_glider:IsEquipJetpackGlider()
        return self.equipped
    end
    player.PalJetpackGlider = jetpack_glider
    local player_shooter = object("player_shooter")
    function player_shooter:GetOwner() return player end

    local controller = object("controller")
    controller.space_down = true
    controller.keys_down = { D = true }
    controller.keyboard_axis_reads = 0
    controller.ignore_move_input = false
    controller.ignore_move_calls = {}
    function controller:GetKeyboardMoveValue()
        self.keyboard_axis_reads = self.keyboard_axis_reads + 1
        -- Deliberately misleading: production must read physical keyboard
        -- keys instead of Pal's rotated non-Pal-pawn axis layout.
        return { X = -1.0, Y = -1.0 }
    end
    function controller:GetControllerLeftStickValue()
        return { X = 0.0, Y = 0.0 }
    end
    function controller:IsInputKeyDown(key)
        if key == nil then return false end
        if key.KeyName == "SpaceBar" then
            return self.space_down == true
        end
        return self.keys_down[key.KeyName] == true
    end
    function controller:SetIgnoreMoveInput(value)
        self.ignore_move_input = value == true
        self.ignore_move_calls[#self.ignore_move_calls + 1] = value == true
    end
    local zoe_handle = object("zoe_handle")
    local zoe_parameter = object("zoe_parameter")
    zoe_parameter.dead = false
    function zoe_parameter:IsDead() return self.dead end

    local glider = object("glider")
    local current_glider = object("BP_Glider_Tera_C")
    glider.equipped = true
    glider.cancel_calls = 0
    glider.hidden_calls = 0
    function glider:GetOwner() return player end
    function glider:IsEquipGlider() return self.equipped end
    function glider:GetCurrentGliderObject() return current_glider end
    function glider:CancelGliding()
        self.cancel_calls = self.cancel_calls + 1
    end
    function glider:SetGliderVisibility(visible)
        if visible == false then
            self.hidden_calls = self.hidden_calls + 1
        end
    end

    local visuals = {}
    local function make_pivot(name)
        local pivot = object(name)
        pivot.rotations = {}
        function pivot:K2_SetRelativeRotation(rotation)
            self.rotations[#self.rotations + 1] = {
                Pitch = rotation.Pitch,
                Yaw = rotation.Yaw,
                Roll = rotation.Roll,
            }
            return true
        end
        return pivot
    end
    local function make_visual()
        local visual = object("visual_" .. tostring(#visuals + 1))
        visual.RearWheelPivot = make_pivot("rear")
        visual.FrontWheelPivot = make_pivot("front")
        visual.FrontSteerPivot = make_pivot("steer")
        visual.DriverSeatAnchor = object("driver_seat")
        visual.PassengerSeatAnchor = object("passenger_seat")
        visual.destroyed = false
        function visual:SetActorHiddenInGame(value) self.hidden = value end
        function visual:SetActorEnableCollision(value) self.collision = value end
        function visual:K2_DetachFromActor() return true end
        function visual:K2_DestroyActor()
            self.destroyed = true
            self.valid = false
        end
        visuals[#visuals + 1] = visual
        return visual
    end

    local logger = {
        emit = function() end,
        result = function() end,
    }
    local service = MotorcycleService.new(
        root,
        ue,
        logger,
        hooks,
        actions,
        {
            clock = function() return now end,
            monitor_sink = function(line) monitor[#monitor + 1] = line end,
            visual_factory = function() return make_visual() end,
        }
    )

    local fixture = {
        service = service,
        root = root,
        ue = ue,
        proxy_class = proxy_class,
        hooks = hooks,
        shot_observer = shot_observer,
        actions = actions,
        movement = movement,
        player = player,
        player_shooter = player_shooter,
        controller = controller,
        zoe_handle = zoe_handle,
        zoe_parameter = zoe_parameter,
        player_parameter = player_parameter,
        pal_utility = pal_utility,
        glider = glider,
        current_glider = current_glider,
        jetpack_glider = jetpack_glider,
        visuals = visuals,
        monitor = monitor,
        advance = function(seconds) now = now + seconds end,
    }
    return fixture
end

local function observe_ready(fixture)
    local started = fixture.service:start()
    assert_true(started.ok, "service must start")
    local observed = fixture.service:observe({
        trainer = fixture.player,
        controller = fixture.controller,
        zoe_handle = fixture.zoe_handle,
        zoe_parameter = fixture.zoe_parameter,
    })
    assert_true(observed.ok, "party context must be accepted")
    assert_true(fixture.root.motorcycle.eligible,
        "living party Zoe must make the skill eligible")
end

local function run_action(fixture, key, message)
    local action = fixture.actions.entries[key]
    assert_true(action ~= nil and type(action.callback) == "function",
        message or ("scheduled action missing: " .. key))
    fixture.actions.entries[key] = nil
    return action.callback()
end

local function mount_from_glider(fixture)
    fixture.controller.space_down = true
    local visual_count_before = #fixture.visuals
    local return_parameter = { value = false }
    function return_parameter:set(value) self.value = value end
    fixture.service:on_can_gliding(fixture.glider, return_parameter)
    assert_equal(return_parameter.value, false,
        "the skill must preserve vanilla CanGliding instead of forcing it")
    fixture.service:on_blueprint_start_gliding(fixture.glider)
    assert_equal(fixture.service.state, MotorcycleService.STATES.ABSENT,
        "BP pre-hook must not mount synchronously")
    assert_equal(#fixture.visuals, visual_count_before,
        "BP pre-hook must not spawn the visual synchronously")
    assert_true(fixture.actions.entries[
        "zsf_motorcycle_suppress_stock_glider"
    ] == nil, "stock-glider mutation must wait until deferred mount succeeds")
    local deferred = fixture.actions.entries[
        "zsf_motorcycle_deferred_mount"
    ]
    assert_true(deferred ~= nil and deferred.delay_ms == 1,
        "BP OnStartGliding must defer the complete mount pipeline")
    run_action(
        fixture,
        "zsf_motorcycle_deferred_mount",
        "deferred mount action must be runnable"
    )
    assert_equal(fixture.service.state, MotorcycleService.STATES.MOUNTED,
        "deferred air jump must mount the motorcycle")
    run_action(
        fixture,
        "zsf_motorcycle_suppress_stock_glider",
        "successful deferred mount must schedule stock-glider suppression"
    )
end

-- The replacement is fail-closed: no ordinary glider and Wingpack equipment
-- both leave vanilla state untouched even when the boundary is called directly.
local no_glider_fixture = new_fixture()
observe_ready(no_glider_fixture)
no_glider_fixture.glider.equipped = false
local no_glider_probe = no_glider_fixture.service:probe_glider_equipment(
    no_glider_fixture.glider
)
assert_equal(no_glider_probe.reason, "ordinary_glider_not_equipped",
    "missing ordinary glider must be classified explicitly")
no_glider_fixture.service:on_blueprint_start_gliding(no_glider_fixture.glider)
assert_equal(no_glider_fixture.service.state, MotorcycleService.STATES.ABSENT,
    "no equipped ordinary glider must not mount")
run_action(
    no_glider_fixture,
    "zsf_motorcycle_deferred_mount",
    "no-glider boundary must resolve outside the BP hook"
)
assert_equal(no_glider_fixture.service.state, MotorcycleService.STATES.ABSENT,
    "deferred no-glider probe must remain rejected")
assert_equal(no_glider_fixture.glider.cancel_calls, 0,
    "no-glider rejection must not cancel vanilla state")

local wingpack_fixture = new_fixture()
observe_ready(wingpack_fixture)
wingpack_fixture.jetpack_glider.equipped = true
local wingpack_probe = wingpack_fixture.service:probe_glider_equipment(
    wingpack_fixture.glider
)
assert_equal(wingpack_probe.reason, "wingpack_equipped",
    "Wingpack must take precedence over the ordinary-glider route")
wingpack_fixture.service:on_blueprint_start_gliding(wingpack_fixture.glider)
assert_equal(wingpack_fixture.service.state, MotorcycleService.STATES.ABSENT,
    "equipped Wingpack must not mount")
run_action(
    wingpack_fixture,
    "zsf_motorcycle_deferred_mount",
    "Wingpack boundary must resolve outside the BP hook"
)
assert_equal(wingpack_fixture.service.state, MotorcycleService.STATES.ABSENT,
    "deferred Wingpack probe must remain rejected")
assert_equal(wingpack_fixture.glider.cancel_calls, 0,
    "Wingpack rejection must not cancel vanilla state")

local multiplayer_fixture = new_fixture()
observe_ready(multiplayer_fixture)
multiplayer_fixture.pal_utility.net_mode = "Client"
multiplayer_fixture.service:on_blueprint_start_gliding(
    multiplayer_fixture.glider
)
assert_equal(multiplayer_fixture.service.state, MotorcycleService.STATES.ABSENT,
    "a readable multiplayer client mode must remain excluded")
run_action(
    multiplayer_fixture,
    "zsf_motorcycle_deferred_mount",
    "multiplayer boundary must resolve outside the BP hook"
)
assert_equal(multiplayer_fixture.service.state, MotorcycleService.STATES.ABSENT,
    "deferred multiplayer probe must remain excluded")
assert_equal(multiplayer_fixture.glider.cancel_calls, 0,
    "multiplayer rejection must not cancel the stock glider")

local cleared_fixture = new_fixture()
observe_ready(cleared_fixture)
cleared_fixture.service:on_blueprint_start_gliding(cleared_fixture.glider)
assert_true(cleared_fixture.actions.entries[
    "zsf_motorcycle_deferred_mount"
] ~= nil, "mount must be pending before lifecycle clear")
cleared_fixture.service:clear("test_clear")
assert_true(cleared_fixture.actions.entries[
    "zsf_motorcycle_deferred_mount"
] == nil, "lifecycle clear must cancel a pending deferred mount")
assert_equal(#cleared_fixture.visuals, 0,
    "a cleared pending mount must never spawn a visual")

-- A class wrapper left by an earlier visual must be discarded without even an
-- IsValid call. The next mount always reacquires the canonical Blueprint class.
local stale_class_fixture = new_fixture()
stale_class_fixture.service.visual_class = { poison = true }
local reacquired_class = stale_class_fixture.service:ensure_visual_class(
    "stale_class_regression"
)
assert_equal(reacquired_class, stale_class_fixture.proxy_class,
    "a fresh proxy class must be reacquired by canonical object path")
assert_equal(stale_class_fixture.ue.stale_wrapper_checks, 0,
    "the retained stale class wrapper must never be dereferenced")
assert_equal(stale_class_fixture.service.visual_class, nil,
    "visual class wrappers must not be cached across mount sessions")

-- Match the user crash sequence: mount, recall Zoe, resummon Zoe, then mount
-- again. Ordinary dismount pools the first visual instead of crossing the
-- engine's Blueprint destruction boundary from inside a movement callback.
local lifecycle_fixture = new_fixture()
observe_ready(lifecycle_fixture)
mount_from_glider(lifecycle_fixture)
lifecycle_fixture.service.visual_class = { poison = true }
lifecycle_fixture.service:observe(nil)
assert_equal(lifecycle_fixture.service.state, MotorcycleService.STATES.ABSENT,
    "recalling Zoe must force a complete motorcycle dismount")
assert_true(not lifecycle_fixture.visuals[1].destroyed
        and lifecycle_fixture.visuals[1].hidden == true,
    "recalling Zoe must hide and retain the first motorcycle visual")
assert_equal(lifecycle_fixture.service.visual_class, nil,
    "recalling Zoe must discard the previous visual class wrapper")
local reobserved = lifecycle_fixture.service:observe({
    trainer = lifecycle_fixture.player,
    controller = lifecycle_fixture.controller,
    zoe_handle = lifecycle_fixture.zoe_handle,
    zoe_parameter = lifecycle_fixture.zoe_parameter,
})
assert_true(reobserved.ok and lifecycle_fixture.root.motorcycle.eligible,
    "resummoned Zoe must restore motorcycle eligibility")
mount_from_glider(lifecycle_fixture)
assert_equal(#lifecycle_fixture.visuals, 1,
    "mounting after Zoe resummon must reuse the pooled visual")
assert_true(lifecycle_fixture.visuals[1].hidden == false,
    "the pooled visual must be made visible on remount")
assert_equal(lifecycle_fixture.service.state,
    MotorcycleService.STATES.MOUNTED,
    "mounting again after Zoe resummon must succeed")
lifecycle_fixture.service:dismount("resummon_regression_complete")

local fixture = new_fixture()
observe_ready(fixture)
local bp_hook = fixture.hooks.entries.zsf_motorcycle_bp_on_start_gliding
assert_true(bp_hook ~= nil and type(bp_hook.before) == "function",
    "the actual BP_GliderComponent OnStartGliding pre-hook must be installed")
assert_equal(bp_hook.path,
    "/Game/Pal/Blueprint/Component/Glider/BP_GliderComponent.BP_GliderComponent_C:OnStartGliding",
    "the BP glider hook must target the current player component override")
mount_from_glider(fixture)

local ordinary_boundary_found = false
local deferred_mount_found = false
local deferred_dispatch_found = false
local mount_complete_stage_found = false
for _, line in ipairs(fixture.monitor) do
    if line:find("|event=glider_boundary|", 1, true)
        and line:find("|ordinary_glider=true|", 1, true)
        and line:find("|source=bp_on_start_gliding|", 1, true)
        and line:find("|wingpack=false", 1, true)
    then
        ordinary_boundary_found = true
    end
    if line:find("|event=mount_deferred|", 1, true)
        and line:find("|accepted=true|", 1, true)
        and line:find("|source=bp_on_start_gliding|", 1, true)
    then
        deferred_mount_found = true
    end
    if line:find("|event=mount_deferred_dispatch|", 1, true)
        and line:find("|source=bp_on_start_gliding|", 1, true)
    then
        deferred_dispatch_found = true
    end
    if line:find("|event=mount_stage|", 1, true)
        and line:find("|stage=mount_complete|", 1, true)
    then
        mount_complete_stage_found = true
    end
end
assert_true(ordinary_boundary_found,
    "monitoring must identify the ordinary-glider BP boundary")
assert_true(deferred_mount_found,
    "monitoring must prove that the BP hook only scheduled the mount")
assert_true(deferred_dispatch_found,
    "monitoring must prove that the mount ran after the BP hook")
assert_true(mount_complete_stage_found,
    "monitoring must expose completion of the staged mount pipeline")

assert_equal(fixture.movement.MaxWalkSpeed, 1600.0,
    "drive speed default must be applied")
assert_equal(fixture.movement.SprintMaxSpeed, 2500.0,
    "sprint speed default must be applied")
assert_true(fixture.movement.flags.jump,
    "jump must be blocked while mounted so the same key can dismount")
assert_true(fixture.movement.flags.glider,
    "the stock glider must be disabled while mounted")
assert_equal(fixture.movement.flags.drive, nil,
    "motorcycle must not enable Pal's all-directions-forward drive remap")
assert_equal(fixture.movement.flags.orient, nil,
    "motorcycle must not let velocity orientation override manual steering")
assert_equal(fixture.glider.cancel_calls, 1,
    "the stock glider must be cancelled after interception")
assert_true(fixture.player_parameter.fall_guard_calls >= 1,
    "mount must arm fall-damage protection")
assert_true(fixture.root.motorcycle.seat_anchors_ready,
    "the proxy must expose driver and Zoe passenger seat anchors")
assert_equal(fixture.root.motorcycle.visual_root_scale, 0.75,
    "the proxy telemetry must expose the finalized compact-bike scale")
assert_equal(fixture.root.motorcycle.wheel_radius_cm, 32.80875,
    "wheel telemetry must match the scaled visual geometry")
assert_equal(fixture.service.tick_driver, "one_shot",
    "motorcycle ticks must use self-cancel-safe one-shot chaining")
assert_equal(fixture.actions.loop_calls, 0,
    "motorcycle mounting must never create a cancellable native loop")
assert_equal(fixture.actions.entries.zsf_motorcycle_tick.delay_ms, 16,
    "native movement input must be refreshed at frame cadence")
assert_true(fixture.controller.ignore_move_input,
    "mounted motorcycle must suppress the stock WASD movement path")
assert_equal(fixture.controller.ignore_move_calls[1], true,
    "native movement suppression must be acquired exactly at mount")
assert_true(fixture.root.motorcycle.native_move_suppressed,
    "movement ownership must be observable")

-- The shared read-only shot boundary must prove an actual player weapon shot
-- while mounted without taking ownership of the player's Shooter component.
local shot_route = fixture.shot_observer.entries.zsf_motorcycle_player_shot
assert_true(shot_route ~= nil and shot_route.active_when(),
    "mounted motorcycle must activate the actual-shot observer")
local shot = shot_route.observer(fixture.player_shooter, "player_shooter")
assert_true(shot.ok and shot.value == true,
    "the player's own Shooter must be observed while mounted")
assert_equal(fixture.root.motorcycle.weapon_shots, 1,
    "actual mounted weapon shots must be counted")

-- A moving sample rotates both wheels and resets the low-speed timer.
fixture.movement.velocity = { X = 400.0, Y = 0.0, Z = -100.0 }
fixture.advance(0.05)
fixture.service:tick()
assert_equal(fixture.root.motorcycle.low_speed_seconds, 0.0,
    "speed at or above the threshold must reset the timer")
assert_true(fixture.root.motorcycle.wheel_updates >= 1,
    "wheel pivots must rotate while moving")
local first_visual = fixture.visuals[1]
local rear_rotation = first_visual.RearWheelPivot.rotations[
    #first_visual.RearWheelPivot.rotations
]
local steer_rotation = first_visual.FrontSteerPivot.rotations[
    #first_visual.FrontSteerPivot.rotations
]
assert_true(rear_rotation.Roll < 0.0,
    "forward +X travel must roll a +Y-authored wheel in the forward direction")
assert_near(rear_rotation.Roll, -34.927133, 0.001,
    "wheel roll distance must use the finalized 32.80875 cm radius")
assert_equal(steer_rotation.Yaw, 25.0,
    "positive right input must steer the front assembly to the right")
assert_near(fixture.player.rotation.Yaw, 6.0, 0.001,
    "positive right input must rotate the actual rider and chassis")
assert_true(fixture.player.rotation_updates >= 1
        and fixture.root.motorcycle.steering_updates >= 1,
    "actual chassis steering updates must be observable")
local drive_input = fixture.movement.input_vectors[
    #fixture.movement.input_vectors
]
assert_true(drive_input ~= nil and drive_input.X > 0.0
        and drive_input.Y > 0.0 and drive_input.force == true,
    "auto drive must feed CharacterMovement a forced forward-right vector")
assert_equal(#fixture.player.movement_inputs, 0,
    "controller-ignored PalPlayerCharacter input must not be used")
assert_true(fixture.root.motorcycle.drive_input_updates >= 1,
    "auto-drive direction updates must be observable")
assert_equal(fixture.controller.keyboard_axis_reads, 0,
    "rotated Pal keyboard axes must never drive motorcycle controls")
assert_equal(fixture.root.motorcycle.input_source, "keyboard",
    "physical D input must be reported as keyboard steering")
assert_equal(fixture.root.motorcycle.throttle_input, 0.0,
    "A/D must not leak into the W/S throttle axis")

-- W raises the cruise target to the configured sprint speed. S owns braking
-- and removes the automatic forward input instead of becoming another forward
-- direction through Pal's native movement remapping.
fixture.controller.keys_down.D = false
fixture.controller.keys_down.W = true
fixture.advance(0.05)
fixture.service:tick()
assert_equal(fixture.root.motorcycle.drive_mode, "boost",
    "W must select boost mode")
assert_equal(fixture.root.motorcycle.throttle_input, 1.0,
    "W must produce positive throttle")
assert_equal(fixture.movement.MaxWalkSpeed, 2500.0,
    "W must use the configured sprint speed")
local movement_input_count = #fixture.movement.input_vectors
fixture.controller.keys_down.W = false
fixture.controller.keys_down.S = true
fixture.advance(0.05)
fixture.service:tick()
assert_equal(fixture.root.motorcycle.drive_mode, "brake",
    "S must select braking instead of forward movement")
assert_equal(fixture.root.motorcycle.throttle_input, -1.0,
    "S must produce negative throttle")
assert_equal(#fixture.movement.input_vectors, movement_input_count,
    "S must not submit another forced-forward movement input")
fixture.controller.keys_down.S = false

-- The threshold is strict and input-independent: four 0.5 s samples below
-- 50 cm/s force a dismount at exactly two seconds.
fixture.movement.velocity = { X = 49.0, Y = 0.0, Z = -500.0 }
for _ = 1, 3 do
    fixture.advance(0.5)
    fixture.service:tick()
    assert_equal(fixture.service.state, MotorcycleService.STATES.MOUNTED,
        "sub-two-second low speed must remain mounted")
end
fixture.advance(0.5)
fixture.service:tick()
assert_equal(fixture.service.state, MotorcycleService.STATES.ABSENT,
    "two seconds below 50 cm/s must force dismount")
assert_equal(fixture.root.motorcycle.forced_low_speed_dismounts, 1,
    "forced dismount counter")
assert_equal(fixture.movement.MaxWalkSpeed, 500.0,
    "dismount must restore the original walk speed")
assert_equal(fixture.movement.SprintMaxSpeed, 800.0,
    "dismount must restore the original sprint speed")
assert_equal(fixture.movement.flags.jump, false,
    "dismount must release the jump flag")
assert_true(not fixture.controller.ignore_move_input,
    "dismount must restore the stock player movement path")
assert_equal(fixture.controller.ignore_move_calls[
        #fixture.controller.ignore_move_calls
    ], false, "dismount must balance native movement suppression")
assert_true(not fixture.visuals[1].destroyed
        and fixture.visuals[1].hidden == true,
    "dismount must pool the hidden visual proxy without destroying it")

-- Manual Space dismount polls the real controller key because the player
-- controller OnJump boundary is not emitted after jump is disabled. The mount
-- press must be released before a new rising edge can dismount.
fixture.movement.velocity = { X = 500.0, Y = 0.0, Z = -100.0 }
mount_from_glider(fixture)
fixture.advance(0.25)
fixture.service:tick()
assert_equal(fixture.service.state, MotorcycleService.STATES.MOUNTED,
    "holding the mount Space press must not immediately dismount")
fixture.controller.space_down = false
fixture.advance(0.05)
fixture.service:tick()
assert_equal(fixture.service.state, MotorcycleService.STATES.MOUNTED,
    "releasing Space must only arm the next dismount press")
fixture.controller.space_down = true
fixture.advance(0.05)
fixture.service:tick()
assert_equal(fixture.service.state, MotorcycleService.STATES.ABSENT,
    "a new Space press must dismount through controller polling")
assert_equal(fixture.root.motorcycle.dismount_count, 2,
    "manual and forced dismounts must both be counted")
assert_true(fixture.player_parameter.fall_guard_calls >= 2,
    "an airborne dismount must carry no-fall protection to landing")

-- A dead Zoe removes eligibility immediately and cannot start another mount.
fixture.zoe_parameter.dead = true
fixture.service:observe({
    trainer = fixture.player,
    controller = fixture.controller,
    zoe_handle = fixture.zoe_handle,
    zoe_parameter = fixture.zoe_parameter,
})
local rejected = fixture.service:mount(fixture.glider, "dead_zoe_probe")
assert_true(rejected.ok and rejected.value == false,
    "dead Zoe must reject the motorcycle skill")

local evidence_found = false
for _, line in ipairs(fixture.monitor) do
    if line:find("|event=low_speed_limit|", 1, true)
        and line:find("|limit_ms=2000", 1, true)
        and line:find("|threshold_cm_s=50", 1, true)
    then
        evidence_found = true
    end
end
assert_true(evidence_found,
    "monitoring must expose the strict low-speed rule")

print("P4_MOTORCYCLE_SERVICE_TEST PASS"
    .. " ordinary_glider_only=true wingpack_excluded=true"
    .. " bp_glider_boundary=true deferred_mount=true hook_safe=true"
    .. " mount_stages=true glider_replace=true wheels=true no_fall=true"
    .. " wheel_direction=true actor_turn=true auto_drive_direction=true"
    .. " physical_wasd=true W_boost_S_brake=true native_move_lock=true"
    .. " frame_cadence_input=true direct_character_movement=true"
    .. " compact_scale=true wheel_radius=true"
    .. " seat_anchors=true visual_pool=true one_shot_tick=true"
    .. " low_speed_2s=true space_dismount=true space_polling=true"
    .. " stale_class_safe=true resummon_safe=true"
    .. " weapons_preserved=true weapon_shot_observed=true")
