-- A small model of the game for playing whole helicopter rides: Zoe and her AI, the player, the
-- stock ride and get-off, summon and recall, and the passing of time. The helicopter service,
-- its timers, the runtime root and the summon and recall events are the real ones.
--
-- Zoe behaves as measured in the running game: a recall never destroys her. It switches her body
-- and her AI off and the next summon switches both on again, but while the player rides her a
-- recall switches off neither. Whatever else was changed on her stays until it is put back.
local AsyncRegistry = require("zsf.async_registry")
local Constants = require("zsf.helicopter.constants")
local Fixture = require("tests.helicopter_fixture")
local HelicopterService = require("zsf.helicopter.service")
local LifecycleDispatcher = require("zsf.lifecycle_dispatcher")
local Result = require("zsf.result")
local Runtime = require("zsf.runtime")

local CONFIG = Constants.CONFIG
local nothing, object = Fixture.nothing, Fixture.object

local RIDER = "/Script/Pal.PalRiderComponent"
local SHOOTER = "/Script/Pal.PalShooterComponent"
local PARAMETER = "/Script/Pal.PalCharacterParameterComponent"
local STATIC_PARAMETER = "/Script/Pal.PalStaticCharacterParameterComponent"
local DAMAGE_REACTION = "/Script/Pal.PalDamageReactionComponent"
local AI_DAMAGE_REACTION = "/Script/Pal.PalAIDamageReactionComponent"
local CAMERA_BOOM = "/Script/Pal.PalShooterSpringArmComponent"
local PARTNER = "/Game/Mods/ZoeSupportFire/Helicopter/BP_ZoePartnerSkillParameterComponent"
    .. ".BP_ZoePartnerSkillParameterComponent_C"

local FRAME = 1 / 60
local WALKING, FALLING = 1, 3

-- A component whose tick can be switched.
local function component(address)
    local value = object(address)
    value.tick = true
    value.IsComponentTickEnabled = function(self) return self.tick end
    value.SetComponentTickEnabled = function(self, enabled) self.tick = enabled end
    return value
end

-- A named switch such as SetDisableShootFlag: on as long as one name holds it.
local function add_flag(owner, method, field)
    owner[field] = {}
    owner[method] = function(self, flag, on)
        self[field][flag] = on == true or nil
    end
end

local function new_movement(address)
    local movement = component(address)
    movement.OverrideFlySpeed = -1
    movement.OverrideFlySprintSpeed = -1
    movement.FlySpeed_Default = 420
    movement.FlySprintSpeed_Default = 500
    movement.FlyingRideDescentSpeedMultiplier = 2
    movement.MaxFlySpeed = 600
    movement.SprintMaxSpeed = 500
    movement.MaxAcceleration = 4096
    movement.SprintMaxAcceleration = 40
    movement.BrakingDecelerationFlying = 0
    movement.bOrientRotationToMovement = true
    movement.GravityScale = 1
    movement.MovementMode = WALKING
    movement.CustomMovementMode = 0
    movement.StopMovementImmediately = function() end
    movement.SetMovementMode = function(self, mode, custom)
        self.MovementMode, self.CustomMovementMode = mode, custom
    end
    movement.GetMaxSpeed = function(self) return self.FlySpeed_Default end
    movement.GetMaxAcceleration = function(self) return self.MaxAcceleration end
    movement.GetMaxBrakingDeceleration = function(self)
        return self.BrakingDecelerationFlying
    end
    movement.GetWalkSpeedMultiplier = function() return 1 end
    add_flag(movement, "SetBlowVelocityDisableFlag", "no_blow_velocity")
    add_flag(movement, "SetLeanBackDisableFlag", "no_lean_back")
    return movement
end

local function new_shooter(address)
    local shooter = component(address)
    shooter.shooting = false
    shooter.ReleaseTrigger = function() end
    shooter.ChangeIsShooting = function(self, shooting) self.shooting = shooting end
    shooter.IsShooting = function(self) return self.shooting end
    add_flag(shooter, "SetDisableShootFlag", "no_shoot")
    add_flag(shooter, "SetDisableAimFlag", "no_aim")
    return shooter
end

-- A component the mod adds: the helicopter's gun, the mesh it aims with, the interaction sphere.
local function new_added_component(address)
    local added = component(address)
    added.shots = 0
    added.ShootBullet = function(self)
        assert(self.valid, "a shot from a gun that is gone")
        self.shots = self.shots + 1
    end
    added.Const_ShootInterval = CONFIG.machinegun_shoot_interval
    added.Const_WeaponDamage = Constants.MACHINEGUN_FIXED_DAMAGE
    added.Const_BulletSpeed = CONFIG.machinegun_bullet_speed
    added.Const_BulletAngle = CONFIG.machinegun_bullet_angle
    added.DoesSocketExist = function() return true end
    added.GetSocketTransform = function()
        return { Translation = { X = 346.2220925094973, Y = 0, Z = 0 } }
    end
    for _, name in ipairs({
        "K2_AttachToComponent", "K2_DetachFromComponent", "K2_SetRelativeTransform",
        "K2_SetWorldTransform", "ReleaseTrigger", "SetCollisionEnabled",
        "SetCollisionObjectType", "SetCollisionResponseToAllChannels",
        "SetCollisionResponseToChannel", "SetEnableInteract", "SetGenerateOverlapEvents",
        "SetGunMesh", "SetHiddenInGame", "SetSphereRadius", "SetStaticMesh", "SetVisibility",
    }) do
        added[name] = function() end
    end
    return added
end

local function new_character(address, location)
    local actor = Fixture.located_object(address, location)
    actor.tick, actor.collision, actor.bHidden, actor.hand_visible = true, true, false, true
    actor.bActiveCollisionMovement, actor.bOtomoCollisionProfile = true, true
    actor.Mesh = component(address .. "_mesh")
    actor.Mesh.visible, actor.Mesh.bHiddenInGame = true, false
    actor.Mesh.IsVisible = function(self) return self.visible end
    actor.Mesh.SetVisibility = function(self, visible) self.visible = visible end
    actor.Mesh.SetHiddenInGame = function(self, hidden) self.bHiddenInGame = hidden end
    actor.GetMesh = function(self) return self.Mesh end
    actor.SetActorHiddenInGame = function(self, hidden) self.bHidden = hidden end
    -- The body of somebody unseen stands still, until somebody starts it again.
    actor.SetVisibleCharacterMesh = function(self, visible)
        self.Mesh.visible, self.Mesh.tick = visible, visible
    end
    actor.SetVisibleHandAttachMesh = function(self, visible) self.hand_visible = visible end
    actor.GetActorEnableCollision = function(self) return self.collision end
    actor.SetActorEnableCollision = function(self, enabled) self.collision = enabled end
    actor.SetActiveCollisionMovement = function(self, enabled)
        self.bActiveCollisionMovement = enabled
    end
    actor.SetOtomoCollisionProfile = function(self, enabled)
        self.bOtomoCollisionProfile = enabled
    end
    actor.IsActorTickEnabled = function(self) return self.tick end
    actor.SetActorTickEnabled = function(self, enabled) self.tick = enabled end
    actor.HasAuthority = function() return true end
    actor.K2_GetActorRotation = function() return { Pitch = 0, Yaw = 0, Roll = 0 } end
    actor.K2_TeleportTo = function(self, target)
        self.location = target
        return true
    end

    actor.capsule = component(address .. "_capsule")
    actor.capsule.camera_response, actor.capsule.profile = 2, "Pawn"
    actor.capsule.GetCollisionResponseToChannel = function(self) return self.camera_response end
    actor.capsule.SetCollisionResponseToChannel = function(self, _, response)
        self.camera_response = response
    end
    actor.capsule.GetCollisionProfileName = function(self) return self.profile end
    actor.GetCapsuleComponent = function(self) return self.capsule end
    actor.RootComponent = actor.capsule

    actor.movement = new_movement(address .. "_movement")
    actor.GetCharacterMovement = function(self) return self.movement end
    actor.actions = component(address .. "_actions")
    actor.actions.ActionIsEmpty = function(self) return self.current == nil end
    actor.actions.GetCurrentAction = function(self) return self.current end
    actor.actions.CancelAllAction = function(self) self.current = nil end
    actor.GetActionComponent = function(self) return self.actions end
    actor.GetController = function(self) return self.Controller end

    actor.components = {
        [SHOOTER] = new_shooter(address .. "_shooter"),
        [PARAMETER] = Fixture.parameter(tostring(#address * 4096), 1000),
    }
    actor.GetComponentByClass = function(self, class) return self.components[class.path] end
    actor.K2_GetComponentsByClass = function(self, class)
        return { self.components[class.path] }
    end
    actor.AddComponentByClass = function(self, class)
        local added = new_added_component(address .. ":" .. class.path)
        added.K2_DestroyComponent = function(part)
            part.valid = false
            self.components[class.path] = nil
        end
        self.components[class.path] = added
        return added
    end
    return actor
end

local function new_zoe()
    local zoe = new_character("zoe", { X = 300, Y = 0, Z = 100 })
    zoe.bIsPalActiveActor = true
    zoe.CustomTimeDilation = 1
    -- Her body: what a recall switches off and a summon on again.
    zoe.SetActiveActor = function(self, active)
        self.bIsPalActiveActor = active
        self.collision, self.tick = active, active
        self:SetVisibleCharacterMesh(active)
        self.hand_visible = active
    end
    zoe.GetMainMesh = zoe.GetMesh
    zoe.components[STATIC_PARAMETER] = component("zoe_static_parameter")
    zoe.components[STATIC_PARAMETER].MovementType = 0
    zoe.components[DAMAGE_REACTION] = component("zoe_damage_reaction")
    zoe.components[DAMAGE_REACTION].DisableLargeDown = false
    zoe.components[PARTNER] = component("zoe_partner_component")
    zoe.GetCharacterParameterComponent = function(self) return self.components[PARAMETER] end
    local individual = object("zoe_individual")
    individual.GetCharacterID = function() return "GrassBoss" end
    individual.GetRank = function() return 1 end
    zoe.components[PARAMETER].GetIndividualParameter = function() return individual end
    return zoe
end

local function new_ai_controller(game)
    local ai = component("zoe_ai")
    ai.bIsActive = true
    ai.ActionsComp = component("zoe_ai_actions")
    ai.ActionsComp.GetCurrentAction_BP = function(self) return self.current end
    ai.ActionsComp.AllCancelAction_Logic_HardScript_Reaction = function(self) self.current = nil end
    ai.GetAIActionComponent = function(self) return self.ActionsComp end
    ai.SetActiveAI = function(self, active)
        self.bIsActive, self.tick = active, active
        if active then
            self.ActionsComp.tick = true
        else
            game:later(FRAME, function() self.ActionsComp.tick = self.bIsActive end)
        end
    end
    local reaction = component("zoe_ai_reaction")
    reaction.IsIgnoreDamageRolling = false
    ai.GetComponentByClass = function(_, class)
        return class.path == AI_DAMAGE_REACTION and reaction or nothing()
    end
    ai.reaction = reaction
    return ai
end

local Game = {}
Game.__index = Game

function Game.new()
    local game = setmetatable({
        height = 1.5,
        helicopters = {},
        keys = {},
        lease_count = 0,
        marker = nil,
        now = 100.0,
        out = false,
        reports = {},
        sound_stops = 0,
        timer_count = 0,
        timers = {},
    }, Game)

    game.zoe, game.ai = new_zoe(), new_ai_controller(game)
    game.zoe.Controller = game.ai
    game.player = new_character("player", { X = 0, Y = 0, Z = 100 })
    game.player_controller = component("player_controller")
    game.player.Controller = game.player_controller
    game.rider = component("rider")
    game.boom = component("camera_boom")
    game.player.components[RIDER] = game.rider
    game.player.components[CAMERA_BOOM] = game.boom
    game:add_stock_ride()

    -- She falls as soon as she is put next to the helicopter in the air, and when a mode that
    -- needs the ground or the air does not fit the place she is at.
    game.zoe.K2_TeleportTo = function(zoe, location)
        zoe.location = location
        -- Beside the player there is ground under her.
        local down = location.Z <= game.player.location.Z
        game.hangs = game.hangs and not down
        game:fall(down and FRAME or game.height)
        return true
    end
    local place_of = game.zoe.K2_GetActorLocation
    game.zoe.K2_GetActorLocation = function(zoe)
        local place = place_of(zoe)
        if zoe.movement.MovementMode == FALLING and game.marker == nil and not game.hangs then
            place.Z = place.Z - 600 * (game.now - (game.falls_since or game.now))
        end
        return place
    end
    game.zoe.movement.SetMovementMode = function(movement, mode, custom)
        movement.MovementMode, movement.CustomMovementMode = mode, custom
        if mode == WALKING or mode == FALLING then
            game:later(FRAME, function()
                if game.marker == nil then
                    game:fall(math.max(0, (game.lands_at or 0) - game.now))
                end
            end)
        end
    end
    local ground = object("ground")
    game.zoe.GetMovementBaseActor = function(zoe)
        return zoe.movement.MovementMode == WALKING and ground or nothing()
    end

    game.setting = object("game_setting")
    game.setting.AimingSpeedRateInRide = 0.5
    game:add_services()
    return game
end

-- The player's side of the stock ride.
function Game:add_stock_ride()
    local game, controller = self, self.player_controller
    self.rider.GetRideMarker = function() return game.marker or nothing() end
    self.rider.IsRiding = function() return game.marker ~= nil end
    self.rider.Ride = function(_, marker)
        -- The holder reports Zoe as put away for a moment, in the middle of this call.
        game:zoe_event(false)
        game.marker = marker
        game.ai.ActionsComp.tick = false
        game.zoe.components[PARAMETER].IsOverrideTarget = true
        -- She is under the player's controller from the next frame on.
        game:later(FRAME, function()
            if game.marker == marker then
                game.zoe.Controller = controller
            end
        end)
        return true
    end
    controller.IsRiding = self.rider.IsRiding
    controller.IsLocalController = function() return true end
    controller.GetRiderCharacter = function() return game.marker and game.player or nothing() end
    controller.GetViewTarget = function() return game.player end
    controller.GetControlRotation = function() return { Pitch = 0, Yaw = 0, Roll = 0 } end
    controller.IsInputKeyDown = function(_, key) return game.keys[key.KeyName] == true end
    controller.PlayerInput = object("player_input")
    controller.PlayerInput.GetActionMappingByName = function(_, action, mappings)
        mappings[1] = { Key = { KeyName = action } }
    end
    self.boom.offsets = 0
    self.boom.RegisterAdditionalOffset = function(boom) boom.offsets = boom.offsets + 1 end
    self.boom.UnregisterAdditionalOffset = function(boom) boom.offsets = boom.offsets - 1 end
    self.boom.ResetCameraInterp = function() end
end

-- The stock get-off. It leaves Zoe where she is, in the air and switched on.
function Game:get_off()
    if self.marker == nil or self.get_off_ignored then
        return false
    end
    self.marker = nil
    self.zoe.Controller = self.ai
    self.ai.ActionsComp.tick = self.ai.bIsActive
    self:fall(self.height)
    return true
end

-- Zoe's health is gone. In the same moment the game ends a ride and lets her body fall, and it
-- takes her with it: with a body that stands still she shoots up into the sky instead. A few
-- seconds later it puts her away. She has her health back in time for the next summon.
function Game:knock_out()
    local parameter = self.zoe.components[PARAMETER]
    local health = parameter.hp
    assert(self.out and health > 0, "there is nobody to knock out")
    parameter.hp = 0
    self.shot_up = self.zoe.Mesh.tick ~= true
    local actions, ai_actions = self.zoe.actions, self.ai.ActionsComp
    self.death, self.ai_death = object("death"), object("ai_death")
    self.death.class, self.ai_death.class = "BP_ActionDeath_C", "BP_AIAction_Death_C"
    actions.current, ai_actions.current = self.death, self.ai_death
    self:get_off()
    self:later(3, function()
        if self.out then self:recall() end
        actions.current, ai_actions.current = nil, nil
        parameter.hp = health
    end)
end

-- Whether the game still has her as it knocked her out.
function Game:lies_knocked_out()
    return self.zoe.actions.current == self.death and self.ai.ActionsComp.current == self.ai_death
        and self.zoe.Mesh.visible and self.zoe.Mesh.tick and not self.shot_up
end

-- Zoe drops to the ground, which is this many seconds away. With `hangs` set, a combat action
-- holds her up until somebody puts her down.
function Game:fall(seconds)
    if self.zoe.movement.MovementMode ~= FALLING then
        self.falls_since = self.now
    end
    self.zoe.movement.MovementMode = FALLING
    self.lands_at = self.now + seconds
    self:later(seconds, function()
        if self.marker == nil and self.out and self.now >= self.lands_at and not self.hangs then
            self.zoe.movement.MovementMode = WALKING
        end
    end)
end

function Game:new_helicopter()
    local game = self
    local actor = Fixture.located_object("helicopter_" .. (#self.helicopters + 1),
        { X = 0, Y = 0, Z = 0 })
    actor.destroys = 0
    actor.RootComponent = component(actor.address .. "_root")
    actor.RootComponent.SetAbsolute = function() end
    actor.RootComponent.K2_DetachFromComponent = function() end
    actor.HelicopterVisual = component(actor.address .. "_visual")
    for _, name in ipairs({
        "K2_SetRelativeLocation", "K2_SetRelativeRotation", "PlayAnimation", "SetAnimationMode",
        "SetCollisionEnabled", "SetGenerateOverlapEvents", "SetSkeletalMeshAsset",
    }) do
        actor.HelicopterVisual[name] = function() end
    end
    local material = object(actor.address .. "_material")
    material.K2_GetTextureParameterValue = function(self) return self.texture end
    material.SetTextureParameterValue = function(self, _, texture) self.texture = texture end
    material.texture = object("stock_texture")
    actor.HelicopterVisual.GetNumMaterials = function() return 1 end
    actor.HelicopterVisual.GetMaterial = function() return material end
    actor.HelicopterVisual.CreateAndSetMaterialInstanceDynamic = function() return material end
    actor.HelicopterVisual.K2_GetComponentLocation = function() return actor.location end
    actor.HelicopterVisual.GetForwardVector = function() return { X = 1, Y = 0, Z = 0 } end
    actor.HelicopterVisual.GetRightVector = function() return { X = 0, Y = 1, Z = 0 } end
    actor.HelicopterVisual.GetUpVector = function() return { X = 0, Y = 0, Z = 1 } end
    for _, name in ipairs({
        "SetActorEnableCollision", "SetActorHiddenInGame", "SetActorTickEnabled",
        "SetOwner", "SetReplicateMovement",
    }) do
        actor[name] = function(self, value)
            assert(self.valid, name .. " on a destroyed helicopter")
            self[name .. "Value"] = value
        end
    end
    -- 0 means for ever.
    actor.SetLifeSpan = function(self, seconds)
        if seconds > 0 then game:send_off(self, seconds) end
    end
    actor.K2_GetActorRotation = function() return { Pitch = 0, Yaw = 0, Roll = 0 } end
    actor.K2_TeleportTo = function(self, location)
        self.location = location
        return true
    end
    actor.K2_AttachToComponent = function(self)
        self.attached = true
        return true
    end
    actor.K2_DetachFromActor = function(self) self.attached = false end
    actor.GetAttachParentActor = function(self) return self.attached and game.zoe or nothing() end
    actor.K2_DestroyActor = function(self)
        assert(self.valid, "a helicopter was destroyed twice")
        self.valid, self.destroys = false, self.destroys + 1
    end
    self.helicopters[#self.helicopters + 1] = actor
    return actor
end

-- What is left of a helicopter that was sent off. The engine flies it and removes it when its time
-- is up. Whatever the mod still does with it or reads from it is a fault.
local KEPT = { address = true, destroys = true, valid = true, GetAddress = true, IsValid = true }

function Game:send_off(actor, seconds)
    assert(actor.valid, "a destroyed helicopter was sent off")
    local departure = {
        attached = actor.attached == true,
        course = actor.ApproachOffset,
        follows_itself = actor.TargetActor == actor,
        height = actor.TargetHeight,
        hidden = actor.SetActorHiddenInGameValue == true,
        mode = actor.FlightMode,
        removed = false,
        seconds = seconds,
        solid = actor.SetActorEnableCollisionValue ~= false,
        speed = actor.MoveSpeed,
        still = actor.SetActorTickEnabledValue == false,
    }
    for key in pairs(actor) do
        if not KEPT[key] then actor[key] = nil end
    end
    actor.departure = departure
    local function touched(_, key)
        self.reports[#self.reports + 1] = { level = "ERROR", event = "touched_after_departure",
            fields = { key = key } }
        error("a helicopter that was sent off is touched: " .. tostring(key), 2)
    end
    setmetatable(actor, { __index = touched, __newindex = touched })
    self:later(seconds, function() actor.valid, departure.removed = false, true end)
end

function Game:add_services()
    local game = self
    local defaults = {
        ["/Script/Engine.Default__GameplayStatics"] = object("statics"),
        ["/Script/Engine.Default__KismetSystemLibrary"] = object("system"),
        ["/Script/Pal.Default__PalUtility"] = object("pal_utility"),
        ["/Script/Pal.Default__PalGameSetting"] = self.setting,
    }
    local statics = defaults["/Script/Engine.Default__GameplayStatics"]
    statics.GetTimeSeconds = function() return game.now end
    statics.BeginDeferredActorSpawnFromClass = function() return game:new_helicopter() end
    statics.FinishSpawningActor = function(_, actor) return actor end
    local system = defaults["/Script/Engine.Default__KismetSystemLibrary"]
    system.CapsuleTraceSingle = function() return false end
    system.LineTraceSingle = function(_, _, from, to)
        return game.obstacle ~= nil and game.obstacle(from, to) == true
    end
    local utility = defaults["/Script/Pal.Default__PalUtility"]
    utility.GetOffFromPal = function() return game:get_off() end
    utility.SetOtomoCollisionProfile = function() game.zoe.bOtomoCollisionProfile = true end

    local _, _, _, ue, hooks = Fixture.new_fixture()
    local classes = {}
    function ue:static_find(path)
        if defaults[path] ~= nil then
            return Result.ok(defaults[path], "found", "game")
        end
        if classes[path] == nil then
            classes[path] = object("class " .. path)
            classes[path].path = path
        end
        return Result.ok(classes[path], "found", "game")
    end
    function ue:unwrap_once(value) return Result.ok(value, "unwrapped", "game") end

    local logger = {}
    function logger.is_enabled() return true end
    function logger.emit(_, level, event, fields)
        if level ~= "DEBUG" then
            game.reports[#game.reports + 1] = { level = level, event = event, fields = fields }
        end
    end
    function logger:result(level, event, result)
        self:emit(level, event, { code = result.code, message = result.message })
    end

    local api = {}
    function api.ExecuteInGameThreadWithDelay(delay_ms, callback)
        return game:later(delay_ms / 1000, callback)
    end
    function api.LoopInGameThreadWithDelay(delay_ms, callback)
        return game:later(delay_ms / 1000, callback, delay_ms / 1000)
    end
    function api.CancelDelayedAction(handle)
        game.timers[handle] = nil
        return true
    end

    -- The native bridge keeps her stamina full as long as a ride holds a lease on it.
    self.leases = {}
    rawset(_G, "ZSF_NativeMountedSPValidateV1", function() return true end)
    rawset(_G, "ZSF_NativeMountedSPAcquireV1", function(parameter)
        game.lease_count = game.lease_count + 1
        game.leases[game.lease_count] = parameter
        return game.lease_count
    end)
    rawset(_G, "ZSF_NativeMountedSPReleaseV1", function(lease)
        local held = game.leases[lease] ~= nil
        game.leases[lease] = nil
        return held
    end)

    self.root = assert(Runtime.acquire({}, logger))
    local root = self.root
    local actions = AsyncRegistry.new(root, api, logger)
    self.service = HelicopterService.new(root, ue, logger, hooks, actions)
    local service = self.service
    -- Sounds, hooks and the key guide are parts with tests of their own.
    for _, name in ipairs({ "start_propeller_sound", "start_machinegun_sound" }) do
        service[name] = function() return Result.ok(true, "started", "game") end
    end
    service.stop_propeller_sound = function() game.sound_stops = game.sound_stops + 1 end
    service.stop_machinegun_sound = function() return true end
    -- No bonus rockets: they have their own tests.
    service.random_sample = function() return 1.0 end
    service.ensure_map_icon_hook = function() end
    service.install_hooks = function() return Result.ok(true, "installed", "game") end
    service.refresh_mounted_machinegun_text = function()
        return Result.ok(1, "updated", "game")
    end

    local partner = self.zoe.components[PARTNER]
    partner.IsRunning = function(self) return self.bIsRunning == true end
    partner.CallOnToggleExecute_ToAll = function() end
    partner.name = "ZoeSupportFire"
    partner.SetName = function(self, name) self.name = name end
    partner.GetSkillName = function(self) return self.name end
    for _, name in ipairs({ "IsExistActiveSkill", "IsPlayerTrigger", "IsToggleKey", "CanExec",
        "CanExecCoopSkill" }) do
        partner[name] = function() return true end
    end
    partner.IsRestrictedByItems = function() return false end

    self.holder = object("holder")
    self.holder.TryGetOwnerControlledCharacter = function() return game.player end
    local observer = {}
    function observer.accept_lifecycle_context(_, context, active)
        root.observation_context = context
        root.zoe.deployment_active = active
        return Result.ok(context, "accepted", "game")
    end
    self.dispatcher = LifecycleDispatcher.new(root, ue, logger, hooks, observer)
    self.dispatcher:add_listener("helicopter", function(event)
        return service:on_zoe_lifecycle_changing(event)
    end, function(event)
        return service:on_zoe_lifecycle_changed(event)
    end)
    root:bind({
        actions = actions,
        helicopter = service,
        hooks = hooks,
        lifecycle_dispatcher = self.dispatcher,
        observer = observer,
    })
    root.active, root.actor_generation = true, 1
    root.zoe.actor_address, root.zoe.primary_handle = self.zoe.address, "zoe_handle"
    -- The party observer looks after her twice a second and when somebody asks for it.
    local function observe()
        service:observe(root.observation_context)
    end
    function root.schedule_observation(_, delay_ms)
        game:later((delay_ms or 0) / 1000, observe)
        return Result.ok(true, "scheduled", "game")
    end
    root.schedule_service_observation = root.schedule_observation
    self:later(0.5, observe, 0.5)
    self.dispatcher:start()
    service:start()
end

-- Runs something after a while, again and again if `every` is given.
function Game:later(seconds, callback, every)
    self.timer_count = self.timer_count + 1
    self.timers[self.timer_count] = {
        at = self.now + seconds,
        callback = callback,
        every = every,
    }
    return self.timer_count
end

-- Lets time pass and runs what falls due, in order.
function Game:run(seconds)
    local last = self.now + seconds
    while true do
        local next_handle, next_timer
        for handle, timer in pairs(self.timers) do
            if timer.at <= last and (next_timer == nil or timer.at < next_timer.at
                or (timer.at == next_timer.at and handle < next_handle))
            then
                next_handle, next_timer = handle, timer
            end
        end
        if next_timer == nil then
            break
        end
        self.now = math.max(self.now, next_timer.at)
        if next_timer.every then
            next_timer.at = next_timer.at + next_timer.every
        else
            self.timers[next_handle] = nil
        end
        next_timer.callback()
    end
    self.now = last
end

-- Lets time pass until the helicopter is in this state.
function Game:run_until(state, seconds)
    local last = self.now + (seconds or 5)
    while self.service.state ~= state do
        assert(self.now < last, "the helicopter never became " .. state .. ", it is "
            .. self.service.state)
        self:run(0.05)
    end
end

-- The game's own event around putting Zoe away or bringing her out.
function Game:zoe_event(active, change)
    self.dispatcher:on_before(self.holder, self.zoe, active)
    if change ~= nil then
        change()
    end
    self.dispatcher:on_after()
end

function Game:summon()
    self:zoe_event(true, function()
        self.zoe:SetActiveActor(true)
        self.ai:SetActiveAI(true)
        self.out = true
        if self.marker == nil then
            self:fall(FRAME)
        end
    end)
end

function Game:recall()
    self:zoe_event(false, function()
        if self.marker == nil then
            self.zoe:SetActiveActor(false)
            self.ai:SetActiveAI(false)
        end
        self.out = false
    end)
end

-- The player calls the helicopter; it needs two seconds to arrive.
function Game:call_helicopter()
    local called = self.service:on_skill_start()
    assert(called.ok and called.value == true, "the helicopter was refused: " .. called.code)
end

function Game:helicopter()
    return self.helicopters[#self.helicopters]
end

function Game:arrive(seconds)
    self:run(seconds or 2)
    self:helicopter().location = self.service:boarding_location()
    self:helicopter().bArrived = true
end

function Game:ride()
    self:call_helicopter()
    self:arrive()
    self:run_until("MOUNTED")
    self:run(3)
end

-- Every plain value of the objects a ride touches, as one table.
function Game:condition()
    local values = {}
    local function add(name, value)
        for key, field in pairs(value) do
            local kind = type(field)
            if kind == "boolean" or kind == "number" or kind == "string" then
                values[name .. "." .. tostring(key)] = field
            elseif kind == "table" and field.address == nil and key ~= "location"
                and key ~= "components" and key ~= "OverrideTargetLocation"
            then
                for flag in pairs(field) do
                    values[name .. "." .. tostring(key) .. "." .. tostring(flag)] = true
                end
            end
        end
    end
    for name, actor in pairs({ zoe = self.zoe, player = self.player }) do
        add(name, actor)
        add(name .. ".mesh", actor.Mesh)
        add(name .. ".capsule", actor.capsule)
        add(name .. ".movement", actor.movement)
        for path, part in pairs(actor.components) do
            add(name .. "." .. path:match("[^.]+$"), part)
        end
    end
    add("ai", self.ai)
    add("ai.actions", self.ai.ActionsComp)
    add("ai.reaction", self.ai.reaction)
    add("setting", self.setting)
    values["zoe.controller"] = self.zoe.Controller.address
    -- Counters of the parameter double, not conditions.
    for key in pairs(values) do
        if key:find("_calls$") then
            values[key] = nil
        end
    end
    return values
end

return Game
