package.path = "./?.lua;./?/init.lua;" .. package.path

local HelicopterService = require("zsf.helicopter.service")
local Fixture = require("tests.helicopter_fixture")
local helicopter_source = require("tests.helicopter_source")
local DodgeCounter = require("zsf.combat.dodge_counter")
local Result = require("zsf.result")
local assert_equal, assert_true = Fixture.assert_equal, Fixture.assert_true
local object, located_object = Fixture.object, Fixture.located_object
local nothing = Fixture.nothing
local weapon_object, parameter = Fixture.weapon_object, Fixture.parameter
local new_fixture, proxy_object = Fixture.new_fixture, Fixture.proxy_object

-- A missing optional livery can never reject an otherwise valid summon.
do
    local service = new_fixture()
    local proxy = object("visual_proxy_without_livery")
    local visual = object("helicopter_visual_without_livery")
    local mesh = object("stock_heli_mesh_without_livery")
    local animation = object("stock_heli_animation_without_livery")
    visual.SetSkeletalMeshAsset = function(self, value) self.mesh = value end
    visual.SetAnimationMode = function() end
    visual.PlayAnimation = function() end
    visual.SetCollisionEnabled = function() end
    visual.SetGenerateOverlapEvents = function() end
    visual.K2_SetRelativeLocation = function() return true end
    proxy.HelicopterVisual = visual
    proxy.SetActorHiddenInGame = function() end
    proxy.SetActorEnableCollision = function() end
    proxy.SetActorTickEnabled = function() end
    proxy.SetReplicateMovement = function() end
    proxy.SetLifeSpan = function() end
    proxy.SetOwner = function() end
    service.player = object("player_without_livery")
    service.player_controller = object("controller_without_livery")
    service.helicopter_skeletal_mesh = mesh
    service.helicopter_animation = animation
    service.zoe_helicopter_body_texture = nil
    assert_true(service:configure_proxy_actor(proxy),
        "missing optional livery does not reject the summon")
    assert_equal(visual.mesh, mesh,
        "stock helicopter remains available when livery loading is delayed")
end

-- Summon entry and the moving approach destination are both derived from the
-- player. Zoe's own position must never steer the helicopter.
do
    local service = new_fixture()
    service.player = located_object("player", {
        X = 1000.0,
        Y = 2000.0,
        Z = 300.0,
    })
    service.zoe = located_object("zoe", {
        X = -9000.0,
        Y = -8000.0,
        Z = -7000.0,
    })
    service.view_yaw = function()
        return 0.0
    end
    local entry = service:entry_location()
    local boarding = service:boarding_location()
    assert_equal(entry.X, -5500.0,
        "entry offset is measured from the player")
    assert_equal(entry.Y, 2000.0,
        "entry lateral coordinate follows the player")
    assert_equal(entry.Z, 2500.0,
        "entry height is measured from the player")
    assert_equal(boarding.X, 1000.0,
        "boarding X follows the player, not Zoe")
    assert_equal(boarding.Y, 2000.0,
        "boarding Y follows the player, not Zoe")
    assert_equal(boarding.Z, 1200.0,
        "boarding point is above the player's head")

    service.player.location = {
        X = 1350.0,
        Y = 2400.0,
        Z = 340.0,
    }
    local updated = service:boarding_location()
    assert_equal(updated.X, 1350.0,
        "approach destination tracks the player's current X")
    assert_equal(updated.Y, 2400.0,
        "approach destination tracks the player's current Y")
    assert_equal(updated.Z, 1240.0,
        "approach destination tracks the player's current head height")
end

-- The dedicated Actor proxy uses a checked deferred spawn sequence. The
-- service verifies its exact returned actor without scanning the global object
-- array, which may still contain retired pending-kill wrappers.
do
    local service, _, _, ue = new_fixture()
    local player = located_object("player", { X = 10.0, Y = 20.0, Z = 30.0 })
    local controller = object("player_controller")
    local proxy_class = object("proxy_class")
    local spawned = located_object("spawned_proxy", {
        X = -5500.0,
        Y = 2000.0,
        Z = 2500.0,
    })
    spawned.K2_DestroyActor = function(self) self.valid = false end
    local statics = object("gameplay_statics")
    local observed = {}
    statics.BeginDeferredActorSpawnFromClass = function(
        _, world_context, class, transform, collision, owner
    )
        observed.world_context = world_context
        observed.class = class
        observed.transform = transform
        observed.collision = collision
        observed.owner = owner
        return spawned
    end
    statics.FinishSpawningActor = function(_, actor, transform)
        observed.finished_actor = actor
        observed.finished_transform = transform
        return actor
    end
    ue.api.FindAllOf = function()
        error("proxy spawn must not scan pending-kill UObject wrappers")
    end
    ue.static_find = function(_, path)
        assert_equal(path, "/Script/Engine.Default__GameplayStatics",
            "deferred spawn resolves GameplayStatics")
        return Result.ok(statics, "found", "test")
    end
    service.player = player
    service.player_controller = controller
    local location = { X = -5500.0, Y = 2000.0, Z = 2500.0 }
    local rotation = { Pitch = 0.0, Yaw = 90.0, Roll = 0.0 }
    local result = service:spawn_actor(
        proxy_class,
        location,
        rotation,
        "zsf-heli:1:1:1"
    )
    assert_true(result.ok, "deferred proxy spawn succeeds")
    assert_equal(result.value, spawned, "finished proxy is returned")
    assert_equal(spawned.SessionToken, "zsf-heli:1:1:1",
        "SessionToken is bound before FinishSpawning")
    assert_equal(observed.world_context, player, "player is the spawn context")
    assert_equal(observed.class, proxy_class, "visual proxy class is spawned")
    assert_equal(observed.owner, controller, "player controller owns the proxy")
    assert_equal(observed.collision, 1,
        "collisionless proxy always spawns despite overlaps")
    assert_equal(observed.finished_actor, spawned,
        "the deferred actor is finalized exactly once")
end

-- A summon starts one session, and the session remembers its deployment of Zoe.
do
    local service, root = new_fixture()
    local player = object("spawn-identity-player")
    local controller = object("spawn-identity-controller")
    local proxy = object("spawn-identity-proxy")
    local proxy_class = object("spawn-identity-class")
    service.player = player
    service.player_controller = controller
    service.is_local_authority = function() return true end
    service.ensure_proxy_class = function() return proxy_class end
    service.entry_location = function()
        return { X = 1.0, Y = 2.0, Z = 3.0 }
    end
    service.boarding_location = function()
        return { X = 4.0, Y = 5.0, Z = 6.0 }
    end
    service.proxy_rotation = function()
        return { Pitch = 0.0, Yaw = 0.0, Roll = 0.0 }
    end
    service.spawn_actor = function(self, _, _, _, session_token)
        proxy.SessionToken = session_token
        return Result.ok(proxy, "spawned", "test")
    end
    service.configure_proxy_actor = function() return true end
    service.start_propeller_sound = function()
        return Result.ok(true, "sound_started", "test")
    end
    service.ensure_mounted_damage_reaction_hook = function() return true end
    local summoned = service:spawn_session()
    assert_true(summoned.ok and summoned.value == true,
        "the summon succeeds")
    assert_equal(service.state, HelicopterService.STATES.APPROACHING,
        "normal summon still enters approach state")
    assert_equal(service.helicopter_session_serial, 1,
        "one successful proxy spawn advances the session lifetime once")
    assert_equal(service.session_deployment_serial, root.deployment_serial,
        "the session belongs to the deployment it was summoned in")
    root.deployment_serial = root.deployment_serial + 1
    assert_equal(service:session_deployment(), root.deployment_serial - 1,
        "a recall does not move the running session to the next deployment")
end

-- The session makes one interaction sphere on the player and removes it again.
do
    local service, _, _, ue = new_fixture()
    local player = object("session-sphere-player")
    local sphere_class = object("session-sphere-class")
    local sphere = object("session-sphere")
    sphere.SetCollisionEnabled = function() end
    sphere.SetCollisionObjectType = function() end
    sphere.SetCollisionResponseToAllChannels = function() end
    sphere.SetCollisionResponseToChannel = function() end
    sphere.SetGenerateOverlapEvents = function() end
    sphere.SetSphereRadius = function() end
    sphere.K2_DetachFromComponent = function() end
    sphere.K2_DestroyComponent = function(self)
        self.destroy_calls = (self.destroy_calls or 0) + 1
        self.valid = false
    end
    player.AddComponentByClass = function(_, class)
        assert_equal(class, sphere_class,
            "session sphere uses the exact SphereComponent class")
        return sphere
    end
    ue.static_find = function(_, path)
        if path == "/Script/Engine.SphereComponent" then
            return Result.ok(sphere_class, "sphere_class", "test")
        end
        return Result.err("missing", path, "test")
    end
    service.player = player
    assert_equal(service:create_session_player_interact_sphere(), sphere,
        "the interaction sphere is made")
    assert_equal(service.player_interact_sphere, sphere,
        "the session keeps its sphere")
    service:destroy_session_player_interact_sphere()
    service:destroy_session_player_interact_sphere()
    assert_equal(sphere.destroy_calls, 1,
        "the end of the session removes the sphere once")
    assert_equal(service.player_interact_sphere, nil,
        "the removed sphere is forgotten")
end

-- A synchronous re-entrant spawn is rejected by a pure token guard before any
-- UObject call. Duplicate prevention never searches for a previously retired
-- proxy and therefore cannot dereference a pending-kill wrapper.
do
    local service = new_fixture()
    local begin_calls = 0
    local statics = object("gameplay_statics")
    statics.BeginDeferredActorSpawnFromClass = function()
        begin_calls = begin_calls + 1
        return object("unexpected_proxy")
    end
    service.player = object("player")
    service.gameplay_statics = statics
    service.proxy_spawn_in_progress_token = "zsf-heli:1:1:existing"
    local result = service:spawn_actor(
        object("proxy_class"),
        { X = 0, Y = 0, Z = 1000 },
        { Pitch = 0, Yaw = 0, Roll = 0 },
        "zsf-heli:1:1:2"
    )
    assert_equal(result.code, "duplicate_detected",
        "a re-entrant proxy spawn is rejected")
    assert_equal(begin_calls, 0, "duplicate rejection happens before spawn")
end

-- With no helicopter there is nothing to remove and nothing to wait for. Nothing searches the
-- world for one either.
do
    local service, root, _, ue = new_fixture()
    ue.api.FindAllOf = function()
        error("the clean-up searched the world for helicopters")
    end
    local gone = object("helicopter-the-engine-removed")
    gone.valid = false
    for _, actor in ipairs({ false, gone }) do
        service.controller_actor = actor or nil
        assert_equal(service:begin_proxy_cleanup(actor or nil, "nothing_left"),
            true, "nothing has to be removed")
        assert_equal(service.proxy_cleanup_pending, false,
            "the next summon has nothing to wait for")
        assert_equal(service.controller_actor, nil,
            "a helicopter that is gone is forgotten")
    end
end

-- A Lua reference is an address, and the engine gives it to another object once our helicopter
-- is gone. What does not carry the token of the session is let go without touching it.
do
    local service = new_fixture()
    local actor = proxy_object(service, "reused-address")
    local warned = nil
    service.logger.emit = function(_, level, code)
        if level == "WARN" then warned = code end
    end
    actor.SessionToken = "another object's text"
    assert_equal(service:begin_proxy_cleanup(actor, "replaced"), true,
        "nothing of this session is left to remove")
    assert_equal(#actor.calls, 0, "the foreign object is not touched")
    assert_equal(service.controller_actor, nil, "its reference is dropped")
    assert_equal(warned, "helicopter_proxy_already_replaced",
        "the replaced address is reported")
end

-- The helicopter is silenced, hidden, stopped and detached before it is destroyed once.
-- Afterwards nothing touches it, and the next one can be made one tick later.
do
    local service, root = new_fixture()
    local actor = proxy_object(service, "removed-helicopter")
    service.helicopter_visual = object("removed-helicopter-visual")
    service.movement = object("removed-helicopter-movement")
    service.helicopter_body_material = object("removed-helicopter-material")
    service.stop_propeller_sound = function(self)
        assert_equal(self.controller_actor, actor,
            "the sound ends while its helicopter still exists")
        actor.calls[#actor.calls + 1] = "sound"
    end
    local destroy = actor.K2_DestroyActor
    actor.K2_DestroyActor = function(self)
        for _, name in ipairs({
            "controller_actor", "helicopter_actor", "helicopter_visual",
            "movement", "helicopter_body_material",
        }) do
            assert_equal(service[name], nil,
                name .. " is let go before the destruction")
        end
        destroy(self)
    end
    assert_equal(service:begin_proxy_cleanup(actor, "flight_over"), true,
        "the helicopter is destroyed at once")
    assert_equal(table.concat(actor.calls, " "),
        "sound hidden collision tick detach destroy",
        "everything is taken off the helicopter before it is destroyed")
    assert_equal(service.proxy_cleanup_pending, true,
        "the next helicopter waits for the next tick")
    service:update_proxy_cleanup()
    assert_equal(service.proxy_cleanup_pending, true,
        "the tick of the destruction does not count")
    service.tick_serial = (service.tick_serial or 0) + 1
    service:update_proxy_cleanup()
    service:update_proxy_cleanup()
    assert_equal(service.proxy_cleanup_pending, false,
        "one tick later the next helicopter can be made")
    assert_equal(#actor.calls, 6, "the destroyed helicopter is never used again")
end

-- What cannot be taken off the helicopter does not keep it in the world.
do
    local service = new_fixture()
    local actor = proxy_object(service, "stubborn-helicopter")
    local function refuse() error("injected failure") end
    actor.SetActorHiddenInGame = refuse
    actor.K2_DetachFromActor = refuse
    assert_equal(service:begin_proxy_cleanup(actor, "stubborn"), true,
        "the helicopter is destroyed all the same")
    assert_equal(actor.valid, false, "the helicopter is gone")
end

-- A destruction that raises is tried again in the next ticks. After the last try the failure is
-- reported once, and the next helicopter can still be made.
do
    local service, root = new_fixture()
    local actor = proxy_object(service, "indestructible-helicopter")
    local tries, errors = 0, 0
    actor.K2_DestroyActor = function()
        tries = tries + 1
        error("injected failure")
    end
    service.logger.emit = function(_, level, code)
        if level == "ERROR" then
            assert_equal(code, "helicopter_proxy_destroy_failed", "what failed")
            errors = errors + 1
        end
    end
    assert_equal(service:begin_proxy_cleanup(actor, "indestructible"), false,
        "the removal is not over yet")
    for _ = 1, 30 do
        service.tick_serial = (service.tick_serial or 0) + 1
        service:update_proxy_cleanup()
    end
    assert_equal(tries, 20, "the destruction is tried a limited number of times")
    assert_equal(errors, 1, "the failure is reported once")
    assert_equal(service.proxy_cleanup_pending, false,
        "the failure does not lock the helicopter")
end

-- A get-off that is given up removes the helicopter the same way as an ordinary end.
do
    local service = new_fixture()
    local proxy = object("contained_dismount_proxy")
    local captured_actor, captured_reason = nil, nil
    service.controller_actor = proxy
    service.start_ride_components = function() end
    service.restore_mounted_sp_session = function() end
    service.restore_mounted_aim_speed_override = function() end
    service.release_mounted_machinegun_context = function() end
    service.restore_mounted_camera_framing = function() end
    service.restore_zoe_camera_collision = function() end
    service.release_ride_aim = function() end
    service.begin_proxy_cleanup = function(_, actor, reason)
        captured_actor = actor
        captured_reason = reason
        return false
    end
    service:contain_unconfirmed_dismount("contained_dismount")
    assert_equal(captured_actor, proxy,
        "containment forwards the exact controller proxy")
    assert_equal(captured_reason, "contained_dismount",
        "containment forwards its terminal reason")
end

-- A truthy but invalid generated-class wrapper is discarded. One forced
-- re-resolution is allowed, preventing a failed summon from poisoning retries.
do
    local service = new_fixture()
    local stale = object("stale_proxy_class")
    stale.valid = false
    local fresh = object("fresh_proxy_class")
    local loads = 0
    service.proxy_class = stale
    service.proxy_class_generation = 1
    service.load_class = function()
        loads = loads + 1
        return loads == 1 and stale or fresh
    end
    assert_equal(service:ensure_proxy_class(), fresh,
        "invalid cached class is re-resolved once")
    assert_equal(loads, 2, "class resolution is attempted at most twice")
end

-- Original game visuals are bound only to the spawned component. The proxy
-- remains collisionless and ticked for Blueprint approach/tilt/return logic.
do
    local service = new_fixture()
    local proxy = object("visual_proxy")
    local visual = object("helicopter_visual")
    local mesh = object("stock_heli_mesh")
    local animation = object("stock_heli_animation")
    local texture = object("zoe_heli_texture")
    local glass = object("stock_heli_glass")
    local body = object("stock_heli_body")
    local stock_body_texture = object("stock_heli_body_texture")
    body.K2_GetTextureParameterValue = function(_, parameter_name)
        assert_equal(parameter_name, "Base Texture",
            "body material is located by its stock texture parameter")
        return stock_body_texture
    end
    local dynamic_body = object("zoe_heli_dynamic_body")
    dynamic_body.SetTextureParameterValue = function(self, parameter_name, value)
        assert_equal(parameter_name, "Base Texture",
            "Zoe texture replaces only the stock base texture parameter")
        self.base_texture = value
    end
    dynamic_body.K2_GetTextureParameterValue = function(self)
        return self.base_texture
    end
    visual.SetSkeletalMeshAsset = function(self, value)
        self.mesh = value
    end
    visual.GetNumMaterials = function() return 2 end
    visual.GetMaterial = function(_, slot)
        return slot == 0 and glass or body
    end
    visual.CreateAndSetMaterialInstanceDynamic = function(self, slot)
        self.dynamic_material_slot = slot
        return dynamic_body
    end
    visual.SetAnimationMode = function(self, value) self.animation_mode = value end
    visual.PlayAnimation = function(self, value, looping)
        self.animation = value
        self.animation_looping = looping
    end
    visual.SetCollisionEnabled = function(self, value) self.collision = value end
    visual.SetGenerateOverlapEvents = function(self, value) self.overlap = value end
    visual.K2_SetRelativeLocation = function() return true end
    proxy.HelicopterVisual = visual
    proxy.SetActorHiddenInGame = function() end
    proxy.SetActorEnableCollision = function(self, value) self.collision = value end
    proxy.SetActorTickEnabled = function(self, value) self.tick = value end
    proxy.SetReplicateMovement = function() end
    proxy.SetLifeSpan = function() end
    proxy.SetOwner = function() end
    service.player = object("player")
    service.player_controller = object("player_controller")
    service.helicopter_skeletal_mesh = mesh
    service.helicopter_animation = animation
    service.zoe_helicopter_body_texture = texture
    assert_true(service:configure_proxy_actor(proxy),
        "instance-only visual setup succeeds")
    assert_equal(visual.mesh, mesh, "stock mesh is bound to the instance")
    assert_equal(visual.dynamic_material_slot, 1,
        "the body slot is discovered without assuming cooked slot order")
    assert_equal(dynamic_body.base_texture, texture,
        "only Zoe's spawned helicopter receives the pink body texture")
    assert_equal(visual.animation_mode, 1,
        "stock animation uses single-node animation mode")
    assert_equal(visual.animation, animation,
        "stock rotor animation is bound to the instance")
    assert_equal(visual.animation_looping, true,
        "rejected animation isolation is restored to the stock loop")
    assert_equal(proxy.collision, false, "proxy collision stays disabled")
    assert_equal(proxy.tick, true, "Blueprint proxy tick stays enabled")
    assert_equal(proxy.FlightMode, 1, "proxy begins in approach mode")
end

-- Native lifecycle pre-hooks are scalar-only. Component enumeration,
-- AddComponentByClass, SetName and snapshots run in one settled deployment-
-- serial-guarded action after vanilla activation has returned.
do
    local service, root, actions = new_fixture()
    root.deployment_serial = 1
    local zoe = object("zoe")
    zoe.HasAuthority = function() return true end
    local player = object("player")
    player.HasAuthority = function() return true end
    local controller = object("player_controller")
    controller.IsLocalController = function() return true end
    player.GetController = function() return controller end
    local component = object("partner_component")
    component.valid = false
    component.SetName = function(self, name)
        self.name = name
        -- Shipping Palworld reports a native active-skill envelope for the
        -- named partner component even though PalSchema configures WazaID=None.
        self.active = true
        self.player_trigger = true
        self.toggle = true
    end
    component.GetSkillName = function(self) return self.name or "None" end
    component.IsExistActiveSkill = function(self) return self.active == true end
    component.IsPlayerTrigger = function(self)
        return self.player_trigger == true
    end
    component.IsToggleKey = function(self) return self.toggle == true end
    component.CanExec = function() return true end
    component.CanExecCoopSkill = function() return true end
    component.IsRestrictedByItems = function() return false end
    component.bIsRunning = false
    component.bIsExecuting = false
    component.bIsOverheat = false
    component.component_tick_enabled = true
    component.IsComponentTickEnabled = function(self)
        return self.component_tick_enabled
    end
    component.SetComponentTickEnabled = function(self, enabled)
        self.component_tick_enabled = enabled
    end
    component.stop_calls = 0
    component.toggle_events = {}
    component.toggle_tick_states = {}
    component.IsRunning = function(self) return self.bIsRunning end
    component.CallOnToggleExecute_ToAll = function(self, executing)
        self.toggle_events[#self.toggle_events + 1] = executing
        self.toggle_tick_states[#self.toggle_tick_states + 1] =
            self.component_tick_enabled
    end
    component.Stop = function(self)
        self.stop_calls = self.stop_calls + 1
        self.bIsRunning = false
        self.bIsExecuting = false
        self.toggle_events[#self.toggle_events + 1] = false
    end
    service.get_zoe_partner_component = function()
        return component.valid and component or nil
    end
    service.get_components = function()
        return component.valid and { component } or {}
    end
    service.ensure_single_zoe_partner_component = function(self)
        component.valid = true
        self.partner_component = component
        self.partner_component_created = true
        return component, "component_created"
    end
    local context = {
        zoe_actor = zoe,
        trainer = player,
        controller = controller,
    }
    root.observation_context = context
    root.observer = {
        accept_lifecycle_context = function() error(
            "helicopter lifecycle listener must not re-accept context")
        end,
    }
    service.ensure_partner_coop_request_hook = function() end
    service.active = true
    local poison_reads = 0
    local poison_actor = setmetatable({}, {
        __index = function()
            poison_reads = poison_reads + 1
            error("native pre-hook dereferenced actor")
        end,
    })
    local kept = {}
    for owner, names in pairs({
        [actions] = { "cancel", "schedule", "schedule_loop" },
        [service.logger] = { "emit", "result" },
        [service.ue] = { "address", "is_valid", "method", "static_find" },
    }) do
        for _, name in ipairs(names) do
            kept[#kept + 1] = { owner, name, rawget(owner, name) }
            owner[name] = function() error("the native pre-hook called " .. name) end
        end
    end
    service:on_zoe_lifecycle_changing({
        active = true,
        actor = poison_actor,
        context = { zoe_actor = poison_actor },
        holder = poison_actor,
        is_zoe = true,
    })
    for _, entry in ipairs(kept) do entry[1][entry[2]] = entry[3] end
    assert_equal(poison_reads, 0,
        "native pre-hook never dereferences lifecycle UObjects")
    assert_equal(component.name, nil,
        "native pre-hook never names or creates a component")
    assert_equal(actions.entries.zsf_helicopter_partner_prepare, nil,
        "native pre-hook never schedules work from inside ProcessEvent")

    service:on_zoe_lifecycle_changed({ active = true, is_zoe = true })
    local prepare = actions.entries.zsf_helicopter_partner_prepare
    assert_true(type(prepare) == "table",
        "the post-hook schedules settled partner preparation")
    assert_equal(prepare.delay_ms, 100,
        "partner preparation crosses a bounded settle delay")
    assert_equal(component.name, nil,
        "component reflection remains deferred until the action executes")
    service:tick()
    assert_equal(component.name, nil,
        "the ordinary tick cannot bypass the summon settle fence")
    local observed_while_settling = service:observe(context)
    assert_equal(observed_while_settling.code,
        "partner_preparation_pending",
        "party observation reports the deployment-scoped settle fence")
    assert_equal(component.name, nil,
        "party observation cannot reflect the component while settling")
    prepare.callback()
    assert_equal(component.name, "ZoeSupportFire", "partner skill row name")
    assert_equal(service.partner_component_created, true,
        "the custom live-instance component is tracked")
    assert_equal(actions.entries.zsf_helicopter_ui_refresh_first, nil,
        "normal deployment never schedules a HUD refresh")
    assert_equal(root.helicopter.partner_skill_ready, true,
        "settled native active envelope publishes summon readiness")
    service.state = HelicopterService.STATES.APPROACHING
    component.bIsRunning = true
    component.bIsExecuting = true
    assert_true(service:set_partner_toggle_ui_state(true, "test_start"),
        "summon publishes the running toggle state")
    local current = service:ensure_partner_component(context)
    assert_true(current.ok, "active toggle component remains current")
    assert_equal(component.bIsRunning, true,
        "summon input remains active until native Ride is confirmed")
    assert_equal(component.stop_calls, 0,
        "approach never finishes the input pulse early")
    service.state = HelicopterService.STATES.MOUNTED
    assert_equal(component.bIsRunning, true,
        "confirmed Ride remains a stock running toggle")
    assert_equal(component.bIsExecuting, false,
        "permanent riding toggle never enters timed execution")
    assert_equal(component.stop_calls, 0,
        "mount confirmation never enters native cooldown")
    assert_equal(component.toggle_events[1], true,
        "summon publishes the stock toggle-on event")
    assert_true(service:stop_component("partner_component", "ride"),
        "confirmed mount can suspend inherited partner component Tick")
    assert_equal(component.component_tick_enabled, false,
        "only the mounted interval suppresses partner component Tick")
    service.state = HelicopterService.STATES.DISMOUNTING
    assert_true(service:set_partner_toggle_ui_state(false, "test_return"),
        "actual dismount releases the running toggle")
    assert_equal(component.component_tick_enabled, true,
        "toggle-off restores native partner component Tick first")
    assert_equal(component.toggle_tick_states[2], true,
        "the stock toggle-off event observes restored native Tick")
    assert_equal(component.stop_calls, 0,
        "dismount never calls native Stop or starts cooldown")
    assert_equal(component.toggle_events[2], false,
        "dismount publishes the stock toggle-off event")
    assert_equal(component.bIsRunning, false,
        "partner skill is immediately ready after dismount")
    assert_equal(component.bIsExecuting, false,
        "partner skill has no executing or cooldown state after dismount")
    assert_true(service:set_partner_toggle_ui_state(false, "test_return_repeat"),
        "return cleanup is idempotent")
    assert_equal(#component.toggle_events, 2,
        "repeat cleanup does not publish a duplicate toggle event")
end

-- A settled recalled Zoe receives the exact partner component before vanilla
-- activation. The component stays actor-owned, while every Lua UObject wrapper
-- acquired by the prime pass is released immediately. Vanilla can therefore
-- discover it on the first summon without putting reflection back in the
-- native lifecycle pre-hook.
do
    local service, root, actions, ue = new_fixture()
    local custom_path = "/Game/Mods/ZoeSupportFire/Helicopter/"
        .. "BP_ZoePartnerSkillParameterComponent."
        .. "BP_ZoePartnerSkillParameterComponent_C"
    local component_class = object("predeploy_partner_component_class")
    local component = object("predeploy_partner_component")
    local zoe = object("predeploy_zoe")
    local player = object("predeploy_player")
    local controller = object("predeploy_controller")
    local components = {}
    local add_calls = 0
    local set_name_calls = 0
    local toggle_events = 0

    zoe.HasAuthority = function() return true end
    player.HasAuthority = function() return true end
    controller.IsLocalController = function() return true end
    player.GetController = function() return controller end
    zoe.K2_GetComponentsByClass = function() return components end
    zoe.GetComponentByClass = function() return components[1] end
    zoe.AddComponentByClass = function()
        add_calls = add_calls + 1
        components[1] = component
        return component
    end
    component.SetName = function(self, value)
        set_name_calls = set_name_calls + 1
        self.name = value
    end
    component.GetSkillName = function(self) return self.name or "None" end
    component.IsExistActiveSkill = function() return true end
    component.IsPlayerTrigger = function() return true end
    component.IsToggleKey = function() return true end
    component.CanExec = function() return true end
    component.CanExecCoopSkill = function() return true end
    component.IsRestrictedByItems = function() return true end
    component.IsRunning = function() return false end
    component.CallOnToggleExecute_ToAll = function()
        toggle_events = toggle_events + 1
    end
    component.bIsRunning = false
    component.bIsExecuting = false
    component.bIsOverheat = false
    ue.static_find = function(_, path)
        if path == custom_path then
            return Result.ok(component_class, "found", "test")
        end
        return Result.err("missing", path, "test")
    end

    root.zoe = {
        actor_address = zoe.address,
        context_authorized = false,
        context_quarantine_applied_id = 0,
        context_quarantine_id = 0,
        context_quarantined = false,
        deployment_active = false,
        deployment_baseline_committed = true,
        primary_handle = "predeploy_handle",
        state = "PARTY_ZOE_RECALLED",
    }
    local context = {
        controller = controller,
        trainer = player,
        zoe_actor = zoe,
        zoe_primary_handle = root.zoe.primary_handle,
    }
    service.active = true
    service.recalled = true
    service.ensure_partner_coop_request_hook = function() end

    service.retiring = true
    local retirement_pending =
        service:prepare_partner_component_before_deploy(context)
    assert_equal(retirement_pending.code,
        "partner_predeployment_not_safe",
        "predeployment waits until the recalled session has ended")
    assert_equal(add_calls, 0,
        "a running session is not mixed with predeployment")
    service.retiring = false
    local primed = service:prepare_partner_component_before_deploy(context)
    assert_true(primed.ok and primed.value == true,
        "settled recalled Zoe is primed before first activation")
    assert_equal(add_calls, 1,
        "predeployment attaches the exact component once")
    assert_equal(#components, 1,
        "the actor owns exactly one custom component")
    assert_equal(component.name, "ZoeSupportFire",
        "predeployment links the PalSchema row before vanilla activation")
    assert_equal(set_name_calls, 1,
        "predeployment performs one minimal name write")
    assert_equal(toggle_events, 0,
        "predeployment publishes no toggle or HUD event")
    assert_equal(service.partner_component, nil,
        "predeployment retains no component wrapper")
    assert_equal(service.partner_component_class, nil,
        "predeployment retains no class wrapper")
    assert_equal(service.component_class_cache[custom_path], nil,
        "predeployment clears the exact class cache")
    assert_equal(service.zoe, nil,
        "predeployment retains no Zoe wrapper")
    assert_equal(service.player, nil,
        "predeployment retains no player wrapper")
    assert_equal(service.player_controller, nil,
        "predeployment retains no controller wrapper")
    assert_equal(root.helicopter.partner_skill_ready, false,
        "predeployment cannot start helicopter behavior while recalled")

    local poison_reads = 0
    local poison_actor = setmetatable({}, {
        __index = function()
            poison_reads = poison_reads + 1
            error("successful predeployment latch touched a UObject")
        end,
    })
    local current = service:prepare_partner_component_before_deploy({
        controller = controller,
        trainer = player,
        zoe_actor = poison_actor,
        zoe_primary_handle = root.zoe.primary_handle,
    })
    assert_equal(current.code, "partner_predeployment_current",
        "a successful actor-lifetime latch skips later recalled scans")
    assert_equal(poison_reads, 0,
        "the successful latch performs no later UObject reads")
    assert_equal(add_calls, 1,
        "the successful latch never creates a duplicate")

    local restricted = true
    service:on_partner_restriction_query(component, {
        set = function(_, value) restricted = value end,
    })
    assert_equal(restricted, false,
        "the scalar verified-address bridge keeps first UI unlocked")
    root.zoe.primary_handle = "foreign_handle"
    local foreign_identity_restricted = true
    service:on_partner_restriction_query(component, {
        set = function(_, value) foreign_identity_restricted = value end,
    })
    assert_equal(foreign_identity_restricted, true,
        "a mismatched actor lifetime keeps the stock restriction")
    root.zoe.primary_handle = "predeploy_handle"

    -- The component is already actor-owned when vanilla begins activation.
    assert_equal(#components, 1,
        "vanilla activation sees the custom component on its first pass")
    root.deployment_serial = root.deployment_serial + 1
    root.zoe.state = "PARTY_ZOE_DEPLOYED"
    root.zoe.deployment_active = true
    root.zoe.context_authorized = true
    root.observation_context = context
    service:on_zoe_lifecycle_changing({ active = true, is_zoe = true })
    local vanilla_body_restricted = true
    service:on_partner_restriction_query(component, {
        set = function(_, value) vanilla_body_restricted = value end,
    })
    assert_equal(vanilla_body_restricted, false,
        "the scalar bridge unlocks UI inside vanilla's activation body")
    service:on_zoe_lifecycle_changed({ active = true, is_zoe = true })
    local prepare = actions.entries.zsf_helicopter_partner_prepare
    assert_true(type(prepare) == "table",
        "vanilla activation still owns the settled 100 ms verification")
    ue.find_all = function()
        error("a component ready before activation must not search widgets")
    end
    local prepared = prepare.callback()
    assert_true(prepared.ok and prepared.value == component,
        "settled activation reacquires the actor-owned component")
    assert_equal(add_calls, 1,
        "settled activation reuses rather than duplicates the prime")
    assert_equal(service.partner_component, component,
        "active service reacquires its component only after activation")
    assert_equal(root.helicopter.partner_skill_ready, true,
        "settled activation publishes normal helicopter readiness")
end

-- The stock HUD looks for a partner component only while a Pal is activated.
-- If this service attaches it later, the F-key panel must appear on this
-- summon instead of the next one.
do
    local service, root, _, ue = new_fixture()
    local component_class = object("late_partner_component_class")
    local component = object("late_partner_component")
    local zoe = object("late_component_zoe")
    local player = object("late_component_player")
    local controller = object("late_component_controller")
    local components = {}
    zoe.HasAuthority = function() return true end
    player.HasAuthority = function() return true end
    controller.IsLocalController = function() return true end
    zoe.AddComponentByClass = function()
        components[1] = component
        return component
    end
    component.SetName = function(self, name) self.name = name end
    component.GetSkillName = function(self) return self.name or "None" end
    for _, name in ipairs({ "IsExistActiveSkill", "IsPlayerTrigger",
        "IsToggleKey", "CanExec", "CanExecCoopSkill" }) do
        component[name] = function() return true end
    end
    component.IsRestrictedByItems = function() return false end
    component.IsRunning = function() return false end
    component.CallOnToggleExecute_ToAll = function() end
    service.resolve_partner_component_class = function()
        return component_class
    end
    service.get_zoe_partner_component = function() return components[1] end
    service.get_zoe_partner_components = function() return components end
    service.ensure_partner_coop_request_hook = function() end

    local refreshed = {}
    local function panel(owner)
        local widget = object("panel_" .. tostring(owner and owner.address))
        widget.GetOwningPlayer = function() return owner end
        widget.OnActivateOtomo = function()
            assert_equal(component.name, "ZoeSupportFire",
                "the panel is refreshed after the skill is linked")
            assert_equal(service.partner_component, component,
                "the panel is refreshed after the component is current")
            refreshed[#refreshed + 1] = widget
        end
        return widget
    end
    local own_panel = panel(controller)
    local searches = {}
    ue.find_all = function(_, class_name)
        searches[#searches + 1] = class_name
        return Result.ok({ panel(nil), panel(object("other_player")),
            own_panel }, "found", "test")
    end

    root.zoe = {
        actor_address = zoe.address,
        context_authorized = true,
        deployment_active = true,
        deployment_baseline_committed = true,
        primary_handle = "late_component_handle",
        state = "PARTY_ZOE_DEPLOYED",
    }
    local context = { controller = controller, trainer = player, zoe_actor = zoe }
    service.active = true
    local prepared = service:ensure_partner_component(context)
    assert_equal(prepared.code, "partner_component_ready",
        "the active fallback attaches the component")
    assert_equal(#searches, 1, "one widget search per late attachment")
    assert_equal(searches[1], "WBP_PartnerSkillInfo_C", "stock panel class")
    assert_equal(#refreshed, 1, "one panel is refreshed")
    assert_equal(refreshed[1], own_panel, "only the local player's panel")
    assert_equal(service:ensure_partner_component(context).code,
        "partner_component_current", "later observations stay current")
    assert_equal(#searches, 1, "a refreshed panel is never searched again")
end

-- AddComponentByClass is an ambiguous mutation boundary. Even if its return is
-- lost and no component can be verified, the same recalled epoch may only
-- enumerate again; it can never issue a second Add.
do
    local service, root, _, ue = new_fixture()
    local custom_path = "/Game/Mods/ZoeSupportFire/Helicopter/"
        .. "BP_ZoePartnerSkillParameterComponent."
        .. "BP_ZoePartnerSkillParameterComponent_C"
    local component_class = object("ambiguous_partner_component_class")
    local zoe = object("ambiguous_predeploy_zoe")
    local player = object("ambiguous_predeploy_player")
    local controller = object("ambiguous_predeploy_controller")
    local add_calls = 0
    zoe.HasAuthority = function() return true end
    player.HasAuthority = function() return true end
    controller.IsLocalController = function() return true end
    zoe.K2_GetComponentsByClass = function() return {} end
    zoe.GetComponentByClass = function() return nil end
    zoe.AddComponentByClass = function()
        add_calls = add_calls + 1
        return nil
    end
    ue.static_find = function(_, path)
        if path == custom_path then
            return Result.ok(component_class, "found", "test")
        end
        return Result.err("missing", path, "test")
    end
    root.zoe = {
        actor_address = zoe.address,
        context_quarantine_applied_id = 0,
        context_quarantine_id = 0,
        context_quarantined = false,
        deployment_active = false,
        deployment_baseline_committed = true,
        primary_handle = "ambiguous_handle",
        state = "PARTY_ZOE_RECALLED",
    }
    local context = {
        controller = controller,
        trainer = player,
        zoe_actor = zoe,
        zoe_primary_handle = root.zoe.primary_handle,
    }
    service.active = true
    service.recalled = true
    local first = service:prepare_partner_component_before_deploy(context)
    local second = service:prepare_partner_component_before_deploy(context)
    local third = service:prepare_partner_component_before_deploy(context)
    assert_true(first.ok and second.ok and third.ok,
        "ambiguous creation fails open for party observation")
    assert_equal(third.code, "partner_predeployment_attempts_exhausted",
        "ambiguous creation closes after a bounded retry budget")
    assert_equal(add_calls, 1,
        "ambiguous creation never dispatches a second AddComponentByClass")
    assert_equal(service.partner_component, nil,
        "ambiguous creation retains no component wrapper")
    assert_equal(service.partner_component_class, nil,
        "ambiguous creation retains no class wrapper")

    root.deployment_serial = root.deployment_serial + 1
    root.zoe.state = "PARTY_ZOE_DEPLOYED"
    root.zoe.deployment_active = true
    root.zoe.context_authorized = true
    root.observation_context = context
    service.recalled = false
    service.ensure_partner_coop_request_hook = function() end
    local active_fallback = service:ensure_partner_component(context)
    assert_equal(active_fallback.code,
        "partner_component_predeployment_creation_unverified",
        "active fallback preserves the ambiguous predeployment fence")
    assert_equal(add_calls, 1,
        "active preparation cannot duplicate an ambiguous recalled Add")

    root.deployment_serial = root.deployment_serial + 1
    root.zoe.state = "PARTY_ZOE_RECALLED"
    root.zoe.deployment_active = false
    root.zoe.context_authorized = false
    service.recalled = true
    local next_recall = service:prepare_partner_component_before_deploy(context)
    assert_true(next_recall.ok,
        "the next recall epoch remains a controlled retry")
    assert_equal(add_calls, 1,
        "deployment serial churn cannot reopen the actor-lifetime Add fence")
    root.actor_generation = root.actor_generation + 1
    local after_unknown =
        service:prepare_partner_component_before_deploy(context)
    assert_true(after_unknown.ok,
        "a fresh scan after UNKNOWN remains a controlled retry")
    assert_equal(add_calls, 1,
        "UNKNOWN wrapper-generation churn cannot reopen the mutation fence")
end

-- A native AddComponentByClass return can be lost even though the component
-- becomes enumerable on a later party scan. Re-enumeration may recover that
-- exact component, but the mutation boundary still stays one-shot.
do
    local service, root = new_fixture()
    local component_class = object("delayed_partner_component_class")
    local component = object("delayed_partner_component")
    local zoe = object("delayed_component_zoe")
    local player = object("delayed_component_player")
    local controller = object("delayed_component_controller")
    local add_calls = 0
    local visible = false
    zoe.HasAuthority = function() return true end
    player.HasAuthority = function() return true end
    controller.IsLocalController = function() return true end
    zoe.AddComponentByClass = function()
        add_calls = add_calls + 1
        return nil
    end
    component.SetName = function(self, name) self.name = name end
    component.GetSkillName = function(self) return self.name or "None" end
    service.resolve_partner_component_class = function()
        return component_class
    end
    service.get_zoe_partner_components = function()
        return visible and { component } or {}
    end
    root.zoe = {
        actor_address = zoe.address,
        context_quarantine_applied_id = 0,
        context_quarantine_id = 0,
        context_quarantined = false,
        deployment_active = false,
        deployment_baseline_committed = true,
        primary_handle = "delayed_component_handle",
        state = "PARTY_ZOE_RECALLED",
    }
    local context = {
        controller = controller,
        trainer = player,
        zoe_actor = zoe,
        zoe_primary_handle = root.zoe.primary_handle,
    }
    service.active = true
    service.recalled = true

    local first = service:prepare_partner_component_before_deploy(context)
    assert_equal(first.code, "partner_predeployment_retry_pending",
        "lost Add return keeps the recalled observer retryable")
    assert_equal(add_calls, 1,
        "lost Add return crosses the native mutation boundary once")
    visible = true
    local recovered = service:prepare_partner_component_before_deploy(context)
    assert_true(recovered.ok and recovered.value == true,
        "later exact enumeration recovers the actor-owned component")
    assert_equal(recovered.code, "partner_component_predeployed",
        "delayed visibility reaches normal predeployment readiness")
    assert_equal(add_calls, 1,
        "delayed enumeration never repeats AddComponentByClass")
    assert_equal(component.name, "ZoeSupportFire",
        "delayed component is linked before vanilla activation")
end

-- The Add fence remembers every actor address seen in the current runtime.
-- An active fallback on A, an intervening actor B, and A being rediscovered
-- during recall must not turn a lost return into a second Add on A.
do
    local service, root = new_fixture()
    local component_class = object("address_history_component_class")
    local actor_a = object("address_history_zoe_a")
    local actor_b = object("address_history_zoe_b")
    local player = object("address_history_player")
    local controller = object("address_history_controller")
    local add_calls = { a = 0, b = 0 }
    actor_a.HasAuthority = function() return true end
    actor_b.HasAuthority = function() return true end
    player.HasAuthority = function() return true end
    controller.IsLocalController = function() return true end
    actor_a.AddComponentByClass = function()
        add_calls.a = add_calls.a + 1
        return nil
    end
    actor_b.AddComponentByClass = function()
        add_calls.b = add_calls.b + 1
        return nil
    end
    service.resolve_partner_component_class = function()
        return component_class
    end
    service.get_zoe_partner_components = function()
        return {}
    end
    service.active = true

    root.zoe = {
        actor_address = actor_a.address,
        context_quarantine_applied_id = 0,
        context_quarantine_id = 0,
        context_quarantined = false,
        deployment_active = true,
        deployment_baseline_committed = true,
        primary_handle = "address_history_handle_a",
        state = "PARTY_ZOE_DEPLOYED",
    }
    local context_a = {
        controller = controller,
        trainer = player,
        zoe_actor = actor_a,
        zoe_primary_handle = root.zoe.primary_handle,
    }
    local _, first_reason = service:ensure_single_zoe_partner_component(
        actor_a,
        context_a
    )
    assert_equal(first_reason, "component_create_failed",
        "active A records an ambiguous native Add")
    assert_equal(add_calls.a, 1,
        "active fallback dispatches one Add for actor A")

    root.zoe.actor_address = actor_b.address
    root.zoe.primary_handle = "address_history_handle_b"
    local context_b = {
        controller = controller,
        trainer = player,
        zoe_actor = actor_b,
        zoe_primary_handle = root.zoe.primary_handle,
    }
    service:ensure_single_zoe_partner_component(actor_b, context_b)
    assert_equal(add_calls.b, 1,
        "a distinct actor address has its own one-shot Add fence")

    root.zoe.actor_address = actor_a.address
    root.zoe.primary_handle = "address_history_handle_a"
    root.zoe.state = "PARTY_ZOE_RECALLED"
    root.zoe.deployment_active = false
    service.recalled = true
    local retry = service:prepare_partner_component_before_deploy(context_a)
    assert_true(retry.ok,
        "A rediscovery remains a controlled recalled observation")
    assert_equal(add_calls.a, 1,
        "A-B-A address history cannot reopen actor A's Add fence")
    assert_equal(add_calls.b, 1,
        "A rediscovery cannot disturb actor B's Add fence")
end

-- What prepares a recalled Zoe for her next summon only makes the component.
do
    local source = helicopter_source.text
    local prime_body = helicopter_source.method(
        "prepare_partner_component_before_deploy"
    )
        :gsub("%-%-[^\r\n]*", "")
    for _, forbidden in ipairs({
        ":ensure_partner_component(",
        ":ensure_partner_coop_request_hook(",
        ":schedule(",
        "CallOnToggleExecute_ToAll",
        "OnActivatedAsPartner",
        "refresh_partner_skill_ui",
    }) do
        assert_equal(prime_body:find(forbidden, 1, true), nil,
            "recalled predeployment forbids " .. forbidden)
    end
    assert_true(prime_body:find(
        ":ensure_single_zoe_partner_component(",
        1,
        true
    ) ~= nil, "recalled predeployment uses exact idempotent creation")
    assert_true(prime_body:find('"SetName"', 1, true) ~= nil
        and prime_body:find('"GetSkillName"', 1, true) ~= nil,
        "recalled predeployment performs name-only verification")
    assert_true(prime_body:find(
        ":release_partner_predeployment_references(",
        1,
        true
    ) ~= nil, "recalled predeployment has one wrapper-release epilogue")

    local release_body = helicopter_source.method(
        "release_partner_component_references"
    )
        :gsub("%-%-[^\r\n]*", "")
    for _, forbidden in ipairs({
        ":is_valid(",
        ":address(",
        "GetAddress",
        "IsValid",
        "K2_DestroyComponent",
    }) do
        assert_equal(release_body:find(forbidden, 1, true), nil,
            "recall reference release forbids " .. forbidden)
    end

    for _, name in ipairs({
        "on_recall",
        "is_session_open",
        "retire_zoe_callbacks",
        "retire_character_visual_restore_context",
        "forget_deployment",
        "empty_deployment_fields",
        "empty_published_fields",
    }) do
        local body = helicopter_source.method(name)
            :gsub("%-%-[^\r\n]*", "")
        for _, forbidden in ipairs({
            ":is_valid(",
            ":address(",
            ":cancel(",
            ":schedule(",
            "GetAddress",
            "IsValid",
            "pcall",
            "reflected_call",
            "unwrap(",
            "self.ue:",
        }) do
            assert_equal(body:find(forbidden, 1, true), nil,
                name .. " runs inside the recall and must not use "
                    .. forbidden)
        end
    end
end

-- A recall retires a scheduled deployment without dereferencing its event or
-- cached component. Even a poison wrapper cannot be reached by the retired
-- callback, and sanitized after-events with no actor/holder remain valid.
do
    local service, root, actions, ue = new_fixture()
    root.deployment_serial = 9
    service.active = true
    local ensure_calls = 0
    service.ensure_partner_component = function()
        ensure_calls = ensure_calls + 1
        return Result.ok(true, "unexpected_prepare", "test")
    end
    service:on_zoe_lifecycle_changing({ active = true, is_zoe = true })
    service:on_zoe_lifecycle_changed({ active = true, is_zoe = true })
    local retired_callback =
        actions.entries.zsf_helicopter_partner_prepare.callback

    local stale_component = object("poison_recalled_partner")
    service.partner_component = stale_component
    service.stopped_components.partner_component = {
        component = stale_component,
        holder = "ride",
    }
    local validity_calls = 0
    local address_calls = 0
    local original_is_valid = ue.is_valid
    local original_address = ue.address
    ue.is_valid = function(self, value)
        if value == stale_component then
            validity_calls = validity_calls + 1
            error("recalled component IsValid access")
        end
        return original_is_valid(self, value)
    end
    ue.address = function(self, value)
        if value == stale_component then
            address_calls = address_calls + 1
            error("recalled component GetAddress access")
        end
        return original_address(self, value)
    end

    root.deployment_serial = 10
    root.zoe.deployment_active = false
    service:on_zoe_lifecycle_changing({
        active = false,
        actor = stale_component,
        is_zoe = true,
    })
    service:on_zoe_lifecycle_changed({ active = false, is_zoe = true })
    retired_callback()
    assert_equal(validity_calls, 0,
        "recall cleanup never calls IsValid on a cached component")
    assert_equal(address_calls, 0,
        "recall cleanup never calls GetAddress on a cached component")
    assert_equal(ensure_calls, 0,
        "the prior deployment callback cannot prepare after recall")
    assert_equal(service.partner_component, nil,
        "recall severs the cached component reference before teardown")
    assert_equal(service.stopped_components.partner_component, nil,
        "recall severs component leases before teardown")
end

-- Native Ride's inactive holder edge is ownership bookkeeping, not a Zoe
-- deployment boundary. Even if a scalar ownership event reaches every service
-- listener, BOARDING keeps its exact context, session and component leases.
-- The same unmarked false edge outside the narrow call latch remains a recall.
do
    local service, root = new_fixture()
    service.active = true
    service.state = HelicopterService.STATES.BOARDING
    local zoe = object("boarding_lifecycle_zoe")
    local component = object("boarding_lifecycle_partner")
    local component_snapshot = { component = component, enabled = true }
    local context = {
        actor_generation = root.actor_generation,
        deployment_serial = root.deployment_serial,
        zoe_actor = zoe,
    }
    local session = {
        actor_generation = root.actor_generation,
        deployment_serial = root.deployment_serial,
        owner_session_token = "boarding-owner-session",
        phase = HelicopterService.STATES.BOARDING,
        runtime_generation = root.runtime_generation,
        serial = 1,
        token = "boarding-owner-session:mount:1",
        zoe_address = zoe.address,
    }
    local pending_request = { requested_tick = 7 }
    local controller_actor = object("boarding_lifecycle_proxy")
    local visual_snapshot = { actor = zoe, mesh = object("boarding_zoe_mesh") }
    local landing_assist = { reason = "ownership edge" }
    root.observation_context = context
    root.zoe.actor_address = zoe.address
    service.zoe = zoe
    service.session_token = "boarding-owner-session"
    service.context_actor_generation = root.actor_generation
    service.context_deployment_serial = root.deployment_serial
    service.mounted_session = session
    service.pending_boarding = { marker = object("boarding-pending-marker") }
    service.partner_component = component
    service.partner_component_created = true
    service.partner_component_verified = true
    service.partner_component_deployment_active = true
    service.stopped_components.partner_component = component_snapshot
    service.pending_native_partner_request = pending_request
    service.controller_actor = controller_actor
    service.zoe_visual_restore_snapshot = visual_snapshot
    service.landing_assist_active = landing_assist
    local preparation = {
        actor_generation = root.actor_generation,
        deployment_serial = root.deployment_serial,
        scheduled = true,
    }
    service.partner_preparation = preparation
    service.partner_toggle_ui_active = true
    root.helicopter.partner_skill_ready = true

    service.mounted_session = nil
    assert_equal(service:is_native_ride_party_observation_current(), false,
        "BOARDING state alone never suppresses a real party scan")
    service.mounted_session = session
    assert_true(service:is_native_ride_party_observation_current(),
        "an accepted scalar-current BOARDING session defers the holder scan")

    local call_ok, call_value =
        service:call_with_native_ride_lifecycle_transition(function()
            assert_true(service:is_native_ride_lifecycle_transition(),
                "the scalar latch is visible only inside native Ride")
            local live_event = { active = false, is_zoe = true }
            service:on_zoe_lifecycle_changing(live_event)
            service:on_zoe_lifecycle_changed(live_event)
            assert_equal(service.partner_component, component,
                "a live Ride edge preserves the partner wrapper")
            assert_equal(service.mounted_session, session,
                "a live Ride edge preserves the pending mount session")
            assert_equal(root.observation_context, context,
                "a live Ride edge preserves the current Zoe context")
            return "ride_returned"
        end)
    assert_true(call_ok, "the protected native Ride call succeeds")
    assert_equal(call_value, "ride_returned",
        "the protected call preserves its return value")
    assert_equal(service:is_native_ride_lifecycle_transition(), false,
        "the Ride latch clears immediately after the native call")

    local ownership_event = {
        active = false,
        is_zoe = true,
        ownership_transition = true,
    }
    service:on_zoe_lifecycle_changing(ownership_event)
    service:on_zoe_lifecycle_changed(ownership_event)
    assert_equal(service.partner_component, component,
        "a paired scalar after-event preserves the component")
    assert_equal(service.stopped_components.partner_component,
        component_snapshot, "a paired after-event preserves component leases")
    assert_equal(service.pending_native_partner_request, pending_request,
        "a paired after-event preserves the pending native request")
    assert_equal(service.partner_preparation, preparation,
        "a paired after-event does not retire summon preparation")
    assert_equal(service.mounted_session, session,
        "a paired after-event preserves mounted session identity")
    assert_equal(service.context_deployment_serial, root.deployment_serial,
        "a paired after-event preserves the deployment-scoped context")
    assert_equal(service.controller_actor, controller_actor,
        "ownership bookkeeping preserves the live proxy")
    assert_equal(service.zoe_visual_restore_snapshot, visual_snapshot,
        "ownership bookkeeping preserves Zoe's visual restore lease")
    assert_equal(service.landing_assist_active, landing_assist,
        "ownership bookkeeping preserves the live landing-assist lease")
    assert_equal(root.helicopter.partner_skill_ready, true,
        "ownership bookkeeping does not hide the partner UI")
    assert_true(service:is_native_ride_party_observation_current(),
        "ownership bookkeeping keeps the BOARDING session current")

    local failed = service:call_with_native_ride_lifecycle_transition(function()
        error("synthetic native dispatch failure")
    end)
    assert_equal(failed, false, "the protected call reports native failure")
    assert_equal(service:is_native_ride_lifecycle_transition(), false,
        "native failure cannot leak the scalar latch into a real recall")

    local outer_ok = service:call_with_native_ride_lifecycle_transition(function()
        assert_true(service:is_native_ride_lifecycle_transition(),
            "an outer native transition owns the scalar latch")
        local inner_ok = service:call_with_native_ride_lifecycle_transition(
            function()
                assert_true(service:is_native_ride_lifecycle_transition(),
                    "a nested native transition keeps the latch active")
            end
        )
        assert_true(inner_ok, "the nested native transition completes")
        assert_true(service:is_native_ride_lifecycle_transition(),
            "the inner scope cannot clear its outer latch")
    end)
    assert_true(outer_ok, "the outer native transition completes")
    assert_equal(service:is_native_ride_lifecycle_transition(), false,
        "the outermost native transition releases the latch")

    root.deployment_serial = root.deployment_serial + 1
    root.zoe.deployment_active = false
    root.observation_context = nil
    assert_equal(service:is_native_ride_party_observation_current(), false,
        "an actual recall serial mismatch releases the runtime scan gate")
    local recall_event = { active = false, is_zoe = true }
    service:on_zoe_lifecycle_changing(recall_event)
    service:on_zoe_lifecycle_changed(recall_event)
    assert_true(service.recalled, "an unlatched false edge is a recall")
    assert_true(service.retiring and service.recalled_while_riding,
        "a recall during BOARDING first ends the ride")
    assert_equal(service.partner_component, component,
        "the ride still has its component to put back")
    assert_equal(service.stopped_components.partner_component,
        component_snapshot,
        "the ride still knows which component it stopped")
    assert_equal(service.controller_actor, controller_actor,
        "the ride still has its helicopter to remove")
    assert_equal(service.zoe_visual_restore_snapshot, nil,
        "a recalled Zoe is not shown again")
    assert_equal(service.landing_assist_active, nil,
        "a real recall retires landing-assist ownership")
    assert_equal(service.partner_preparation, nil,
        "a real recall retires settled preparation")
end

-- Runtime may suppress one holder scan only for exact scalar continuity. A
-- native Ride session covers BOARDING/MOUNTED; native GetOff covers only the
-- lease that is bound to a reboard approach.
do
    local service, root = new_fixture()
    service.active = true
    service.context_actor_generation = root.actor_generation
    service.context_deployment_serial = root.deployment_serial
    service.session_token = "party-observation-owner"
    root.zoe.actor_address = "party-observation-zoe"
    local session = {
        actor_generation = root.actor_generation,
        deployment_serial = root.deployment_serial,
        owner_session_token = service.session_token,
        phase = HelicopterService.STATES.BOARDING,
        runtime_generation = root.runtime_generation,
        serial = 1,
        token = "party-observation-owner:mount:1",
        zoe_address = root.zoe.actor_address,
    }
    service.mounted_session = session
    service.pending_boarding = { marker = object("party-observation-marker") }
    service.state = HelicopterService.STATES.BOARDING
    assert_true(service:is_native_ride_party_observation_current(),
        "exact BOARDING identity suppresses the queued holder scan")
    service.pending_boarding = nil
    assert_equal(service:is_native_ride_party_observation_current(), false,
        "BOARDING without its pending confirmation never hides recall")
    service.pending_boarding = { marker = object("party-observation-marker-2") }
    service.state = HelicopterService.STATES.MOUNTED
    session.phase = HelicopterService.STATES.MOUNTED
    service.pending_boarding = nil
    root.helicopter.mount_count = session.serial
    assert_true(service:is_native_ride_party_observation_current(),
        "exact MOUNTED identity suppresses the queued holder scan")
    session.token = "wrong-mount-token"
    assert_equal(service:is_native_ride_party_observation_current(), false,
        "a malformed mount token never hides recall")
    session.token = "party-observation-owner:mount:1"
    session.serial = 2
    assert_equal(service:is_native_ride_party_observation_current(), false,
        "a stale mount serial never hides recall")
    session.serial = 1
    local tostring_calls = 0
    local tostring_poison = setmetatable({}, {
        __tostring = function()
            tostring_calls = tostring_calls + 1
            error("scalar getter invoked a poison __tostring")
        end,
    })
    session.owner_session_token = tostring_poison
    assert_equal(service:is_native_ride_party_observation_current(), false,
        "non-scalar owner tokens fail closed")
    assert_equal(tostring_calls, 0,
        "party getter validates scalar types before token formatting")
    session.owner_session_token = service.session_token
    root.map_loading = true
    assert_equal(service:is_native_ride_party_observation_current(), false,
        "map suspension never suppresses party observation")
    root.map_loading = false

    root.deployment_serial = root.deployment_serial + 1
    assert_equal(service:is_native_ride_party_observation_current(), false,
        "an actual recall serial mismatch opens the holder scan")
    root.deployment_serial = session.deployment_serial
    service.context_deployment_serial = root.deployment_serial

    service.mounted_session = nil
    service.state = HelicopterService.STATES.ABSENT
    service.post_dismount_reboard_lease = {
        actor_generation = root.actor_generation,
        deployment_serial = root.deployment_serial,
        runtime_generation = root.runtime_generation,
        session_token = nil,
        source_session_token = service.session_token,
        zoe_address = root.zoe.actor_address,
    }
    assert_equal(service:is_native_ride_party_observation_current(), false,
        "without a helicopter nothing hides a recall")

    service.state = HelicopterService.STATES.APPROACHING
    service.session_token = "party-observation-reboard"
    service.post_dismount_reboard_lease.session_token = service.session_token
    assert_true(service:is_native_ride_party_observation_current(),
        "an exact bound GetOff lease covers the reboard approach")
    service.post_dismount_reboard_lease.session_token = "wrong-bound-token"
    assert_equal(service:is_native_ride_party_observation_current(), false,
        "APPROACHING rejects another proxy's bound token")
    service.post_dismount_reboard_lease = nil
    assert_equal(service:is_native_ride_party_observation_current(), false,
        "an initial approach without a GetOff lease never hides recall")
    service.state = HelicopterService.STATES.DISMOUNTING
    assert_equal(service:is_native_ride_party_observation_current(), false,
        "broad DISMOUNTING state never hides recall")
end

-- The recall hook runs inside the game's own function. Whatever the helicopter is doing, it
-- notes the recall in plain values, touches no game object and calls no engine function.
do
    local states = {
        HelicopterService.STATES.APPROACHING,
        HelicopterService.STATES.BOARDING,
        HelicopterService.STATES.MOUNTED,
        HelicopterService.STATES.DISMOUNTING,
        HelicopterService.STATES.DESTROYED,
    }
    for _, recalled_state in ipairs(states) do
        local service, root, actions, ue = new_fixture()
        service.active = true
        service.state = recalled_state
        root.helicopter.active = true
        root.zoe.actor_address = "poison-recall-zoe"
        local poison = setmetatable({}, {
            __index = function()
                error("retired UObject wrapper was read in " .. recalled_state)
            end,
            __newindex = function()
                error("retired UObject wrapper was written in " .. recalled_state)
            end,
        })
        local direct_fields = {
            "proxy_class",
            "controller_actor",
            "helicopter_actor",
            "helicopter_visual",
            "helicopter_skeletal_mesh",
            "helicopter_animation",
            "helicopter_body_material",
            "zoe_helicopter_body_texture",
            "player",
            "player_controller",
            "player_interact_component",
            "player_interact_sphere",
            "zoe_interact_component",
            "zoe",
            "player_parameter",
            "zoe_parameter",
            "static_parameter",
            "movement",
            "partner_component",
            "partner_component_class",
            "gameplay_statics",
            "kismet_system",
            "pal_utility",
            "pal_master_data_tables",
            "pal_game_setting",
            "ak_gameplay_statics",
            "propeller_event",
            "propeller_actor",
            "rider_component",
            "ride_marker",
            "mounted_machinegun_component",
            "machinegun_static_mesh",
            "mounted_machinegun_aim_mesh",
            "mounted_machinegun_sound_actor",
            "rocket_projectile_class",
            "rocket_weapon",
            "bullet_creator",
            "proxy_cleanup_actor",
            "last_mounted_interact_dispatch_target",
        }
        for _, field in ipairs(direct_fields) do
            service[field] = poison
        end
        local snapshot_fields = {
            "zoe_camera_collision_snapshot",
            "zoe_state_snapshot",
            "player_visual_snapshot",
            "player_visual_restore_snapshot",
            "zoe_visual_snapshot",
            "zoe_visual_restore_snapshot",
            "mounted_damage_reaction_lease",
            "zoe_movement_snapshot",
            "ride_aim_speed_rate_snapshot",
            "view_snapshot",
        }
        for _, field in ipairs(snapshot_fields) do
            service[field] = {
                actor = poison,
                ai_component = poison,
                capsule = poison,
                component = poison,
                controller = poison,
                mesh = poison,
                parameter = poison,
            }
        end
        service.mounted_camera_booms = { poison }
        service.blocked_weapons = { player = { player = poison }, zoe = { zoe = poison } }
        service.pending_boarding = {
            marker = poison,
            static_parameter = poison,
        }
        service.mounted_session = {
            phase = recalled_state,
            sp_snapshot = { parameter = poison },
        }
        service.pending_native_partner_request = { actor = poison }
        service.resummon_request = { actor = poison }
        service.post_dismount_reboard_lease = { actor = poison }
        service.native_getoff_transaction = {
            actor_generation = root.actor_generation,
            deployment_serial = root.deployment_serial,
            runtime_generation = root.runtime_generation,
            retired_wrapper = poison,
            session_token = "poison-recall-session",
        }
        local fire_context = { component = poison, retired = false }
        local map_context = { widget = poison, retired = false }
        service.gun_fire = fire_context
        service.map_icon_local_restore_context = map_context
        service.landing_assist_active = { reason = "recalled" }
        service.stopped_components.ai_actions = { component = poison, holder = "landing" }
        service.stopped_components.body = { component = poison, holder = "ride" }
        root.observation_context = { zoe_actor = poison }

        local forbidden_calls = 0
        local function forbidden_call()
            forbidden_calls = forbidden_calls + 1
            error("recall pre-hook crossed a native/log/action boundary")
        end
        ue.is_valid = forbidden_call
        ue.address = forbidden_call
        service.logger.emit = forbidden_call
        service.logger.result = forbidden_call
        actions.cancel = forbidden_call
        actions.schedule = forbidden_call
        actions.schedule_unique = forbidden_call
        actions.schedule_loop = forbidden_call

        root.deployment_serial = root.deployment_serial + 1
        root.zoe.deployment_active = false
        service:on_zoe_lifecycle_changing({
            active = false,
            is_zoe = true,
            sanitized = true,
        })
        assert_equal(forbidden_calls, 0,
            "recall pre-hook stays pure in " .. recalled_state)
        assert_true(service.recalled and service.retiring,
            "the session is ended after the recall in " .. recalled_state)
        assert_equal(service.state, recalled_state,
            "nothing is skipped when the session ends in " .. recalled_state)
        local rode = recalled_state == HelicopterService.STATES.BOARDING
            or recalled_state == HelicopterService.STATES.MOUNTED
            or recalled_state == HelicopterService.STATES.DISMOUNTING
        assert_equal(service.recalled_while_riding, rode,
            "whether the player was on her in " .. recalled_state)
        assert_equal(service.zoe_visual_restore_snapshot, nil,
            "a recalled Zoe is not shown again in " .. recalled_state)
        assert_true(service.player_visual_restore_snapshot ~= nil,
            "the player is still shown again in " .. recalled_state)
        assert_equal(service.resummon_request, nil,
            "a queued summon ends with the recall in " .. recalled_state)
        assert_equal(fire_context.component, nil,
            "the fire loop lets go of the gun in " .. recalled_state)
        assert_equal(map_context.widget, poison,
            "the map icon still gets its direction back in "
                .. recalled_state)
        assert_equal(service.landing_assist_active, nil,
            "a recall ends the landing helper in " .. recalled_state)
        assert_equal(service.stopped_components.ai_actions, nil,
            "the game itself starts her AI again after " .. recalled_state)
        assert_true(service.stopped_components.body ~= nil,
            "the ride still has to start her body again in " .. recalled_state)
        assert_equal(service:observe({ zoe_actor = poison }).code,
            "helicopter_recalled",
            "a recalled Zoe is not observed in " .. recalled_state)
        assert_equal(forbidden_calls, 0,
            "observing touches nothing in " .. recalled_state)
    end
end

-- Without a session there is nothing to end: the deployment is forgotten inside the hook.
do
    local service, root, actions, ue = new_fixture()
    service.active = true
    service.zoe = object("idle-recall-zoe")
    service.partner_component = object("idle-recall-component")
    service.landing_assist_active = { zoe = service.zoe }
    root.helicopter.partner_skill_ready = true
    local function forbidden() error("the recall hook left plain values") end
    ue.is_valid, ue.address, ue.method = forbidden, forbidden, forbidden
    actions.cancel, actions.schedule = forbidden, forbidden
    service:on_zoe_lifecycle_changing({ active = false, is_zoe = true })
    assert_true(service.recalled and service.retiring ~= true,
        "nothing is left to end")
    assert_equal(service.zoe, nil, "Zoe is forgotten")
    assert_equal(service.partner_component, nil, "her component is forgotten")
    assert_equal(service.landing_assist_active, nil, "nothing moves her any more")
    assert_equal(root.helicopter.partner_skill_ready, false,
        "her partner skill is gone from the screen")
end

-- Runtime-scoped callbacks can survive a same-world deployment serial change.
-- Each captures the service-local retirement serial and must return before it
-- reads snapshots or dispatches teardown/tick work from the recalled actor.
do
    local service, root, actions = new_fixture()
    service.active = true
    service.player_visual_restore_snapshot = {
        actor = setmetatable({}, {
            __index = function() error("retired visual actor was read") end,
        }),
    }
    assert_true(service:schedule_character_visual_restore_attempt(
        "retired_visual_callback",
        "player_visual_restore_snapshot",
        "player"
    ).ok, "visual retry callback is scheduled")
    local callback = actions.entries.retired_visual_callback.callback
    root.deployment_serial = root.deployment_serial + 1
    service:on_zoe_lifecycle_changing({
        active = false,
        is_zoe = true,
        sanitized = true,
    })
    service.character_visual_matches = function()
        error("retired visual callback reached a snapshot")
    end
    local result = callback()
    assert_true(result.ok and result.value == false,
        "retired visual callback scalar-no-ops")
end

-- LoadMapPre can cancel a registered visual retry after its callback has
-- already been copied. If the service is reused and session B publishes a new
-- snapshot in the same field, callback A must reject on scalar/context identity
-- before reading or incrementing B's UObject-backed snapshot.
do
    local service, root, actions = new_fixture()
    service.active = true
    local old_snapshot = { actor = object("old-map-visual-actor") }
    service.player_visual_restore_snapshot = old_snapshot
    assert_true(service:schedule_character_visual_restore_attempt(
        "old_map_visual_callback",
        "player_visual_restore_snapshot",
        "player"
    ).ok, "old-world visual retry is scheduled")
    local callback = actions.entries.old_map_visual_callback.callback

    root.map_loading = true
    root.map_cleanup_complete = false
    root.map_transition_serial = 31
    root.map_retirement_active = true
    root.map_retirement_epoch = 31
    assert_true(service:retire_map_loading_session_references(
        "visual_callback_load_map_pre"
    ), "exact LoadMapPre retires the old visual context")
    root.map_loading = false
    root.map_retirement_active = false
    root.map_retirement_epoch = nil
    root.map_transition_serial = 32
    root.actor_generation = root.actor_generation + 1
    root.deployment_serial = root.deployment_serial + 1
    service.active = true
    service.helicopter_session_serial =
        service.helicopter_session_serial + 1
    local new_snapshot = { actor = object("new-map-visual-actor") }
    service.player_visual_restore_snapshot = new_snapshot
    local visual_reads = 0
    service.character_visual_matches = function(_, snapshot)
        if snapshot == new_snapshot then
            visual_reads = visual_reads + 1
        end
        return true
    end
    service.restore_expected_character_visual = function(_, snapshot)
        if snapshot == new_snapshot then
            visual_reads = visual_reads + 1
        end
        return true
    end
    local result = callback()
    assert_true(result.ok and result.value == false,
        "old-map visual callback scalar-no-ops")
    assert_equal(visual_reads, 0,
        "old-map callback never reads or restores session B snapshot")
    assert_equal(new_snapshot.restore_attempts, nil,
        "old-map callback never mutates session B retry counter")
    assert_equal(service.player_visual_restore_snapshot, new_snapshot,
        "old-map callback preserves session B snapshot ownership")
end

-- Ordinary service clear can race a dispatcher that already copied a visual
-- retry. Retire the exact callback context before canceling the registry entry;
-- clear may restore its snapshot once, but the escaped callback must not touch
-- it afterwards.
do
    local service, _, actions = new_fixture()
    service.active = true
    local snapshot = { actor = object("ordinary-clear-visual-actor") }
    service.player_visual_restore_snapshot = snapshot
    assert_true(service:schedule_character_visual_restore_attempt(
        "zsf_helicopter_player_visual_restore",
        "player_visual_restore_snapshot",
        "player"
    ).ok, "ordinary-clear visual retry is scheduled")
    local copied_callback = actions.entries
        .zsf_helicopter_player_visual_restore.callback
    local restore_calls = 0
    service.restore_expected_character_visual = function(_, candidate)
        if candidate == snapshot then
            restore_calls = restore_calls + 1
        end
        return true
    end
    service.character_visual_matches = function()
        error("ordinary-clear escaped visual callback read its snapshot")
    end
    service.force_teardown = function() return true end

    local cleared = service:clear("ordinary_visual_clear")
    assert_true(cleared.ok, "ordinary clear completes")
    assert_equal(restore_calls, 1,
        "ordinary clear owns exactly one synchronous snapshot restore")
    assert_equal(service.character_visual_restore_contexts
            .zsf_helicopter_player_visual_restore,
        nil, "ordinary clear retires the registered visual context")
    local stale = copied_callback()
    assert_true(stale.ok and stale.value == false,
        "escaped ordinary-clear visual callback scalar-no-ops")
    assert_equal(restore_calls, 1,
        "escaped callback performs no second snapshot restore")
end

-- DESTROYED is a bounded terminal transaction, not evidence that Zoe was
-- recalled. Tick/observe may preserve it only while the exact scalar session
-- and live proxy remain current; the due-time path alone finishes the session.
do
    local service, root = new_fixture()
    service.active = true
    local proxy = object("destroyed-terminal-proxy")
    service.controller_actor = proxy
    service.session_token = "destroyed-terminal-session"
    service.helicopter_session_serial = 3
    root.zoe.actor_address = "destroyed-terminal-zoe"
    root.zoe.deployment_active = false
    service.state = HelicopterService.STATES.DESTROYED
    local now = 100.0
    service.clock_now = function() return now end
    service.destroyed_visual_until = 100.75
    service.context_actor_generation = root.actor_generation
    service.context_deployment_serial = root.deployment_serial
    service.is_native_ride_active = function() return false end
    local forced = 0
    service.force_teardown = function()
        forced = forced + 1
        return true
    end
    local finish_calls = 0
    service.finish_session = function()
        finish_calls = finish_calls + 1
        service.state = HelicopterService.STATES.ABSENT
        return true
    end

    for index = 1, 7 do
        now = 100.0 + index * 0.1
        assert_true(service:tick().ok,
            "pre-deadline destroyed tick remains bounded")
        assert_true(service:observe(nil).ok,
            "pre-deadline destroyed observe remains bounded")
    end
    assert_equal(forced, 0,
        "DESTROYED is never mistaken for recall before its deadline")
    assert_equal(finish_calls, 0,
        "DESTROYED cannot finish before the 750ms owner deadline")
    now = 100.75
    assert_true(service:tick().ok,
        "the exact due tick processes destroyed completion")
    assert_equal(finish_calls, 1,
        "the exact destroyed transaction finishes once")
end

-- Health sampling must precede dispatch of a queued stop in the same mounted
-- tick. Otherwise the stop changes state to DISMOUNTING and hides HP0 from the
-- MOUNTED-only health branch.
do
    local service, root = new_fixture()
    service.active = true
    service.state = HelicopterService.STATES.MOUNTED
    local player = object("stop-hp0-player")
    local zoe = object("stop-hp0-zoe")
    local proxy = object("stop-hp0-proxy")
    service.player = player
    service.zoe = zoe
    service.controller_actor = proxy
    service.helicopter_actor = proxy
    service.context_actor_generation = root.actor_generation
    service.context_deployment_serial = root.deployment_serial
    service.next_health_check_at = 0
    service.clock_now = function() return 200 end
    service.is_native_ride_active = function() return true end
    service.cached_parameter = function(_, actor)
        if actor == player then return { hp = 100 } end
        if actor == zoe then return { hp = 0 } end
        return nil
    end
    service.read_hp_raw = function(_, value)
        return value and value.hp or nil
    end
    service.restore_passengers = function()
        service.state = HelicopterService.STATES.DISMOUNTING
        return false
    end
    service.set_partner_toggle_ui_state = function() return true end
    service.pending_native_partner_request = { queued_stop = true }
    local stop_dispatches = 0
    service.dispatch_pending_native_partner_request = function()
        if service.pending_native_partner_request ~= nil then
            stop_dispatches = stop_dispatches + 1
            service.state = HelicopterService.STATES.DISMOUNTING
            service.dismount_next_state = HelicopterService.STATES.ABSENT
        end
        return false
    end
    service.update_dismount = function() return false end
    assert_true(service:tick().ok,
        "the combined stop/HP0 tick remains serviced")
    assert_equal(stop_dispatches, 0,
        "the lower-priority queued stop is consumed without dispatch")
    assert_equal(service.dismount_next_state,
        HelicopterService.STATES.DESTROYED,
        "same-tick terminal intent is DESTROYED")
end

-- After a recall the same tick loop goes on until the session has ended, and then it sleeps.
-- With nothing to end it sleeps at its next turn. Another summon wakes it again.
for _, state in ipairs({ "ABSENT", "APPROACHING" }) do
    local service, root, actions = new_fixture()
    service.active = true
    root.observation_context = { zoe_actor = object("loop-zoe") }
    service.state = state
    assert_true(service:schedule_tick_driver().ok, "the loop is running")
    local loop = actions.entries.zsf_helicopter_tick
    root.deployment_serial = root.deployment_serial + 1
    root.zoe.deployment_active = false
    service:on_zoe_lifecycle_changing({ active = false, is_zoe = true })
    service:on_zoe_lifecycle_changed({ active = false, is_zoe = true })
    if state ~= "ABSENT" then
        assert_equal(actions.entries.zsf_helicopter_tick, loop,
            "the loop of the open session goes on over the recall")
        local steps = 0
        service.update_retirement = function(self)
            steps = steps + 1
            if steps == 3 then
                self.state = HelicopterService.STATES.ABSENT
                self.retiring = false
            end
        end
        for _ = 1, 3 do loop.callback() end
        assert_equal(steps, 3, "every turn takes one step of the ending")
    end
    assert_equal(actions.entries.zsf_helicopter_tick, nil,
        "nothing is left to do after " .. state)
    assert_equal(service.tick_driver, "dormant", "the loop sleeps")
    root.zoe.deployment_active = true
    service:on_zoe_lifecycle_changing({ active = true, is_zoe = true })
    assert_true(service:wake_tick_driver("summoned").value == true,
        "the next summon starts it again")
end

-- Both stock GetOff and the compatibility fallback own the same narrow scalar
-- latch. Synchronous false callbacks cannot stale the mounted session, so the
-- exact session can still grant the one-use post-dismount reboard lease.
do
    local service, root = new_fixture()
    service.active = true
    service.state = HelicopterService.STATES.DISMOUNTING
    local zoe = object("getoff_lifecycle_zoe")
    local player = object("getoff_lifecycle_player")
    local controller = object("getoff_lifecycle_controller")
    local rider = object("getoff_lifecycle_rider")
    local marker = object("getoff_lifecycle_marker")
    local utility = object("getoff_lifecycle_utility")
    local component = object("getoff_lifecycle_partner")
    local session = {
        actor_generation = root.actor_generation,
        deployment_serial = root.deployment_serial,
        phase = HelicopterService.STATES.MOUNTED,
        runtime_generation = root.runtime_generation,
        token = "getoff-lifecycle-session",
        zoe_address = zoe.address,
    }
    local mounted = true
    service.zoe = zoe
    service.player = player
    service.player_controller = controller
    service.rider_component = rider
    service.ride_marker = marker
    service.pal_utility = utility
    service.partner_component = component
    service.partner_component_verified = true
    service.mounted_session = session
    root.zoe.actor_address = zoe.address
    controller.GetRiderCharacter = function() return player end
    controller.IsRiding = function() return mounted end
    rider.GetRideMarker = function() return mounted and marker or nothing() end
    rider.IsRiding = function() return mounted end

    local function deliver_synchronous_false()
        assert_true(service:is_native_ride_lifecycle_transition(),
            "GetOff exposes the scalar latch during its synchronous callback")
        local event = { active = false, is_zoe = true }
        service:on_zoe_lifecycle_changing(event)
        service:on_zoe_lifecycle_changed(event)
        assert_equal(service.partner_component, component,
            "GetOff ownership bookkeeping preserves the component")
        assert_equal(service.mounted_session, session,
            "GetOff ownership bookkeeping preserves the mounted session")
    end

    utility.GetOffFromPal = function()
        deliver_synchronous_false()
        mounted = false
        return true
    end
    assert_equal(service:native_get_off("lifecycle_stock_getoff"), false,
        "the stock GetOff path waits for a later confirmation tick")
    assert_equal(service:is_native_ride_lifecycle_transition(), false,
        "the stock GetOff latch clears before confirmation continues")
    assert_equal(service.mounted_session, session,
        "stock GetOff keeps the exact mounted session current")
    service.tick_serial = service.tick_serial + 1
    assert_true(service:native_get_off("lifecycle_stock_confirmed"),
        "the later tick confirms the stock GetOff marker release")
    assert_true(service:grant_post_dismount_reboard_lease(session),
        "the preserved stock GetOff session grants a reboard lease")
    assert_equal(service.post_dismount_reboard_lease.deployment_serial,
        root.deployment_serial, "the reboard lease keeps the live deployment")

    -- The next ride.
    service.native_getoff_transaction = nil
    mounted = true
    service.pal_utility_default = function() return nil end
    rider.GetOff = function()
        deliver_synchronous_false()
        mounted = false
        return true
    end
    service.tick_serial = service.tick_serial + 1
    assert_equal(service:native_get_off("lifecycle_fallback_deferred"), false,
        "an unavailable stock utility defers fallback to a later tick")
    service.tick_serial = service.tick_serial + 1
    assert_equal(service:native_get_off("lifecycle_fallback_getoff"), false,
        "the fallback GetOff dispatch also waits for confirmation")
    assert_equal(service:is_native_ride_lifecycle_transition(), false,
        "the fallback GetOff latch clears after its native call")
    service.tick_serial = service.tick_serial + 1
    assert_true(service:native_get_off("lifecycle_fallback_confirmed"),
        "the tick after fallback confirms marker release")
    assert_equal(service.partner_component, component,
        "fallback GetOff preserves the exact component reference")
    assert_equal(service.mounted_session, session,
        "fallback GetOff preserves mounted session identity")
end

-- A native GetOff return value is not proof that PalRiderComponent has released
-- its marker. Confirmation must cross a service-tick boundary, an unavailable
-- stock utility may fall back only on that later tick, and an invalid rider is
-- UNKNOWN rather than an already-completed dismount.
do
    local function getoff_fixture(prefix)
        local service, root = new_fixture()
        local player = object(prefix .. "_player")
        local controller = object(prefix .. "_controller")
        local rider = object(prefix .. "_rider")
        local marker = object(prefix .. "_marker")
        local utility = object(prefix .. "_utility")
        local mounted = true
        local stock_calls = 0
        local fallback_calls = 0
        service.active = true
        service.state = HelicopterService.STATES.DISMOUNTING
        service.player = player
        service.player_controller = controller
        service.rider_component = rider
        service.ride_marker = marker
        service.pal_utility = utility
        service.session_token = prefix .. "_session"
        controller.GetRiderCharacter = function() return player end
        controller.IsRiding = function() return mounted end
        rider.GetRideMarker = function() return mounted and marker or nothing() end
        rider.IsRiding = function() return mounted end
        rider.GetOff = function()
            fallback_calls = fallback_calls + 1
            mounted = false
            return true
        end
        return service, root, utility, rider, {
            fallback_calls = function() return fallback_calls end,
            mounted = function() return mounted end,
            set_mounted = function(value) mounted = value end,
            stock_calls = function() return stock_calls end,
            stock_called = function() stock_calls = stock_calls + 1 end,
        }
    end

    local service, _, utility, _, observed =
        getoff_fixture("getoff_pending_true")
    service.tick_serial = 10
    utility.GetOffFromPal = function()
        observed.stock_called()
        return true
    end
    assert_equal(service:native_get_off("stock_true_pending"), false,
        "stock true remains pending while the exact marker is still active")
    assert_equal(observed.stock_calls(), 1,
        "the stock GetOff path is dispatched once")
    assert_equal(observed.fallback_calls(), 0,
        "an unconfirmed stock dispatch never falls back in the same tick")
    assert_equal(service:native_get_off("stock_true_same_tick"), false,
        "same-tick re-entry cannot confirm or redispatch GetOff")
    assert_equal(observed.stock_calls(), 1,
        "same-tick re-entry does not duplicate the stock call")
    assert_equal(observed.fallback_calls(), 0,
        "same-tick re-entry still cannot call the low-level fallback")
    observed.set_mounted(false)
    service.tick_serial = 11
    assert_true(service:native_get_off("stock_true_confirmed_next_tick"),
        "an authoritative null marker confirms GetOff on the next tick")

    service, _, utility, _, observed = getoff_fixture("getoff_error_off")
    service.tick_serial = 20
    utility.GetOffFromPal = function()
        observed.stock_called()
        observed.set_mounted(false)
        error("synthetic post-dispatch GetOff error")
    end
    assert_equal(service:native_get_off("stock_error_after_off"), false,
        "a throwing stock call is never followed by fallback in the same tick")
    assert_equal(observed.fallback_calls(), 0,
        "post-dispatch ambiguity leaves the low-level fallback untouched")
    service.tick_serial = 21
    assert_true(service:native_get_off("stock_error_off_confirmed"),
        "the next tick can confirm that the throwing stock call already got off")
    assert_equal(observed.fallback_calls(), 0,
        "confirmed OFF never invokes the fallback")

    service, _, utility, rider, observed = getoff_fixture("getoff_rider_unknown")
    service.tick_serial = 30
    rider.valid = false
    utility.GetOffFromPal = function()
        observed.stock_called()
        return true
    end
    assert_equal(service:native_get_off("invalid_rider_unknown"), false,
        "an invalid cached rider is UNKNOWN rather than confirmed OFF")
    assert_equal(service:dismount_rider_observation(), "UNKNOWN",
        "an invalid wrapper says nothing about the ride")
    assert_equal(observed.stock_calls(), 0,
        "UNKNOWN rider ownership never dispatches stock GetOff")
    assert_equal(observed.fallback_calls(), 0,
        "UNKNOWN rider ownership never dispatches fallback GetOff")

    service, _, utility, _, observed = getoff_fixture("getoff_already_off")
    service.tick_serial = 35
    observed.set_mounted(false)
    utility.GetOffFromPal = function()
        observed.stock_called()
        return true
    end
    assert_true(service:native_get_off("already_off"),
        "an authoritative null marker takes the no-dispatch completion path")
    assert_equal(observed.stock_calls(), 0,
        "already-OFF ownership never dispatches stock GetOff")
    assert_equal(observed.fallback_calls(), 0,
        "already-OFF ownership never dispatches fallback GetOff")

    service, _, _, _, observed = getoff_fixture("getoff_fallback_deferred")
    service.tick_serial = 40
    service.pal_utility_default = function() return nil end
    assert_equal(service:native_get_off("stock_unavailable"), false,
        "an unavailable stock utility defers compatibility fallback")
    assert_equal(observed.fallback_calls(), 0,
        "fallback is forbidden in the stock-attempt tick")
    assert_equal(service:native_get_off("stock_unavailable_same_tick"), false,
        "same-tick re-entry remains pending")
    assert_equal(observed.fallback_calls(), 0,
        "same-tick re-entry cannot dispatch fallback")
    service.tick_serial = 41
    assert_equal(service:native_get_off("fallback_dispatched"), false,
        "fallback dispatch also requires a later confirmation tick")
    assert_equal(observed.fallback_calls(), 1,
        "the low-level fallback is dispatched exactly once on the next tick")
    service.tick_serial = 42
    assert_true(service:native_get_off("fallback_confirmed"),
        "the tick after fallback confirms the null marker")
    assert_equal(observed.fallback_calls(), 1,
        "fallback confirmation never redispatches the native call")

    -- An ordinary clear can itself be the first GetOff owner.  It must start
    -- that one-way call while the stable service tick is live, then return
    -- without committing any cancellation until a later tick confirms OFF.
    service, root, utility, _, observed =
        getoff_fixture("clear_first_getoff")
    service.state = HelicopterService.STATES.MOUNTED
    service.mounted_session = { token = "clear_first_mount" }
    service.tick_serial = 70
    utility.GetOffFromPal = function()
        observed.stock_called()
        observed.set_mounted(false)
        return true
    end
    local first_clear_tick_cancels = 0
    local first_clear_cancel = service.actions.cancel
    function service.actions:cancel(key, reason)
        if key == "zsf_helicopter_tick" then
            first_clear_tick_cancels = first_clear_tick_cancels + 1
        end
        return first_clear_cancel(self, key, reason)
    end
    local first_clear = service:clear("first_getoff_clear")
    assert_equal(first_clear.code,
        "helicopter_dismount_confirmation_pending",
        "the first mounted clear enters the GetOff confirmation phase")
    assert_equal(observed.stock_calls(), 1,
        "the first mounted clear dispatches stock GetOff exactly once")
    assert_true(type(service.native_getoff_transaction) == "table",
        "the first mounted clear retains the exact GetOff transaction")
    assert_equal(service.state, HelicopterService.STATES.DISMOUNTING,
        "the first mounted clear publishes only the pending dismount state")
    assert_equal(service.active, true,
        "the first mounted clear keeps its recovery owner active")
    assert_equal(first_clear_tick_cancels, 0,
        "the first mounted clear preserves the stable confirmation tick")
    assert_true(service.mounted_session ~= nil,
        "the first mounted clear retains the mounted identity until OFF")
    service.tick_serial = 71
    local first_clear_finish_calls = 0
    service.finish_session = function(self)
        first_clear_finish_calls = first_clear_finish_calls + 1
        self.state = HelicopterService.STATES.ABSENT
        return true
    end
    local confirmed_clear = service:clear("confirmed_getoff_clear")
    assert_true(confirmed_clear.ok,
        "the later-tick OFF confirmation permits the clear commit")
    assert_equal(observed.stock_calls(), 1,
        "the confirmed retry never redispatches stock GetOff")
    assert_equal(first_clear_finish_calls, 1,
        "the confirmed retry finishes the exact session once")
    assert_equal(service.active, false,
        "the confirmed retry retires the service only after OFF")

    -- The first eligible post-dispatch observation can still be ACTIVE. That
    -- is also a retained-wrapper read and must fence a synchronous clear retry
    -- before any lease restoration is repeated in the same service tick.
    service, root, _, _, observed =
        getoff_fixture("clear_active_getoff")
    service.tick_serial = 75
    service.mounted_session = { token = "clear_active_mount" }
    service.native_getoff_transaction = {
        actor_generation = root.actor_generation,
        confirmation_eligible_tick = 75,
        deployment_serial = root.deployment_serial,
        runtime_generation = root.runtime_generation,
        session_token = service.session_token,
        stock_attempted = true,
        stock_state = "DISPATCHED",
    }
    local active_damage_restore_calls = 0
    service.mounted_damage_reaction_lease = { retained = true }
    service.restore_mounted_damage_reaction_lease = function(self)
        active_damage_restore_calls = active_damage_restore_calls + 1
        if active_damage_restore_calls >= 2 then
            self.mounted_damage_reaction_lease = nil
            return true
        end
        return false
    end
    local active_clear = service:clear("eligible_active_clear")
    assert_equal(active_clear.code,
        "helicopter_dismount_confirmation_pending",
        "eligible ACTIVE ownership remains pending after one observation")
    local active_attempts_after_first = service.dismount_attempts
    assert_equal(
        service.native_getoff_transaction.confirmation_eligible_tick,
        76,
        "eligible ACTIVE observation fences retained wrappers for this tick"
    )
    local repeated_active_clear = service:clear("same_tick_active_clear")
    assert_equal(repeated_active_clear.code,
        "helicopter_dismount_confirmation_pending",
        "same-tick ACTIVE retry remains behind the observation fence")
    assert_equal(active_damage_restore_calls, 1,
        "same-tick ACTIVE retry never repeats a retained damage restore")
    assert_equal(service.dismount_attempts, active_attempts_after_first,
        "same-tick ACTIVE retry never advances the dismount attempt")
    assert_equal(observed.stock_calls(), 0,
        "eligible ACTIVE confirmation never redispatches stock GetOff")
    service.tick_serial = 76
    observed.set_mounted(false)
    service.finish_session = function(self)
        self.state = HelicopterService.STATES.ABSENT
        return true
    end
    assert_true(service:clear("next_tick_active_confirmed").ok,
        "ACTIVE observation fence permits OFF confirmation next tick")
    assert_equal(active_damage_restore_calls, 2,
        "retained restore may advance once on the next service tick")

    -- Reaching an eligible tick is not itself proof of OFF. UNKNOWN and the
    -- first compatibility false sample both preserve the same active owner.
    local unknown_rider
    service, root, _, unknown_rider, observed =
        getoff_fixture("clear_unknown_getoff")
    service.tick_serial = 80
    service.mounted_session = { token = "clear_unknown_mount" }
    service.native_getoff_transaction = {
        actor_generation = root.actor_generation,
        confirmation_eligible_tick = 80,
        deployment_serial = root.deployment_serial,
        runtime_generation = root.runtime_generation,
        session_token = service.session_token,
        stock_attempted = true,
        stock_state = "DISPATCHED",
    }
    unknown_rider.valid = false
    local unknown_observation_calls = 0
    local unknown_observation = service.dismount_rider_observation
    service.dismount_rider_observation = function(self)
        unknown_observation_calls = unknown_observation_calls + 1
        return unknown_observation(self)
    end
    local unknown_damage_restore_calls = 0
    service.mounted_damage_reaction_lease = { retained = true }
    service.restore_mounted_damage_reaction_lease = function(self)
        unknown_damage_restore_calls = unknown_damage_restore_calls + 1
        if unknown_damage_restore_calls >= 2 then
            self.mounted_damage_reaction_lease = nil
            return true
        end
        return false
    end
    local unknown_tick_cancels = 0
    local unknown_cancel = service.actions.cancel
    function service.actions:cancel(key, reason)
        if key == "zsf_helicopter_tick" then
            unknown_tick_cancels = unknown_tick_cancels + 1
        end
        return unknown_cancel(self, key, reason)
    end
    local unknown_clear = service:clear("eligible_unknown_clear")
    assert_equal(unknown_clear.code,
        "helicopter_dismount_confirmation_pending",
        "eligible UNKNOWN ownership cannot commit ordinary clear")
    assert_equal(service.active, true,
        "eligible UNKNOWN keeps the exact service alive")
    assert_equal(unknown_tick_cancels, 0,
        "eligible UNKNOWN preserves the confirmation tick")
    assert_equal(observed.stock_calls(), 0,
        "eligible UNKNOWN never redispatches stock GetOff")
    local unknown_attempts_after_first = service.dismount_attempts
    assert_equal(
        service.native_getoff_transaction.confirmation_eligible_tick,
        81,
        "UNKNOWN observation fences every retained wrapper until another tick"
    )
    local repeated_unknown_clear = service:clear("same_tick_unknown_clear")
    assert_equal(repeated_unknown_clear.code,
        "helicopter_dismount_confirmation_pending",
        "same-tick UNKNOWN retry remains behind the observation fence")
    assert_equal(unknown_observation_calls, 1,
        "same-tick UNKNOWN retry never rereads the Rider wrapper")
    assert_equal(unknown_damage_restore_calls, 1,
        "same-tick UNKNOWN retry never repeats a retained damage restore")
    assert_equal(service.dismount_attempts, unknown_attempts_after_first,
        "same-tick UNKNOWN retry never advances the dismount attempt")
    service.tick_serial = 81
    unknown_rider.valid = true
    observed.set_mounted(false)
    service.finish_session = function(self)
        self.state = HelicopterService.STATES.ABSENT
        return true
    end
    assert_true(service:clear("next_tick_unknown_confirmed").ok,
        "UNKNOWN observation fence permits authoritative OFF next tick")
    assert_equal(unknown_observation_calls, 2,
        "UNKNOWN ownership is observed again only on a later tick")
    assert_equal(unknown_damage_restore_calls, 2,
        "UNKNOWN retained restore advances once on the later tick")

    local compat_rider
    service, root, _, compat_rider, observed =
        getoff_fixture("clear_compat_getoff")
    service.tick_serial = 90
    service.mounted_session = { token = "clear_compat_mount" }
    service.native_getoff_transaction = {
        actor_generation = root.actor_generation,
        confirmation_eligible_tick = 90,
        deployment_serial = root.deployment_serial,
        runtime_generation = root.runtime_generation,
        session_token = service.session_token,
        stock_attempted = true,
        stock_state = "DISPATCHED",
    }
    observed.set_mounted(false)
    compat_rider.GetRideMarker = nil
    local compat_observation_calls = 0
    local compat_observation = service.dismount_rider_observation
    service.dismount_rider_observation = function(self)
        compat_observation_calls = compat_observation_calls + 1
        return compat_observation(self)
    end
    local compat_damage_restore_calls = 0
    service.mounted_damage_reaction_lease = { retained = true }
    service.restore_mounted_damage_reaction_lease = function(self)
        compat_damage_restore_calls = compat_damage_restore_calls + 1
        if compat_damage_restore_calls >= 2 then
            self.mounted_damage_reaction_lease = nil
            return true
        end
        return false
    end
    local compat_tick_cancels = 0
    local compat_cancel = service.actions.cancel
    function service.actions:cancel(key, reason)
        if key == "zsf_helicopter_tick" then
            compat_tick_cancels = compat_tick_cancels + 1
        end
        return compat_cancel(self, key, reason)
    end
    local compat_clear = service:clear("first_compat_off_clear")
    assert_equal(compat_clear.code,
        "helicopter_dismount_confirmation_pending",
        "the first OFF_COMPAT sample cannot commit ordinary clear")
    assert_equal(service.native_getoff_transaction.compatibility_off_tick, service.tick_serial,
        "the first OFF_COMPAT sample is retained for a different service tick")
    assert_equal(service.active, true,
        "the first OFF_COMPAT sample keeps the exact service alive")
    assert_equal(compat_tick_cancels, 0,
        "the first OFF_COMPAT sample preserves the confirmation tick")
    assert_equal(observed.stock_calls(), 0,
        "OFF_COMPAT confirmation never redispatches stock GetOff")
    local compat_attempts_after_first = service.dismount_attempts
    assert_equal(
        service.native_getoff_transaction.confirmation_eligible_tick,
        91,
        "the first OFF_COMPAT sample fences every wrapper until another tick"
    )
    local repeated_compat_clear = service:clear("same_tick_compat_clear")
    assert_equal(repeated_compat_clear.code,
        "helicopter_dismount_confirmation_pending",
        "same-tick OFF_COMPAT retry remains behind the observation fence")
    assert_equal(compat_observation_calls, 1,
        "same-tick OFF_COMPAT retry never rereads the Rider wrapper")
    assert_equal(compat_damage_restore_calls, 1,
        "same-tick OFF_COMPAT retry never repeats a retained damage restore")
    assert_equal(service.dismount_attempts, compat_attempts_after_first,
        "same-tick OFF_COMPAT retry never advances the dismount attempt")
    service.tick_serial = 91
    service.finish_session = function(self)
        self.state = HelicopterService.STATES.ABSENT
        return true
    end
    assert_true(service:clear("next_tick_compat_confirmed").ok,
        "OFF_COMPAT observation fence permits its second later-tick sample")
    assert_equal(compat_observation_calls, 2,
        "OFF_COMPAT ownership is observed again only on a later tick")
    assert_equal(compat_damage_restore_calls, 2,
        "OFF_COMPAT retained restore advances once on the later tick")

    -- OFF confirmation must retain a scalar-complete GetOff owner until every
    -- passenger residual is gone. Otherwise a transient ACTIVE on the next
    -- tick can create and dispatch a second stock GetOff for the same session.
    local residual_utility
    service, root, residual_utility, _, observed =
        getoff_fixture("clear_off_residual")
    service.tick_serial = 94
    service.mounted_session = { token = "clear_off_residual_mount" }
    local residual_observation_calls = 0
    local residual_observation = service.dismount_rider_observation
    service.dismount_rider_observation = function(self)
        residual_observation_calls = residual_observation_calls + 1
        return residual_observation(self)
    end
    residual_utility.GetOffFromPal = function()
        observed.stock_called()
        observed.set_mounted(false)
        return true
    end
    service.mounted_damage_reaction_lease = { retained = true }
    local residual_damage_restore_calls = 0
    local residual_restore_allowed = false
    service.restore_mounted_damage_reaction_lease = function(self)
        if type(self.mounted_damage_reaction_lease) ~= "table" then
            return true
        end
        residual_damage_restore_calls = residual_damage_restore_calls + 1
        if residual_restore_allowed then
            self.mounted_damage_reaction_lease = nil
            return true
        end
        return false
    end
    local residual_finish_calls = 0
    service.finish_session = function(self, reason)
        residual_finish_calls = residual_finish_calls + 1
        self.state = HelicopterService.STATES.ABSENT
        self.controller_actor = nil
        self.helicopter_actor = nil
        return true
    end
    local residual_dispatch = service:clear("off_residual_dispatch")
    assert_equal(residual_dispatch.code,
        "helicopter_dismount_confirmation_pending",
        "the first residual clear dispatches GetOff and remains pending")
    assert_equal(residual_damage_restore_calls, 1,
        "the GetOff dispatch tick touches its damage wrapper once")
    assert_equal(observed.stock_calls(), 1,
        "the exact session dispatches stock GetOff once")
    assert_equal(residual_finish_calls, 0,
        "force teardown cannot finish in the GetOff dispatch tick")
    assert_true(type(service.native_getoff_transaction) == "table",
        "the dispatched GetOff transaction remains owned")
    service.tick_serial = 95
    local residual_off = service:clear("off_with_residual_clear")
    assert_equal(residual_off.code,
        "helicopter_dismount_confirmation_pending",
        "OFF with a retained damage lease cannot commit clear")
    assert_equal(residual_damage_restore_calls, 2,
        "the authoritative OFF tick advances the damage restore once")
    assert_equal(observed.stock_calls(), 1,
        "authoritative OFF never redispatches stock GetOff")
    assert_equal(residual_observation_calls, 2,
        "dispatch and authoritative OFF each observe Rider exactly once")
    assert_equal(residual_finish_calls, 0,
        "force teardown never enters finish with an OFF residual")
    assert_true(type(service.native_getoff_transaction) == "table"
            and service.native_getoff_transaction.confirmed_off == true,
        "OFF retains a wrapper-free completed GetOff owner")
    assert_equal(service.passenger_restore_eligible_tick, 96,
        "the broader passenger restore owner remains fenced to a later tick")
    -- Pal may transiently republish ACTIVE while its OFF callbacks unwind.
    -- The completed session must not create and dispatch a second GetOff.
    observed.set_mounted(true)
    local repeated_residual_clear = service:clear(
        "same_tick_off_with_residual_clear"
    )
    assert_equal(repeated_residual_clear.code,
        "helicopter_dismount_confirmation_pending",
        "same-tick residual retry remains fail-closed")
    assert_equal(residual_damage_restore_calls, 2,
        "same-tick residual clear never dispatches its wrapper twice")
    assert_equal(residual_finish_calls, 0,
        "same-tick residual clear never reaches finish_session")
    assert_equal(observed.stock_calls(), 1,
        "transient same-tick ACTIVE cannot dispatch a second stock GetOff")
    service.tick_serial = 96
    residual_restore_allowed = true
    local resolved_residual_clear = service:clear(
        "next_tick_off_residual_resolved"
    )
    assert_true(resolved_residual_clear.ok,
        "a retained OFF cleanup may resolve and commit on the later tick: "
            .. tostring(resolved_residual_clear.code))
    assert_equal(residual_damage_restore_calls, 3,
        "the retained damage wrapper advances once on the later tick")
    assert_equal(observed.stock_calls(), 1,
        "next-tick transient ACTIVE still cannot dispatch a second GetOff")
    assert_equal(residual_observation_calls, 2,
        "completed GetOff residual cleanup never rereads Rider or Marker")
    assert_equal(service.native_getoff_transaction, nil,
        "the completed GetOff owner retires only after residual cleanup")
    assert_equal(residual_finish_calls, 1,
        "finish_session runs once only after every residual is gone")
end

-- The service does not end while its helicopter still has to be destroyed. The tick after the
-- destruction needs no service any more.
do
    local service, root, actions = new_fixture()
    service.active = true
    local actor = proxy_object(service, "clear-helicopter")
    local destroy = actor.K2_DestroyActor
    actor.K2_DestroyActor = function() error("injected failure") end
    assert_equal(service:begin_proxy_cleanup(actor, "failing"), false,
        "the first try fails")
    actions.entries.zsf_helicopter_tick = {}
    assert_equal(service:clear("too_early").code,
        "helicopter_proxy_cleanup_unconfirmed",
        "the helicopter is still in the world")
    assert_true(service.active and actions.entries.zsf_helicopter_tick ~= nil,
        "the service stays and goes on trying")

    actor.K2_DestroyActor = destroy
    service.tick_serial = (service.tick_serial or 0) + 1
    service:update_proxy_cleanup()
    assert_equal(actor.valid, false, "the next tick destroys it")
    assert_true(service.proxy_cleanup_pending, "the waiting tick is still open")
    assert_true(service:clear("now").ok, "the service can end")
    assert_equal(service.active, false, "the service has ended")
    assert_equal(service.proxy_cleanup_pending, false, "nothing is left waiting")
end

-- Component mutation is local-host authority only. A server-authoritative
-- remote controller and a local non-authoritative client both fail before any
-- partner-component discovery or creation runs.
do
    local service, root = new_fixture()
    service.active = true
    local zoe = object("authority_guard_zoe")
    zoe.HasAuthority = function() return true end
    local component_queries = 0
    service.get_zoe_partner_component = function()
        component_queries = component_queries + 1
        return nil
    end
    service.ensure_single_zoe_partner_component = function()
        error("unauthorized component creation")
    end

    local remote_player = object("authority_guard_remote_player")
    remote_player.HasAuthority = function() return true end
    local remote_controller = object("authority_guard_remote_controller")
    remote_controller.IsLocalController = function() return false end
    local remote = service:ensure_partner_component({
        controller = remote_controller,
        trainer = remote_player,
        zoe_actor = zoe,
    })
    assert_equal(remote.value, false,
        "authoritative remote player is rejected")
    assert_equal(remote.code, "local_authority_required",
        "remote mutation rejection is explicit")

    local client_player = object("authority_guard_client_player")
    client_player.HasAuthority = function() return false end
    local client_controller = object("authority_guard_client_controller")
    client_controller.IsLocalController = function() return true end
    local client = service:ensure_partner_component({
        controller = client_controller,
        trainer = client_player,
        zoe_actor = zoe,
    })
    assert_equal(client.value, false,
        "non-authoritative local client is rejected")
    assert_equal(component_queries, 0,
        "authority rejection precedes all component discovery")
end

-- The after boundary schedules preparation rather than publishing a cached
-- component in the same callback. Recall drops Lua ownership but never destroys
-- the Zoe-owned component.
do
    local service, root, actions = new_fixture()
    local zoe = object("lifecycle_zoe")
    local component = object("prepared_partner_component")
    service.active = true
    root.observation_context = { zoe_actor = zoe }
    service.ensure_partner_component = function(self)
        self.zoe = zoe
        self.partner_component = component
        self.partner_component_verified = true
        self.partner_component_deployment_active = true
        root.helicopter.partner_skill_ready = true
        return Result.ok(component, "prepared", "test")
    end
    service:on_zoe_lifecycle_changing({ active = true, is_zoe = true })
    service:on_zoe_lifecycle_changed({ active = true, is_zoe = true })
    assert_equal(root.helicopter.partner_skill_ready, false,
        "after callback does not publish readiness synchronously")
    local lifecycle_prepared =
        actions.entries.zsf_helicopter_partner_prepare.callback()
    assert_equal(lifecycle_prepared.code, "prepared",
        "the current deployment executes its settled preparation")
    assert_equal(root.helicopter.partner_skill_ready, true,
        "settled action publishes the prepared component")

    root.deployment_serial = root.deployment_serial + 1
    root.zoe.deployment_active = false
    service:on_zoe_lifecycle_changing({ active = false, is_zoe = true })
    service:on_zoe_lifecycle_changed({ active = false, is_zoe = true })
    assert_equal(root.helicopter.partner_skill_ready, false,
        "recall immediately hides the partner skill")
    assert_equal(service.partner_component, nil,
        "recall drops the cached component wrapper")
    assert_equal(component.valid, true,
        "recall leaves component lifetime to its Zoe owner")
end

-- A non-leading Zoe can be observed after the native lifecycle callback's
-- 100 ms settle action. Missing context must release the settle fence so the
-- later party census can prepare the component on its ordinary observe path.
do
    local service, root, actions = new_fixture()
    local zoe = object("late_party_census_zoe")
    local component = object("late_party_census_component")
    local prepare_calls = 0
    service.active = true
    service:on_zoe_lifecycle_changing({ active = true, is_zoe = true })
    service:on_zoe_lifecycle_changed({ active = true, is_zoe = true })
    local first = actions.entries.zsf_helicopter_partner_prepare.callback()
    assert_equal(first.code, "partner_preparation_context_unavailable",
        "a lifecycle callback reports a party census that is still late")
    assert_equal(service.partner_preparation, nil,
        "missing context releases the lifecycle settle fence")

    root.observation_context = { zoe_actor = zoe }
    service.ensure_partner_component = function()
        prepare_calls = prepare_calls + 1
        return Result.ok(component, "late_context_prepared", "test")
    end
    local retried = service:observe(root.observation_context)
    assert_true(retried.ok and retried.value == component,
        "the later party census retries component preparation")
    assert_equal(prepare_calls, 1,
        "late context performs exactly one ordinary-path retry")
end

-- A settled lookup can be valid yet not ready, or can fail reflection. Both
-- outcomes release only their own fence and leave the bounded recovery path
-- free to retry once the same context becomes usable.
for _, failure in ipairs({
    {
        code = "component_not_ready",
        result = Result.ok(false, "component_not_ready", "test"),
    },
    {
        code = "component_reflection_failed",
        result = Result.err(
            "component_reflection_failed",
            "injected reflection failure",
            "test"
        ),
    },
}) do
    local service, root, actions = new_fixture()
    local zoe = object(failure.code .. "_zoe")
    local component = object(failure.code .. "_component")
    local prepare_calls = 0
    local context = { zoe_actor = zoe }
    service.active = true
    root.observation_context = context
    service.ensure_partner_component = function()
        prepare_calls = prepare_calls + 1
        if prepare_calls == 1 then
            return failure.result
        end
        return Result.ok(component, "component_retry_prepared", "test")
    end
    service:on_zoe_lifecycle_changing({ active = true, is_zoe = true })
    service:on_zoe_lifecycle_changed({ active = true, is_zoe = true })
    local first = actions.entries.zsf_helicopter_partner_prepare.callback()
    assert_equal(first.code, failure.code,
        failure.code .. " preserves its original Result")
    assert_equal(service.partner_preparation, nil,
        failure.code .. " releases the lifecycle settle fence")
    local retried = service:observe(context)
    assert_true(retried.ok and retried.value == component,
        failure.code .. " permits a later recovery")
    assert_equal(prepare_calls, 2,
        failure.code .. " produces one bounded retry")
end

-- A Lua exception inside the settled ensure call is another terminal outcome.
-- The registry catches it outside the user callback, so the callback itself
-- must still release its exact owner before returning the normalized Result.
do
    local service, root, actions = new_fixture()
    local zoe = object("component_prepare_throw_zoe")
    local component = object("component_prepare_throw_component")
    local context = { zoe_actor = zoe }
    local prepare_calls = 0
    service.active = true
    root.observation_context = context
    service.ensure_partner_component = function()
        prepare_calls = prepare_calls + 1
        if prepare_calls == 1 then
            error("injected partner preparation throw")
        end
        return Result.ok(component, "component_throw_recovered", "test")
    end
    service:on_zoe_lifecycle_changing({ active = true, is_zoe = true })
    service:on_zoe_lifecycle_changed({ active = true, is_zoe = true })
    local failed = actions.entries.zsf_helicopter_partner_prepare.callback()
    assert_equal(failed.code, "partner_component_prepare_threw",
        "a thrown ensure call is normalized inside the owner callback")
    assert_equal(service.partner_preparation, nil,
        "a thrown ensure call releases the lifecycle settle fence")
    local recovered = service:observe(context)
    assert_true(recovered.ok and recovered.value == component,
        "the next observation can recover after a thrown ensure call")
    assert_equal(prepare_calls, 2,
        "throw recovery performs exactly one later retry")
end

-- A class/authority/identity miss before AddComponentByClass is not a
-- mutation. It receives a bounded retry delay but never consumes the
-- deployment recovery key; once the class becomes available, exactly one Add
-- is allowed by the separate actor-lifetime mutation fence.
do
    local service, root = new_fixture()
    local now = 10.0
    local class_ready = false
    local class_queries = 0
    local add_calls = 0
    local zoe = object("pre_add_retry_zoe")
    local player = object("pre_add_retry_player")
    local controller = object("pre_add_retry_controller")
    local component_class = object("pre_add_retry_component_class")
    local component = object("pre_add_retry_component")
    local components = {}

    service.active = true
    service.clock_now = function() return now end
    zoe.HasAuthority = function() return true end
    player.HasAuthority = function() return true end
    controller.IsLocalController = function() return true end
    component.SetName = function(self, name) self.skill_name = name end
    component.GetSkillName = function(self)
        return self.skill_name or "None"
    end
    component.IsExistActiveSkill = function() return false end
    component.IsPlayerTrigger = function() return true end
    component.IsToggleKey = function() return true end
    component.CanExec = function() return true end
    component.CanExecCoopSkill = function() return true end
    component.IsRestrictedByItems = function() return false end
    component.IsRunning = function() return false end
    component.CallOnToggleExecute_ToAll = function() return true end
    zoe.AddComponentByClass = function()
        add_calls = add_calls + 1
        components = { component }
        return component
    end
    service.resolve_partner_component_class = function()
        class_queries = class_queries + 1
        return class_ready and component_class or nil
    end
    service.get_zoe_partner_component = function()
        return components[1]
    end
    service.get_zoe_partner_components = function()
        return components
    end
    service.ensure_partner_coop_request_hook = function() return true end
    service.player_interact_component = object("pre_add_retry_interact")
    root.zoe.actor_address = zoe.address
    root.zoe.primary_handle = "pre_add_retry_handle"
    local context = {
        actor_generation = root.actor_generation,
        controller = controller,
        deployment_serial = root.deployment_serial,
        trainer = player,
        zoe_actor = zoe,
        zoe_primary_handle = root.zoe.primary_handle,
    }
    root.observation_context = context

    local first = service:ensure_partner_component(context)
    assert_equal(first.code, "partner_component_create_failed",
        "an unavailable class fails before the Add boundary")
    assert_equal(add_calls, 0,
        "an unavailable class dispatches no component mutation")
    assert_equal(service.partner_component_recovery_key, nil,
        "a pre-mutation miss does not consume the recovery key")
    local class_queries_after_first = class_queries

    now = 10.25
    local deferred = service:ensure_partner_component(context)
    assert_equal(deferred.code, "partner_component_retry_deferred",
        "pre-mutation recovery is rate limited")
    assert_equal(class_queries, class_queries_after_first,
        "the retry delay performs no repeated class reflection")

    now = 10.50
    class_ready = true
    local recovered = service:ensure_partner_component(context)
    assert_true(recovered.ok and recovered.value == component,
        "the same deployment recovers when its class becomes available")
    assert_equal(add_calls, 1,
        "the actor-lifetime fence permits exactly one real Add")
    assert_equal(service.partner_component_recovery_key ~= nil, true,
        "the successful mutation retains its deployment recovery identity")
end

-- Retired callbacks are ownership-scoped. An N callback cannot release the
-- N+1 lifecycle fence, while the callback that still owns a retired fence must
-- clean up its own pending state.
do
    local service, root, actions = new_fixture()
    service.active = true
    service:on_zoe_lifecycle_changing({ active = true, is_zoe = true })
    service:on_zoe_lifecycle_changed({ active = true, is_zoe = true })
    local retired_callback =
        actions.entries.zsf_helicopter_partner_prepare.callback

    service:on_zoe_lifecycle_changing({ active = true, is_zoe = true })
    service:on_zoe_lifecycle_changed({ active = true, is_zoe = true })
    local current = service.partner_preparation
    local current_callback =
        actions.entries.zsf_helicopter_partner_prepare.callback
    local retired = retired_callback()
    assert_equal(retired.code, "partner_preparation_retired",
        "an old lifecycle callback recognizes retirement")
    assert_true(current ~= nil and service.partner_preparation == current,
        "an old callback leaves the next preparation alone")

    service.active = false
    local current_retired = current_callback()
    assert_equal(current_retired.code, "partner_preparation_retired",
        "the current owner can retire before reflection")
    assert_equal(service.partner_preparation, nil,
        "the current retired callback releases its own fence")
end

-- AsyncRegistry rejects stale actor tokens before invoking the user callback.
-- Tick and observe therefore both retire the orphaned owner independently.
for _, trigger in ipairs({ "observe", "tick" }) do
    local service, root, actions = new_fixture()
    local zoe = object("stale_prepare_" .. trigger .. "_zoe")
    local component = object("stale_prepare_" .. trigger .. "_component")
    local context = { zoe_actor = zoe }
    local prepare_calls = 0
    service.active = true
    root.observation_context = context
    service.ensure_partner_component = function()
        prepare_calls = prepare_calls + 1
        return Result.ok(component, "stale_owner_recovered", "test")
    end
    service:on_zoe_lifecycle_changing({ active = true, is_zoe = true })
    service:on_zoe_lifecycle_changed({ active = true, is_zoe = true })
    assert_true(actions.entries.zsf_helicopter_partner_prepare ~= nil,
        trigger .. " begins with a scheduled settle owner")
    root.actor_generation = root.actor_generation + 1

    if trigger == "observe" then
        service:observe(context)
    else
        service:tick()
    end
    assert_equal(service.partner_preparation, nil,
        trigger .. " retires a settle owner whose callback was skipped")
    assert_equal(actions.entries.zsf_helicopter_partner_prepare, nil,
        trigger .. " cancels the stale registry action")
    assert_equal(prepare_calls, 1,
        trigger .. " performs exactly one recovery preparation")
end

-- Stock GrassBoss has no partner-skill component after removing the crashing
-- whole-Blueprint override. Create one only on the live Zoe instance and let
-- actor ownership retire it; Lua drops references without making a pending-
-- kill component wrapper during recall/service teardown.
do
    local service, root, _, ue = new_fixture()
    local zoe = object("zoe_without_partner_component")
    local player = object("player_for_transient_partner")
    local controller = object("controller_for_transient_partner")
    local component_class = object("partner_component_class")
    local component = object("transient_partner_component")
    local foreign_component = object("foreign_generic_partner_component")
    local foreign_name_writes = 0
    local generic_queries = 0
    local custom_path = "/Game/Mods/ZoeSupportFire/Helicopter/"
        .. "BP_ZoePartnerSkillParameterComponent."
        .. "BP_ZoePartnerSkillParameterComponent_C"
    local destroy_calls = 0
    service.active = true
    zoe.HasAuthority = function() return true end
    player.HasAuthority = function() return true end
    controller.IsLocalController = function() return true end
    root.observation_context = {
        controller = controller,
        trainer = player,
        zoe_actor = zoe,
        zoe_primary_handle = "transient_partner_handle",
    }
    root.zoe.actor_address = zoe.address
    root.zoe.primary_handle =
        root.observation_context.zoe_primary_handle
    component.SetName = function(self, name) self.name = name end
    component.GetSkillName = function(self) return self.name or "None" end
    component.IsExistActiveSkill = function() return false end
    component.IsPlayerTrigger = function() return true end
    component.IsToggleKey = function() return true end
    component.CanExec = function() return true end
    component.CanExecCoopSkill = function() return true end
    component.IsRestrictedByItems = function() return false end
    component.IsRunning = function() return false end
    component.K2_DestroyComponent = function(self)
        destroy_calls = destroy_calls + 1
        self.valid = false
    end
    foreign_component.SetName = function()
        foreign_name_writes = foreign_name_writes + 1
    end
    zoe.AddComponentByClass = function(_, class, manual, transform, deferred)
        assert_equal(class, component_class, "custom partner component class")
        assert_equal(manual, false, "component attaches automatically")
        assert_equal(deferred, false, "component finishes immediately")
        assert_equal(transform.Translation.X, 0.0, "identity component transform")
        component.valid = true
        return component
    end
    service.get_component = function(_, _, class_path)
        if class_path == "/Script/Pal.PalPartnerSkillParameterComponent" then
            generic_queries = generic_queries + 1
            return foreign_component
        end
        return nil
    end
    service.get_components = function(_, _, class_path)
        if class_path == custom_path then
            return component.valid and { component } or {}
        end
        if class_path == "/Script/Pal.PalPartnerSkillParameterComponent" then
            return component.valid and { foreign_component, component }
                or { foreign_component }
        end
        return {}
    end
    service.resolve_partner_component_class = function()
        return component_class
    end
    component.valid = false
    local configured, ensure_reason =
        service:ensure_single_zoe_partner_component(
        zoe,
        root.observation_context
    )
    assert_equal(configured, component,
        "custom partner component initializes on the actor")
    assert_equal(ensure_reason, "component_created",
        "a generic foreign component does not count as this mod's component")
    assert_equal(generic_queries, 0,
        "custom component discovery never queries the generic base class")
    assert_equal(foreign_name_writes, 0,
        "foreign partner components are never renamed or hijacked")
    assert_equal(service.partner_component_created, true,
        "transient component ownership is tracked")
    service:destroy_session_partner_component()
    assert_equal(component.valid, true,
        "actor-owned partner component survives Lua reference release")
    assert_equal(destroy_calls, 0,
        "reference release never creates a pending-kill component")
    assert_equal(service.partner_component, nil,
        "service drops its component reference before owner teardown")
    assert_equal(root.helicopter.partner_skill_ready, false,
        "destroyed component cannot remain ready")
end


-- Duplicate protection is scoped to this mod's exact custom subclass. Two
-- exact ZSF components fail closed without creating or renaming either one.
do
    local service, root = new_fixture()
    service.active = true
    local zoe = object("duplicate_custom_zoe")
    local player = object("duplicate_custom_player")
    local controller = object("duplicate_custom_controller")
    zoe.HasAuthority = function() return true end
    player.HasAuthority = function() return true end
    controller.IsLocalController = function() return true end
    local first = object("duplicate_custom_first")
    local second = object("duplicate_custom_second")
    local name_writes = 0
    first.SetName = function() name_writes = name_writes + 1 end
    second.SetName = function() name_writes = name_writes + 1 end
    service.get_zoe_partner_components = function()
        return { first, second }
    end
    service.create_session_partner_component = function()
        error("duplicate custom components must not create a third")
    end
    local component, reason = service:ensure_single_zoe_partner_component(
        zoe,
        {
            controller = controller,
            trainer = player,
            zoe_actor = zoe,
        }
    )
    assert_equal(component, nil, "duplicate custom components fail closed")
    assert_equal(reason, "duplicate_detected",
        "duplicate custom subclass reason is explicit")
    assert_equal(name_writes, 0,
        "duplicate handling never mutates either component")
end

-- Saved/party Zoe actors keep the stock BP_NPC_GrassBoss_C class. A missing
-- stock marker is supplied as one transient PalRideMarkerComponent for the
-- current session and destroyed after native GetOff has completed.
do
    local service, _, _, ue = new_fixture()
    local zoe = object("stock_zoe")
    local marker_class = object("ride_marker_class")
    local marker = object("ride_marker")
    local main_mesh = object("stock_zoe_main_mesh")
    local add_calls = 0
    local destroy_calls = 0
    local attached_socket = nil
    marker.SetCollisionEnabled = function(_, enabled)
        assert_equal(enabled, 0, "transient marker collision is disabled")
    end
    marker.SetGenerateOverlapEvents = function(_, enabled)
        assert_equal(enabled, false, "transient marker overlaps are disabled")
    end
    marker.K2_AttachToComponent = function(_, observed_mesh, socket)
        assert_equal(observed_mesh, main_mesh,
            "transient marker attaches to Zoe's main mesh")
        attached_socket = socket
        return true
    end
    marker.K2_SetRelativeTransform = function(_, transform)
        marker.relative_transform = transform
        return true
    end
    marker.SetRidingFlag = function(_, riding)
        marker.riding = riding
    end
    marker.SetVisibility = function(_, visible)
        marker.visible = visible
    end
    marker.SetHiddenInGame = function(_, hidden)
        marker.hidden = hidden
    end
    marker.K2_DetachFromComponent = function()
        marker.detached = true
    end
    marker.K2_DestroyComponent = function(self)
        destroy_calls = destroy_calls + 1
        self.valid = false
    end
    zoe.GetMainMesh = function()
        return main_mesh
    end
    zoe.AddComponentByClass = function(_, class, manual, transform, deferred)
        add_calls = add_calls + 1
        assert_equal(class, marker_class, "stock marker component class")
        assert_equal(manual, false, "marker attaches to Zoe automatically")
        assert_equal(deferred, false, "marker creation finishes immediately")
        assert_equal(transform.Translation.X, 10.0, "stock ride marker X")
        assert_equal(transform.Translation.Y, -10.0, "stock ride marker Y")
        assert_equal(transform.Translation.Z, 0.0, "stock ride marker Z")
        assert_true(math.abs(math.abs(transform.Rotation.Z)
            - math.sqrt(0.5)) < 0.000001,
            "stock ride marker yaw quaternion Z")
        assert_true(math.abs(math.abs(transform.Rotation.W)
            - math.sqrt(0.5)) < 0.000001,
            "stock ride marker yaw quaternion W")
        assert_true(transform.Rotation.Z * transform.Rotation.W < 0,
            "stock ride marker quaternion encodes 270-degree yaw")
        return marker
    end
    ue.static_find = function(_, path)
        assert_equal(path, "/Script/Pal.PalRideMarkerComponent",
            "stock reflected marker class path")
        return Result.ok(marker_class, "found", "test")
    end
    service.get_component = function() return nil end
    service.zoe = zoe

    assert_equal(service:create_session_ride_marker(), marker,
        "missing marker is attached transiently to the actual Zoe actor")
    assert_equal(service.ride_marker_created, true,
        "transient marker ownership is tracked")
    assert_equal(marker.RidePositionType, 2,
        "stock BiggerHorseRide pose is configured")
    assert_equal(attached_socket, "spine_03",
        "the stock marker uses Zoe's spine socket")
    service:destroy_session_ride_marker()
    assert_equal(marker.valid, false,
        "session teardown destroys the transient marker")
    assert_equal(destroy_calls, 1,
        "the transient marker is destroyed exactly once")
    assert_equal(add_calls, 1,
        "one session creates only one transient marker")
end

-- A reflected SetName dispatch is not enough: a component that still reports
-- None must stay unavailable and must not schedule a misleading stock HUD
-- refresh.
do
    local service, root, actions = new_fixture()
    local zoe = object("zoe_unverified")
    local player = object("player_unverified")
    local controller = object("controller_unverified")
    service.active = true
    zoe.HasAuthority = function() return true end
    player.HasAuthority = function() return true end
    controller.IsLocalController = function() return true end
    local component = object("partner_component_unverified")
    component.SetName = function() end
    component.GetSkillName = function()
        return "None"
    end
    component.IsExistActiveSkill = function()
        return false
    end
    component.IsPlayerTrigger = function()
        return false
    end
    component.IsToggleKey = function()
        return false
    end
    component.CanExec = function()
        return false
    end
    component.CanExecCoopSkill = function()
        return false
    end
    component.IsRestrictedByItems = function()
        return false
    end
    service.get_component = function()
        return component
    end
    local configured = service:ensure_partner_component({
        zoe_actor = zoe,
        trainer = player,
        controller = controller,
    })
    assert_equal(configured.ok, false,
        "unverified native component fails closed")
    assert_equal(root.helicopter.partner_skill_ready, false,
        "unverified component is never marked ready")
    assert_equal(actions.entries.zsf_helicopter_ui_refresh_first, nil,
        "unverified component does not refresh the stock HUD")
end

-- UE5.1 resolves an unloaded cooked Blueprint through temporary read-only
-- FAssetData using PackageName plus the generated AssetName (..._C), matching
-- the active BPModLoaderMod. An already loaded class avoids that lookup.
do
    local service, _, _, ue = new_fixture()
    local generated_class = object("generated_class")
    local requested_package = nil
    local requested_class = nil
    ue.load_blueprint_class = function(_, package_name, class_name)
        requested_package = package_name
        requested_class = class_name
        return Result.ok(generated_class, "loaded", "test")
    end
    ue.static_find = function(_, path)
        return Result.err("missing", path, "test")
    end
    assert_equal(
        service:load_class("/Game/Test/BP_Test", "BP_Test_C"),
        generated_class,
        "generated Blueprint class resolves"
    )
    assert_equal(requested_package, "/Game/Test/BP_Test",
        "read-only AssetData uses the Blueprint package")
    assert_equal(requested_class, "BP_Test_C",
        "read-only AssetData uses the generated class name")
end

-- A missing custom proxy fails closed. It must never fall back to a generic
-- Character or spawn/hijack the stock enemy CombatHeli actor.
do
    local service, root, _, ue = new_fixture()
    ue.load_blueprint_class = function()
        return Result.err("missing", "missing", "test")
    end
    ue.static_find = function(_, path)
        return Result.err("missing", path, "test")
    end
    assert_equal(service:ensure_proxy_class(), nil,
        "missing dedicated proxy rejects summon")
end

-- Clearance uses a non-mutating capsule query; it never spawns a second proxy.
do
    local service = new_fixture()
    local system = object("kismet_system")
    local traces = 0
    system.CapsuleTraceSingle = function(_, _, start, finish, radius, half_height)
        traces = traces + 1
        assert_equal(start.X, 10.0, "clearance trace starts at candidate")
        assert_equal(finish.Z, 31.0, "clearance trace has a nonzero sweep")
        assert_equal(radius, 420.0, "clearance capsule radius")
        assert_equal(half_height, 420.0, "clearance capsule half height")
        return false
    end
    service.player = object("player")
    service.kismet_system = system
    service.spawn_actor = function()
        error("clearance must never spawn a probe actor")
    end
    assert_true(service:clearance_available({ X = 10.0, Y = 20.0, Z = 30.0 }),
        "unblocked capsule is available")
    assert_equal(traces, 1, "one non-mutating clearance query is issued")
end

-- Native Character accessors cover capsule/movement without retaining the
-- discarded manual seats or camera components.
do
    local service = new_fixture()
    local capsule = object("capsule")
    local movement = object("movement")
    local controller = object("controller_with_refs")
    controller.GetCapsuleComponent = function()
        return capsule
    end
    controller.GetCharacterMovement = function()
        return movement
    end
    service.controller_actor = controller
    assert_equal(service:capsule_component(controller), capsule,
        "native capsule accessor is preferred")
    assert_equal(service:movement_component(controller), movement,
        "native movement accessor is preferred")
    assert_equal(controller.PlayerSeatRef, nil,
        "manual player seat is absent")
end

-- Cooked BlueprintGeneratedClass instances may omit the native accessor from
-- UE4SS while still exposing Character's inherited component property.
do
    local service = new_fixture()
    local movement = object("reflected_movement")
    local controller = object("controller_property_only")
    controller.CharacterMovement = movement
    assert_equal(service:movement_component(controller), movement,
        "reflected CharacterMovement property is the cooked fallback")
end

-- A cliff or overhang selects the first nearby clear air volume instead of
-- rejecting the partner skill at the player's exact overhead point.
do
    local service = new_fixture()
    service.view_yaw = function()
        return 0.0
    end
    local base = { X = 100.0, Y = 200.0, Z = 900.0 }
    local candidates = service:boarding_candidates(base)
    assert_equal(#candidates, 11, "bounded boarding search candidate count")
    assert_equal(candidates[1].X, base.X, "overhead point remains first")
    assert_equal(candidates[2].Z, 1550.0, "vertical correction is second")
    local attempts = 0
    service.clearance_available = function()
        attempts = attempts + 1
        return attempts == 4
    end
    local selected = service:resolve_boarding_location(base)
    assert_equal(attempts, 4, "search stops at the first clear candidate")
    assert_equal(selected.X, candidates[4].X,
        "nearby clear air volume X is selected")
    assert_equal(selected.Y, candidates[4].Y,
        "nearby clear air volume Y is selected")
    assert_equal(selected.Z, candidates[4].Z,
        "nearby clear air volume Z is selected")
end

-- Lua polls only the Blueprint's arrival flags. If the overhead capsule is
-- blocked, the same proxy receives an offset and approaches the nearest clear
-- candidate before native boarding begins.
do
    local service = new_fixture()
    local base = { X = 100.0, Y = 200.0, Z = 900.0 }
    local candidate = { X = 100.0, Y = 1400.0, Z = 1550.0 }
    local proxy = located_object("approach_proxy", base)
    proxy.bArrived = true
    proxy.bFailed = false
    proxy.SetActorEnableCollision = function(self, value)
        self.collision = value
    end
    proxy.SetActorTickEnabled = function(self, value) self.tick = value end
    service.controller_actor = proxy
    service.helicopter_actor = proxy
    service.player = located_object("player", { X = 100, Y = 200, Z = 0 })
    service.state = HelicopterService.STATES.APPROACHING
    service.approach_started_at = 0.0
    service.boarding_location = function() return base end
    service.resolve_boarding_location = function() return candidate end
    service.boarding_machinegun_ready = function()
        return true, "exact_assault_rifle", {}
    end
    local boarded = 0
    service.seat_passengers = function()
        boarded = boarded + 1
        return true
    end

    service:update_approach(1.0)
    assert_equal(proxy.bArrived, false,
        "arrival flag resets for smooth clearance reapproach")
    assert_equal(proxy.ApproachOffset.Y, 1200.0,
        "candidate offset is written to the same proxy")
    assert_equal(proxy.ApproachOffset.Z, 650.0,
        "candidate height offset is written to the same proxy")
    assert_equal(proxy.collision, false, "proxy remains collisionless")
    assert_equal(boarded, 0, "boarding waits for candidate arrival")

    proxy.location = candidate
    proxy.bArrived = true
    service:update_approach(2.0)
    assert_equal(boarded, 1, "native boarding begins after reapproach")
    assert_equal(service.state, HelicopterService.STATES.BOARDING,
        "state advances only after the clear candidate is reached")
end

-- Keyboard, gamepad and remapped partner input reaches the child player
-- controller's OnStartCoopRequest event before any timed partner lifecycle.
-- The hook records only the exact local controller plus current Zoe component,
-- coalesces a same-frame burst, and dispatches through the existing toggle
-- queue on the next stable service tick. A separate exact-Zoe mapped hold
-- repairs only the missing first summon after a late component recovery.
do
    local service, root = new_fixture()
    local controller = object("native_request_controller")
    local foreign_controller = object("foreign_request_controller")
    local player = object("native_request_player")
    local zoe = object("native_request_zoe")
    local component = object("native_request_partner_component")
    local glider_component = object("native_request_glider_component")
    local skill_starts = 0
    local skill_stops = 0
    local native_exec_calls = 0
    local native_start_calls = 0
    component.OnExec = function()
        native_exec_calls = native_exec_calls + 1
    end
    component.Start = function()
        native_start_calls = native_start_calls + 1
    end
    glider_component.IsGliding = function()
        return false
    end
    player.BP_GliderComponent = glider_component
    service.active = true
    service.player = player
    service.player_controller = controller
    service.zoe = zoe
    service.partner_component = component
    service.partner_component_verified = true
    service.partner_component_deployment_active = true
    service.partner_ready_for_contextual_input = function()
        return true
    end
    service.partner_ready = function()
        return true
    end
    service.on_skill_start = function()
        skill_starts = skill_starts + 1
        return Result.ok(true, "native_request_started", "test")
    end
    service.on_skill_stop = function()
        skill_stops = skill_stops + 1
        return Result.ok(true, "native_request_stopped", "test")
    end

    service.tick_serial = 4
    service:on_native_partner_coop_requested(foreign_controller)
    assert_equal(service.pending_native_partner_request, nil,
        "foreign controllers cannot enter Zoe's helicopter queue")

    service:on_native_partner_coop_requested(controller)
    assert_true(type(service.pending_native_partner_request) == "table",
        "the native hook stores a scalar request for the stable tick")
    assert_equal(service.pending_native_partner_request.controller_address,
        controller.address,
        "the queued request retains exact controller identity")
    assert_equal(service.pending_native_partner_request.component_address,
        component.address,
        "the queued request retains exact Zoe component identity")
    assert_equal(skill_starts, 0,
        "the native ProcessEvent hook never spawns synchronously")
    service:on_native_partner_coop_requested(controller)
    assert_equal(service:dispatch_pending_native_partner_request(), false,
        "the request cannot run in the hook's current tick")
    service.tick_serial = 5
    local started = service:dispatch_pending_native_partner_request()
    assert_true(started.ok and started.value == true,
        "the next stable tick enters the existing start queue")
    assert_equal(skill_starts, 1,
        "one native partner request starts exactly one helicopter")
    assert_equal(skill_starts, 1,
        "the mapped summon fallback cannot duplicate the native request")
    service.primary_interact_input_state = function()
        return false, 0.0
    end
    service:update_partner_summon_hold_fallback(0.0, false)
    assert_equal(native_exec_calls, 0,
        "Lua never invokes the downstream native timed lifecycle")
    assert_equal(native_start_calls, 0,
        "the gamepad bridge never calls native Start")

    service.state = HelicopterService.STATES.MOUNTED
    service.tick_serial = 8
    service:on_native_partner_coop_requested(controller)
    service.tick_serial = 9
    local stopped = service:dispatch_pending_native_partner_request(true)
    assert_true(stopped.ok and stopped.value == true,
        "mounted native input enters the existing stop queue")
    assert_equal(skill_stops, 1,
        "one mounted request starts exactly one return")

    service.state = HelicopterService.STATES.ABSENT
    service.tick_serial = 12
    service:on_native_partner_coop_requested(controller)
    root.actor_generation = root.actor_generation + 1
    service.tick_serial = 13
    assert_equal(service:dispatch_pending_native_partner_request(), false,
        "a request from an old actor generation is rejected")
    assert_equal(skill_starts, 1,
        "a stale request cannot spawn a second helicopter")
end

-- Reproduce the shipping non-leading ordering: native lifecycle context first
-- lacks a party handle, the settled lookup reports not-ready, then the slot-2
-- census arrives. The released fence lets observation prepare Zoe and a fresh
-- release/hold cycle dispatches without moving her to slot 0.
do
    local service, root, actions = new_fixture()
    local controller = object("late_slot2_controller")
    local player = object("late_slot2_player")
    local zoe = object("late_slot2_zoe")
    local component = object("late_slot2_component")
    local glider = object("late_slot2_glider")
    local key_down = false
    local held_seconds = 0.0
    local prepared = false
    local skill_starts = 0
    local early_context = { zoe_actor = zoe }

    service.active = true
    service.player = player
    service.player_controller = controller
    service.state = HelicopterService.STATES.ABSENT
    root.observation_context = early_context
    glider.IsGliding = function() return false end
    player.BP_GliderComponent = glider
    service.ensure_partner_component = function(self, context)
        if context.zoe_primary_handle == nil then
            return Result.ok(false, "slot2_handle_not_ready", "test")
        end
        prepared = true
        self.zoe = zoe
        self.partner_component = component
        self.partner_component_verified = true
        self.partner_component_deployment_active = true
        self.context_actor_generation = root.actor_generation
        self.context_deployment_serial = root.deployment_serial
        return Result.ok(component, "slot2_component_prepared", "test")
    end
    service.partner_ready_for_contextual_input = function()
        return prepared
    end
    service.primary_interact_input_state = function()
        return key_down, held_seconds
    end
    service.is_partner_summon_interaction_active = function()
        return false, nil
    end
    service.on_skill_start = function()
        skill_starts = skill_starts + 1
        return Result.ok(true, "late_slot2_started", "test")
    end

    service:on_zoe_lifecycle_changing({ active = true, is_zoe = true })
    service:on_zoe_lifecycle_changed({ active = true, is_zoe = true })
    local early = actions.entries.zsf_helicopter_partner_prepare.callback()
    assert_equal(early.code, "slot2_handle_not_ready",
        "native lifecycle can settle before the slot-2 handle exists")
    assert_equal(service.partner_preparation, nil,
        "the early slot-2 lookup cannot strand the settle fence")

    root.zoe.primary_handle = "late_slot2_handle"
    root.zoe.primary_slot = 2
    local complete_context = {
        zoe_actor = zoe,
        zoe_primary_handle = "late_slot2_handle",
        zoe_party_slot = 2,
    }
    root.observation_context = complete_context
    local observed = service:observe(complete_context)
    assert_true(observed.ok and observed.value == component,
        "the complete slot-2 census prepares Zoe without reordering")

    service:update_partner_summon_hold_fallback(0.0, false)
    assert_equal(service.partner_hold_armed, true,
        "the prepared slot-2 Zoe arms after a released sample")
    key_down = true
    held_seconds = 0.80
    local started = service:update_partner_summon_hold_fallback(0.80, false)
    assert_true(started.ok and started.value == true,
        "a fresh hold dispatches the prepared non-leading Zoe")
    assert_equal(skill_starts, 1,
        "the recovered slot-2 lifecycle dispatches exactly once")
end

-- A non-leading party slot can expose Zoe's component only after deployment,
-- after the stock UI has already missed OnStartCoopRequest. The stable tick
-- fallback uses the current Coop/ReloadAndCoop mapping, requires the exact
-- slot-2 Zoe context, release-arms once, blocks interaction, and coalesces a
-- late native echo in either ordering.
do
    local service, root = new_fixture()
    local controller = object("slot2_fallback_controller")
    local player = object("slot2_fallback_player")
    local zoe = object("slot2_fallback_zoe")
    local component = object("slot2_fallback_partner_component")
    local glider_component = object("slot2_fallback_glider_component")
    local key_down = false
    local held_seconds = 0.0
    local ready = true
    local interacting = false
    local gliding = false
    local skill_starts = 0

    service.active = true
    service.player = player
    service.player_controller = controller
    service.zoe = zoe
    service.partner_component = component
    service.partner_component_verified = true
    service.partner_component_deployment_active = true
    service.context_actor_generation = root.actor_generation
    service.context_deployment_serial = root.deployment_serial
    service.state = HelicopterService.STATES.ABSENT
    glider_component.IsGliding = function()
        return gliding
    end
    player.BP_GliderComponent = glider_component
    root.zoe.primary_handle = "slot2_zoe_handle"
    root.zoe.primary_slot = 2
    root.observation_context = {
        zoe_actor = zoe,
        zoe_primary_handle = "slot2_zoe_handle",
        zoe_party_slot = 2,
    }
    service.partner_ready_for_contextual_input = function()
        return ready
    end
    service.primary_interact_input_state = function()
        return key_down, held_seconds
    end
    service.is_partner_summon_interaction_active = function()
        return interacting, interacting and "test_interaction" or nil
    end
    service.on_skill_start = function()
        skill_starts = skill_starts + 1
        return Result.ok(true, "slot2_fallback_started", "test")
    end

    service:update_partner_summon_hold_fallback(0.0, false)
    assert_equal(service.partner_hold_armed, true,
        "an exact ready slot-2 Zoe arms only after a released sample")
    key_down = true
    held_seconds = 0.30
    assert_equal(service:update_partner_summon_hold_fallback(0.30, false), false,
        "a short mapped press never summons the helicopter")
    held_seconds = 0.80
    local fallback_started =
        service:update_partner_summon_hold_fallback(0.80, false)
    assert_true(fallback_started.ok and fallback_started.value == true,
        "a deliberate mapped hold summons with Zoe in slot 2")
    assert_equal(skill_starts, 1,
        "one released mapped cycle dispatches exactly once")
    service:update_partner_summon_hold_fallback(0.90, false)
    assert_equal(skill_starts, 1,
        "continuing the same hold cannot dispatch twice")

    service:on_native_partner_coop_requested(controller)
    assert_equal(service.pending_native_partner_request, nil,
        "a late native echo cannot reverse the fallback summon")

    key_down = false
    held_seconds = 0.0
    service:update_partner_summon_hold_fallback(1.0, false)
    interacting = true
    key_down = true
    held_seconds = 0.80
    service:update_partner_summon_hold_fallback(1.8, false)
    assert_equal(skill_starts, 1,
        "an ordinary interaction owns its mapped hold cycle")

    interacting = false
    key_down = false
    held_seconds = 0.0
    service:update_partner_summon_hold_fallback(2.0, false)
    key_down = true
    held_seconds = 0.80
    service.tick_serial = 20
    service:on_native_partner_coop_requested(controller)
    assert_true(type(service.pending_native_partner_request) == "table",
        "native-first input retains primary ownership of the cycle")
    service:update_partner_summon_hold_fallback(2.8, false)
    assert_equal(skill_starts, 1,
        "the fallback cannot race a pending native request")
    service.tick_serial = 21
    local native_started =
        service:dispatch_pending_native_partner_request(false)
    assert_true(native_started.ok and native_started.value == true,
        "the native-first cycle dispatches on its stable tick")
    service:update_partner_summon_hold_fallback(2.9, false)
    assert_equal(skill_starts, 2,
        "native-first plus fallback still dispatches exactly once")

    key_down = false
    held_seconds = 0.0
    service:update_partner_summon_hold_fallback(3.0, false)
    ready = false
    key_down = true
    held_seconds = 1.0
    service:update_partner_summon_hold_fallback(4.0, false)
    ready = true
    service:update_partner_summon_hold_fallback(4.1, false)
    assert_equal(skill_starts, 2,
        "a key held before Zoe becomes ready never auto-summons")
    key_down = false
    held_seconds = 0.0
    service:update_partner_summon_hold_fallback(4.2, false)
    key_down = true
    held_seconds = 0.80
    service:update_partner_summon_hold_fallback(5.0, false)
    assert_equal(skill_starts, 3,
        "one fresh release after readiness enables the next summon")

    key_down = false
    held_seconds = 0.0
    service:update_partner_summon_hold_fallback(5.1, false)
    gliding = true
    key_down = true
    held_seconds = 0.80
    service:update_partner_summon_hold_fallback(5.9, false)
    assert_equal(skill_starts, 3,
        "an active Galeclaw or ordinary glide owns the input cycle")

    gliding = false
    root.observation_context.zoe_primary_handle = "foreign_handle"
    key_down = false
    held_seconds = 0.0
    service:update_partner_summon_hold_fallback(6.0, false)
    key_down = true
    held_seconds = 1.0
    service:update_partner_summon_hold_fallback(7.0, false)
    assert_equal(skill_starts, 3,
        "a foreign active Pal context cannot use Zoe's fallback")
end

-- Shipping input does not deliver a short mounted primary interaction to
-- StartTriggerInteract on a human-partner ride. The adapter reads the current
-- Coop and ReloadAndCoop mappings, so keyboard, gamepad and remapped inputs use
-- the same replay and remain hands-off for native cycles and open menus.
do
    local service, root = new_fixture()
    local controller = object("player_controller")
    local player = object("player")
    local zoe = object("zoe")
    local interact_component = object("player_interact_component")
    local player_input = object("player_input")
    local keyboard_key = { KeyName = "F" }
    local gamepad_key = { KeyName = "Gamepad_FaceButton_Left" }
    local active_key_name = "F"
    local key_down = false
    local held_seconds = 0.0
    local mapping_query_calls = 0
    local busy_interacting = false
    local start_calls = {}
    local end_calls = {}
    controller.PlayerInput = player_input
    player_input.GetActionMappingByName = function(_, action_name, mappings)
        mapping_query_calls = mapping_query_calls + 1
        local key = tostring(action_name) == "Coop"
            and keyboard_key or gamepad_key
        mappings[#mappings + 1] = { Key = key }
    end
    controller.IsInputKeyDown = function(_, key)
        return key_down and key.KeyName == active_key_name
    end
    controller.GetInputKeyTimeDown = function(_, key)
        return key.KeyName == active_key_name and held_seconds or 0.0
    end
    interact_component.InteractiveObjects = { object("statue_trigger") }
    interact_component.IsEnableInteract = function()
        return true
    end
    interact_component.IsInteracting = function()
        return busy_interacting
    end
    interact_component.IsOnePushInteracting = function()
        return false
    end
    interact_component.IsToggleInteracting = function()
        return false
    end
    interact_component.StartTriggerInteract = function(_, action_type, toggle, ...)
        -- 1.1 added bSkipAnimation. UE4SS refuses a call that leaves out any
        -- declared parameter, so the replayed press must supply all three.
        if select("#", ...) ~= 1 then
            error("UFunction expected 3 parameters, received "
                .. tostring(2 + select("#", ...)))
        end
        table.insert(start_calls, {
            action_type = action_type,
            toggle = toggle,
            skip_animation = (...),
        })
    end
    interact_component.EndTriggerInteract = function(_, action_type)
        table.insert(end_calls, { action_type = action_type })
    end
    service.active = true
    service.player = player
    service.zoe = zoe
    service.player_controller = controller
    service.player_interact_component = interact_component
    service.state = HelicopterService.STATES.MOUNTED

    -- A short tap with no native delivery is replayed exactly once, on the
    -- release edge, as a complete Interact1 press cycle.
    key_down = true
    held_seconds = 0.2
    service:update_mounted_interact_adapter(0.0)
    service:update_mounted_interact_adapter(0.1)
    key_down = false
    held_seconds = 0.0
    service:update_mounted_interact_adapter(0.2)
    assert_equal(#start_calls, 1,
        "an undelivered mounted tap replays exactly one trigger start")
    assert_equal(start_calls[1].action_type, 1,
        "the replayed trigger is Interact1")
    assert_equal(start_calls[1].toggle, false,
        "the replayed trigger is a one-push, not a toggle")
    assert_equal(start_calls[1].skip_animation, false,
        "the replayed trigger keeps the stock interaction animation")
    assert_equal(#end_calls, 1,
        "the replayed trigger closes its own key cycle")
    assert_equal(root.helicopter.mounted_interact_dispatches, 1,
        "the replayed dispatch is counted once")
    service:update_mounted_interact_adapter(0.3)
    assert_equal(#start_calls, 1,
        "a released key without a cycle cannot dispatch again")

    -- A cycle the native input route already delivered stays untouched.
    active_key_name = "Gamepad_FaceButton_Left"
    key_down = true
    held_seconds = 0.2
    service:update_mounted_interact_adapter(0.4)
    service:on_player_interaction_started(interact_component)
    service:update_mounted_interact_adapter(0.5)
    key_down = false
    held_seconds = 0.0
    service:update_mounted_interact_adapter(0.6)
    assert_equal(#start_calls, 1,
        "a native-delivered cycle is never replayed")
    assert_equal(root.helicopter.mounted_interact_native_cycles, 1,
        "the native-delivered cycle is recorded as evidence")

    -- The 0.65 s dismount hold contract is untouched: a full hold never
    -- replays an interact even though no native delivery was seen.
    service.partner_interaction_latched = false
    key_down = true
    held_seconds = 0.8
    service:update_mounted_interact_adapter(0.7)
    key_down = false
    held_seconds = 0.0
    service:update_mounted_interact_adapter(0.8)
    assert_equal(#start_calls, 1,
        "a dismount-length hold never replays an interact")

    -- An interaction that is already in progress (open statue menu) blocks
    -- a stacked replay even when the mapped input still samples as pressed.
    busy_interacting = true
    key_down = true
    held_seconds = 0.2
    service:update_mounted_interact_adapter(0.9)
    assert_equal(mapping_query_calls, 2,
        "both interact actions are resolved only once in the first second")
    key_down = false
    held_seconds = 0.0
    service:update_mounted_interact_adapter(1.0)
    assert_equal(#start_calls, 1,
        "an in-progress interaction blocks a stacked replay")
    busy_interacting = false

    -- The diagnostic probe reads candidates and enable state without touching
    -- gameplay state.
    local probe = service:mounted_interact_probe(interact_component)
    assert_equal(probe.candidates, 1,
        "the probe counts the overlap candidate list")
    assert_equal(probe.interact_enabled, true,
        "the probe reads the interact enable flag")

    -- A stale cycle from a session that ended mid-press cannot replay after
    -- the next mount confirmation clears it.
    key_down = true
    held_seconds = 0.2
    service:update_mounted_interact_adapter(1.1)
    service.mounted_interact_cycle = nil
    service.mounted_native_interact_seen = false
    key_down = false
    held_seconds = 0.0
    service:update_mounted_interact_adapter(1.2)
    assert_equal(#start_calls, 1,
        "a cleared cycle cannot replay on a later release edge")
    assert_equal(mapping_query_calls, 4,
        "the interact mapping refreshes once, not every mounted tick")
end

-- The mounted interaction mapping is a one-second lease. A partial reflected
-- query failure must retain the complete last verified mapping, while a new
-- PlayerInput identity fails closed and cancels any in-progress press cycle.
do
    local service = new_fixture()
    local controller = object("mapping_controller")
    local first_input = object("mapping_input_first")
    local current_key_name = "F"
    local fail_action = nil
    local empty_mapping = false
    local mapping_query_calls = 0
    local function install_mapping(input)
        input.GetActionMappingByName = function(_, action_name, mappings)
            mapping_query_calls = mapping_query_calls + 1
            if tostring(action_name) == fail_action then
                error("transient mapping query failure")
            end
            if empty_mapping then
                return
            end
            if tostring(action_name) == "Coop" then
                mappings[#mappings + 1] = {
                    Key = { KeyName = current_key_name },
                }
            else
                mappings[#mappings + 1] = {
                    Key = { KeyName = "Gamepad_FaceButton_Left" },
                }
            end
        end
    end
    install_mapping(first_input)
    controller.PlayerInput = first_input
    service.player_controller = controller
    local function keys_at(now)
        return service:mapped_keys("interact", now)
    end

    local initial = keys_at(0.0)
    assert_equal(initial[1], "F",
        "the first refresh resolves the keyboard interaction key")
    assert_equal(mapping_query_calls, 2,
        "the first refresh queries each semantic action exactly once")
    current_key_name = "G"
    local before_refresh = keys_at(0.9)
    assert_equal(before_refresh[1], "F",
        "a remap waits for the bounded one-second refresh")
    assert_equal(mapping_query_calls, 2,
        "cached interaction keys perform no reflected mapping query")

    local remapped = keys_at(1.0)
    assert_equal(remapped[1], "G",
        "a successful refresh adopts the remapped keyboard key")
    assert_equal(mapping_query_calls, 4,
        "the one-second refresh queries both semantic actions once")

    service.mounted_interact_cycle = {
        pressed_at = 1.1,
        native_seen = false,
        held_seconds = 0.8,
    }
    fail_action = "ReloadAndCoop"
    local retained = keys_at(2.0)
    assert_equal(retained[1], "G",
        "a partial query failure retains the complete verified mapping")
    assert_true(service.mounted_interact_cycle ~= nil,
        "a same-PlayerInput transient failure preserves the hold cycle")

    local replacement_input = object("mapping_input_replacement")
    install_mapping(replacement_input)
    controller.PlayerInput = replacement_input
    fail_action = "Coop"
    local failed_replacement = keys_at(3.0)
    assert_equal(#failed_replacement, 0,
        "a replacement PlayerInput cannot inherit stale interaction keys")
    assert_equal(service.mounted_interact_cycle, nil,
        "a replacement PlayerInput cancels the old in-progress cycle")

    fail_action = nil
    current_key_name = "H"
    local recovered = keys_at(4.0)
    assert_equal(recovered[1], "H",
        "the replacement PlayerInput recovers on its next full refresh")

    empty_mapping = true
    local intentionally_empty = keys_at(5.0)
    assert_equal(#intentionally_empty, 0,
        "a successful empty mapping replaces the prior verified keys")
end

-- The high-frequency mounted interaction sampler avoids the reflected hold
-- duration call on a successfully observed idle key. A pressed key still
-- reads its duration, and a failed down-state read retains the duration probe
-- as the conservative fallback.
do
    local service = new_fixture()
    local controller = object("interact_input_fast_path_controller")
    local interact_key = { KeyName = "F" }
    local input_mode = "up"
    local held_calls = 0
    local mapping_refresh_calls = 0
    local key_available = true
    controller.IsInputKeyDown = function()
        if input_mode == "failed" then
            error("simulated IsInputKeyDown failure")
        end
        return input_mode == "down"
    end
    controller.GetInputKeyTimeDown = function()
        held_calls = held_calls + 1
        return input_mode == "down" and 0.25 or 0.75
    end
    service.player_controller = controller
    controller.PlayerInput = object("interact_input_fast_path_input")
    service.key_mappings.interact = {
        address = controller.PlayerInput.address, keys = { "F" }, refresh_at = 1.0, text = "F",
    }
    service.key = function()
        return key_available and interact_key or nil
    end
    service.read_mapped_keys = function()
        mapping_refresh_calls = mapping_refresh_calls + 1
        return { "F" }
    end

    local idle_down, idle_held = service:primary_interact_input_state(0.0)
    assert_equal(idle_down, false,
        "a successfully observed idle interact key remains released")
    assert_equal(idle_held, 0.0,
        "the idle fast path reports no synthetic hold duration")
    assert_equal(held_calls, 0,
        "a successful false down-state skips GetInputKeyTimeDown")

    input_mode = "down"
    local pressed, pressed_held = service:primary_interact_input_state(0.1)
    assert_equal(pressed, true,
        "a pressed interact key remains observable")
    assert_equal(pressed_held, 0.25,
        "a pressed key reads its engine-reported hold duration")
    assert_equal(held_calls, 1,
        "a pressed key performs exactly one hold-duration read")

    input_mode = "failed"
    local failed_down, fallback_held =
        service:primary_interact_input_state(0.2)
    assert_equal(failed_down, false,
        "a failed down-state read does not invent a press")
    assert_equal(fallback_held, 0.75,
        "a failed down-state read retains the hold-duration fallback")
    assert_equal(held_calls, 2,
        "the fallback performs exactly one additional hold-duration read")
    assert_equal(mapping_refresh_calls, 0,
        "sub-second input polls bypass the mapping refresh function")

    input_mode = "up"
    service:primary_interact_input_state(1.0)
    assert_equal(mapping_refresh_calls, 1,
        "the exact one-second boundary still refreshes the mapping")

    key_available = false
    input_mode = "down"
    local missing_key = service:primary_interact_input_state(1.1)
    assert_equal(missing_key, false,
        "a transient key construction failure stays fail-closed")
    key_available = true
    local recovered_key = service:primary_interact_input_state(1.2)
    assert_equal(recovered_key, true,
        "the next input poll retries and recovers the same mapped key")
    assert_equal(mapping_refresh_calls, 1,
        "key reconstruction recovery does not force a mapping query")
end

-- Twice a second during a ride: the weapons of both stay blocked and the gun stays in place and
-- aimed. What is missing is reported once, tried again, and never ends the ride.
do
    local service = new_fixture()
    local blocked, gun = { player = true, zoe = true }, { true, "machinegun_component_created" }
    local reports, aims, getoffs, now = {}, 0, 0, 1.0
    service.logger.emit = function(_, level, event) reports[#reports + 1] = level .. " " .. event end
    service.state = HelicopterService.STATES.MOUNTED
    service.mounted_session = { phase = HelicopterService.STATES.MOUNTED }
    service.mounted_machinegun_component = object("ride_check_gun")
    service.try_begin_mounted_sp_session = function() return false end
    service.block_weapon = function(_, who) return blocked[who] end
    service.ensure_mounted_machinegun_component = function() return gun[1], gun[2] end
    service.update_mounted_machinegun_aim = function() aims = aims + 1 return true end
    service.restore_passengers = function() getoffs = getoffs + 1 return true end
    local function check(expected, message)
        now = now + 0.5
        assert_equal(service:try_prepare_mounted_combat_context(now), expected, message)
        assert_equal(service.mounted_session.combat_context_ready, expected, message)
        assert_equal(service.next_mounted_combat_context_refresh_at, now + 0.5,
            "the next check is half a second later")
    end
    local READY, MISSING = "INFO helicopter_mounted_combat_ready",
        "WARN helicopter_mounted_combat_unavailable"

    check(true, "everything is there at the first check")
    gun[2] = "machinegun_component_reused"
    check(true, "and stays there")
    assert_equal(aims, 1, "a gun that is already aimed is not aimed again")
    gun[2] = "machinegun_component_created"
    check(true, "the gun was made again")
    assert_equal(aims, 2, "a new gun is aimed")
    assert_equal(table.concat(reports, ","), READY .. "," .. READY, "both are reported")
    gun[2] = "machinegun_component_reused"
    for _, missing in ipairs({ "player", "zoe", "gun" }) do
        reports = {}
        if missing == "gun" then gun[1] = false else blocked[missing] = false end
        for _ = 1, 9 do check(false, missing .. " is missing") end
        assert_equal(table.concat(reports, ","), MISSING, "reported once, after two seconds")
        gun[1], blocked[missing] = true, true
        check(true, missing .. " is back")
        assert_equal(table.concat(reports, ","), MISSING .. "," .. READY, "and so is its return")
    end
    assert_equal(getoffs, 0, "the ride goes on all the time")

    -- The call that blocks a weapon can end the ride. Then no gun is made for it any more.
    service.block_weapon = function(self) self.mounted_session = nil return false end
    service.ensure_mounted_machinegun_component = function() error("a gun without a ride") end
    assert_equal(service:try_prepare_mounted_combat_context(now), false, "the ride is over")
end

-- While no fire key is down the tick reads only the keys, and their names once a second.
do
    local service = new_fixture()
    local controller = object("machinegun_input_controller")
    controller.PlayerInput = object("machinegun_player_input")
    local gun, aim_mesh = object("idle_input_component"), object("idle_input_aim")
    local mapping_reads, key_reads, gun_checks, controller_checks = 0, 0, 0, 0
    local pressed = nil
    controller.PlayerInput.GetActionMappingByName = function(_, _, mappings)
        mapping_reads = mapping_reads + 1
        mappings[1] = { Key = { KeyName = "LeftMouseButton" } }
        mappings[2] = { Key = { KeyName = "Gamepad_RightTrigger" } }
    end
    controller.IsInputKeyDown = function(_, key)
        key_reads = key_reads + 1
        return key.KeyName == pressed
    end
    service.player_controller = controller
    service.mounted_session = { combat_context_ready = true }
    service.mounted_machinegun_component = gun
    service.mounted_machinegun_aim_mesh = aim_mesh
    local is_valid = service.is_valid
    service.is_valid = function(self, value)
        if value == gun or value == aim_mesh then gun_checks = gun_checks + 1 end
        if value == controller then controller_checks = controller_checks + 1 end
        return is_valid(self, value)
    end
    for _, step in ipairs({ { 0.0, 1 }, { 0.9, 1 }, { 1.0, 2 } }) do
        assert_equal(service:update_mounted_machinegun_input(step[1]), false,
            "nothing is fired while no key is down")
        assert_equal(mapping_reads, step[2], "the key names are read once a second")
    end
    assert_equal(gun_checks, 0, "the gun is not even looked at")

    pressed = "Gamepad_RightTrigger"
    key_reads, controller_checks = 0, 0
    assert_true(service:mounted_machinegun_fire_input_down(1.1), "any of the keys fires")
    assert_equal(key_reads, 2, "the keys are read until one is down")
    assert_equal(controller_checks, 1, "the controller is checked once")
end

-- Real-game baselines (2026-08-20, four mounts) showed IsEnableInteract false
-- with zero candidates while on-foot interaction works, so ride entry leaves
-- interact disable flags behind. The clear routine may release exactly the
-- names observed at mount confirmation, re-release only those same names
-- later, and must leave every other flag (for example a genuine aim flag
-- raised mid-session) untouched.
do
    local service = (new_fixture())
    local interact_component = object("player_interact_component")
    local flag_calls = {}
    local default_calls = 0
    interact_component.InteractDisableFlags = {
        Flags = { ZSFRideEntry = true, AlreadyReleased = false },
    }
    interact_component.IsEnableInteract = function()
        for _, flagged in pairs(interact_component.InteractDisableFlags.Flags) do
            if flagged == true then
                return false
            end
        end
        return true
    end
    interact_component.SetEnableInteractByFlagName = function(_, name, enable)
        interact_component.InteractDisableFlags.Flags[tostring(name)] =
            not enable
        table.insert(flag_calls, { name = tostring(name), enable = enable })
    end
    interact_component.SetEnableInteract = function()
        default_calls = default_calls + 1
    end
    service.active = true
    service.player_interact_component = interact_component
    service.state = HelicopterService.STATES.MOUNTED

    assert_equal(
        service:clear_mounted_interact_disable_flags("boarding_confirmed"),
        true,
        "the entry clear releases the observed blocker and re-enables interact")
    assert_equal(#flag_calls, 1,
        "only the flag that was actually raised is released")
    assert_equal(flag_calls[1].name, "ZSFRideEntry",
        "the raised entry flag is released by its exact name")
    assert_equal(flag_calls[1].enable, true,
        "the release enables interact for that flag")
    assert_equal(default_calls, 0,
        "the nameless default slot is untouched when a named blocker exists")

    assert_equal(
        service:clear_mounted_interact_disable_flags("mounted_watchdog"),
        false,
        "an enabled component is a no-op for the watchdog")
    assert_equal(#flag_calls, 1,
        "an enabled component receives no further flag writes")

    -- The same entry name re-raised mid-session is re-released.
    interact_component.InteractDisableFlags.Flags.ZSFRideEntry = true
    assert_equal(
        service:clear_mounted_interact_disable_flags("mounted_tap"),
        true,
        "a re-raised entry flag is released again")
    assert_equal(#flag_calls, 2,
        "the re-release writes the same entry name once more")
    assert_equal(flag_calls[2].name, "ZSFRideEntry",
        "the re-release targets only the recorded entry name")

    -- A new name raised mid-session (for example a genuine aim disable) is
    -- respected: it is not in the entry set, so it is never cleared.
    interact_component.InteractDisableFlags.Flags.MidSessionAim = true
    assert_equal(
        service:clear_mounted_interact_disable_flags("mounted_watchdog"),
        false,
        "a mid-session flag outside the entry set is honored")
    assert_equal(#flag_calls, 2,
        "no flag write targets the mid-session name")
    interact_component.InteractDisableFlags.Flags.MidSessionAim = nil

    -- A disabled component with no named blocker falls back to the default
    -- slot exactly once per session, at entry.
    local service2 = (new_fixture())
    local empty_component = object("empty_interact_component")
    local empty_enabled = false
    empty_component.InteractDisableFlags = { Flags = {} }
    empty_component.IsEnableInteract = function()
        return empty_enabled
    end
    empty_component.SetEnableInteract = function()
        empty_enabled = true
    end
    service2.active = true
    service2.player_interact_component = empty_component
    service2.state = HelicopterService.STATES.MOUNTED
    assert_equal(
        service2:clear_mounted_interact_disable_flags("boarding_confirmed"),
        true,
        "a nameless disable falls back to the default slot at entry")
end

-- The map arrow has two stock writers: UpdateMapInfo and the ~2 Hz
-- SetPlayerStateMapInfo that consumes GetPlayerInfoForMap. Both must carry
-- the same pre-hook, and a partial registration must finish on retry without
-- treating its own earlier success as a failure.
do
    local service, _, _, _, hooks = (function()
        local s, r, a, u = new_fixture()
        return s, r, a, u, s.hooks
    end)()
    local registered = service:ensure_map_icon_hook()
    assert_true(registered.ok, "the UpdateMapInfo hook registers")
    assert_true(
        hooks.entries.zsf_helicopter_map_icon_heading ~= nil,
        "the low-frequency UpdateMapInfo writer is hooked")
    assert_true(
        hooks.entries.zsf_helicopter_map_icon_state_heading ~= nil,
        "the high-frequency SetPlayerStateMapInfo writer is hooked")
    assert_true(
        hooks.entries.zsf_helicopter_map_icon_state_heading.path:find(
            "SetPlayerStateMapInfo", 1, true) ~= nil,
        "the state hook targets the second arrow writer")
    assert_true(
        type(hooks.entries.zsf_helicopter_map_icon_state_heading.before)
            == "function",
        "the state hook is a pre hook (BP post callbacks never fire)")
    assert_equal(service.map_icon_hook_installed, true,
        "both arrow writers must be hooked before install is recorded")

    -- Retry after a partial failure: the surviving registration reports
    -- duplicate_registration and must count as installed.
    service.map_icon_hook_installed = false
    service:ensure_map_icon_hook()
    assert_equal(service.map_icon_hook_installed, true,
        "duplicate registrations on retry still count as installed")
end

-- Vanilla flying mounts turn toward the camera even while hovering, so the
-- vanilla arrow always follows the camera. The helicopter visual chases the
-- camera only above 25 uu/s and freezes while hovering, which produced the
-- "sometimes right, sometimes wrong" 2026-08-20 verdict. The written map
-- heading therefore prefers ControlRotation and falls back to the visual and
-- then the proxy actor.
do
    local service = (new_fixture())
    local controller = object("player_controller")
    local visual = object("helicopter_visual")
    local proxy = object("controller_actor")
    controller.GetControlRotation = function()
        return { Yaw = 90.0, Pitch = 0.0, Roll = 0.0 }
    end
    visual.K2_GetComponentRotation = function()
        return { Yaw = 50.0, Pitch = 0.0, Roll = 0.0 }
    end
    proxy.K2_GetActorRotation = function()
        return { Yaw = 10.0, Pitch = 0.0, Roll = 0.0 }
    end
    service.player_controller = controller
    service.helicopter_visual = visual
    service.controller_actor = proxy

    local probe = {}
    assert_equal(service:mounted_map_heading(probe), 90.0,
        "the camera control yaw owns the mounted map heading")
    assert_equal(probe.source, "control_rotation",
        "the probe names the control rotation source")
    assert_equal(probe.visual_component_yaw, 50,
        "the probe still records the visual candidate for diagnosis")

    service.player_controller = nil
    assert_equal(service:mounted_map_heading({}), 50.0,
        "a missing controller falls back to the visual component yaw")

    service.helicopter_visual = nil
    assert_equal(service:mounted_map_heading({}), 10.0,
        "the proxy actor yaw is the last fallback even without a probe")
end

-- The ordinary 10 Hz heading sync needs only the first authoritative source.
-- Diagnostic probes still collect every candidate for regression evidence.
do
    local service = (new_fixture())
    local player = object("heading_shortcut_player")
    local controller = object("heading_shortcut_controller")
    local visual = object("heading_shortcut_visual")
    local control_reads = 0
    local visual_reads = 0
    player.velocity = { X = 0.0, Y = 100.0, Z = 0.0 }
    player.GetVelocity = function(self)
        return self.velocity
    end
    controller.GetControlRotation = function()
        control_reads = control_reads + 1
        return { Yaw = 45.0, Pitch = 0.0, Roll = 0.0 }
    end
    visual.K2_GetComponentRotation = function()
        visual_reads = visual_reads + 1
        return { Yaw = 20.0, Pitch = 0.0, Roll = 0.0 }
    end
    service.player = player
    service.player_controller = controller
    service.helicopter_visual = visual

    assert_equal(service:mounted_map_heading(nil), 90.0,
        "moving ordinary sync returns the velocity heading")
    assert_equal(control_reads, 0,
        "moving ordinary sync skips the unused control rotation")
    assert_equal(visual_reads, 0,
        "moving ordinary sync skips the unused visual rotation")

    local probe = {}
    assert_equal(service:mounted_map_heading(probe), 90.0,
        "a diagnostic probe keeps velocity as the authoritative heading")
    assert_equal(control_reads, 1,
        "a diagnostic probe still reads the control candidate")
    assert_equal(visual_reads, 1,
        "a diagnostic probe still reads the visual candidate")
    assert_equal(probe.control_yaw, 45,
        "the diagnostic probe publishes the control candidate")
    assert_equal(probe.visual_component_yaw, 20,
        "the diagnostic probe publishes the visual candidate")

    player.velocity = { X = 0.0, Y = 0.0, Z = 0.0 }
    assert_equal(service:mounted_map_heading(nil), 45.0,
        "stationary ordinary sync falls through to control rotation")
    assert_equal(control_reads, 2,
        "stationary ordinary sync reads control rotation once")
    assert_equal(visual_reads, 1,
        "stationary ordinary sync skips the lower-priority visual fallback")
end

-- tick() already sampled the service clock. Heading synchronization reuses
-- that exact value rather than making a second reflected GetTimeSeconds call.
do
    local service = (new_fixture())
    local player = object("heading_now_player")
    local clock_reads = 0
    player.K2_GetActorRotation = function()
        return { Yaw = 15.0, Pitch = 1.0, Roll = 2.0 }
    end
    service.active = true
    service.state = HelicopterService.STATES.MOUNTED
    service.player = player
    service.mounted_map_heading = function()
        return 15.0
    end
    service.clock_now = function()
        clock_reads = clock_reads + 1
        return 99.0
    end
    service:sync_mounted_pawn_heading(7.0)
    assert_equal(clock_reads, 0,
        "heading sync reuses the tick timestamp")
    assert_equal(service.pawn_heading_sync.next_probe_at, 8.0,
        "the probe lease is derived from the supplied tick timestamp")
    service.logger.is_enabled = function()
        return false
    end
    service:sync_mounted_pawn_heading(nil)
    assert_equal(clock_reads, 0,
        "OFF logging skips the heading-probe clock entirely")
    service.logger.is_enabled = function(_, level)
        return level == "INFO"
    end
    service:sync_mounted_pawn_heading(nil)
    assert_equal(clock_reads, 1,
        "an INFO probe without a supplied tick timestamp reads the clock once")
end

-- Icon identity is the MapInfo PlayerName, not the Is Local flag: the local
-- icon receives updates while Is Local is still false (creation order), and
-- the old flag-based skip let exactly those calls draw the uncorrected stock
-- rotation - the "corrects only once in a while" 2026-08-20 verdict. A call
-- with Is Local already false needs only the parameter edit; a call with it
-- true still gets the transient flip and scheduled restore.
do
    local service, root, actions = new_fixture()
    root.actions = actions
    local controller = object("player_controller")
    controller.GetControlRotation = function()
        return { Yaw = 90.0, Pitch = 0.0, Roll = 0.0 }
    end
    service.active = true
    service.state = HelicopterService.STATES.MOUNTED
    service.player_controller = controller
    service.mounted_player_name = "LocalPilot"

    local function icon(is_local)
        return {
            valid = true,
            GetAddress = function() return "icon" end,
            IsValid = function() return true end,
            ["Is Local"] = is_local,
        }
    end
    local function info(name)
        return {
            PlayerName = name,
            Transform = {
                Rotation = { X = 0.0, Y = 0.0, Z = 0.0, W = 1.0 },
            },
        }
    end

    -- Local-off call: the parameter is corrected without any flip.
    local off_icon = icon(false)
    local off_info = info("LocalPilot")
    service:on_map_icon_update_begin(off_icon, off_info)
    assert_true(math.abs(off_info.Transform.Rotation.Z
            - math.sin(math.rad(90.0) * 0.5)) < 0.001,
        "a local-off call still receives the corrected rotation")
    assert_equal(off_icon["Is Local"], false,
        "a local-off call needs no flip")
    assert_equal(actions.entries.zsf_map_icon_local_restore, nil,
        "a local-off call schedules no restore")

    -- Local-on call: parameter corrected, transient flip plus restore.
    local on_icon = icon(true)
    local on_info = info("LocalPilot")
    service:on_map_icon_update_begin(on_icon, on_info)
    assert_true(math.abs(on_info.Transform.Rotation.Z
            - math.sin(math.rad(90.0) * 0.5)) < 0.001,
        "a local-on call receives the corrected rotation")
    assert_equal(on_icon["Is Local"], false,
        "a local-on call is flipped for the body")
    assert_true(actions.entries.zsf_map_icon_local_restore ~= nil,
        "a local-on call schedules the 0ms restore")
    actions.entries.zsf_map_icon_local_restore.callback()
    assert_equal(on_icon["Is Local"], true,
        "the scheduled restore returns the flag to true")

    -- A genuinely remote icon (different player name) stays untouched.
    local remote_icon = icon(false)
    local remote_info = info("SomeoneElse")
    service:on_map_icon_update_begin(remote_icon, remote_info)
    assert_equal(remote_info.Transform.Rotation.Z, 0.0,
        "another player's icon rotation is never edited")

    -- An unreadable local name treats every icon as local (solo play).
    service.mounted_player_name = nil
    local unknown_icon = icon(false)
    local unknown_info = info("SomeoneElse")
    service:on_map_icon_update_begin(unknown_icon, unknown_info)
    assert_true(math.abs(unknown_info.Transform.Rotation.Z
            - math.sin(math.rad(90.0) * 0.5)) < 0.001,
        "an unknown local name falls back to treating icons as local")

    assert_true(
        service:map_icon_probe_counts_text():find(
            "param_only_local_off", 1, true) ~= nil,
        "the outcome counters record the local-off correction path")
end

-- The tap-time census separates a physical no-overlap (altitude or trigger
-- radius) from a logical registration failure, and the rider resolution
-- probe verifies whether the stock world maps Zoe back to the player rider.
do
    local service = (new_fixture())
    local player = object("player")
    local zoe = object("zoe")
    local capsule = object("player_capsule")
    local statue_trigger = object("statue_trigger")
    local statue_class = object("statue_trigger_class")
    statue_class.GetFullName = function()
        return "PalInteractiveObjectSphereComponent /Game/Test.Statue"
    end
    statue_trigger.GetClass = function()
        return statue_class
    end
    local ground = object("ground_mesh")
    local ground_class = object("ground_class")
    ground_class.GetFullName = function()
        return "StaticMeshComponent /Game/Test.Ground"
    end
    ground.GetClass = function()
        return ground_class
    end
    capsule.GetOverlappingComponents = function()
        return { statue_trigger, ground }
    end
    service.player = player
    service.zoe = zoe
    service.get_component = function(_, actor)
        return actor == player and capsule or nil
    end

    local census = service:capsule_overlap_census(player)
    assert_equal(census.total, 2,
        "the census counts every overlapping primitive")
    assert_equal(census.interactive, 1,
        "the census recognizes the interactive trigger by class name")
    assert_true(
        census.first_interactive:find("PalInteractiveObjectSphere", 1, true)
            ~= nil,
        "the census names the first interactive overlap")

    local utility = object("pal_utility")
    local resolved = player
    utility.FindRiderByRidingActor = function()
        return resolved
    end
    service.pal_utility_default = function()
        return utility
    end
    assert_equal(service:rider_resolution_probe(), "player",
        "a stock reverse lookup that finds the rider reports player")
    resolved = nil
    assert_equal(service:rider_resolution_probe(), "nil",
        "a stock reverse lookup that finds nobody reports nil")
    resolved = object("someone_else")
    assert_equal(service:rider_resolution_probe(), "other",
        "a stock reverse lookup that finds another character reports other")
end

-- The 1 Hz mounted census and tap-time diagnostic snapshot are absent from the
-- shipping OFF profile. INFO logging or explicit runtime metrics can opt back
-- into the same evidence without changing interaction dispatch behavior.
do
    local service, root = new_fixture()
    local census_calls = 0
    local info_enabled = false
    service.logger = {
        is_enabled = function(_, level)
            return info_enabled and level == "INFO"
        end,
        emit = function() end,
        result = function() end,
    }
    service.emit_mounted_interact_census = function()
        census_calls = census_calls + 1
    end
    root.performance_metrics_enabled = false
    service.next_mounted_interact_census_at = 0.0

    assert_equal(service:maybe_emit_mounted_interact_census(10.0), false,
        "OFF production skips the due mounted interaction census")
    assert_equal(census_calls, 0,
        "OFF production never enters the expensive census function")
    assert_equal(service.next_mounted_interact_census_at, 11.0,
        "OFF production checks the diagnostic gate only once per second")

    info_enabled = true
    assert_equal(service:maybe_emit_mounted_interact_census(11.0), true,
        "INFO diagnostics retain the mounted interaction census")
    assert_equal(census_calls, 1,
        "INFO diagnostics execute one due census")
    assert_equal(service.next_mounted_interact_census_at, 12.0,
        "an enabled census retains its one-second cadence")
    assert_equal(service:maybe_emit_mounted_interact_census(11.5), false,
        "the enabled census remains rate limited")

    info_enabled = false
    root.performance_metrics_enabled = true
    assert_equal(service:maybe_emit_mounted_interact_census(12.0), true,
        "explicit runtime metrics retain census instrumentation with logs off")
    assert_equal(census_calls, 2,
        "runtime metrics execute the next due census exactly once")

    root.performance_diagnostics_enabled = false
    assert_equal(service:maybe_emit_mounted_interact_census(13.0), false,
        "shipping-parity timing suppresses the diagnostic census")
    assert_equal(census_calls, 2,
        "shipping-parity timing never enters the expensive census body")
end

do
    local service, root = new_fixture()
    local component = object("production_interact_component")
    local starts = 0
    local ends = 0
    local diagnostic_probes = 0
    local overlap_censuses = 0
    local rider_probes = 0
    local info_events = 0
    component.StartTriggerInteract = function()
        starts = starts + 1
    end
    component.EndTriggerInteract = function()
        ends = ends + 1
    end
    service.player_interact_component = component
    service.mounted_interact_probe = function()
        diagnostic_probes = diagnostic_probes + 1
        return {
            candidates = 1,
            disable_flags = "none",
            interact_enabled = true,
        }
    end
    service.capsule_overlap_census = function()
        overlap_censuses = overlap_censuses + 1
        return { total = 0, interactive = 0, first_interactive = "none" }
    end
    service.rider_resolution_probe = function()
        rider_probes = rider_probes + 1
        return "player"
    end
    service.logger = {
        is_enabled = function() return false end,
        emit = function() info_events = info_events + 1 end,
        result = function() end,
    }
    root.performance_metrics_enabled = false

    assert_true(service:dispatch_mounted_interact({ held_seconds = 0.2 }),
        "OFF production still dispatches the mounted interaction")
    assert_equal(starts, 1,
        "the functional interaction start is preserved")
    assert_equal(ends, 1,
        "the functional interaction end is preserved")
    assert_equal(diagnostic_probes, 0,
        "OFF production skips the post-dispatch component probe")
    assert_equal(overlap_censuses, 0,
        "OFF production skips both post-dispatch overlap enumerations")
    assert_equal(rider_probes, 0,
        "OFF production skips the post-dispatch rider lookup")
    assert_equal(info_events, 0,
        "OFF production assembles no dispatched INFO event")
end

-- A second native partner-skill request can arrive while post-GetOff proxy or
-- visibility cleanup is still pending. Preserve one intent; a pending-kill
-- proxy left in UE's object array cannot delay the pure destroy fence or be
-- touched by the replacement spawn.
do
    local service, root, actions, ue = new_fixture()
    local zoe = object("resummon_zoe")
    local controller = object("resummon_controller")
    local component = object("resummon_partner_component")
    local summon_count = 0
    local active_flag_calls = 0
    local now = 40.0

    zoe.GetActiveActorFlag = function()
        active_flag_calls = active_flag_calls + 1
        error("cached Zoe activity must not be queried")
    end
    ue.api.FindAllOf = function()
        error("resummon must not inspect the retired proxy object array")
    end
    service.clock_now = function() return now end
    service.active = true
    service.zoe = zoe
    service.player_controller = controller
    service.partner_component = component
    service.partner_component_verified = true
    service.state = HelicopterService.STATES.ABSENT
    service.player = object("resummon_walking_player")
    service.player.BP_GliderComponent = object("resummon_glider")
    service.player.BP_GliderComponent.IsGliding = function() return false end
    service.visual_restore_blocked = false
    service.player_visual_restore_snapshot = { actor = object("resummon_player") }
    service.zoe_visual_restore_snapshot = { actor = zoe }
    assert_true(service:begin_proxy_cleanup(
        proxy_object(service, "resummon_retired_proxy"),
        "ride_over"
    ), "the old helicopter is destroyed")
    root.zoe.deployment_active = false
    root.zoe.actor_address = zoe.address
    root.observation_context = {
        actor_generation = root.actor_generation,
        zoe_actor = zoe,
    }
    assert_true(service:grant_post_dismount_reboard_lease({
        phase = HelicopterService.STATES.MOUNTED,
        runtime_generation = root.runtime_generation,
        actor_generation = root.actor_generation,
        deployment_serial = root.deployment_serial,
        zoe_address = zoe.address,
    }), "a confirmed dismount grants one pure identity lease")
    actions.entries.zsf_helicopter_player_visual_restore = { callback = function() end }
    actions.entries.zsf_helicopter_zoe_visual_restore = { callback = function() end }
    service.on_skill_start = function(self)
        summon_count = summon_count + 1
        self.state = HelicopterService.STATES.APPROACHING
        return Result.ok(true, "resummoned", "test")
    end

    service.tick_serial = 4
    service:on_native_partner_coop_requested(controller)
    service.tick_serial = 5
    service:dispatch_pending_native_partner_request()
    assert_true(type(service.resummon_request) == "table",
        "the second native request is retained during the cleanup")
    assert_equal(summon_count, 0,
        "a retained request never overlaps the ended session")

    service.state = HelicopterService.STATES.ABSENT
    local same_tick = service:try_dispatch_resummon()
    assert_true(same_tick.ok and same_tick.value == false,
        "return completion cannot dispatch a new proxy in the same tick")
    assert_equal(summon_count, 0,
        "the same-tick guard keeps the old destroy boundary isolated")
    assert_true(service.player_visual_restore_snapshot ~= nil,
        "queued resummon preserves the pending player visibility lease")
    assert_true(service.zoe_visual_restore_snapshot ~= nil,
        "queued resummon preserves the pending Zoe visibility lease")
    assert_true(actions.entries.zsf_helicopter_player_visual_restore ~= nil,
        "queued resummon does not cancel the player callback")
    assert_true(actions.entries.zsf_helicopter_zoe_visual_restore ~= nil,
        "queued resummon does not cancel the Zoe callback")

    service.tick_serial = service.tick_serial + 1
    now = now + 0.11
    service:update_proxy_cleanup()
    assert_equal(service.proxy_cleanup_pending, false,
        "the old helicopter needs no waiting beyond the next tick")
    local cleanup_wait = service:try_dispatch_resummon()
    assert_true(cleanup_wait.ok and cleanup_wait.value == false,
        "completed proxy cleanup still waits for visibility callbacks")
    assert_equal(summon_count, 0,
        "pending proxy cleanup cannot overlap a new spawn")

    -- Simulate the two independent bounded callbacks completing naturally.
    service.player_visual_restore_snapshot = nil
    service.zoe_visual_restore_snapshot = nil
    actions.entries.zsf_helicopter_player_visual_restore = nil
    actions.entries.zsf_helicopter_zoe_visual_restore = nil
    service.tick_serial = service.tick_serial + 1
    local dispatched = service:try_dispatch_resummon()
    assert_true(dispatched.ok and dispatched.value == true,
        "the retained request dispatches after cleanup reaches ABSENT")
    assert_equal(summon_count, 1,
        "the retained second summon dispatches exactly once")
    assert_equal(service.resummon_request, nil,
        "the request is consumed before starting the next session")
    assert_equal(root.zoe.deployment_active, false,
        "the helicopter does not overwrite the observer-owned deployment cache")
    assert_equal(active_flag_calls, 0,
        "resummon never invokes GetActiveActorFlag on cached Zoe")
end

-- GrassBoss has no required item. Override only the exact live Zoe partner
-- component queried by the stock HUD so it is not rendered as locked.
do
    local service, root = new_fixture()
    local component = object("partner_component")
    local foreign = object("foreign_partner_component")
    local restriction_value = true
    service.active = true
    service.partner_component = component
    service:on_partner_restriction_query(component, {
        set = function(_, value) restriction_value = value end,
    })
    assert_equal(restriction_value, false,
        "Zoe helicopter is never rendered as locked")

    local foreign_value = true
    service:on_partner_restriction_query(foreign, {
        set = function(_, value) foreign_value = value end,
    })
    assert_equal(foreign_value, true,
        "other partner components keep stock item restrictions")
end

-- The stock AI reaction Blueprint is intercepted before it chooses a
-- BlowAway/DodgeStep/LargeDown action. Only mounted Zoe's by-value reaction
-- struct is neutralized; no current combat action is terminated.
do
    local service, root = new_fixture()
    local zoe = object("mounted_reaction_zoe")
    local foreign = object("foreign_reaction_pal")
    local reaction_component = object("mounted_ai_damage_reaction")
    reaction_component.GetSelfPawn = function() return zoe end
    service.active = true
    service.state = HelicopterService.STATES.MOUNTED
    service.zoe = zoe

    local reaction_info = {
        IsBlow = true,
        IsLargeDown = true,
        IsLeanBackAnime = true,
        IsStan = true,
        BlowVelocity = { X = 100.0, Y = -20.0, Z = 300.0 },
    }
    local writes = 0
    local parameter = {
        get = function() return reaction_info end,
        set = function(_, value)
            writes = writes + 1
            reaction_info = value
        end,
    }
    service:on_mounted_damage_reaction(reaction_component, parameter)
    assert_equal(reaction_info.IsBlow, false,
        "mounted BlowAway input is suppressed before AI action selection")
    assert_equal(reaction_info.IsLargeDown, false,
        "mounted large-down input is suppressed")
    assert_equal(reaction_info.IsLeanBackAnime, false,
        "mounted lean-back input is suppressed")
    assert_equal(reaction_info.IsStan, false,
        "mounted stun input is suppressed")
    assert_equal(reaction_info.BlowVelocity.X, 0.0,
        "mounted blow velocity X is cleared")
    assert_equal(reaction_info.BlowVelocity.Y, 0.0,
        "mounted blow velocity Y is cleared")
    assert_equal(reaction_info.BlowVelocity.Z, 0.0,
        "mounted blow velocity Z is cleared")
    assert_equal(writes, 1,
        "the by-value hook parameter is written back once")
    assert_equal(root.helicopter.mounted_damage_reaction_hook_events, 1,
        "the exact mounted reaction event is counted")
    assert_equal(root.helicopter.mounted_damage_reaction_hook_suppressions, 1,
        "the exact mounted reaction suppression is counted")
    assert_equal(root.helicopter.mounted_damage_reaction_hook_failures, 0,
        "a verified reaction write records no failure")

    local foreign_info = {
        IsBlow = true,
        IsLargeDown = false,
        IsLeanBackAnime = false,
        IsStan = false,
        BlowVelocity = { X = 1.0, Y = 2.0, Z = 3.0 },
    }
    reaction_component.GetSelfPawn = function() return foreign end
    service:on_mounted_damage_reaction(reaction_component, foreign_info)
    assert_equal(foreign_info.IsBlow, true,
        "other Pals keep their stock damage reaction")
    assert_equal(root.helicopter.mounted_damage_reaction_hook_events, 1,
        "foreign reactions are not counted as mounted Zoe events")
end

-- The reaction hook is optional for service startup but resolves the exact
-- stock Blueprint boundary whenever that class is available.
do
    local service, root, _, _, hooks = new_fixture()
    assert_true(service:install_hooks().ok,
        "ordinary helicopter hooks install without the reaction boundary")
    assert_equal(hooks.entries.zsf_helicopter_partner_coop_request, nil,
        "the child controller hook waits until its Blueprint is loaded")
    service.active = true
    service.player_controller = object("partner_hook_controller")
    assert_true(service:ensure_partner_coop_request_hook().ok,
        "the exact child controller request hook installs after discovery")
    local partner_request =
        hooks.entries.zsf_helicopter_partner_coop_request
    assert_true(type(partner_request) == "table",
        "the stock partner controller request boundary is hooked")
    assert_equal(partner_request.path,
        "/Game/Pal/Blueprint/Controller/BP_PalPlayerController."
            .. "BP_PalPlayerController_C:OnStartCoopRequest",
        "the request hook targets the child Blueprint event")
    assert_true(type(partner_request.before) == "function",
        "the Blueprint request is captured in the reliable pre-hook")
    -- 피격마다 발화하는 탑승 전용 훅은 상류 UE4SS 훅 디스패처 경합
    -- (UE4SS-RE#1372)을 피해 헬기 세션 동안에만 산다. 부트스트랩
    -- 시점에는 설치되지 않아야 한다.
    assert_equal(hooks.entries.zsf_helicopter_ai_damage_reaction, nil,
        "the mounted reaction hook must not exist outside a session")
    assert_equal(service.mounted_damage_reaction_hook_installed, false,
        "reaction hook readiness starts unset")
    service:set_bp_state(service.STATES.APPROACHING, "test_session_start")
    local entry = hooks.entries.zsf_helicopter_ai_damage_reaction
    assert_true(type(entry) == "table",
        "the session start installs the mounted reaction hook")
    assert_equal(entry.path,
        "/Game/Pal/Blueprint/Component/DamageReaction/"
            .. "BP_AIADamageReaction.BP_AIADamageReaction_C:OnDamageReaction",
        "the hook targets only the stock AI reaction Blueprint")
    assert_equal(service.mounted_damage_reaction_hook_installed, true,
        "reaction hook readiness is observable during the session")
    assert_equal(root.helicopter.mounted_damage_reaction_hook_failures, 0,
        "hook registration records no failure")
    service:set_bp_state(service.STATES.ABSENT, "test_session_end")
    assert_equal(hooks.entries.zsf_helicopter_ai_damage_reaction, nil,
        "returning to ABSENT releases the mounted reaction hook")
    assert_equal(service.mounted_damage_reaction_hook_installed, false,
        "reaction hook readiness clears with the session")
end

-- Ride mounts the player through the stock RiderComponent and Zoe's authored
-- marker. The proxy keeps only its visual tilt tick; Zoe receives the native
-- flying-Pal movement profile while retaining her real, damageable HP.
do
    local service, root, actions = new_fixture()
    local player = located_object(
        "ride_player",
        { X = 1000, Y = 2000, Z = 100 }
    )
    local player_mesh = object("ride_player_mesh")
    player.bHidden = false
    player.character_mesh_visible = true
    player.hand_mesh_visible = true
    player.GetMesh = function()
        return player_mesh
    end
    player_mesh.bHiddenInGame = false
    player_mesh.IsVisible = function()
        return player.character_mesh_visible
    end
    player_mesh.SetHiddenInGame = function(self, hidden)
        self.bHiddenInGame = hidden
    end
    player_mesh.SetVisibility = function(_, visible)
        player.character_mesh_visible = visible
    end
    player.SetActorHiddenInGame = function(self, hidden)
        self.bHidden = hidden
    end
    player.SetVisibleCharacterMesh = function(self, visible)
        self.character_mesh_visible = visible
    end
    player.SetVisibleHandAttachMesh = function(self, visible)
        self.hand_mesh_visible = visible
    end
    local zoe = located_object("ride_zoe", { X = 0, Y = 0, Z = 0 })
    local zoe_mesh = object("ride_zoe_mesh")
    local zoe_action_component = object("ride_zoe_action_component")
    zoe_action_component.ActionIsEmpty = function() return true end
    zoe.GetActionComponent = function()
        return zoe_action_component
    end
    local zoe_ai_controller = object("ride_zoe_ai_controller")
    local zoe_ai_action_component = object("ride_zoe_ai_action_component")
    zoe_ai_action_component.component_tick_enabled = true
    zoe_ai_action_component.IsComponentTickEnabled = function(self)
        return self.component_tick_enabled
    end
    zoe_ai_action_component.SetComponentTickEnabled = function(self, enabled)
        self.component_tick_enabled = enabled
    end
    zoe_ai_controller.ActionsComp = zoe_ai_action_component
    zoe.GetController = function()
        return zoe_ai_controller
    end
    local zoe_capsule = object("ride_zoe_capsule", {
        collision_enabled = 0,
        collision_profile = "InactivePartner",
    })
    zoe_capsule.GetCollisionEnabled = function(self)
        return self.collision_enabled
    end
    zoe_capsule.SetCollisionEnabled = function(self, enabled)
        self.collision_enabled = enabled
    end
    zoe_capsule.GetCollisionProfileName = function(self)
        return self.collision_profile
    end
    zoe_capsule.SetCollisionProfileName = function(self, profile)
        self.collision_profile = profile
    end
    local controller = located_object("ride_visual", { X = 10, Y = 20, Z = 900 })
    local helicopter_visual = object("ride_helicopter_visual")
    helicopter_visual.component_tick_enabled = true
    helicopter_visual.SetComponentTickEnabled = function(self, enabled)
        self.component_tick_enabled = enabled
    end
    local partner_component = object("ride_partner_component")
    partner_component.component_tick_enabled = true
    partner_component.IsComponentTickEnabled = function(self)
        return self.component_tick_enabled
    end
    partner_component.SetComponentTickEnabled = function(self, enabled)
        self.component_tick_enabled = enabled
    end
    local player_controller = object("ride_player_controller")
    local rider = object("rider_component")
    local marker = object("zoe_ride_marker")
    marker.GetActiveSkillSlot = function()
        return nil
    end
    local static_parameter = object("zoe_static_parameter")
    local movement = object("zoe_movement")
    local zoe_root = object("zoe_root")
    local controller_root = object("visual_proxy_root")
    local proxy_absolute_rotation = nil
    controller_root.SetAbsolute = function(_, absolute_location, absolute_rotation,
        absolute_scale)
        assert_equal(absolute_location, false,
            "proxy location remains attached to Zoe")
        assert_equal(absolute_scale, false,
            "proxy scale remains attached to Zoe")
        proxy_absolute_rotation = absolute_rotation
    end
    local hp = parameter("zoe_parameter", 1000)
    local camera_boom = object("ride_camera_boom")
    local camera_offsets = {}
    local camera_unregistered = {}
    local camera_reset_count = 0
    camera_boom.RegisterAdditionalOffset = function(_, offset)
        camera_offsets[#camera_offsets + 1] = offset
    end
    camera_boom.UnregisterAdditionalOffset = function(_, flag)
        camera_unregistered[#camera_unregistered + 1] = flag
    end
    camera_boom.ResetCameraInterp = function()
        camera_reset_count = camera_reset_count + 1
    end
    local shooter = object("zoe_shooter")
    local helicopter_weapon = weapon_object(
        "zoe_mounted_assault_rifle",
        11,
        "BP_GatlingGun_NPC_GrassBoss_C"
    )
    helicopter_weapon.IsInfinityMagazine = false
    helicopter_weapon.GetRemainBulletCount = function() return 30 end
    -- 실물 PalWeaponBase 는 항상 이 멤버를 가진다(값 nil = 미초기화가
    -- 0.8.20 크래시 게이트의 봉쇄 신호). 정착 완료 무기를 모형화한다.
    helicopter_weapon.ownWeaponDynamicData = { RemainingBullets = 30 }
    local ground_rifle = weapon_object(
        "zoe_ground_assault_rifle",
        3,
        "BP_AssaultRifle_NPC_GrassBoss_C"
    )
    local generator = object("zoe_weapon_generator")
    local function ride_weapon_map()
        local values = {
            [3] = "ZoeAssaultRifle_NPC",
            [11] = "GatlingGun_NPC_GrassBoss",
        }
        return {
            Add = function(_, key, value) values[key] = value end,
            Find = function(_, key) return values[key] end,
            values = values,
        }
    end
    generator.WeaponIDMap = ride_weapon_map()
    generator.WeaponIDMap_Otomo = ride_weapon_map()
    generator.WeaponActorBP = ground_rifle
    generator.GenerateWeapn = function(self, weapon_type)
        if weapon_type == 3 then
            self.WeaponActorBP = ground_rifle
        end
    end
    local mounted_weapon_ready = false
    local shooter_release_count = 0
    local shooter_state_reset_count = 0
    shooter.bIsDisableShootingTemporarily = false
    shooter.bIsShooting = false
    shooter.WalkSpeedMultiplierInAim = 0.35
    shooter.weapon = ground_rifle
    shooter.GetHasWeapon = function(self)
        return mounted_weapon_ready and self.weapon or nil
    end
    shooter.ChangeWeapon = function(self, selected)
        self.weapon = selected
    end
    generator.EquipWeapon = function(self)
        shooter.weapon = self.WeaponActorBP
    end
    shooter.target_direction = { X = 1, Y = 0, Z = 0 }
    shooter.request_aiming = false
    shooter.request_aiming_priority = 0
    shooter.aiming = false
    shooter.aiming_priority = 0
    shooter.GetTargetDirection = function(self) return self.target_direction end
    shooter.SetTargetDirection = function(self, direction)
        self.target_direction = direction
    end
    shooter.IsRequestAiming = function(self) return self.request_aiming end
    shooter.GetRequestAimingPriority = function(self)
        return self.request_aiming_priority
    end
    shooter.SetRequestAiming = function(self, priority, aiming)
        self.request_aiming_priority = priority
        self.request_aiming = aiming
    end
    shooter.IsAiming = function(self) return self.aiming end
    shooter.GetAimingPriority = function(self) return self.aiming_priority end
    shooter.SetAiming = function(self, priority, aiming)
        self.aiming_priority = priority
        self.aiming = aiming
    end
    shooter.CanShoot = function() return true end
    shooter.ReleaseTrigger = function()
        shooter_release_count = shooter_release_count + 1
    end
    shooter.base_weapon_disabled = false
    shooter.SetDisableShootFlag = function(self, flag, disabled)
        assert_equal(flag, "ZSFHelicopterMountedBaseWeapon",
            "mounted Zoe rifle uses one isolated disable flag")
        self.base_weapon_disabled = disabled
    end
    shooter.SetDisableAimFlag = function(self, flag, disabled)
        assert_equal(flag, "ZSFHelicopterMountedBaseWeapon",
            "mounted Zoe aim uses the same isolated disable flag")
        self.base_aim_disabled = disabled
    end
    shooter.ChangeIsShooting = function(_, shooting, immediate)
        assert_equal(shooting, false,
            "Zoe stock Shooter is only forced out of shooting")
        assert_equal(immediate, false,
            "Zoe stock Shooter reset uses the reflected false/false ABI")
        shooter.bIsShooting = shooting
        shooter_state_reset_count = shooter_state_reset_count + 1
    end
    local player_weapon = object("player_equipped_weapon")
    local player_shooter = object("player_shooter")
    player_shooter.disabled = false
    player_shooter.WalkSpeedMultiplierInAim = 0.2
    player_shooter.GetHasWeapon = function() return player_weapon end
    player_shooter.SetDisableShootFlag = function(_, flag, disabled)
        assert_equal(flag, "ZSFHelicopterMounted",
            "mounted player weapon uses one isolated disable flag")
        player_shooter.disabled = disabled
    end
    local ride_calls = 0
    local stock_getoff_calls = 0
    local mounted = false

    static_parameter.MovementType = 0
    movement.OverrideFlySpeed = 0
    movement.OverrideFlySprintSpeed = 0
    movement.FlySpeed_Default = 420
    movement.FlySprintSpeed_Default = 500
    movement.FlyingRideDescentSpeedMultiplier = 2
    movement.MaxFlySpeed = 600
    movement.SprintMaxSpeed = 1200
    movement.MaxAcceleration = 2048
    movement.SprintMaxAcceleration = 2048
    movement.BrakingDecelerationFlying = 0
    movement.bOrientRotationToMovement = false
    movement.MovementMode = 1
    movement.CustomMovementMode = 0
    movement.StopMovementImmediately = function() end
    movement.SetMovementMode = function(self, mode, custom)
        self.MovementMode = mode
        self.CustomMovementMode = custom
    end
    -- Current PalCharacterMovementComponent reads the database-backed copies
    -- that Ride refreshes, rather than the OverrideFly* fields themselves.
    movement.GetMaxSpeed = function(self)
        return self.bRequestSprint and self.FlySprintSpeed_Default
            or self.FlySpeed_Default
    end
    movement.GetMaxAcceleration = function(self)
        return self.bRequestSprint and self.SprintMaxAcceleration
            or self.MaxAcceleration
    end
    movement.GetMaxBrakingDeceleration = function(self)
        return self.BrakingDecelerationFlying
    end
    rider.Ride = function(_, observed_marker, skip_animation)
        assert_true(service:is_native_ride_lifecycle_transition(),
            "Ride executes inside the scalar lifecycle latch")
        assert_equal(observed_marker, marker, "Ride receives Zoe's marker")
        assert_equal(skip_animation, true, "automatic boarding skips animation")
        ride_calls = ride_calls + 1
        -- Stock Ride can change player visibility before returning. The service
        -- must have captured the original flags before this point.
        player.bHidden = true
        player.character_mesh_visible = false
        player.hand_mesh_visible = false
        -- Reproduce the stock Ride initialization refreshing cached movement
        -- values. Helicopter tuning must be applied after this point.
        movement.OverrideFlySpeed = 450
        movement.OverrideFlySprintSpeed = 700
        movement.FlySpeed_Default = 420
        movement.FlySprintSpeed_Default = 500
        movement.MaxFlySpeed = 450
        movement.SprintMaxSpeed = 700
        movement.MovementMode = 1
        -- Native Ride relocates the player to the rider socket before the
        -- post-confirmation copied-mesh effects are started.
        player.location = {
            X = controller.location.X,
            Y = controller.location.Y,
            Z = controller.location.Z,
        }
        -- Current BP_AssaultRifleBase.GetTargetPosition uses this native ride
        -- override directly. Stock GetOff leaves it unchanged when Zoe remains
        -- deployed instead of passing through SetActiveActor(false).
        hp.IsOverrideTarget = true
        hp.OverrideTargetLocation = { X = 12000, Y = -3000, Z = 700 }
        mounted = true
        return true
    end
    rider.IsRiding = function()
        return mounted
    end
    rider.GetRideMarker = function()
        return mounted and marker or nothing()
    end
    rider.GetOff = function(_, skip_animation, no_animation_cancel)
        assert_true(service:is_native_ride_lifecycle_transition(),
            "fallback GetOff executes inside the scalar lifecycle latch")
        assert_equal(skip_animation, true,
            "fallback GetOff skips the dismount animation")
        assert_equal(no_animation_cancel, false,
            "fallback GetOff matches the stock cancellation flag")
        rider.getoff_calls = (rider.getoff_calls or 0) + 1
        mounted = false
        return true
    end
    player_controller.IsRiding = function()
        -- The controller's cached flag may trail the exact replicated marker.
        return false
    end
    player_controller.GetRiderCharacter = function()
        return player
    end
    player_controller.GetViewTarget = function()
        return player
    end
    zoe.bIsPalActiveActor = true
    zoe.bHidden = false
    zoe.character_mesh_visible = true
    zoe.hand_mesh_visible = true
    zoe_mesh.bHiddenInGame = false
    zoe_mesh.component_tick_enabled = true
    zoe_mesh.IsComponentTickEnabled = function(self)
        return self.component_tick_enabled
    end
    zoe_mesh.SetComponentTickEnabled = function(self, enabled)
        self.component_tick_enabled = enabled
    end
    local zoe_auxiliary_visible = false
    local zoe_mesh_propagation = nil
    zoe.GetMesh = function() return zoe_mesh end
    zoe_mesh.IsVisible = function()
        return zoe.character_mesh_visible
    end
    zoe_mesh.SetHiddenInGame = function(self, hidden, propagate)
        self.bHiddenInGame = hidden
        zoe_mesh_propagation = propagate
        if propagate == true and hidden == false then
            zoe_auxiliary_visible = true
        end
    end
    zoe_mesh.SetVisibility = function(_, visible)
        zoe.character_mesh_visible = visible
    end
    zoe.SetActiveActor = function(self, active)
        self.bIsPalActiveActor = active
        self.set_active_actor_calls = (self.set_active_actor_calls or 0) + 1
    end
    zoe.SetActorHiddenInGame = function(self, hidden)
        self.bHidden = hidden
    end
    zoe.SetLocalHiddenForCutscene = function(self, hidden)
        self.local_hidden_for_cutscene = hidden
    end
    zoe.actor_collision = true
    zoe.bActiveCollisionMovement = false
    zoe.bOtomoCollisionProfile = false
    local zoe_collision_disable_calls = 0
    zoe.GetActorEnableCollision = function(self)
        return self.actor_collision
    end
    zoe.SetActorEnableCollision = function(self, enabled)
        self.actor_collision = enabled
        if enabled == false then
            zoe_collision_disable_calls = zoe_collision_disable_calls + 1
        end
    end
    zoe.SetActiveCollisionMovement = function(self, enabled)
        self.bActiveCollisionMovement = enabled
    end
    zoe.SetOtomoCollisionProfile = function(self, enabled)
        self.bOtomoCollisionProfile = enabled
    end
    zoe.SetVisibleCharacterMesh = function(self, visible)
        self.character_mesh_visible = visible
    end
    zoe.SetVisibleHandAttachMesh = function(self, visible)
        self.hand_mesh_visible = visible
    end
    controller.K2_GetActorRotation = function()
        return { Pitch = 0, Yaw = 90, Roll = 0 }
    end
    controller.SetActorEnableCollision = function() end
    controller.SetActorTickEnabled = function(self, enabled)
        self.tick_enabled = enabled
    end
    controller.K2_AttachToComponent = function()
        return true
    end
    controller.K2_TeleportTo = function(self, location)
        self.location = location
        return true
    end
    zoe.K2_TeleportTo = function(self, location)
        self.location = location
        return true
    end
    service.player = player
    service.active = true
    service.player_controller = player_controller
    service.zoe = zoe
    zoe.WeaponGenerator = generator
    local rapid_component = object("zoe_helicopter_rapid_component")
    local rapid_aim_mesh = object("zoe_helicopter_rapid_aim_mesh")
    service.mounted_machinegun_component = rapid_component
    service.mounted_machinegun_aim_mesh = rapid_aim_mesh
    service.update_mounted_machinegun_aim = function()
        return mounted_weapon_ready
    end
    service.controller_actor = controller
    service.helicopter_visual = helicopter_visual
    service.partner_component = partner_component
    service.partner_component_verified = true
    service.clock_now = function()
        return 10.0
    end
    service.rider_component = rider
    service.ride_marker = marker
    service.ride_marker_created = false
    service.static_parameter = static_parameter
    service.movement = object("visual_movement")
    service.movement.StopMovementImmediately = function() end
    service.movement_component = function(_, actor)
        if actor == zoe then return movement end
        return service.movement
    end
    service.capsule_component = function(_, actor)
        if actor == zoe then return zoe_capsule end
        return nil
    end
    service.root_component = function(_, actor)
        if actor == controller then return controller_root end
        return zoe_root
    end
    service.ignore_zoe_camera_collision = function()
        return true
    end
    service.cached_parameter = function()
        return hp
    end
    service.get_component = function(_, actor, class_path)
        if actor == player
            and class_path == "/Script/Pal.PalShooterSpringArmComponent"
        then
            return camera_boom
        end
        if actor == player
            and class_path == "/Script/Pal.PalShooterComponent"
        then
            return player_shooter
        end
        if actor == zoe
            and class_path == "/Script/Pal.PalShooterComponent"
        then
            return shooter
        end
        return nil
    end
    service.get_components = function(self, actor, class_path)
        return { self:get_component(actor, class_path) }
    end
    local stock_collision_profile_calls = 0
    service.pal_utility = object("pal_utility")
    service.pal_utility.GetOffFromPal = function(
        _, rider_actor, skip_animation, no_animation_cancel
    )
        assert_true(service:is_native_ride_lifecycle_transition(),
            "stock GetOff executes inside the scalar lifecycle latch")
        assert_equal(rider_actor, player,
            "stock GetOffFromPal receives the controller's rider character")
        assert_equal(skip_animation, true,
            "stock GetOffFromPal skips the dismount animation")
        assert_equal(no_animation_cancel, false,
            "stock GetOffFromPal matches GetOffSupportPal Blueprint flags")
        assert_equal(zoe_ai_action_component.component_tick_enabled, true,
            "Zoe AI action Tick is restored before native GetOff")
        assert_equal(partner_component.component_tick_enabled, true,
            "partner component Tick is restored before native GetOff")
        stock_getoff_calls = stock_getoff_calls + 1
        mounted = false
        -- Reproduce the live fault: GetOff changes the considered ride point
        -- but leaves the ride-created override enabled because Zoe remains
        -- deployed instead of passing through SetActiveActor(false).
        hp.OverrideTargetLocation = { X = 12100, Y = -2950, Z = 700 }
        -- The stock path may place the player, but Lua must not relocate Zoe.
        player.location = { X = 5000, Y = 6000, Z = 200 }
        return true
    end
    service.pal_utility.SetOtomoCollisionProfile = function(_, actor)
        assert_equal(actor, zoe, "stock deployed-Pal collision targets Zoe")
        stock_collision_profile_calls = stock_collision_profile_calls + 1
        zoe.bOtomoCollisionProfile = true
        zoe_capsule.collision_profile = "PalOtomo"
        zoe_capsule.collision_enabled = 3
    end

    local previous_bridge_latch = rawget(_G, "ZSF_NativeBridgeReadyLatched")
    rawset(_G, "ZSF_NativeBridgeReadyLatched", true)
    assert_true(service:seat_passengers(), "native Pal ride succeeds")
    assert_equal(service:is_native_ride_lifecycle_transition(), false,
        "Ride releases its lifecycle latch before boarding setup continues")
    assert_equal(service.state, HelicopterService.STATES.BOARDING,
        "native Ride remains BOARDING until the next game-thread sample")
    assert_equal(zoe_ai_action_component.component_tick_enabled, false,
        "accepted Ride pauses the live ActionsComp before the next Tick")
    assert_true(service:confirm_boarding(10.1),
        "native Ride confirms without waiting for combat-owned weapon state")
    assert_equal(service.state, HelicopterService.STATES.MOUNTED,
        "a late combat weapon can never eject a valid native rider")
    assert_equal(zoe_mesh.component_tick_enabled, true,
        "her unseen body goes on: the game places a knocked-out Zoe by it")
    assert_equal(zoe_ai_action_component.component_tick_enabled, false,
        "confirmed Ride pauses Zoe's ordinary AI action tree")
    assert_equal(partner_component.component_tick_enabled, false,
        "confirmed Ride suspends inherited partner component Tick")
    assert_equal(rider.getoff_calls or 0, 0,
        "combat readiness failure never dispatches GetOff")
    assert_equal(player_shooter.disabled, true,
        "late Zoe weapon readiness never releases player input isolation")
    mounted_weapon_ready = true
    assert_true(service:try_prepare_mounted_combat_context(10.2),
        "the next valid rapid-component aim sample enables mounted combat")
    assert_equal(service.mounted_machinegun_component, rapid_component,
        "the transient rapid component is the mounted firing authority")
    assert_equal(shooter.weapon, ground_rifle,
        "mounting never replaces Zoe's ordinary ground rifle")
    assert_equal(helicopter_weapon.IsInfinityMagazine, false,
        "the retired Gatling actor is never granted an ammo override")
    rawset(_G, "ZSF_NativeBridgeReadyLatched", previous_bridge_latch)
    shooter.target_direction = { X = 0, Y = 1, Z = 0 }
    assert_equal(ride_calls, 1, "Ride is dispatched exactly once")
    assert_equal(static_parameter.MovementType, 1,
        "Zoe is configured as a flying Pal")
    assert_equal(movement.OverrideFlySpeed, 2000,
        "native normal fly maximum is configured after Ride")
    assert_equal(movement.OverrideFlySprintSpeed, 2500,
        "native Shift sprint maximum is configured after Ride")
    assert_equal(movement.FlySpeed_Default, 2000,
        "native normal speed cache is configured after Ride")
    assert_equal(movement.FlySprintSpeed_Default, 2500,
        "native Shift speed cache is configured after Ride")
    assert_equal(movement.MaxFlySpeed, 2000,
        "engine fly-speed fallback matches the normal maximum")
    assert_equal(movement.SprintMaxSpeed, 2500,
        "engine sprint fallback matches the Shift maximum")
    assert_equal(movement.MaxAcceleration, 1100,
        "normal flight retains native acceleration with a helicopter ramp")
    assert_equal(movement.SprintMaxAcceleration, 1400,
        "Shift flight retains native sprint acceleration")
    assert_equal(movement.BrakingDecelerationFlying, 900,
        "native flying deceleration is tuned without Lua velocity writes")
    assert_equal(movement.MovementMode, 5,
        "post-Ride setup confirms Flying once after Ride resets Walking")
    assert_equal(movement:GetMaxSpeed(), 2000,
        "native normal GetMaxSpeed resolves the requested maximum")
    movement.bRequestSprint = true
    assert_equal(movement:GetMaxSpeed(), 2500,
        "native Shift GetMaxSpeed resolves the requested maximum")
    movement.bRequestSprint = false
    assert_equal(rider.getoff_calls or 0, 0,
        "stale speed probe never ejects the player after confirmed Ride")
    assert_equal(movement.FlyingRideDescentSpeedMultiplier, 1.35,
        "native vertical response is increased without manual Z movement")
    assert_equal(movement.bOrientRotationToMovement, false,
        "native movement cannot snap the helicopter nose")
    assert_equal(controller.tick_enabled, true,
        "rejected Blueprint tick isolation is restored")
    assert_equal(helicopter_visual.component_tick_enabled, true,
        "rejected skeletal mesh tick isolation is restored")
    assert_equal(controller.FlightMode, 2,
        "mounted visual proxy enters mounted mode")
    assert_equal(controller.MotionSourceActor, zoe,
        "mounted visual tilt reads Zoe velocity")
    assert_equal(proxy_absolute_rotation, true,
        "visual proxy yaw is isolated from Zoe's native root rotation")
    assert_equal(hp.IsImmortality, false,
        "mounted Zoe remains damageable and can legitimately be downed")
    assert_equal(hp.AdditionalEnemyReceiveDamageRate, 1.0,
        "native bridge mode does not stack the reflected 50 percent fallback")
    assert_equal(service.mounted_damage_mode, "native_bridge",
        "one native mounted-damage path owns the reduction")
    assert_equal(service.state, HelicopterService.STATES.MOUNTED,
        "service enters mounted state after native Ride")
    assert_equal(player.bHidden, true,
        "mounted player actor remains functional but is not rendered")
    assert_equal(player.character_mesh_visible, false,
        "mounted player body mesh is hidden")
    assert_equal(shooter.bIsDisableShootingTemporarily, false,
        "the game's own switch is not touched")
    assert_equal(shooter.base_weapon_disabled, true,
        "Native Ride cannot fire Zoe's ground rifle beside the rapid component")
    assert_equal(player_shooter.disabled, true,
        "the player's equipped weapon shooter is blocked while mounted")
    assert_true(shooter_release_count >= 1,
        "an existing Zoe trigger is released before boarding")
    assert_equal(camera_offsets[1].flagName, "ZSFHelicopter",
        "mounted camera uses an isolated native spring-arm key")
    assert_equal(camera_offsets[1].Priority, 100,
        "helicopter camera wins over ordinary ride framing")
    assert_equal(camera_offsets[1].CameraOffset.ArmLength, 1450,
        "mounted camera frames the helicopter without excessive distance")
    assert_equal(camera_offsets[1].CameraOffset.CameraOffset.Z, 500,
        "mounted camera shows the fuselage top instead of the underside")
    assert_equal(camera_reset_count, 1,
        "mounted camera applies the new native framing immediately")

    -- Touching terrain is a valid vanilla landing transition. The service must
    -- not fight it by forcing Flying or rewriting movement properties at 10 Hz.
    movement.MovementMode = 1
    movement.bOrientRotationToMovement = true
    static_parameter.MovementType = 0
    movement.OverrideFlySpeed = 300
    movement.OverrideFlySprintSpeed = 500
    assert_equal(movement.MovementMode, 1,
        "vanilla Walking landing state remains authoritative")
    assert_equal(movement.bOrientRotationToMovement, true,
        "vanilla landing orientation is not rewritten")
    assert_equal(static_parameter.MovementType, 0,
        "vanilla landing movement type is not rewritten")
    assert_equal(movement.OverrideFlySpeed, 300,
        "landing speed state is not rewritten by a watchdog")
    assert_equal(movement.OverrideFlySprintSpeed, 500,
        "landing sprint state is not rewritten by a watchdog")

    -- Model the shipping failure: native Ride can leave the stock PalShooter
    -- request latched even though ReleaseTrigger itself succeeds. Teardown must
    -- always clear both independent engine states before reopening ground AI.
    shooter.bIsShooting = true
    local dismount_release_count = shooter_release_count
    local dismount_state_reset_count = shooter_state_reset_count
    local ai_restore_by_tick = {}
    local start_ride_components = service.start_ride_components
    service.start_ride_components = function(self)
        local tick = self.tick_serial or 0
        ai_restore_by_tick[tick] = (ai_restore_by_tick[tick] or 0) + 1
        assert_equal(ai_restore_by_tick[tick], 1,
            "a retained AI Tick wrapper is touched at most once per tick")
        return start_ride_components(self)
    end
    service.dismount_next_state = HelicopterService.STATES.ABSENT
    assert_equal(service:restore_passengers("test_dismount"), false,
        "service-triggered stock GetOff waits for a later tick")
    assert_equal(service:is_native_ride_lifecycle_transition(), false,
        "stock GetOff releases its lifecycle latch before restoration continues")
    assert_equal(service.post_dismount_reboard_lease, nil,
        "reboard ownership is not granted before OFF confirmation")
    assert_equal(service.mounted_session ~= nil, true,
        "mounted session identity survives until OFF confirmation")
    assert_equal(service.ride_marker, marker,
        "the cached marker wrapper survives until OFF confirmation")
    assert_equal(root.helicopter.dismount_count, 0,
        "dismount completion is not published in the dispatch tick")
    assert_equal(service:restore_passengers("same_tick_reentry"), false,
        "same-tick restoration re-entry stops at the scalar GetOff fence")
    assert_equal(ai_restore_by_tick[service.tick_serial], 1,
        "same-tick re-entry performs no second UObject lease restoration")
    local ui_reentry_calls = 0
    local set_ui_before_reentry = service.set_partner_toggle_ui_state
    service.set_partner_toggle_ui_state = function(self, enabled, reason)
        ui_reentry_calls = ui_reentry_calls + 1
        return set_ui_before_reentry(self, enabled, reason)
    end
    local same_tick_dismissal = service:dismiss_helicopter("same_tick_dismissal")
    assert_equal(same_tick_dismissal.code, "helicopter_dismiss_pending",
        "a same-tick dismissal waits for the GetOff that is on its way")
    assert_equal(ui_reentry_calls, 0,
        "a same-tick dismissal never touches the partner UI component")
    local same_tick_clear = service:clear("same_tick_getoff_clear")
    assert_equal(same_tick_clear.code,
        "helicopter_dismount_confirmation_pending",
        "ordinary clear fails closed inside the GetOff confirmation fence")
    assert_equal(service.active, true,
        "failed same-tick clear leaves the current service able to confirm")
    assert_equal(ai_restore_by_tick[service.tick_serial], 1,
        "same-tick clear also performs no second UObject restoration")
    assert_true(service.mounted_session ~= nil,
        "same-tick clear retains the exact mounted session for confirmation")
    service.tick_serial = service.tick_serial + 1
    assert_true(service:restore_passengers("test_dismount_confirmed"),
        "the later tick completes passenger restoration after marker release")
    assert_true(type(service.post_dismount_reboard_lease) == "table",
        "stock GetOff preserves the session needed for one-use reboarding")
    assert_equal(service.post_dismount_reboard_lease.deployment_serial,
        root.deployment_serial,
        "stock GetOff keeps the reboard lease in the current deployment")
    assert_equal(controller.tick_enabled, true,
        "dismount restores the visual proxy tick for its return phase")
    assert_equal(helicopter_visual.component_tick_enabled, true,
        "dismount restores skeletal evaluation for the return phase")
    assert_equal(zoe_ai_action_component.component_tick_enabled, true,
        "dismount restores Zoe AI action component Tick")
    assert_equal(partner_component.component_tick_enabled, true,
        "dismount restores inherited partner component Tick")
    assert_equal(stock_getoff_calls, 1,
        "dismount uses PalUtility's stock Blueprint path exactly once")
    assert_equal(rider.getoff_calls or 0, 0,
        "successful stock dismount never uses the low-level fallback")
    assert_equal(hp.IsOverrideTarget, false,
        "her aim is her own again")
    assert_equal(hp.override_target_clear_calls, 1,
        "the aim of the ride is switched off once")
    assert_equal(zoe.location.X, 10,
        "dismount preserves the stock mount X instead of teleporting Zoe")
    assert_equal(zoe.location.Y, 20,
        "dismount preserves the stock mount Y instead of teleporting Zoe")
    assert_equal(zoe.location.Z, 900,
        "dismount preserves the stock mount height for native movement")
    assert_equal(zoe.bIsPalActiveActor, true,
        "dismount keeps the existing deployed Zoe actor active")
    assert_equal(zoe.bHidden, false,
        "dismount reveals the existing Zoe actor immediately")
    assert_equal(zoe.character_mesh_visible, true,
        "dismount reveals Zoe's character mesh immediately")
    assert_equal(movement.MovementMode, 1,
        "dismount restores native pre-ride movement without forcing Falling")
    assert_equal(zoe.actor_collision, true,
        "dismount enables Zoe's actor collision")
    assert_equal(zoe.bActiveCollisionMovement, true,
        "dismount enables Pal character collision movement after snapshot restore")
    assert_equal(zoe.bOtomoCollisionProfile, true,
        "dismount applies the deployed partner collision profile")
    assert_equal(stock_collision_profile_calls, 1,
        "dismount applies the stock deployed-Pal collision profile once")
    assert_equal(zoe_capsule.collision_enabled, 3,
        "dismount capsule blocks both terrain queries and physics")
    assert_equal(zoe_collision_disable_calls, 0,
        "dismount relocation never makes Zoe collisionless")
    assert_equal(zoe_auxiliary_visible, false,
        "dismount never reveals Zoe's hidden helper components")
    assert_equal(zoe_mesh_propagation, false,
        "Zoe mesh visibility restore never propagates to attachments")
    assert_true(marker.valid,
        "dismount leaves a reused stock RideMarker valid")
    assert_equal(service.ride_marker, nil,
        "dismount releases only the cached RideMarker wrapper")
    assert_equal(player.bHidden, false,
        "dismount restores the player's original render state")
    player.bHidden = true
    player.character_mesh_visible = false
    player_mesh.bHiddenInGame = true
    assert_true(actions.entries.zsf_helicopter_player_visual_restore ~= nil,
        "dismount schedules one post-GetOff visibility restore")
    assert_equal(
        actions.entries.zsf_helicopter_player_visual_restore.delay_ms,
        100,
        "visibility repair samples the bounded GetOff transition window"
    )
    actions.entries.zsf_helicopter_player_visual_restore.callback()
    assert_equal(player.bHidden, false,
        "post-GetOff callback reapplies the pre-Ride actor visibility")
    assert_equal(player.character_mesh_visible, true,
        "post-GetOff callback reapplies the pre-Ride mesh visibility")
    assert_equal(player_mesh.bHiddenInGame, false,
        "post-GetOff callback clears a stale child-mesh hidden flag")
    player.bHidden = true
    player.character_mesh_visible = false
    player_mesh.bHiddenInGame = true
    actions.entries.zsf_helicopter_player_visual_restore.callback()
    assert_equal(player.bHidden, false,
        "a later native visibility callback is repaired on the next sample")
    assert_equal(player.character_mesh_visible, true,
        "the bounded retry restores a player mesh hidden after the first pass")
    for _ = 3, 20 do
        actions.entries.zsf_helicopter_player_visual_restore.callback()
    end
    assert_equal(service.player_visual_restore_snapshot, nil,
        "player visibility lease ends after twenty verified samples")
    assert_true(actions.entries.zsf_helicopter_zoe_visual_restore ~= nil,
        "dismount schedules one visibility-only Zoe restore")
    assert_equal(
        actions.entries.zsf_helicopter_zoe_visual_restore.delay_ms,
        100,
        "Zoe visibility is sampled through the bounded GetOff window"
    )
    local zoe_location_before_visual_restore = {
        X = zoe.location.X,
        Y = zoe.location.Y,
        Z = zoe.location.Z,
    }
    local zoe_movement_before_visual_restore = movement.MovementMode
    local zoe_collision_before_visual_restore = zoe.actor_collision
    local zoe_active_before_visual_restore = zoe.bIsPalActiveActor
    zoe.bHidden = true
    zoe.character_mesh_visible = false
    zoe_mesh.bHiddenInGame = true
    actions.entries.zsf_helicopter_zoe_visual_restore.callback()
    assert_equal(zoe.bHidden, false,
        "late visibility callback reveals Zoe's actor")
    assert_equal(zoe.character_mesh_visible, true,
        "late visibility callback reveals Zoe's character mesh")
    assert_equal(zoe_mesh.bHiddenInGame, false,
        "late visibility callback clears Zoe's stale mesh-hidden flag")
    zoe.bHidden = true
    zoe.character_mesh_visible = false
    zoe_mesh.bHiddenInGame = true
    actions.entries.zsf_helicopter_zoe_visual_restore.callback()
    assert_equal(zoe.bHidden, false,
        "a second delayed Zoe render callback is also repaired")
    for _ = 3, 20 do
        actions.entries.zsf_helicopter_zoe_visual_restore.callback()
    end
    assert_equal(service.zoe_visual_restore_snapshot, nil,
        "Zoe visibility lease ends after the bounded transition window")
    assert_equal(zoe.location.X, zoe_location_before_visual_restore.X,
        "visibility cleanup never relocates Zoe on X")
    assert_equal(zoe.location.Y, zoe_location_before_visual_restore.Y,
        "visibility cleanup never relocates Zoe on Y")
    assert_equal(zoe.location.Z, zoe_location_before_visual_restore.Z,
        "visibility cleanup never relocates Zoe on Z")
    assert_equal(movement.MovementMode, zoe_movement_before_visual_restore,
        "visibility cleanup never changes Zoe's movement mode")
    assert_equal(zoe.actor_collision, zoe_collision_before_visual_restore,
        "visibility cleanup never changes Zoe's collision")
    assert_equal(zoe.bIsPalActiveActor, zoe_active_before_visual_restore,
        "visibility cleanup never changes Zoe's deployed ownership")
    assert_equal(actions.entries.zsf_helicopter_zoe_dismount_restore, nil,
        "obsolete delayed Zoe relocation repair is absent")
    assert_equal(camera_unregistered[1], "ZSFHelicopter",
        "dismount restores only the helicopter camera key")
    assert_equal(camera_reset_count, 2,
        "dismount restores native camera framing immediately")
    assert_equal(hp.IsImmortality, false,
        "dismount never needs to repair an immortality override")
    assert_equal(hp.AdditionalEnemyReceiveDamageRate, 1.0,
        "Zoe incoming damage rate restores after dismount")
    assert_equal(shooter.bIsDisableShootingTemporarily, false,
        "Zoe's ordinary combat fire state restores after dismount")
    assert_equal(shooter.base_weapon_disabled, false,
        "dismount removes only the helicopter's Zoe rifle flag")
    assert_equal(shooter.bIsShooting, false,
        "dismount cannot carry the mounted stock-Shooter latch onto the ground")
    assert_true(shooter_release_count > dismount_release_count,
        "dismount releases the stock weapon trigger even when that call succeeds")
    assert_true(shooter_state_reset_count > dismount_state_reset_count,
        "dismount also clears PalShooter bIsShooting unconditionally")
    assert_equal(shooter.target_direction.X, 0,
        "helicopter teardown does not restore an unowned direction on X")
    assert_equal(shooter.target_direction.Y, 1,
        "native ballistic direction remains action-owned on Y")
    assert_equal(actions.entries.zsf_helicopter_zoe_shooter_restore, nil,
        "dismount never resets a newly resumed native rifle action later")
    assert_equal(player_shooter.disabled, false,
        "dismount removes the player-weapon shoot block")
    assert_equal(static_parameter.MovementType, 0,
        "Zoe ground movement restores after dismount")
    assert_equal(movement.MaxFlySpeed, 600,
        "pre-mount engine fly maximum restores after dismount")
    assert_equal(movement.SprintMaxSpeed, 1200,
        "pre-mount engine sprint maximum restores after dismount")
    assert_equal(movement.FlySpeed_Default, 420,
        "pre-mount normal speed cache restores after dismount")
    assert_equal(movement.FlySprintSpeed_Default, 500,
        "pre-mount Shift speed cache restores after dismount")
    assert_equal(movement.MaxAcceleration, 2048,
        "pre-mount acceleration restores after dismount")
    assert_equal(movement.SprintMaxAcceleration, 2048,
        "pre-mount sprint acceleration restores after dismount")
    assert_equal(movement.BrakingDecelerationFlying, 0,
        "pre-mount flying braking restores after dismount")

    mounted = true
    service.pal_utility_default = function() return nil end
    service.tick_serial = service.tick_serial + 1
    assert_equal(service:native_get_off("stock_getoff_unavailable"), false,
        "an unavailable stock utility does not fall back in the same tick")
    service.tick_serial = service.tick_serial + 1
    assert_equal(service:native_get_off("fallback_getoff_dispatched"), false,
        "low-level GetOff waits for a later marker confirmation")
    assert_equal(service:is_native_ride_lifecycle_transition(), false,
        "fallback completion cannot leak either GetOff latch")
    service.tick_serial = service.tick_serial + 1
    assert_true(service:native_get_off("fallback_getoff_confirmed"),
        "a later tick validates the compatibility fallback")
    assert_equal(rider.getoff_calls, 1,
        "failed stock GetOff invokes the low-level fallback exactly once")
end

-- Exercise the public clear boundary, not only its primitive restore helpers.
-- An actor/deployment-stale mounted lease must not turn LoadMapPre into a
-- permanent map-resume block, and no old-world wrapper may be read or written.
do
    local service, root = new_fixture()
    local poison_accesses = 0
    local poison = setmetatable({}, {
        __index = function(_, member)
            poison_accesses = poison_accesses + 1
            error("full map retirement UObject read: " .. tostring(member))
        end,
        __newindex = function(_, member)
            poison_accesses = poison_accesses + 1
            error("full map retirement UObject write: " .. tostring(member))
        end,
    })
    local function stale_snapshot(fields)
        local snapshot = fields or {}
        snapshot.runtime_generation = root.runtime_generation
        snapshot.actor_generation = root.actor_generation - 1
        snapshot.deployment_serial = root.deployment_serial - 1
        snapshot.zoe_address = "old-world-zoe"
        return snapshot
    end

    root.map_loading = true
    root.map_cleanup_complete = false
    root.map_transition_serial = 11
    root.map_retirement_active = true
    root.map_retirement_epoch = root.map_transition_serial
    service.active = true
    service.state = HelicopterService.STATES.MOUNTED
    service.session_token = "full-map-retirement-session"
    service.controller_actor = poison
    service.zoe = poison
    service.rider_component = poison
    service.ride_marker = poison
    service.player = poison
    service.player_controller = poison
    service.pal_utility = poison
    service.landing_assist_active = { reason = "old-world" }
    for _, part in ipairs({ "ai_actions", "partner_component" }) do
        service.stopped_components[part] = { component = poison, holder = "ride" }
    end
    service.mounted_session = { token = "full-map-retirement-mount" }
    service.native_getoff_transaction = stale_snapshot({
        retired_wrapper = poison,
        session_token = service.session_token,
        stock_attempted = true,
        stock_state = "DISPATCHED",
    })
    service.proxy_cleanup_actor = poison
    service.proxy_cleanup_pending = true
    service.proxy_cleanup_release_tick = 88

    local cleared = service:clear("load_map_pre")
    root.map_retirement_active = false
    root.map_retirement_epoch = nil
    assert_true(cleared.ok,
        "full LoadMapPre clear retires stale mounted leases")
    assert_equal(poison_accesses, 0,
        "full LoadMapPre clear never touches old-world UObjects")
    assert_equal(service.landing_assist_active, nil,
        "full clear drops the landing helper of the old world")
    assert_equal(next(service.stopped_components), nil,
        "full clear drops the parts stopped in the old world")
    assert_equal(service.mounted_session, nil,
        "full clear releases the stale mounted session")
    assert_equal(service.native_getoff_transaction, nil,
        "full clear retires pending GetOff without old-world access")
    assert_equal(service.proxy_cleanup_actor, nil,
        "a helicopter still to be destroyed goes with its world")
    assert_equal(service.proxy_cleanup_pending, false,
        "the next world has nothing to wait for")

    -- LoadMapPost reuses the service object. The previous epoch cannot
    -- authorize a normal teardown in the new world.
    service.install_hooks = function()
        return Result.ok(true, "hooks_restarted", "test")
    end
    service.schedule_tick_driver = function()
        return Result.ok(true, "tick_restarted", "test")
    end
    local restarted = service:start()
    assert_true(restarted.ok,
        "LoadMapPost can restart the map-retired service")
    assert_equal(service.map_session_references_retired, false,
        "LoadMapPost clears the previous retirement latch")
    assert_equal(service.map_session_retirement_epoch, nil,
        "LoadMapPost clears the previous retirement epoch")
    assert_equal(service:retire_map_loading_session_references(
        "post_map_ordinary_check"
    ), false, "closed map authority cannot retire new-world references")

    local ordinary_restore_calls = 0
    local ordinary_finish_calls = 0
    service.state = HelicopterService.STATES.MOUNTED
    service.mounted_session = { token = "post-map-normal-session" }
    service.restore_passengers = function()
        ordinary_restore_calls = ordinary_restore_calls + 1
        return true
    end
    service.finish_session = function()
        ordinary_finish_calls = ordinary_finish_calls + 1
        return true
    end
    assert_true(service:force_teardown("post_map_normal_teardown"),
        "a normal new-world teardown cannot use old map authority")
    assert_equal(ordinary_restore_calls, 1,
        "normal teardown still performs the GetOff restoration path")
    assert_equal(ordinary_finish_calls, 1,
        "normal teardown still finishes the current session")

    -- A later LoadMapPre owns a different exact epoch and must retire its own
    -- poison wrappers even though this service handled an earlier map.
    root.map_loading = true
    root.map_cleanup_complete = false
    root.map_transition_serial = 12
    root.map_retirement_active = true
    root.map_retirement_epoch = root.map_transition_serial
    service.state = HelicopterService.STATES.MOUNTED
    service.session_token = "second-map-retirement-session"
    service.player = poison
    service.player_controller = poison
    service.zoe = poison
    service.rider_component = poison
    service.ride_marker = poison
    service.pal_utility = poison
    service.mounted_session = { token = "second-map-retirement-mount" }
    service.native_getoff_transaction = {
        runtime_generation = root.runtime_generation,
        actor_generation = root.actor_generation,
        deployment_serial = root.deployment_serial,
        retired_wrapper = poison,
        session_token = service.session_token,
    }
    service.landing_assist_active = { reason = "second-old-world" }
    service.stopped_components.ai_actions = { component = poison, holder = "landing" }
    local second_cleared = service:clear("second_load_map_pre")
    assert_true(second_cleared.ok,
        "a second LoadMapPre retires the new world's session")
    assert_equal(service.map_session_retirement_epoch, 12,
        "the second retirement is owned by its own exact epoch")
    assert_equal(next(service.stopped_components), nil,
        "the second retirement also starts nothing of the old world")
    assert_equal(poison_accesses, 0,
        "repeated map retirement never dereferences either old world")
end

-- PalShooter has two independent fire states in the shipping game. A
-- successful weapon-level ReleaseTrigger does not prove bIsShooting is clear,
-- so every exact stock PalShooter component receives both calls. The transient
-- mounted minigun is a different component class and must never enter this set.
do
    local service = select(1, new_fixture())
    local zoe = object("stock_shooter_pair_zoe")
    local function stock_shooter(address, with_state_method)
        local shooter = object(address)
        shooter.bIsShooting = true
        shooter.release_calls = 0
        shooter.state_calls = 0
        shooter.ReleaseTrigger = function(self)
            self.release_calls = self.release_calls + 1
            -- Deliberately leave bIsShooting set. This is the engine behavior
            -- that made the post-dismount phantom burst possible.
        end
        if with_state_method ~= false then
            shooter.ChangeIsShooting = function(self, shooting, immediate)
                assert_equal(shooting, false,
                    "stock Shooter state reset writes false")
                assert_equal(immediate, false,
                    "stock Shooter state reset uses false/false")
                self.state_calls = self.state_calls + 1
                self.bIsShooting = shooting
            end
        end
        return shooter
    end
    local primary = stock_shooter("stock_shooter_pair_primary")
    local additional = stock_shooter("stock_shooter_pair_additional")
    local legacy_mock = stock_shooter("stock_shooter_pair_legacy_mock", false)
    local mounted_minigun = object("mounted_minigun_not_pal_shooter")
    mounted_minigun.release_calls = 0
    mounted_minigun.state_calls = 0
    mounted_minigun.ReleaseTrigger = function(self)
        self.release_calls = self.release_calls + 1
    end
    mounted_minigun.ChangeIsShooting = function(self)
        self.state_calls = self.state_calls + 1
    end
    service.zoe = zoe
    service.get_component = function(_, actor, class_path)
        assert_equal(actor, zoe,
            "stock trigger cleanup stays scoped to Zoe")
        assert_equal(class_path, "/Script/Pal.PalShooterComponent",
            "stock cleanup resolves only PalShooterComponent")
        return primary
    end
    service.get_components = function(_, actor, class_path)
        assert_equal(actor, zoe,
            "stock trigger enumeration stays scoped to Zoe")
        assert_equal(class_path, "/Script/Pal.PalShooterComponent",
            "stock trigger enumeration uses the exact stock class")
        return { primary, additional, legacy_mock }
    end

    service:quiesce_all_zoe_shooter_triggers("unit_pair")
    assert_equal(primary.release_calls, 1,
        "the primary stock Shooter is deduplicated across both lookups")
    assert_equal(primary.state_calls, 1,
        "the primary stock Shooter receives the independent state reset")
    assert_equal(primary.bIsShooting, false,
        "a successful ReleaseTrigger cannot leave the primary latch set")
    assert_equal(additional.release_calls, 1,
        "every additional stock Shooter generation is released")
    assert_equal(additional.state_calls, 1,
        "every additional stock Shooter generation clears bIsShooting")
    assert_equal(additional.bIsShooting, false,
        "the additional stock Shooter latch is cleared")
    assert_equal(legacy_mock.release_calls, 1,
        "an older ReleaseTrigger-only mock remains compatible")
    assert_equal(mounted_minigun.release_calls, 0,
        "stock PalShooter cleanup never releases the mounted minigun")
    assert_equal(mounted_minigun.state_calls, 0,
        "stock PalShooter cleanup never mutates the mounted minigun state")
end

-- Boarding preempts Zoe's character action, not just her controller AI Tick.
-- This prevents a dodge/weapon action from retaining movement after Ride.
do
    local service, root = new_fixture()
    local zoe = object("boarding_action_zoe")
    local component = object("boarding_action_component")
    local action = object("boarding_action_roll")
    local cancel_calls = 0
    component.current = action
    component.ActionIsEmpty = function(self)
        return self.current == nil
    end
    component.GetCurrentAction = function(self)
        return self.current
    end
    component.CancelAllAction = function(self)
        cancel_calls = cancel_calls + 1
        self.current = nil
    end
    zoe.GetActionComponent = function()
        return component
    end
    service.zoe = zoe

    assert_true(service:preempt_zoe_character_action("test_pre_ride"),
        "a live character action is synchronously preempted")
    assert_equal(cancel_calls, 1,
        "the exact character ActionComponent is cancelled once")
    assert_true(service:preempt_zoe_character_action("test_already_empty"),
        "an already-empty action slot is accepted")
    assert_equal(cancel_calls, 1,
        "an empty action slot is never cancelled again")
end

-- Mounted hit-reaction ownership uses one unique movement key and restores
-- only that key plus the exact large-down value written by this session.
do
    local service, root = new_fixture()
    local zoe = object("reaction_lease_zoe")
    local movement = object("reaction_lease_movement")
    local reaction = object("reaction_lease_component")
    movement.blow_flags = {}
    movement.lean_flags = {}
    movement.SetBlowVelocityDisableFlag = function(self, flag, disabled)
        self.blow_flags[flag] = disabled
    end
    movement.SetLeanBackDisableFlag = function(self, flag, disabled)
        self.lean_flags[flag] = disabled
    end
    reaction.DisableLargeDown = false
    service.zoe = zoe
    service.get_component = function(_, actor, class_path)
        if actor == zoe
            and class_path == "/Script/Pal.PalDamageReactionComponent"
        then
            return reaction
        end
        return nil
    end

    assert_true(service:acquire_mounted_damage_reaction_lease(movement),
        "mounted reaction lease is acquired")
    assert_equal(movement.blow_flags.ZSFHelicopterMounted, true,
        "mounted blow velocity is disabled by the unique key")
    assert_equal(movement.lean_flags.ZSFHelicopterMounted, true,
        "mounted lean-back is disabled by the unique key")
    assert_equal(reaction.DisableLargeDown, true,
        "mounted large-down reactions are disabled")
    assert_true(service:restore_mounted_damage_reaction_lease("test_getoff"),
        "mounted reaction lease restores before GetOff")
    assert_equal(movement.blow_flags.ZSFHelicopterMounted, false,
        "only the mounted blow key is released")
    assert_equal(movement.lean_flags.ZSFHelicopterMounted, false,
        "only the mounted lean key is released")
    assert_equal(reaction.DisableLargeDown, false,
        "the exact original large-down value is restored")
end

-- Both stock AllCancel dispatchers require an Instigator argument. Calling
-- them without one raised on every dispatch and left combat_cancelled=false
-- on all 2026-08-18 dismounts, so combat-dismount freefall silently failed
-- and fell back to the warp path.
do
    local service = select(1, new_fixture())
    local zoe = object("all_cancel_zoe")
    service.zoe = zoe

    local component = object("all_cancel_component")
    local hard_instigators = {}
    component.AllCancelAction_Logic_HardScript_Reaction = function(
        _, instigator
    )
        hard_instigators[#hard_instigators + 1] = instigator
    end
    local ok, route = service:dispatch_zoe_ai_all_cancel(component)
    assert_true(ok, "the hard-script reaction cancel dispatches")
    assert_equal(route, "AllCancelAction_Logic_HardScript_Reaction",
        "the primary cancel route is reported")
    assert_equal(hard_instigators[1], zoe,
        "Zoe herself is passed as the Instigator")

    local fallback = object("all_cancel_fallback")
    local soft_instigators = {}
    fallback.AllCancelAction_Logic_HardScript_Reaction = function()
        error("primary cancel unavailable")
    end
    fallback.AllCancelActionPriorThanSoftScript = function(_, instigator)
        soft_instigators[#soft_instigators + 1] = instigator
    end
    ok, route = service:dispatch_zoe_ai_all_cancel(fallback)
    assert_true(ok, "the soft-script fallback dispatches")
    assert_equal(route, "AllCancelActionPriorThanSoftScript",
        "the fallback cancel route is reported")
    assert_equal(soft_instigators[1], zoe,
        "the fallback also passes Zoe as the Instigator")

    local broken = object("all_cancel_broken")
    broken.AllCancelAction_Logic_HardScript_Reaction = function()
        error("unavailable")
    end
    broken.AllCancelActionPriorThanSoftScript = function()
        error("unavailable")
    end
    ok, route = service:dispatch_zoe_ai_all_cancel(broken)
    assert_equal(ok, false, "double dispatch failure is reported honestly")
    assert_equal(route, "dispatch_failed",
        "the failure point is distinguishable from a missing component")
end

-- While mounted, the AI damage-reaction dice switch is leased on so stock
-- OnEachDamage cannot roll flinch/side-step actions into the tick-suspended
-- ActionsComp. Only a false original is owned; the exact original returns
-- before GetOff.
do
    local service = select(1, new_fixture())
    local zoe = object("rolling_lease_zoe")
    local controller = object("rolling_lease_controller")
    local movement = object("rolling_lease_movement")
    local reaction = object("rolling_lease_reaction")
    local ai_reaction = object("rolling_lease_ai_reaction")
    movement.blow_flags = {}
    movement.lean_flags = {}
    movement.SetBlowVelocityDisableFlag = function(self, flag, disabled)
        self.blow_flags[flag] = disabled
    end
    movement.SetLeanBackDisableFlag = function(self, flag, disabled)
        self.lean_flags[flag] = disabled
    end
    reaction.DisableLargeDown = false
    ai_reaction.IsIgnoreDamageRolling = false
    zoe.GetController = function()
        return controller
    end
    service.zoe = zoe
    service.get_component = function(_, owner, class_path)
        if owner == zoe
            and class_path == "/Script/Pal.PalDamageReactionComponent"
        then
            return reaction
        end
        if owner == controller
            and class_path == "/Script/Pal.PalAIDamageReactionComponent"
        then
            return ai_reaction
        end
        return nil
    end

    assert_true(service:acquire_mounted_damage_reaction_lease(movement),
        "mounted reaction lease is acquired with the dice switch")
    assert_equal(ai_reaction.IsIgnoreDamageRolling, true,
        "mounted flinch dice are disabled for the session")
    assert_equal(
        service.mounted_damage_reaction_lease.ignore_rolling_owned,
        true,
        "the false-to-true write is owned by this session"
    )
    assert_true(service:restore_mounted_damage_reaction_lease("test_getoff"),
        "mounted reaction lease restores before GetOff")
    assert_equal(ai_reaction.IsIgnoreDamageRolling, false,
        "the exact original dice value returns")

    -- An originally-true dice switch is observed but never owned.
    local service2 = select(1, new_fixture())
    local zoe2 = object("rolling_lease_zoe_2")
    local controller2 = object("rolling_lease_controller_2")
    local movement2 = object("rolling_lease_movement_2")
    local ai_reaction2 = object("rolling_lease_ai_reaction_2")
    movement2.SetBlowVelocityDisableFlag = function() end
    movement2.SetLeanBackDisableFlag = function() end
    ai_reaction2.IsIgnoreDamageRolling = true
    zoe2.GetController = function()
        return controller2
    end
    service2.zoe = zoe2
    service2.get_component = function(_, owner, class_path)
        if owner == controller2
            and class_path == "/Script/Pal.PalAIDamageReactionComponent"
        then
            return ai_reaction2
        end
        return nil
    end
    service2:acquire_mounted_damage_reaction_lease(movement2)
    -- 2026-08-20: 유일한 두 소유자(헬기 리스·살보 보호 창)가 모두 없을 때
    -- 만난 true 는 과거에 샌 고아 값이다(고아가 "외부 소유"로 오인되면
    -- 영영 복원되지 않아 회피가 전멸했다). 소유권을 회수하고 복원이
    -- 지상 기본값 false 로 되돌린다.
    assert_equal(
        service2.mounted_damage_reaction_lease.ignore_rolling_owned,
        true,
        "an orphaned-true dice switch is reclaimed"
    )
    assert_equal(
        service2.mounted_damage_reaction_lease.ignore_rolling_original,
        false,
        "the reclaimed switch restores to the ground default"
    )
    service2:restore_mounted_damage_reaction_lease("test_getoff")
    assert_equal(ai_reaction2.IsIgnoreDamageRolling, false,
        "the reclaimed switch returns to false on dismount")
end

-- The native action gate policy (ABI v2): the bridge pulls the whole
-- context - flags plus the four blocked-class addresses - and decides with
-- cached integers only. The pull also carries the bridge's cumulative
-- queue-removal counter, which the service must surface as a log whenever
-- it grows (the 2026-08-19 checkpoint's numeric proof that the gate fires).
do
    local service, root = new_fixture()
    local emitted = {}
    service.logger = {
        emit = function(_, level, event, fields)
            emitted[#emitted + 1] = {
                level = level,
                event = event,
                fields = fields or {},
            }
        end,
        result = function() end,
    }
    local function stats_logs()
        local found = {}
        for _, record in ipairs(emitted) do
            if record.event == "helicopter_action_gate_stats" then
                found[#found + 1] = record
            end
        end
        return found
    end
    local step_addr = 111
    local melee_addr = 222
    local mounted_actor = { component = { addr = 999 } }
    service.ue = {
        load_asset = function()
            return Result.ok(true, "loaded", "test")
        end,
        static_find = function(_, path)
            if path:find("Step_Left", 1, true)
                or path:find("Step_Right", 1, true)
            then
                return Result.ok({ addr = step_addr }, "step", "test")
            end
            if path:find("MeleeAttack", 1, true) then
                return Result.ok({ addr = melee_addr }, "melee", "test")
            end
            return Result.err("missing", path, "test")
        end,
        address = function(_, obj)
            if type(obj) == "table" and obj.addr ~= nil then
                return Result.ok(obj.addr, "addr", "test")
            end
            return Result.err("missing", "addr", "test")
        end,
        method_object = function(_, actor, name)
            if name == "GetActionComponent"
                and type(actor) == "table"
                and actor.component ~= nil
            then
                return Result.ok(actor.component, name, "test")
            end
            return Result.err("missing", name, "test")
        end,
        is_valid = function(_, value)
            if value ~= nil then
                return Result.ok(true, "valid", "test")
            end
            return Result.err("invalid", "invalid", "test")
        end,
    }
    service.is_valid = function(_, value)
        return value ~= nil
    end

    -- Mounted context (ABI v2: 8 returns feed the bridge's cached-integer
    -- decision, so the context itself must carry flags and class slots).
    service.active = true
    service.state = HelicopterService.STATES.MOUNTED
    service.zoe = mounted_actor
    local active, component, mounted, launcher,
        slot_a, slot_b, slot_c, slot_d = service:action_gate_context()
    assert_equal(active, true, "mounted context is gate-active")
    assert_equal(component, 999,
        "mounted context reports Zoe's action component address")
    assert_equal(mounted, true, "the mounted flag is carried")
    assert_equal(launcher, false, "the launcher flag stays off")
    assert_equal(slot_a, step_addr, "step-left class fills slot one")
    assert_equal(slot_b, step_addr, "step-right class fills slot two")
    assert_equal(slot_c, melee_addr, "with-gun melee fills slot three")
    assert_equal(slot_d, melee_addr, "bare melee fills slot four")
    assert_true(service.action_gate_classes.ready,
        "the gate resolved at least one blocked class")

    -- E1' 이후 지상 런처 컨텍스트는 존재하지 않는다. 지상에서는 어떤
    -- 상태에서도 게이트가 닫혀 있어야 한다.
    service.state = HelicopterService.STATES.ABSENT
    service.zoe = nil
    active, component, mounted, launcher = service:action_gate_context()
    assert_equal(active, false,
        "ground combat never activates the action gate after E1-prime")
    assert_equal(launcher, false, "the launcher flag is permanently off")

    -- Neither context: the gate is closed.
    active, component = service:action_gate_context()
    assert_equal(active, false, "idle rifle combat leaves the gate closed")
    assert_equal(component, 0, "a closed gate reports no component")

    -- The gate telemetry surfaces as a log when enforcement counters grow
    -- (removals, purges, class matches) or when the gated component is
    -- first seen at the PlayAction hooks; hit-count growth alone stays
    -- silent so combat does not spam a line per pull. A closed gate still
    -- reports (the counters are the bridge's, not the context's).
    assert_equal(#stats_logs(), 0, "no telemetry means no stats log")
    service:action_gate_context(0, 0, 0, 0)
    assert_equal(#stats_logs(), 0, "all-zero counters stay silent")
    service:action_gate_context(0, 0, 5, 0)
    local first = stats_logs()
    assert_equal(#first, 1, "the first gated sighting is reported")
    assert_equal(first[1].fields.gated_play_actions, 5,
        "the sighting count rides along")
    service:action_gate_context(0, 0, 9, 0)
    assert_equal(#stats_logs(), 1, "hit growth alone is not repeated")
    service:action_gate_context(2, 0, 9, 1)
    local second = stats_logs()
    assert_equal(#second, 2, "removal growth is reported")
    assert_equal(second[2].fields.play_action_removals, 2,
        "the removal total is carried")
    assert_equal(second[2].fields.blocked_class_matches, 1,
        "the match total is carried")
    service:action_gate_context(2, 3, 9, 1)
    local third = stats_logs()
    assert_equal(#third, 3, "promotion purge growth is reported")
    assert_equal(third[3].fields.promotion_purges, 3,
        "the purge total is carried")
    service:action_gate_context(2, 3, 9, 1)
    assert_equal(#stats_logs(), 3, "unchanged counters are not repeated")
end

-- A reaction action that lands in the tick-suspended ActionsComp during a
-- mounted hit is recognized by its class tail and cancelled; the frozen
-- combat brain action is left alone. Character-action intruders are
-- preempted through the existing verified path.
do
    local service, root = new_fixture()
    service.active = true
    service.state = HelicopterService.STATES.MOUNTED
    local zoe = object("hit_cancel_zoe")
    service.zoe = zoe
    service.mounted_hit_log_budget = 6

    local ai_component = object("hit_cancel_ai_component")
    local intruder = object("hit_cancel_intruder")
    intruder.class = "BlueprintGeneratedClass /Game/Pal/Blueprint/Controller/"
        .. "AIAction/Reaction/BP_AIAction_Damage.BP_AIAction_Damage_C"
    ai_component.current_action = intruder
    ai_component.GetCurrentAction_BP = function(self)
        return self.current_action
    end
    local cancel_instigators = {}
    ai_component.AllCancelAction_Logic_HardScript_Reaction = function(
        self, instigator
    )
        cancel_instigators[#cancel_instigators + 1] = instigator
        self.current_action = nil
    end
    service.stopped_components.ai_actions = {
        component = ai_component,
        holder = "ride",
    }

    local character_component = object("hit_cancel_character_component")
    character_component.ActionIsEmpty = function()
        return true
    end
    service.zoe_action_component = function()
        return character_component
    end

    local result = service:cancel_mounted_hit_reaction_actions()
    assert_true(result.ok, "the mounted hit cancel pass completes")
    assert_equal(cancel_instigators[1], zoe,
        "the reaction intruder is cancelled with Zoe as Instigator")

    -- The frozen combat brain action is not an intruder.
    local brain = object("hit_cancel_brain")
    brain.class = "Class /Script/Pal.PalAIActionCombat_Standard"
    ai_component.current_action = brain
    service:cancel_mounted_hit_reaction_actions()
    assert_equal(#cancel_instigators, 1,
        "the frozen combat action is never cancelled by a hit")
end

-- Third-person control rotation is not necessarily the rendered camera ray.
-- The minigun therefore traces from PlayerCameraManager and immediately aims
-- its hidden muzzle transform at the visibility hit used by the reticle.
do
    local service = new_fixture()
    local player = object("camera_aim_player")
    local zoe = object("camera_aim_zoe")
    local controller_actor = object("camera_aim_controller_actor")
    local camera_manager = object("camera_aim_manager")
    camera_manager.GetCameraLocation = function()
        return { X = 10.0, Y = 20.0, Z = 30.0 }
    end
    camera_manager.GetCameraRotation = function()
        return { Pitch = 0.0, Yaw = 90.0, Roll = 0.0 }
    end
    local player_controller = object("camera_aim_player_controller")
    player_controller.PlayerCameraManager = camera_manager
    player_controller.GetControlRotation = function()
        return { Pitch = 0.0, Yaw = 0.0, Roll = 0.0 }
    end
    local trace = { calls = 0 }
    local system = object("camera_aim_kismet_system")
    system.LineTraceSingle = function(
        _, world_context, start_location, end_location, trace_channel,
        trace_complex, ignored, draw_debug, out_hit
    )
        trace.calls = trace.calls + 1
        trace.world_context = world_context
        trace.start_location = start_location
        trace.end_location = end_location
        trace.trace_channel = trace_channel
        trace.trace_complex = trace_complex
        trace.ignored = ignored
        trace.draw_debug = draw_debug
        out_hit.ImpactPoint = { X = 10.0, Y = 2020.0, Z = 30.0 }
        return true
    end
    service.player = player
    service.zoe = zoe
    service.controller_actor = controller_actor
    service.player_controller = player_controller
    service.kismet_system_default = function() return system end

    local snapshot = service:capture_view_snapshot()
    assert_equal(snapshot.rotation_source, "player_camera_manager",
        "the rendered camera rotation owns the machinegun ray")
    assert_true(math.abs(snapshot.direction.X) < 0.000001,
        "control yaw zero cannot pull the ray away from camera yaw 90")
    assert_true(math.abs(snapshot.direction.Y - 1.0) < 0.000001,
        "camera yaw 90 points the ray along positive Y")
    local aim_point, aim_source = service:trace_machinegun_aim_point(snapshot)
    assert_equal(aim_source, "camera_visibility_trace_hit",
        "the visibility hit, not an arbitrary far point, owns aim")
    assert_equal(aim_point.Y, 2020.0,
        "the exact center-ray impact point is retained")
    assert_equal(trace.world_context, player,
        "the player supplies the trace world context")
    assert_equal(#trace.ignored, 3,
        "player, Zoe and the ride controller are ignored by the ray")
    assert_equal(trace.trace_channel, 0,
        "the camera correction uses the visibility channel")

    local aim_mesh = object("camera_aim_mesh")
    aim_mesh.K2_SetWorldTransform = function(self, transform)
        self.transform = transform
        return true
    end
    service.mounted_machinegun_aim_mesh = aim_mesh
    service.machinegun_guide_location = function()
        return { X = 100.0, Y = 20.0, Z = 30.0 }
    end
    local aimed = service:update_mounted_machinegun_aim()
    assert_true(aimed,
        "the hidden muzzle transform follows the current trace hit")
    assert_equal(trace.calls, 2,
        "aim refresh performs a fresh trace instead of reusing a stale ray")
    assert_equal(aim_mesh.transform.Translation.X, 100.0,
        "the transform starts at the physical machinegun muzzle")
    assert_equal(service.view_snapshot.aim_point.Y, 2020.0,
        "the bonus rocket flies to the same point")
end

-- The gun is a component on Zoe with fixed damage and a fixed rhythm of 50 ms. The fire loop
-- turns every 20 ms and calls ShootBullet when a shot is due. Zoe's own weapon and ammunition
-- are never touched. The game's CurrentShootCount stays at zero although bullets are flying.
do
    local service, _, actions, ue = new_fixture()
    local zoe = object("direct_machinegun_zoe")
    local visual = object("direct_machinegun_visual")
    local socket_locations = {
        Mzl1_L = { X = 100, Y = -243, Z = 124 },
        Mzl1_R = { X = 100, Y = 243, Z = 124 },
    }
    visual.K2_GetComponentLocation = function()
        return { X = 100, Y = 0, Z = 0 }
    end
    visual.GetForwardVector = function()
        return { X = 1, Y = 0, Z = 0 }
    end
    visual.GetRightVector = function()
        return { X = 0, Y = 1, Z = 0 }
    end
    visual.GetUpVector = function()
        return { X = 0, Y = 0, Z = 1 }
    end
    visual.GetSocketTransform = function(_, socket_name)
        local location = socket_locations[tostring(socket_name)]
        if location == nil then return nil end
        return { Translation = location }
    end
    local ground_rifle = weapon_object(
        "direct_machinegun_ground_rifle",
        3,
        "BP_AssaultRifle_NPC_GrassBoss_C"
    )
    local generator = object("direct_machinegun_generator")
    generator.WeaponActorBP = ground_rifle
    generator.GenerateWeapn = function()
        error("direct mounted fire never generates a weapon")
    end
    zoe.WeaponGenerator = generator
    local stock_gun_mesh = object("stock_combat_heli_machinegun_mesh")
    local machinegun_setup_events = {}
    local aim_mesh = object("direct_machinegun_aim_mesh")
    aim_mesh.SetStaticMesh = function(self, mesh)
        self.StaticMesh = mesh
        machinegun_setup_events[#machinegun_setup_events + 1] = "mesh"
        return true
    end
    aim_mesh.DoesSocketExist = function(self, socket_name)
        self.checked_socket = tostring(socket_name)
        machinegun_setup_events[#machinegun_setup_events + 1] = "socket"
        return self.StaticMesh == stock_gun_mesh
            and self.checked_socket == "Socket_Muzzle"
    end
    aim_mesh.GetSocketTransform = function(self, socket_name, space)
        self.socket_transform_space = space
        assert_equal(tostring(socket_name), "Socket_Muzzle",
            "the stock front-gun muzzle socket is read")
        return {
            Translation = {
                X = 346.2220925094973,
                Y = 0.0,
                Z = 0.000002342849256819825,
            },
        }
    end
    aim_mesh.SetVisibility = function() end
    aim_mesh.SetHiddenInGame = function() end
    aim_mesh.SetCollisionEnabled = function() end
    aim_mesh.SetGenerateOverlapEvents = function() end
    aim_mesh.SetComponentTickEnabled = function() end
    aim_mesh.K2_SetWorldTransform = function(self, transform)
        self.transform = transform
        return true
    end
    aim_mesh.K2_DestroyComponent = function(self) self.valid = false end
    local rapid = object("direct_machinegun_component")
    rapid.pull_calls = 0
    rapid.release_calls = 0
    rapid.shoot_calls = 0
    rapid.CurrentShootCount = 0
    rapid.Const_ShootInterval = 0.05
    rapid.Const_WeaponDamage = 48
    rapid.Const_BulletSpeed = 30000.0
    rapid.Const_BulletAngle = 5.0
    rapid.SetGunMesh = function(self, mesh)
        self.GunMesh = mesh
        machinegun_setup_events[#machinegun_setup_events + 1] = "gun"
    end
    rapid.PullTrigger = function(self)
        self.pull_calls = self.pull_calls + 1
        self.IsShooting = true
    end
    rapid.ReleaseTrigger = function(self)
        self.release_calls = self.release_calls + 1
        self.IsShooting = false
        self.CurrentShootCount = 0
    end
    rapid.ShootBullet = function(self)
        self.shoot_calls = self.shoot_calls + 1
    end
    rapid.K2_DestroyComponent = function(self) self.valid = false end
    local rapid_class = object("direct_machinegun_class")
    local aim_class = object("direct_machinegun_aim_class")
    local add_count = 0
    zoe.AddComponentByClass = function(_, class)
        add_count = add_count + 1
        if class == aim_class then return aim_mesh end
        if class == rapid_class then return rapid end
        return nil
    end
    ue.static_find = function(_, path)
        if path == "/Script/Engine.StaticMeshComponent" then
            return Result.ok(aim_class, "found", "test")
        end
        if path == "/Game/Pal/Blueprint/Character/Machine/CombatHeli/"
            .. "TestMesh/CombatHeli_HeliMG.CombatHeli_HeliMG"
        then
            return Result.ok(stock_gun_mesh, "found", "test")
        end
        if path:find("BP_ZSFMountedMinigunComponent_C", 1, true) then
            return Result.ok(rapid_class, "found", "test")
        end
        return Result.err("missing", path, "test")
    end
    service.ensure_mounted_machinegun_component =
        HelicopterService.ensure_mounted_machinegun_component
    service.zoe = zoe
    service.helicopter_visual = visual
    local ready = service:ensure_mounted_machinegun_component()
    assert_true(ready, "the mod-local rapid-fire component is created")
    assert_equal(add_count, 2,
        "one hidden aim mesh and one rapid component are added")
    assert_equal(rapid.GunMesh, aim_mesh,
        "the rapid component reads the camera-oriented aim mesh")
    assert_equal(aim_mesh.StaticMesh, stock_gun_mesh,
        "the camera-oriented guide owns the stock hidden front-gun mesh")
    assert_equal(aim_mesh.checked_socket, "Socket_Muzzle",
        "the actual machine-gun muzzle socket is required")
    assert_equal(aim_mesh.socket_transform_space, 2,
        "muzzle verification reads the component-local socket offset")
    assert_equal(table.concat(machinegun_setup_events, ","),
        "mesh,socket,gun",
        "the stock mesh and muzzle are verified before SetGunMesh")
    assert_equal(rapid.Const_ShootInterval, 0.05,
        "the component contract runs at 1200 RPM")
    assert_equal(rapid.Const_WeaponDamage, 48,
        "per-shot damage is stronger than Zoe's stock 40")
    assert_equal(rapid.Const_BulletSpeed, 30000.0,
        "the current enemy-helicopter bullet speed is retained")
    assert_equal(rapid.Const_BulletAngle, 5.0,
        "the corrected reticle keeps five degrees of intentional spread")
    assert_equal(generator.WeaponActorBP, ground_rifle,
        "Zoe's generator-owned rifle is untouched")
    local minigun_guide = service:machinegun_guide_location()
    assert_equal(minigun_guide.Y, 0,
        "the stock front-gun guide remains centered laterally")
    assert_true(math.abs(minigun_guide.X - 340.5333727394957) < 0.0001,
        "the guide uses BP_CombatHeli's exact forward pivot offset")
    assert_true(math.abs(minigun_guide.Z - 59.38558602521957) < 0.0001,
        "the guide uses BP_CombatHeli's exact pivot height")
    local left_muzzle, left_name, left_index =
        service:current_rocket_muzzle()
    assert_equal(left_name, "Mzl1_L",
        "the first bonus rocket uses the left weapon station")
    assert_equal(left_muzzle.Y, -243,
        "the left rocket origin is physically left of the fuselage")
    service:advance_rocket_muzzle(left_index)
    local right_muzzle, right_name = service:current_rocket_muzzle()
    assert_equal(right_name, "Mzl1_R",
        "the next bonus rocket uses the right weapon station")
    assert_equal(right_muzzle.Y, 243,
        "the right rocket origin is physically right of the fuselage")
    service:advance_rocket_muzzle(2)
    assert_equal(select(2, service:current_rocket_muzzle()), "Mzl1_L",
        "actual rocket launches alternate back to the left station")
    service.state = HelicopterService.STATES.MOUNTED
    service.mounted_session = {
        phase = HelicopterService.STATES.MOUNTED,
        token = "direct-machinegun-session",
        combat_context_ready = true,
    }
    local machinegun_controller = object("direct_machinegun_controller")
    local machinegun_player_input = object("direct_machinegun_player_input")
    local mapped_fire_key_names = {
        "LeftMouseButton",
        "Gamepad_RightTrigger",
        "Gamepad_RightTrigger",
    }
    local active_fire_key_name = "Gamepad_RightTrigger"
    local held = true
    machinegun_controller.PlayerInput = machinegun_player_input
    machinegun_player_input.GetActionMappingByName = function(
        _,
        action_name,
        mappings
    )
        assert_equal(tostring(action_name), "WeaponUse",
            "mounted fire resolves the semantic WeaponUse action")
        for _, key_name in ipairs(mapped_fire_key_names) do
            mappings[#mappings + 1] = { Key = { KeyName = key_name } }
        end
    end
    machinegun_controller.IsInputKeyDown = function(_, key)
        return held and tostring(key.KeyName) == active_fire_key_name
    end
    service.player_controller = machinegun_controller
    local aim_updates, rocket_trials = 0, 0
    service.update_mounted_machinegun_aim = function()
        aim_updates = aim_updates + 1
        return true
    end
    service.try_bonus_rocket = function() rocket_trials = rocket_trials + 1 end
    service.start_machinegun_sound = function()
        return Result.ok(1, "sound_started", "test")
    end
    service.stop_machinegun_sound = function()
        return Result.ok(true, "sound_stopped", "test")
    end
    local fire_clock = 10.0
    service.clock_now = function() return fire_clock end
    assert_true(service:update_mounted_machinegun_input(10.0),
        "gamepad right trigger starts the direct Blueprint fire loop")
    assert_equal(table.concat(service.key_mappings.fire.keys, ","),
        "LeftMouseButton,Gamepad_RightTrigger",
        "duplicate mappings are removed without losing mouse or gamepad")
    assert_equal(rapid.pull_calls, 0,
        "the ineffective PullTrigger timer wrapper is never dispatched")
    local fire_key = "zsf_helicopter_machinegun_fire"
    local fire_entry = actions.entries[fire_key]
    assert_true(type(fire_entry) == "table" and fire_entry.looping == true,
        "one native game-thread loop owns the held trigger")
    assert_equal(fire_entry.delay_ms, 20,
        "the direct fire loop polls across each 50 ms shot deadline")
    for _ = 1, 150 do
        fire_clock = fire_clock + 0.02
        fire_entry.callback()
    end
    assert_equal(rapid.shoot_calls, 60,
        "three seconds invoke sixty real ShootBullet bodies")
    assert_equal(service.gun_fire.shots, 60, "the shots of one pull of the trigger are counted")
    assert_equal(aim_updates, 61, "the gun is aimed at the start and once for each shot")
    assert_equal(rapid.CurrentShootCount, 0,
        "the non-authoritative Blueprint counter may remain zero while firing")
    service:update_mounted_machinegun_input(10.05)
    assert_equal(rocket_trials, 0, "a bonus rocket is not tried for every shot")
    service:update_mounted_machinegun_input(10.1)
    assert_equal(rocket_trials, 1, "but ten times a second")
    assert_equal(aim_updates, 61, "the tick does not aim a second time")
    held = false
    assert_equal(service:update_mounted_machinegun_input(13.2), false,
        "mapped trigger release stops mounted fire")
    assert_equal(actions.entries[fire_key], nil,
        "input release cancels the 50 ms loop before teardown")
    fire_entry.callback()
    assert_equal(rapid.shoot_calls, 60,
        "a retired callback cannot fire after its scalar ownership is cleared")
    assert_true(rapid.release_calls >= 2,
        "initialization and input release both clear latent Blueprint state")

    active_fire_key_name = "LeftMouseButton"
    held = true
    fire_clock = 14.0
    assert_true(service:update_mounted_machinegun_input(14.0),
        "the mapped mouse button still starts a fresh loop")
    local counterless_entry = actions.entries[fire_key]
    for _ = 1, 6 do
        fire_clock = fire_clock + 0.02
        counterless_entry.callback()
    end
    assert_equal(rapid.shoot_calls, 62, "the gun fires on although the game counts no shot")
    assert_equal(service.gun_fire.failures, 0, "a shot that returns nothing is no failure")

    held = false
    service:update_mounted_machinegun_input(14.3)

    held = true
    fire_clock = 14.5
    assert_true(service:update_mounted_machinegun_input(14.5),
        "a delayed-frame test starts a fresh direct-fire loop")
    local delayed_entry = actions.entries[fire_key]
    fire_clock = 14.63
    delayed_entry.callback()
    assert_equal(rapid.shoot_calls, 64,
        "frame-delay compensation invokes two real ShootBullet bodies")
    held = false
    service:update_mounted_machinegun_input(14.64)

    mapped_fire_key_names = { "Gamepad_RightShoulder" }
    active_fire_key_name = "Gamepad_RightTrigger"
    held = true
    fire_clock = 15.0
    rapid.ShootBullet = function(self)
        self.shoot_calls = self.shoot_calls + 1
        error("simulated ShootBullet dispatch failure")
    end
    service.key_mappings.fire.refresh_at = 15.0
    assert_equal(service:update_mounted_machinegun_input(15.0), false,
        "after a change of the keys the old one no longer fires")
    active_fire_key_name = "Gamepad_RightShoulder"
    assert_true(service:update_mounted_machinegun_input(15.01),
        "the remapped WeaponUse key starts the dispatch-failure guard test")
    local failed_entry = actions.entries[fire_key]
    for _ = 1, 9 do
        fire_clock = fire_clock + 0.02
        failed_entry.callback()
    end
    assert_equal(rapid.shoot_calls, 67, "the gun gives up after three failed shots")
    assert_equal(service.gun_fire, nil, "and stops firing")
    assert_equal(actions.entries[fire_key], nil,
        "the failed direct-fire loop removes its native action")
    assert_true(service.gun_jammed, "it is not tried again while the key is held")
    assert_equal(service:update_mounted_machinegun_input(15.2), false,
        "holding the mapped input cannot restart a failed loop")
    assert_equal(actions.entries[fire_key], nil,
        "the fault latch prevents 100 ms restart churn")
    held = false
    service:update_mounted_machinegun_input(15.3)
    assert_equal(service.gun_jammed, false, "but after the key was released")
    mapped_fire_key_names = {}
    active_fire_key_name = "LeftMouseButton"
    held = true
    assert_equal(service:update_mounted_machinegun_input(16.1), false,
        "an empty action mapping fails closed without a physical-key fallback")
    held = false
    service:release_mounted_machinegun_context("unit_test")
    assert_equal(rapid.valid, false,
        "the transient rapid component is destroyed with the session")
    assert_equal(aim_mesh.valid, false,
        "the hidden aim mesh is destroyed with the session")
    assert_equal(generator.WeaponActorBP, ground_rifle,
        "teardown still leaves the ground rifle untouched")
end

-- Damage is no longer a Mod Options setting. Even if an obsolete persisted
-- value reaches the service, the sole fixed CDO remains attached and cannot
-- reset cadence by swapping damage-specific components.
do
    local service, _, _, ue = new_fixture()
    local zoe = object("fixed_machinegun_zoe")
    local visual = object("fixed_machinegun_visual")
    local aim_class = object("fixed_machinegun_aim_class")
    local rapid_class = object("fixed_machinegun_class")
    local stock_gun_mesh = object("fixed_stock_combat_heli_machinegun_mesh")
    local aim_mesh = object("fixed_machinegun_aim")
    local component = object("fixed_machinegun_component")
    local selected_class_paths = {}
    aim_mesh.SetStaticMesh = function(self, mesh)
        self.StaticMesh = mesh
        return true
    end
    aim_mesh.DoesSocketExist = function(self, socket_name)
        return self.StaticMesh == stock_gun_mesh
            and tostring(socket_name) == "Socket_Muzzle"
    end
    aim_mesh.GetSocketTransform = function(_, _, space)
        assert_equal(space, 2,
            "the fixed component verifies the local stock muzzle offset")
        return {
            Translation = {
                X = 346.2220925094973,
                Y = 0.0,
                Z = 0.000002342849256819825,
            },
        }
    end
    aim_mesh.SetVisibility = function() end
    aim_mesh.SetHiddenInGame = function() end
    aim_mesh.SetCollisionEnabled = function() end
    aim_mesh.SetGenerateOverlapEvents = function() end
    aim_mesh.SetComponentTickEnabled = function() end
    aim_mesh.K2_DestroyComponent = function(self) self.valid = false end
    component.Const_ShootInterval = 0.05
    component.Const_WeaponDamage = 48
    component.Const_BulletSpeed = 30000.0
    component.Const_BulletAngle = 5.0
    component.CurrentShootCount = 0
    component.SetGunMesh = function(self, mesh) self.GunMesh = mesh end
    component.ReleaseTrigger = function() end
    component.K2_DestroyComponent = function(self) self.valid = false end
    ue.static_find = function(_, path)
        if path == "/Script/Engine.StaticMeshComponent" then
            return Result.ok(aim_class, "found", "test")
        end
        if path == "/Game/Pal/Blueprint/Character/Machine/CombatHeli/"
            .. "TestMesh/CombatHeli_HeliMG.CombatHeli_HeliMG"
        then
            return Result.ok(stock_gun_mesh, "found", "test")
        end
        if path:match("BP_ZSFMountedMinigunComponent_C$") then
            selected_class_paths[#selected_class_paths + 1] = path
            return Result.ok(rapid_class, "found", "test")
        end
        return Result.err("missing", path, "test")
    end
    local add_count = 0
    zoe.AddComponentByClass = function(_, class)
        add_count = add_count + 1
        local added = class == aim_class and aim_mesh or class == rapid_class and component or nil
        if added ~= nil then added.valid = true end
        return added
    end
    service.ensure_mounted_machinegun_component =
        HelicopterService.ensure_mounted_machinegun_component
    service.zoe = zoe
    service.helicopter_visual = visual

    assert_true(service:ensure_mounted_machinegun_component(),
        "the sole fixed-damage Blueprint is created")
    assert_equal(add_count, 2,
        "the initial context creates exactly one aim mesh and one gun")
    assert_equal(aim_mesh.StaticMesh, stock_gun_mesh,
        "the reusable component retains the stock muzzle-bearing mesh")
    assert_equal(#selected_class_paths, 1,
        "only the unsuffixed generated class is resolved")
    assert_equal(selected_class_paths[1]:find("_D", 1, true), nil,
        "no damage-specific class suffix remains")

    assert_true(service:apply_user_tuning({ machinegun_damage = 800 }),
        "an obsolete persisted damage key is harmlessly ignored")
    assert_true(service:ensure_mounted_machinegun_component(),
        "the fixed component remains reusable after settings change")
    assert_equal(add_count, 2,
        "settings changes never recreate the gun or reset its cadence")
    assert_equal(service.mounted_machinegun_component, component,
        "the exact same component remains attached")
    service:release_mounted_machinegun_context("fixed_unit_test")
    assert_true(not component.valid and not aim_mesh.valid, "both parts go with the ride")

    -- Another muzzle or other values than the ones the mod was made for: no gun at all.
    local reports = 0
    service.logger.emit = function(_, level, event)
        if level == "ERROR" and event == "helicopter_machinegun_unavailable" then
            reports = reports + 1
        end
    end
    local socket = aim_mesh.GetSocketTransform
    for _, fault in ipairs({ "socket", "values" }) do
        aim_mesh.valid, component.valid = true, true
        aim_mesh.GetSocketTransform = fault == "socket"
            and function() return { Translation = { X = 0.0, Y = 0.0, Z = 0.0 } } end or socket
        component.Const_WeaponDamage = fault == "values" and 800 or 48
        for _ = 1, 3 do
            assert_equal(service:ensure_mounted_machinegun_component(), false,
                "a gun with another " .. fault .. " is not used")
        end
        assert_equal(aim_mesh.valid, false, "its hidden mesh is removed again")
        assert_equal(component.valid, fault == "socket", "and so is the gun, if it was made")
    end
    assert_equal(reports, 2, "each fault is reported once, not at every try")
end

-- Helicopter cancellation closes one active dodge but leaves the dodge
-- service installed for ordinary combat after the session.
do
    local service, root, actions, ue, hooks = new_fixture()
    local logger = { emit = function() end, result = function() end }
    local dodge = DodgeCounter.new(root, ue, logger, hooks, actions)
    root.dodge_counter.active = true
    local component = object("helicopter_cancel_action_component")
    local action = object("helicopter_cancel_roll")
    local cancel_calls = 0
    component.CancelAction = function(_, selected)
        assert_equal(selected, action, "the exact roll action is cancelled")
        cancel_calls = cancel_calls + 1
    end
    dodge.record = {
        action = action,
        action_component = component,
        action_id = 77,
        action_type = "BP_NPCActionStep_Right",
        direction = "RIGHT",
        grenade_spawned = false,
    }
    root.dodge_counter.action_id = 77
    root.dodge_counter.owner = "DODGE_COUNTER"
    root.dodge_counter.owner_count = 1
    root.dodge_counter.state = DodgeCounter.STATES.ROLLING
    assert_true(dodge:cancel_for_helicopter("test_helicopter_start").ok,
        "helicopter start cancels the active dodge")
    assert_equal(cancel_calls, 1, "the roll is cancelled once")
    assert_equal(dodge.record, nil, "the dodge record is closed")
    assert_equal(root.dodge_counter.active, true,
        "the dodge service remains installed")
    service.state = HelicopterService.STATES.APPROACHING
    assert_true(service:is_session_active(),
        "helicopter approach blocks new dodge actions")
    service.state = HelicopterService.STATES.ABSENT
    assert_equal(service:is_session_active(), false,
        "ordinary combat re-enables dodge selection")
end

-- Camera-relative nose turning is owned by the visual proxy Blueprint. The
-- high-frequency Lua loop must not poll movement keys or publish reflected
-- heading properties while mounted.
do
    local source = helicopter_source.text
    assert_equal(source:find("update_mounted_visual_heading", 1, true), nil,
        "mounted Lua no longer owns visual heading")
    assert_equal(source:find("bTurnToVisualHeading", 1, true), nil,
        "mounted Lua does not publish a reflected heading latch")
    assert_equal(source:find("VisualHeadingRotation", 1, true), nil,
        "mounted Lua does not publish reflected camera yaw")
end

-- Native Ride removes Zoe from the holder's deployed slot. The exact rider
-- marker wins over a stale controller cache. A missing marker ends the ride at
-- once. When the marker cannot be read, the game's other answers have to last
-- for the bounded grace interval before teardown.
do
    local service, root = new_fixture()
    local zoe = object("mounted_observe_zoe")
    local rider = object("mounted_observe_rider")
    local controller = object("mounted_observe_controller")
    local proxy = object("mounted_observe_proxy")
    local marker = object("mounted_observe_marker")
    local riding = true
    local now = 10.0
    local readable = true
    rider.GetRideMarker = function()
        if not readable then error("no marker function") end
        return riding and marker or nothing()
    end
    rider.IsRiding = function() return riding end
    controller.IsRiding = function() return false end
    service.active = true
    service.state = HelicopterService.STATES.MOUNTED
    service.zoe = zoe
    service.rider_component = rider
    service.ride_marker = marker
    service.player_controller = controller
    service.controller_actor = proxy
    service.context_actor_generation = root.actor_generation
    service.clock_now = function() return now end
    root.zoe.deployment_active = false
    service.ensure_partner_component = function()
        return Result.ok(true, "partner_current", "test")
    end
    local teardown_reason = nil
    service.force_teardown = function(_, reason)
        teardown_reason = reason
    end

    service.player, service.helicopter_actor = object("mounted_observe_player"), proxy
    service.context_deployment_serial = root.deployment_serial
    root.observation_context = { zoe_actor = zoe }
    for _, name in ipairs({
        "check_mounted_health", "clear_mounted_interact_disable_flags",
        "ensure_ride_interact_enabled", "maybe_emit_mounted_interact_census",
        "sync_mounted_pawn_heading", "try_prepare_mounted_combat_context",
        "update_mounted_interact_adapter",
        "update_mounted_machinegun_input", "update_partner_summon_hold_fallback",
        "update_teleport_guard",
    }) do
        service[name] = function() return false end
    end

    assert_true(service:observe({ zoe_actor = zoe }).ok,
        "mounted observation succeeds while holder reports inactive")
    assert_true(service:tick().ok, "the mounted tick is serviced")
    assert_equal(teardown_reason, nil,
        "exact rider marker overrides the stale controller cache")

    readable, riding = false, false
    service:tick()
    assert_equal(teardown_reason, nil,
        "one answer without a readable marker remains inside the ride-loss grace")
    now = 10.2
    service:tick()
    assert_equal(teardown_reason, nil,
        "a wrong answer in the middle of a fight does not eject the player")
    now = 10.31
    service:tick()
    assert_equal(teardown_reason, "native_ride_lost",
        "a lasting answer tears down after the bounded grace")

    teardown_reason, readable, riding = nil, true, true
    now = 11.0
    service:tick()
    assert_equal(teardown_reason, nil, "the marker is there again: the ride goes on")
    riding = false
    now = 11.1
    service:tick()
    assert_equal(teardown_reason, "native_ride_lost",
        "a missing marker ends the ride at once")
end

-- A destroyed helicopter keeps its session until it is over, even when Zoe is no
-- longer in the observer/holder context.
do
    local service, root = new_fixture()
    local proxy = object("destroyed_proxy")
    service.active = true
    service.state = HelicopterService.STATES.DESTROYED
    service.controller_actor = proxy
    service.context_actor_generation = root.actor_generation
    root.zoe.deployment_active = false
    local teardown_reason = nil
    service.force_teardown = function(_, reason)
        teardown_reason = reason
    end

    local observed = service:observe(nil)
    assert_true(observed.ok, "missing Zoe context is accepted")
    assert_equal(observed.code, "helicopter_session_open",
        "the open session reports its dedicated observation state")
    assert_equal(teardown_reason, nil,
        "the destroyed helicopter is not torn down as a world loss")
end

-- Mounted health monitoring is read-only. Damage is reduced by exactly one
-- selected path, with no immortality flag and no delayed HP refund.
do
    local service = new_fixture()
    local zoe = object("protected_zoe")
    local hp = parameter("protected_hp", 1000)
    service.active = true
    service.state = HelicopterService.STATES.MOUNTED
    service.zoe = zoe
    hp.IsImmortality = false

    hp.hp = 950
    assert_equal(service:read_hp_raw(hp), 950,
        "health polling observes actual 50 percent combat damage")
    hp.hp = 850
    assert_equal(service:read_hp_raw(hp), 850,
        "environment or status damage is never refunded by polling")
    assert_equal(hp.IsImmortality, false,
        "health polling never makes mounted Zoe immortal")
end

-- Zoe keeps her normal damage collision while mounted, but her capsule must
-- not shorten the player's stock spring-arm camera. Only ECC_Camera is ignored
-- for the mounted session and the exact previous response is restored.
do
    local service = new_fixture()
    local zoe = object("zoe")
    local capsule = object("zoe_capsule")
    local response = 2
    capsule.GetCollisionResponseToChannel = function(_, channel)
        assert_equal(channel, 4, "camera uses ECC_Camera")
        return response
    end
    capsule.SetCollisionResponseToChannel = function(_, channel, value)
        assert_equal(channel, 4, "only ECC_Camera is changed")
        response = value
    end
    service.zoe = zoe
    service.capsule_component = function(_, actor)
        assert_equal(actor, zoe, "Zoe owns the temporary camera response")
        return capsule
    end
    assert_true(service:ignore_zoe_camera_collision(),
        "mounted Zoe camera response is ignored")
    assert_equal(response, 0, "Zoe ignores the camera trace while mounted")
    assert_true(service:restore_zoe_camera_collision(),
        "Zoe camera response restores on dismount")
    assert_equal(response, 2, "the exact pre-mount response is restored")
end

-- Source architecture uses an Actor visual proxy and has no enemy CombatHeli,
-- independent Character controller, runtime CDO write, or manual flight path.
do
    local source = helicopter_source.text
    for _, forbidden in ipairs({
        "BP_CombatHeli_C",
        "stock_helicopter",
        "DeathDamage_ForSelfDestruct",
        "native_character_fallback",
        "CameraActor",
        "CombatHeli_HeliBody.CombatHeli_HeliBody",
        "AutopilotTarget",
        "AutopilotActive",
        "RuntimeHelicopter",
        "BP_ZSFHelicopterFlightController",
        "suppress_partner_cooldown_ui",
        "restore_partner_cooldown_ui",
    }) do
        assert_equal(source:find(forbidden, 1, true), nil,
            "removed legacy dependency: " .. forbidden)
    end
    local _, panel_refresh_calls =
        source:gsub("self:refresh_native_partner_panel%(", "")
    assert_equal(panel_refresh_calls, 1,
        "only a late partner component may refresh the stock panel")
    assert_true(source:find(
        "/Game/Mods/ZoeSupportFire/Helicopter/BP_ZSFHelicopterVisualProxy",
        1,
        true
    ) ~= nil, "Lua resolves the dedicated visual proxy")
    assert_true(source:find("SK_AttackHelicopter.SK_AttackHelicopter", 1, true)
        ~= nil, "production helicopter skeletal mesh is reused")
    assert_true(source:find("AS_AttackHelicopter.AS_AttackHelicopter", 1, true)
        ~= nil, "production helicopter animation is reused")
    assert_true(source:find(
        "CombatHeli_HeliMG.CombatHeli_HeliMG",
        1,
        true
    ) ~= nil, "the stock hidden front-gun mesh supplies its real muzzle")
    assert_true(source:find(
        "T_ZoeAttackHelicopter_B_pink.T_ZoeAttackHelicopter_B_pink",
        1,
        true
    ) ~= nil, "Zoe's dedicated helicopter body texture is loaded")
    assert_true(source:find("actor.bArrived = false", 1, true) ~= nil
        and source:find("actor.FlightMode = FLIGHT_MODE.APPROACH", 1, true)
            ~= nil,
        "Blueprint owns per-frame summon approach movement")
    for _, code in ipairs({
        "class_load_failed",
        "begin_spawn_failed",
        "finish_spawn_failed",
        "post_spawn_invalid",
        "duplicate_detected",
    }) do
        assert_true(source:find(code, 1, true) ~= nil,
            "spawn diagnostics include " .. code)
    end
    local approach = helicopter_source.method(
        "update_approach"
    )
    assert_true(approach ~= nil, "approach state function is present")
    assert_equal(approach:find("K2_SetActor", 1, true), nil,
        "Lua approach polling never writes a transform")
    assert_equal(approach:find("teleport", 1, true), nil,
        "Lua approach polling never teleports the proxy")
    assert_equal(source:find("sync_mounted_view_heading", 1, true), nil,
        "Lua never forces the mounted player or Zoe root rotation")
    assert_equal(source:find(
        "actor:K2_SetActorRotation(rotation, true)",
        1,
        true
    ), nil, "native Ride remains the sole owner of character root rotation")
    assert_equal(source:find("is_observed_zoe_active", 1, true), nil,
        "resummon never probes a cached Zoe UObject for live activity")
    assert_equal(source:find("GetActiveActorFlag", 1, true), nil,
        "the helicopter service leaves activity observation to the observer")
    assert_equal(source:find("settle_visual_restore_for_resummon", 1, true),
        nil, "resummon never cancels a pending visibility restore")
    local destroy_proxy = helicopter_source.method("destroy_proxy_actor")
    local destroyed_at = assert(destroy_proxy:find(
        "actor:K2_DestroyActor()", 1, true
    ), "one place destroys the helicopter")
    for _, use in ipairs({ "is_valid", "quiesce", "actor%.", "actor:" }) do
        assert_equal(destroy_proxy:find(use, destroyed_at + 8), nil,
            "the destroyed helicopter is not used again: " .. use)
    end
    for _, name in ipairs({
        "on_recall", "update_retirement", "forget_deployment", "finish_session",
    }) do
        assert_equal(helicopter_source.method(name)
            :find("K2_DestroyActor", 1, true), nil,
            name .. " has no second way to destroy the helicopter")
    end
    local map_retirement = helicopter_source.method(
        "retire_map_loading_session_references"
    )
    assert_true(map_retirement ~= nil,
        "the exact LoadMapPre retirement boundary is present")
    local callbacks_retired = map_retirement:find(
        "self:retire_all_callbacks()", 1, true
    )
    local fields_emptied = map_retirement:find(
        "self:empty_world_fields()", 1, true
    )
    assert_true(callbacks_retired ~= nil and fields_emptied ~= nil
            and callbacks_retired < fields_emptied,
        "callbacks on their way are stopped before their records are dropped")
    for _, forbidden_cleanup_scan in ipairs({
        "function HelicopterService:find_session_actors",
        "function HelicopterService:find_proxy_actors",
        "function HelicopterService:proxy_actor_count",
    }) do
        assert_equal(source:find(forbidden_cleanup_scan, 1, true), nil,
            "retired proxies are never rediscovered: "
                .. forbidden_cleanup_scan)
    end
    assert_true(source:find("proxy_cleanup_release_tick", 1, true) ~= nil,
        "a pure next-tick fence separates proxy destruction and respawn")
    local resummon_dispatch = helicopter_source.method(
        "try_dispatch_resummon"
    )
    assert_true(resummon_dispatch ~= nil,
        "the bounded resummon dispatcher is present")
    assert_equal(resummon_dispatch:find("begin_proxy_cleanup", 1, true), nil,
        "resummon cannot restart cleanup on a retired wrapper")
    assert_true(source:find("/Script/Pal.PalRiderComponent", 1, true) ~= nil,
        "stock RiderComponent owns boarding")
    assert_true(source:find("/Script/Pal.PalRideMarkerComponent", 1, true)
        ~= nil, "the stock reflected RideMarker class is required")
    assert_true(source:find(
        "self:get_component(self.zoe, RIDE_MARKER_COMPONENT_CLASS)",
        1,
        true
    ) ~= nil, "an existing compatible marker is reused first")
    assert_true(source:find("helicopter_ride_marker_create_failed", 1, true)
        ~= nil, "a stock Zoe receives one bounded marker creation attempt")
    assert_true(source:find('"AddComponentByClass"', 1, true) ~= nil,
        "the missing stock marker is created through the reflected component API")
    assert_true(source:find("marker.RidePositionType = 2", 1, true) ~= nil,
        "the transient marker selects the stock BiggerHorseRide pose")
    -- RideMarker cleanup interoperability is behaviorally covered by
    -- p3_helicopter_ride_marker_compatibility_test.lua, including cleared Rider
    -- wrappers, native dismount callbacks, and borrowed component ownership.
    assert_true(source:find("marker:K2_DestroyComponent(marker)", 1, true)
        ~= nil, "transient marker ownership ends at session teardown")
    assert_true(source:find("rider:Ride(marker, true)", 1, true) ~= nil,
        "boarding uses the native Pal ride call")
    assert_true(source:find("helicopter_native_ride_confirmed", 1, true)
        ~= nil, "the installed runtime can prove native ride activation")
    assert_true(source:find('"GetOffFromPal"', 1, true) ~= nil,
        "dismount uses PalUtility's stock GetOffSupportPal path")
    assert_true(source:find('"GetAIActionComponent"', 1, true) ~= nil,
        "mounted isolation targets Zoe's native AI action component")
    local _, ai_switches = source:gsub('"SetActiveAI"', "")
    assert_true(ai_switches == 1 and helicopter_source.method("put_zoe_away")
        :find('"SetActiveAI"', 1, true) ~= nil,
        "a ride never switches Zoe's AI off, only a recall during one does")
    assert_true(source:find('"GetRiderCharacter"', 1, true) ~= nil,
        "dismount uses the controller's authoritative rider actor")
    assert_equal(source:find("teleport_for_dismount", 1, true), nil,
        "dismount never relocates Zoe from Lua")
    assert_equal(source:find("dismount_drop_height", 1, true), nil,
        "obsolete artificial drop height is absent")
    assert_equal(source:find("MOVEMENT_MODE_FALLING", 1, true), nil,
        "dismount never forces a Lua falling mode")
    assert_true(source:find(
        '"SetOtomoCollisionProfile",',
        1,
        true
    ) ~= nil, "dismount applies PalUtility's stock deployed-Pal profile")
    assert_true(source:find("self.zoe:SetActiveCollisionMovement(true)", 1, true)
        ~= nil, "dismount activates Pal collision movement")
    assert_equal(source:find(
        "COLLISION_ENABLED_QUERY_AND_PHYSICS",
        1,
        true
    ), nil, "obsolete manual capsule mode is absent")
    assert_equal(source:find("AdjustActorToFloor", 1, true), nil,
        "dismount never forces a terrain or seabed floor snap")
    assert_equal(source:find("player_dismount_water_state", 1, true), nil,
        "dismount has no Lua water-state branch")
    assert_equal(source:find("GetOff(true, true)", 1, true), nil,
        "the non-stock no-animation-cancel pair is absent")
    assert_equal(source:find(
        "self.zoe:SetActorEnableCollision(false)",
        1,
        true
    ), nil, "dismount never makes Zoe collisionless")
    for _, unsafe_return_effect in ipairs({
        "ReturnToBallEmissive",
        "BP_ReturnPalEffect",
        '"StartReturn"',
        "AddVisualEffect_Local",
        "RemoveVisualEffect_Local",
    }) do
        assert_equal(source:find(unsafe_return_effect, 1, true), nil,
            "unsafe stock return effect is absent: " .. unsafe_return_effect)
    end
    for _, removed in ipairs({
        "InputSubsystemRef",
        "AimPitch",
        "activate_flying_mount_camera",
        "update_aim_camera",
        "restore_player_camera",
    }) do
        assert_equal(source:find(removed, 1, true), nil,
            "discarded independent ride path is absent: " .. removed)
    end
end

-- The real stock Zoe actor receives one stock marker for the mounted session.
-- MovementType is switched to Fly only for the mounted interval and restored
-- on dismount.
do
    local source = helicopter_source.text
    assert_true(source:find("create_session_ride_marker", 1, true) ~= nil,
        "the transient stock RideMarker has one exact discovery boundary")
    assert_true(source:find("destroy_session_ride_marker", 1, true) ~= nil,
        "session teardown destroys only a marker created by this session")
    assert_true(source:find('owner = "zoe_instance"', 1, true) ~= nil,
        "transient RideMarker ownership is explicitly instance-scoped")
    assert_equal(source:find("marker.WeaponActor", 1, true), nil,
        "boarding does not depend on a custom unique-ride weapon")
    assert_equal(source:find("ZOE_RIDE_SHOOTER_PACKAGE", 1, true), nil,
        "boarding never creates a second Shooter component")
    assert_true(source:find("static_parameter.MovementType = 1", 1, true)
        ~= nil, "mounted session enables stock flying-Pal movement")
    local ride_call = assert(source:find("return rider:Ride(marker, true)", 1,
        true), "native Ride call exists")
    local tuning_call = assert(source:find(
        "self:apply_zoe_flight_tuning(zoe_movement)", 1, true),
        "post-Ride flight tuning exists")
    assert_true(tuning_call > ride_call,
        "speed caps are applied only after native Ride initialization")
    assert_equal(source:find("SetVelocityInLocalSpace", 1, true), nil,
        "flight acceleration never uses a Lua velocity write")
    assert_true(source:find(
        "movement.FlySpeed_Default = flight_speed",
        1,
        true
    ) ~= nil, "normal speed updates the cache GetMaxSpeed actually reads")
    assert_true(source:find(
        "movement.FlySprintSpeed_Default = sprint_speed",
        1,
        true
    ) ~= nil, "Shift speed updates the cache GetMaxSpeed actually reads")
    assert_true(source:find("create_session_partner_component", 1, true)
        ~= nil, "missing stock partner component is instance-scoped")
    assert_true(source:find("destroy_session_partner_component", 1, true)
        ~= nil, "partner component references have one teardown boundary")
end

-- Exercise the actual UI getters in every supported language without tables.
require("tests.p3_helicopter_text_route_test")

-- The stock controller request remains primary. A narrow summon-only fallback
-- shares the mounted short-interact mapping resolver and never assumes a
-- physical keyboard key.
do
    local source = helicopter_source.text
    local runtime_source = assert(io.open("zsf/runtime.lua", "rb")):read("*a")
    assert_true(source:find(
        'path = "/Script/Pal.PalInteractComponent:StartTriggerInteract"',
        1,
        true
    ) ~= nil, "ordinary player interaction has an exact cancellation hook")
    assert_true(source:find(
        "GetInputKeyTimeDown",
        1,
        true
    ) ~= nil, "the adapter verifies engine-reported hold duration")
    assert_true(source:find("partner_hold_seconds = 0.65", 1, true) ~= nil,
        "short-interact versus partner-hold threshold is explicit")
    assert_true(source:find("OnStartCoopRequest", 1, true) ~= nil,
        "the stock partner request remains the primary helicopter input")
    assert_equal(source:find("update_partner_hold_adapter", 1, true), nil,
        "the obsolete physical-key helicopter adapter stays absent")
    assert_true(source:find(
        "update_partner_summon_hold_fallback", 1, true
    ) ~= nil, "the exact-context mapped summon repair is present")
    assert_true(source:find(
        "mapped_partner_summon_hold_fallback", 1, true
    ) ~= nil, "the mapped fallback has a distinct observable source")
    assert_true(source:find("IsGliding", 1, true) ~= nil,
        "summon input fails closed while a stock glide is active")
    for _, forbidden_glider_mutation in ipairs({
        "CancelGliding",
        "SetGliderVisibility",
        "SetGliderDisbleFlag",
    }) do
        assert_equal(source:find(forbidden_glider_mutation, 1, true), nil,
            "ZSF never mutates stock glider state: "
                .. forbidden_glider_mutation)
    end
    assert_true(source:find("GetActionMappingByName", 1, true) ~= nil
        and source:find('"Coop", "ReloadAndCoop"', 1, true) ~= nil,
        "short interaction resolves keyboard, gamepad and remapped keys")
    assert_true(source:find("PRIMARY_INTERACT_ACTION_TYPE = 1", 1, true)
        ~= nil, "Interact1 is named as the reflected enum ABI")
    assert_equal(source:find('component:PullTrigger()', 1, true), nil,
        "the direct ShootBullet loop never starts the Blueprint timer")
    assert_equal(source:find(
        'self.ue:method(component, "PullTrigger"', 1, true
    ), nil, "the Blueprint timer has no reflected-call entry point")
    assert_true(source:find("partner_interaction_latched", 1, true) ~= nil,
        "native delivery suppresses only its matching mapped-input cycle")
    assert_true(source:find(
        "ensure_single_zoe_partner_component",
        1,
        true
    ) ~= nil, "deploy preparation is narrow and idempotent")
    assert_true(source:find(
        '"/Game/Mods/ZoeSupportFire/Helicopter/"',
        1,
        true
    ) ~= nil and source:find(
        '"BP_ZoePartnerSkillParameterComponent"',
        1,
        true
    ) ~= nil, "the custom component subclass has an exact cooked path")
    assert_true(source:find('"SetName"', 1, true) ~= nil,
        "the pre-hook only links the PalSchema row name")
    assert_equal(source:find("OnActivatedAsPartner", 1, true), nil,
        "Lua never replays vanilla partner activation")
    assert_equal(source:find("refresh_partner_skill_ui", 1, true), nil,
        "normal deployment never forces a HUD refresh")
    assert_true(source:find("CallOnToggleExecute_ToAll", 1, true) ~= nil,
        "dismount publishes toggle-off without native cooldown")
    assert_true(source:find("set_partner_toggle_ui_state", 1, true) ~= nil,
        "the stock toggle presentation follows the ride lifecycle")
    assert_true(source:find(
        "self.partner_component.bIsExecuting = false",
        1,
        true
    ) ~= nil, "the riding toggle never enters zero-second execution")
    assert_equal(source:find("MOUNTED_MACHINE_GUN_SKILL_SLOT_ID", 1, true), nil,
        "Weapon_Use slot is never relabeled as the machine gun")
    assert_true(source:find("update_mounted_machinegun_input", 1, true)
        ~= nil and source:find('"WeaponUse"', 1, true) ~= nil,
        "the mapped WeaponUse action drives the independent rapid component")
    assert_true(source:find("mounted_machinegun_fire_input_down", 1, true)
        ~= nil, "the 20 ms loop samples only the resolved action-key cache")
    assert_equal(source:find("maintain_passengers", 1, true), nil,
        "passenger visibility is not rewritten by the stable service tick")
    assert_true(runtime_source:find(
        "weapon_service_suspended_for_helicopter",
        1,
        true
    )
        ~= nil, "ordinary weapon observation pauses during helicopter sessions")
    assert_equal(source:find("MACHINEGUN_DAMAGE_VARIANTS", 1, true), nil,
        "damage-specific Blueprint classes are fully retired")
    assert_equal(source:find("%s_D%03d", 1, true), nil,
        "no runtime damage-class suffix can recreate the component")
    assert_true(source:find(
        "MACHINEGUN_FIXED_DAMAGE = 48", 1, true
    ) ~= nil, "the sole Zoe-only Blueprint has fixed damage 48")
    assert_true(source:find(
        'stats_source = "blueprint_cdo_fixed"', 1, true
    ) ~= nil, "mounted stats come from the sole fixed Blueprint CDO")
    assert_true(source:find(
        "machinegun_shoot_interval = 0.05", 1, true
    ) ~= nil, "the fixed Blueprint cadence is 1200 RPM")
    assert_true(source:find(
        "machinegun_bullet_angle = 5.0", 1, true
    ) ~= nil, "Blueprint retains five degrees of controlled spread")
    assert_true(source:find('manager:GetCameraRotation()', 1, true) ~= nil,
        "the rendered camera owns the center ray")
    assert_true(source:find('system:LineTraceSingle(', 1, true) ~= nil,
        "the reticle ray resolves an actual visibility hit")
    assert_true(source:find("MACHINEGUN_FIRE_KEY", 1, true) ~= nil,
        "mounted fire has an independently cancellable loop key")
    assert_equal(source:find(
        'firing_route = "mod_local_blueprint_stock_timer"', 1, true
    ), nil, "the proven-nonfiring PullTrigger timer route stays retired")
    assert_equal(source:find(
        'ExecuteUbergraph_BP_CombatHeliRpidWeaponComponent', 1, true
    ), nil, "Lua never dispatches a numeric Blueprint entry point")
    assert_equal(source:find(
        '"GetBulletShootRootLocation"', 1, true
    ), nil, "Lua no longer calculates a custom machine-gun shot direction")
    assert_equal(source:find("suspend_zoe_native_combat", 1, true), nil,
        "mounting never freezes Zoe's native combat action tree")
    assert_equal(source:find(
        "terminate_native_weapon_use_child_before_ride",
        1,
        true
    ), nil, "the unrelated dummy Weapon Use action is never terminated")
    assert_equal(source:find(
        '"TerminateCurrentActionByClass"',
        1,
        true
    ), nil, "Ride does not mutate Zoe's native action tree")
    assert_equal(source:find("SetupUniqueWeapon", 1, true), nil,
        "Lua never manually sets up the authored unique-ride weapon")
    assert_equal(source:find("BP_UniqueRideWeapon_Minigun", 1, true), nil,
        "the helicopter never equips Grizzbolt's temporary minigun")
    assert_equal(source:find('zsf_helicopter_zoe_shooter_restore', 1, true),
        nil, "GetOff has no delayed rifle-state reset")
    assert_equal(source:find('ShooterStateLease.capture', 1, true), nil,
        "the retired PalShooter weapon-state lease is absent")
    assert_equal(source:find('target_direction_restore_armed', 1, true), nil,
        "helicopter teardown never restores an unowned ballistic direction")
    assert_equal(source:find("bIsDisableShootingTemporarily", 1, true), nil,
        "the game's own shooting switch is never written")
    assert_true(source:find(
        'mounted_ride_loss_timeout_seconds = 0.3', 1, true
    ) ~= nil, "transient Ride cache loss has one bounded grace interval")
    assert_true(source:find('DISMOUNTING = "DISMOUNTING"', 1, true) ~= nil,
        "unconfirmed GetOff retains a dedicated fail-closed state")
    assert_equal(source:find("partner_component:OnExec()", 1, true), nil,
        "permanent rides never enter the native timed execution lifecycle")
    assert_equal(source:find("partner_component:Start()", 1, true), nil,
        "permanent rides never start a zero-second partner timer")
    assert_equal(source:find("partner_component:Stop()", 1, true), nil,
        "helicopter service never starts native zero-second cooldown")
    assert_equal(source:find("CallOnCoolDownCompleted_ToAll", 1, true), nil,
        "the service does not repair a cooldown it never starts")
    assert_equal(source:find(
        'PalPartnerSkillParameterComponent:IsCoolDown',
        1,
        true
    ), nil, "the service does not override stock cooldown queries")
    assert_equal(source:find("self:schedule_tick(1)", 1, true), nil,
        "contextual input never replaces the stable EngineTick action")
    assert_true(source:find("self.actions:schedule_loop(", 1, true) ~= nil,
        "helicopter owns one native looping action")
    assert_equal(source:find(
        "shooter.WalkSpeedMultiplierInAim = 1.0",
        1,
        true
    ), nil, "the direct component never mutates retired Shooter aim tuning")
    assert_true(source:find("refresh_mounted_machinegun_text", 1, true)
        ~= nil, "the mounted RMB guide is relabeled as machine-gun fire")
    assert_true(source:find("WBP_PalSkillEntry_Aim", 1, true) ~= nil,
        "only the RMB Aim guide is selected for relabeling")
    assert_true(source:find("entry:SetSkillText(text_value)", 1, true) ~= nil,
        "the localized machine-gun label is applied to the Aim guide")
    for _, untouched_ui_token in ipairs({
        "hide_mounted_key_guide_waza_entries",
        "restore_mounted_key_guide_waza_entries",
        "WBP_PalSkillEntry_1",
        "WBP_PalSkillEntry_2",
        "WBP_PalSkillEntry_3",
    }) do
        assert_equal(source:find(untouched_ui_token, 1, true), nil,
            "stock mounted skill guide remains untouched: "
                .. untouched_ui_token)
    end
    for _, native_skill_token in ipairs({
        "on_active_skill_can_use",
        "install_active_skill_boundary",
        "PalActiveSkillSlot:CanUse",
    }) do
        assert_equal(source:find(native_skill_token, 1, true), nil,
            "native mounted skills are never blocked: " .. native_skill_token)
    end
    for _, forbidden_input_token in ipairs({
        "RegisterKeyBindAsync",
        "partner_key_pending",
        "partner_start_queued",
        "human_partner_direct_f_press",
        "human_partner_engine_hold",
        "settle_partner_toggle_ready",
        "partner_key_press_deduplicated",
        "IsOtomoPartnerSkillCanTrigger",
        "OnOtomo_LongPressed",
        "on_otomo_trigger_eligibility_query",
        "native_otomo_long_press",
        "OnLongPressedCoopButton",
        "on_coop_long_press",
        "native_coop_long_press",
    }) do
        assert_equal(source:find(forbidden_input_token, 1, true), nil,
            "obsolete global F path is removed: " .. forbidden_input_token)
    end
    assert_true(source:find(
        '".BP_PalPlayerController_C:OnStartCoopRequest"',
        1,
        true
    ) ~= nil, "gamepad uses the stock child-controller request boundary")
    assert_equal(source:find(
        'path = "/Script/Pal.PalPartnerSkillParameterComponent:OnExec"',
        1,
        true
    ), nil, "the downstream timed execution boundary stays unhooked")
    assert_true(source:find(
        "dispatch_pending_native_partner_request",
        1,
        true
    ) ~= nil, "native requests enter the stable helicopter tick")
    assert_true(source:find('"native_partner_skill_request"', 1, true)
        ~= nil, "native and keyboard input share the toggle dispatcher")
    assert_true(source:find(
        'path = "/Script/Pal.PalUIUtility:GetPartnerSkillName"',
        1,
        true
    ) ~= nil, "the cached stock GrassBoss UI result has one narrow hook")
    -- 0.8.13: 강제 기입 훅이 문화 불변 단일 문자열 대신 게임 언어
    -- 판독(partner_skill_texts)을 쓴다. 한국어 표는 상수로 남는다.
    assert_true(source:find('name = "헬기 탑승"', 1, true) ~= nil,
        "the Korean display name stays in the language table")
    assert_true(source:find("partner_skill_texts", 1, true) ~= nil,
        "the UI bridge resolves text by game language")
    assert_true(source:find("GetCurrentLanguage", 1, true) ~= nil,
        "the language is read from the stock internationalization library")
    assert_true(source:find(
        'if character_id ~= "GrassBoss" then',
        1,
        true
    ) ~= nil, "the UI bridge cannot change any other character")
    assert_equal(source:find('type(ftext)', 1, true), nil,
        "callable reflected FText is not rejected by any Lua type check")
end

-- The optional native bridge can suppress hit reactions on matching builds.
-- The required HP multiplier is also applied through the reflected stock
-- character parameter so version drift cannot leave Zoe unprotected.
do
    local source = assert(io.open(
        "../NativeBridge/zoe_damage_bridge.cpp",
        "rb"
    )):read("*a")
    for _, expected in ipairs({
        "kBlowAttackOffset = 0x0D",
        "kLeanBackOffset = 0x0E",
        "kBlowVelocityOffset = 0x10",
        "kEffectType1Offset = 0x90",
        "kEffectType2Offset = 0x9C",
        "kDamageReactionOffset = 0xD4",
        "kCameraShakeOffset = 0xD9",
        "kForceRagdollSizeOffset = 0xDA",
        "kStatusIdOffset = 0x118",
        "kHumanStunOffset = 0x125",
    }) do
        assert_true(source:find(expected, 1, true) ~= nil,
            "shipping damage layout includes " .. expected)
    end
    assert_true(source:find(
        "suppress_helicopter_damage_reaction",
        1,
        true
    ) ~= nil, "mounted reaction suppression is installed")
    assert_true(source:find(
        "restore_helicopter_damage_reaction",
        1,
        true
    ) ~= nil, "caller damage info is restored")
    assert_true(source:find(
        "kMountedDamagePercent = 50",
        1,
        true
    ) ~= nil, "mounted Zoe damage multiplier is 50 percent")
    assert_true(source:find(
        "scale_mounted_damage(native_damage, percent)",
        1,
        true
    ) ~= nil, "native damage is scaled before stock HP processing")
    assert_true(source:find(
        "bytes + kNativeDamageOffset",
        1,
        true
    ) ~= nil, "caller native damage field is restored")
    for _, abi_token in ipairs({
        "ZSF_NativeDamageRouteV2",
        "ZSF_NativeDamageDecisionV2",
        "DamageRoute::Foreign",
        "DamageRoute::Zoe",
        "DamageRoute::MountedZoe",
        "DamageDecision::Pass",
        "DamageDecision::Mounted",
        "DamageDecision::Reject",
    }) do
        assert_true(source:find(abi_token, 1, true) ~= nil,
            "native ABI V2 includes " .. abi_token)
    end
    assert_equal(source:find(
        "ZSF_NativeIsMountedHelicopterDamage",
        1,
        true
    ), nil, "the legacy mounted-damage Lua callback is removed")
    assert_equal(source:find(
        "ZSF_NativeShouldRejectDamage",
        1,
        true
    ), nil, "the legacy full-wrapper damage ABI is removed")

    local entry_start = assert(source:find(
        "void __fastcall damage_entry_hook",
        1,
        true
    ))
    local entry_finish = assert(source:find(
        "bool write_absolute_jump",
        entry_start,
        true
    ))
    local entry_source = source:sub(entry_start, entry_finish - 1)
    local route_position = assert(entry_source:find(
        "lua_damage_route(defender)",
        1,
        true
    ))
    local attacker_position = assert(entry_source:find(
        "&attacker",
        1,
        true
    ))
    assert_true(route_position < attacker_position,
        "foreign actors exit before attacker fields are inspected")
    assert_equal(entry_source:find("auto_construct_object", 1, true), nil,
        "the damage entry hot path never constructs a foreign UObject wrapper")

    local update_start = assert(source:find(
        "void on_update() override",
        1,
        true
    ))
    local update_finish = assert(source:find(
        "using UE4SSLifecycle::on_lua_start;",
        update_start,
        true
    ))
    local update_source = source:sub(update_start, update_finish - 1)
    assert_true(update_source:find(
        "g_ready_notified.load(std::memory_order_acquire)",
        1,
        true
    ) ~= nil, "ready native updates take an atomic fast return")
    assert_equal(update_source:find("prune_", 1, true), nil,
        "native on_update performs no token maintenance")
    assert_equal(source:find("kCannotKillOffset", 1, true), nil,
        "reduced damage can still legitimately down Zoe")

    local service_source = helicopter_source.text
    assert_true(service_source:find(
        "tonumber(values.helicopter_zoe_damage_reduction) or 0.5",
        1,
        true
    ) ~= nil, "stock reflected mounted-damage multiplier is required")
    assert_equal(service_source:find("parameter.IsImmortality = true", 1, true),
        nil, "mounted sessions never force Zoe immortality")
    assert_equal(service_source:find("parameter:AddHP", 1, true), nil,
        "mounted health polling never refunds damage")
end

-- The helicopter service owns one native game-thread loop only while Zoe is
-- deployed or a session has pending work. Recall returns it to true dormancy;
-- redeploy installs exactly one fresh native loop.
do
    local service, root, actions, ue = new_fixture()
    service.active = true
    service.clock_now = function()
        return 10.0
    end
    root.zoe.deployment_active = false
    service.state = HelicopterService.STATES.ABSENT
    local dormant = service:schedule_tick_driver()
    assert_true(dormant.ok and dormant.value == false,
        "absent Zoe keeps the helicopter driver dormant")
    assert_equal(actions.entries.zsf_helicopter_tick, nil,
        "absent Zoe registers no ten-hertz callback")
    assert_equal(actions.loop_registrations, 0,
        "startup dormancy creates no native callback")

    root.zoe.deployment_active = true
    root.observation_context = {
        zoe_actor = object("tick_zoe"),
    }
    service.ensure_partner_component = function(self)
        self.context_actor_generation = root.actor_generation
        self.context_deployment_serial = root.deployment_serial
        return Result.ok(true, "partner_current", "test")
    end
    assert_true(service:observe(root.observation_context).ok,
        "Zoe lifecycle observation wakes the helicopter driver")
    local loop_entry = actions.entries.zsf_helicopter_tick
    assert_equal(loop_entry.delay_ms, 100,
        "deployed Zoe keeps the established ten-hertz game-thread tick")
    assert_equal(loop_entry.looping, true,
        "the ten-hertz action uses native loop ownership")
    assert_equal(actions.loop_registrations, 1,
        "one native callback is registered")
    service.update_approach = function() end
    service.state = HelicopterService.STATES.APPROACHING
    assert_true(service:tick().ok, "active flight loop iteration succeeds")
    assert_equal(actions.entries.zsf_helicopter_tick, loop_entry,
        "approach watchdog runs at ten hertz")
    assert_equal(actions.loop_registrations, 1,
        "active flight creates no successor callback")

    service.state = HelicopterService.STATES.ABSENT
    root.zoe.deployment_active = false
    root.observation_context = nil
    assert_true(service:observe(nil).ok,
        "recall observation returns the helicopter driver to sleep")
    assert_equal(actions.entries.zsf_helicopter_tick, nil,
        "recalled Zoe leaves no ten-hertz callback")
    assert_equal(root.helicopter.tick_driver, "dormant",
        "recalled Zoe publishes the dormant driver state")
    assert_equal(root.helicopter.tick_halt_count, 1,
        "the active loop is halted exactly once")

    root.zoe.actor_address = "tick_zoe"
    service.post_dismount_reboard_lease = {
        runtime_generation = root.runtime_generation,
        actor_generation = root.actor_generation,
        deployment_serial = root.deployment_serial,
        zoe_address = "tick_zoe",
        session_token = nil,
    }
    assert_true(service:wake_tick_driver("post_dismount_reboard").ok,
        "post-dismount lease keeps F-input sampling available")
    assert_equal(actions.loop_registrations, 2,
        "the exact reboard lease wakes one loop")
    service:clear_post_dismount_reboard_lease("test_complete")
    assert_true(service:tick().ok,
        "expired reboard lease lets the driver return to sleep")
    assert_equal(actions.entries.zsf_helicopter_tick, nil,
        "no loop survives after the reboard lease is cleared")

    root.zoe.deployment_active = true
    root.observation_context = { zoe_actor = object("tick_zoe_redeployed") }
    assert_true(service:observe(root.observation_context).ok,
        "redeployed Zoe wakes the helicopter driver")
    assert_equal(actions.loop_registrations, 3,
        "redeploy registers exactly one replacement loop")
    assert_equal(root.helicopter.tick_wake_count, 3,
        "deploy, exact reboard lease, and redeploy are the only driver wakes")

    local statics = object("gameplay_statics")
    statics.GetTimeSeconds = function()
        return 12.5
    end
    local static_find_count = 0
    ue.static_find = function()
        static_find_count = static_find_count + 1
        return Result.ok(statics, "found", "test")
    end
    service.clock_now = nil
    service.gameplay_statics = nil
    service.player = object("player")
    assert_equal(service:clock_now(), 12.5, "engine clock is available")
    assert_equal(service:clock_now(), 12.5, "engine clock stays available")
    assert_equal(static_find_count, 1,
        "GameplayStatics is resolved once per world")

    local component_class = object("cached_component_class")
    local resolved_component = object("cached_component")
    local component_class_find_count = 0
    ue.static_find = function(_, path)
        component_class_find_count = component_class_find_count + 1
        return Result.ok(component_class, path, "test")
    end
    local component_owner = object("component_owner")
    component_owner.GetComponentByClass = function(_, class)
        assert_equal(class, component_class,
            "cached UClass is supplied to component lookup")
        return resolved_component
    end
    service.component_class_cache = {}
    assert_equal(service:get_component(component_owner, "Test.Component"),
        resolved_component, "component resolves through its UClass")
    assert_equal(service:get_component(component_owner, "Test.Component"),
        resolved_component, "component UClass is reused")
    assert_equal(component_class_find_count, 1,
        "component UClass is resolved once instead of once per 10 Hz lookup")

    local component = parameter("player_parameter", 1000)
    local parameter_lookup_count = 0
    service.parameter = function()
        parameter_lookup_count = parameter_lookup_count + 1
        return component
    end
    service.player_parameter = nil
    assert_equal(service:cached_parameter(service.player, "player_parameter"),
        component, "parameter component is resolved")
    assert_equal(service:cached_parameter(service.player, "player_parameter"),
        component, "parameter component is reused")
    assert_equal(parameter_lookup_count, 1,
        "parameter component is resolved once per session")
end

print("PASS p3_helicopter_service_test")
