package.path = "./?.lua;./?/init.lua;" .. package.path

local HelicopterService = require("zsf.helicopter.service")
local DodgeCounter = require("zsf.combat.dodge_counter")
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

local function object(address)
    return {
        address = address,
        valid = true,
        GetAddress = function(self)
            return self.address
        end,
        IsValid = function(self)
            return self.valid
        end,
    }
end

local function weapon_object(address, weapon_type, generated_class_name)
    local value = object(address)
    local class = object(address .. "_class")
    class.GetFullName = function()
        return "BlueprintGeneratedClass /Game/Test."
            .. (generated_class_name or (address .. "_C"))
    end
    value.WeaponType = weapon_type
    value.GetClass = function()
        return class
    end
    value.GetFullName = function()
        return "PalWeaponBase /Game/Test." .. address
    end
    -- 실물 PalWeaponBase 는 항상 이 멤버를 가진다(값 nil = 미초기화가
    -- 0.8.20 크래시 게이트의 봉쇄 신호). 정착 완료 무기를 기본형으로.
    value.ownWeaponDynamicData = { RemainingBullets = 0 }
    return value
end

local function located_object(address, location)
    local value = object(address)
    value.location = location
    value.K2_GetActorLocation = function(self)
        return {
            X = self.location.X,
            Y = self.location.Y,
            Z = self.location.Z,
        }
    end
    return value
end

local function parameter(address, hp)
    local value = object(address)
    value.hp = hp
    value.IsImmortality = false
    value.AdditionalEnemyReceiveDamageRate = 1.0
    value.sp = 5000
    value.max_sp = 5000
    value.bIsInfinitySP = false
    value.IsSPOverheat = false
    value.IsOverrideTarget = false
    value.OverrideTargetLocation = { X = 0, Y = 0, Z = 0 }
    value.override_target_clear_calls = 0
    value.GetHP = function(self)
        return { Value = self.hp }
    end
    value.SetHP = function(self, fixed)
        self.hp = math.max(0, fixed.Value)
    end
    value.AddHP = function(self, fixed)
        self.hp = math.max(0, self.hp + fixed.Value)
    end
    value.GetSP = function(self)
        return { Value = self.sp }
    end
    value.GetMaxSP = function(self)
        return { Value = self.max_sp }
    end
    value.SetSP = function(self, fixed)
        self.sp = fixed.Value
    end
    value.ResetSP = function(self)
        self.sp = self.max_sp
    end
    value.SetIsOverrideTarget = function(self, enabled)
        self.IsOverrideTarget = enabled
        if enabled == false then
            self.override_target_clear_calls =
                self.override_target_clear_calls + 1
        end
    end
    value.GetOverrideTargetLocation_ConsiderRide = function(self)
        return {
            X = self.OverrideTargetLocation.X,
            Y = self.OverrideTargetLocation.Y,
            Z = self.OverrideTargetLocation.Z,
        }
    end
    value.SetOverrideTargetLocation = function(self, target_location)
        self.OverrideTargetLocation = {
            X = target_location.X,
            Y = target_location.Y,
            Z = target_location.Z,
        }
        self.override_target_location_set_calls =
            (self.override_target_location_set_calls or 0) + 1
    end
    return value
end

local function new_fixture()
    local root = {
        active = true,
        actor_generation = 1,
        performance_metrics_enabled = true,
        runtime_generation = 1,
        next_action_sequence = 0,
        zoe = { deployment_active = true },
    }
    function root:next_action_id()
        self.next_action_sequence = self.next_action_sequence + 1
        return self.next_action_sequence
    end
    function root:make_actor_token(action_id)
        return {
            runtime_generation = self.runtime_generation,
            actor_generation = self.actor_generation,
            action_id = action_id,
        }
    end
    function root:make_runtime_token(action_id)
        return {
            runtime_generation = self.runtime_generation,
            action_id = action_id,
        }
    end
    function root:validate_token()
        return Result.ok(true, "token_current", "test")
    end

    local actions = { entries = {}, loop_registrations = 0 }
    function actions:schedule(key, delay_ms, token, callback)
        self.entries[key] = {
            callback = callback,
            delay_ms = delay_ms,
            token = token,
        }
        return Result.ok(true, "scheduled", key)
    end
    function actions:schedule_unique(key, delay_ms, token, callback)
        if self.entries[key] ~= nil then
            return Result.ok(false, "already_scheduled", key)
        end
        return self:schedule(key, delay_ms, token, callback)
    end
    function actions:schedule_loop(key, delay_ms, token, callback)
        if self.entries[key] ~= nil then
            return Result.ok(false, "already_scheduled", key)
        end
        self.loop_registrations = self.loop_registrations + 1
        self.entries[key] = {
            callback = callback,
            delay_ms = delay_ms,
            looping = true,
            token = token,
        }
        return Result.ok(true, "loop_scheduled", key)
    end
    function actions:cancel(key)
        local present = self.entries[key] ~= nil
        self.entries[key] = nil
        return Result.ok(present, "cancelled", key)
    end

    local ue = {
        api = {},
        input_subsystem = object("input_subsystem"),
    }
    function ue:is_valid(value)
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
    function ue:find_first(class_name)
        return Result.ok(self.input_subsystem, class_name, "test")
    end
    function ue:static_find(path)
        return Result.err("missing", path, "test")
    end
    function ue:load_asset(path)
        return Result.ok(true, path, "test")
    end
    function ue:load_packaged_object(path, asset_name)
        return Result.err("missing", path .. "." .. asset_name, "test")
    end
    function ue:method(value, method_name, validator, ...)
        local method = value and value[method_name]
        if type(method) ~= "function" then
            return Result.err("missing", method_name, "test")
        end
        local ok, returned = pcall(method, value, ...)
        if not ok then
            return Result.err("call_failed", returned, "test")
        end
        if validator ~= nil and validator(returned) ~= true then
            return Result.err("verification_failed", method_name, "test")
        end
        return Result.ok(returned, method_name, "test")
    end
    function ue:method_object(value, method_name, ...)
        local called = self:method(value, method_name, nil, ...)
        if not called.ok or called.value == nil then
            return Result.err("nil", method_name, "test")
        end
        return called
    end
    function ue:member(value, member_name)
        if value == nil or value[member_name] == nil then
            return Result.err("missing", member_name, "test")
        end
        return Result.ok(value[member_name], member_name, "test")
    end
    function ue:text(value)
        return Result.ok(tostring(value), "text", "test")
    end
    function ue:describe_object(value)
        return {
            address = value and tostring(value.address) or "unavailable",
            class = value and (value.class or "unavailable") or "unavailable",
            full_name = value
                and (value.full_name or tostring(value.address)) or "unavailable",
        }
    end

    local logger = {
        emit = function() end,
        result = function() end,
    }
    local hooks = { entries = {} }
    function hooks:register_hook(key, path, before, after)
        if self.entries[key] ~= nil then
            return Result.err("duplicate_registration", key, "test_hook")
        end
        self.entries[key] = {
            path = path,
            before = before,
            after = after,
        }
        return Result.ok(
            { before_id = before and key .. "_before" or nil,
                after_id = after and key .. "_after" or nil },
            "registered",
            "test_hook"
        )
    end
    function hooks:unregister(key)
        local present = self.entries[key] ~= nil
        self.entries[key] = nil
        return Result.ok(present, present and "removed" or "not_registered",
            "test_hook")
    end
    local service = HelicopterService.new(root, ue, logger, hooks, actions)
    -- Most service tests exercise Ride ownership independently of runtime
    -- stock-class loading. Dedicated tests below call the class method
    -- directly and prove the transient rapid-fire component end to end.
    service.ensure_mounted_machinegun_component = function()
        return true, "machinegun_component_test_ready"
    end
    return service, root, actions, ue, hooks
end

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

-- A fresh game owns no proxy and completes an empty cleanup without consulting
-- FindAllOf. Startup must never rediscover a stale wrapper from an older root.
do
    local service, root, _, ue = new_fixture()
    local scans = 0
    service.clock_now = function() return 10.0 end
    ue.api.FindAllOf = function()
        scans = scans + 1
        error("empty cleanup must not scan the global object array")
    end

    assert_equal(service:begin_proxy_cleanup(nil, "service_start"), true,
        "an empty fresh world completes startup cleanup")
    assert_equal(service.proxy_cleanup_pending, false,
        "nil FindAllOf does not leave a phantom cleanup lease")
    assert_equal(service.proxy_cleanup_blocked, false,
        "nil FindAllOf cannot block the first summon")
    assert_equal(root.helicopter.proxy_cleanup_successes, 1,
        "fresh-world cleanup completion is observable")
    assert_equal(scans, 0, "empty startup cleanup performs no UObject scan")
end

-- K2_DestroyActor is a one-way lifetime boundary. The wrapper is hidden,
-- detached and disabled before the one destroy dispatch, then a pure one-tick
-- fence releases cleanup without waiting for UObject GC or scanning the class.
do
    local service, root, _, ue = new_fixture()
    local now = 20.0
    service.clock_now = function() return now end
    local parent = object("proxy_parent")
    local proxy_root = object("retired_proxy_root")
    local proxy = object("retired_proxy")
    proxy.RootComponent = proxy_root
    proxy.attached = true
    proxy.hidden = false
    proxy.collision = true
    proxy.tick_enabled = true
    proxy.destroy_calls = 0
    proxy.destroy_dispatched = false
    local post_destroy_accesses = 0
    local original_is_valid = ue.is_valid
    ue.is_valid = function(self, value)
        if value == proxy and proxy.destroy_dispatched then
            post_destroy_accesses = post_destroy_accesses + 1
            return Result.err(
                "post_destroy_access",
                "retired proxy wrapper was accessed",
                "test"
            )
        end
        return original_is_valid(self, value)
    end
    proxy.SetActorHiddenInGame = function(self, hidden)
        self.hidden = hidden
    end
    proxy.SetActorEnableCollision = function(self, enabled)
        self.collision = enabled
    end
    proxy.SetActorTickEnabled = function(self, enabled)
        self.tick_enabled = enabled
    end
    proxy.K2_DetachFromActor = function(self)
        self.attached = false
    end
    proxy.GetAttachParentActor = function(self)
        return self.attached and parent or nil
    end
    proxy_root.K2_DetachFromComponent = function()
        proxy.attached = false
    end
    proxy.K2_DestroyActor = function(self)
        self.destroy_calls = self.destroy_calls + 1
        self.destroy_dispatched = true
    end
    local class_scans = 0
    ue.api.FindAllOf = function()
        class_scans = class_scans + 1
        error("retired proxy wrappers must never be rediscovered")
    end

    assert_equal(service:begin_proxy_cleanup(proxy, "test_retire"), false,
        "an initially surviving proxy remains under cleanup ownership")
    assert_equal(proxy.hidden, true,
        "a surviving proxy is hidden before destroy verification")
    assert_equal(proxy.collision, false,
        "a surviving proxy cannot retain collision")
    assert_equal(proxy.tick_enabled, false,
        "a surviving proxy cannot remain in mounted Blueprint tick")
    assert_equal(proxy.attached, false,
        "a surviving proxy is detached from Zoe immediately")
    assert_equal(service.proxy_cleanup_pending, true,
        "one tick separates the retired proxy from a replacement spawn")
    assert_equal(proxy.destroy_calls, 1,
        "the proxy receives exactly one destroy dispatch")

    now = 20.11
    assert_equal(service:update_proxy_cleanup(now), false,
        "the same service tick cannot release the destroy fence")
    assert_equal(proxy.destroy_calls, 1,
        "the pure fence never redispatches destroy")
    service.tick_serial = service.tick_serial + 1
    now = 20.22
    assert_true(service:update_proxy_cleanup(now),
        "cleanup completes on the next service tick without waiting for GC")
    assert_equal(service.proxy_cleanup_pending, false,
        "verified destruction releases the cleanup lease")
    assert_equal(service.proxy_cleanup_blocked, false,
        "successful bounded cleanup permits a later summon")
    assert_equal(root.helicopter.proxy_cleanup_successes, 1,
        "fenced cleanup completion is observable")
    assert_equal(class_scans, 0,
        "cleanup never scans the global proxy class after destroy")
    assert_equal(post_destroy_accesses, 0,
        "no UObject operation occurs after K2_DestroyActor")
end

-- Only a failed K2_DestroyActor dispatch retains the still-live, already inert
-- wrapper for bounded retry. Once a retry dispatch succeeds, the reference is
-- dropped before the one-tick fence and is never touched again.
do
    local service, root, _, ue = new_fixture()
    local now = 30.0
    service.clock_now = function() return now end
    local proxy = object("retry_proxy")
    proxy.SetActorHiddenInGame = function() end
    proxy.SetActorEnableCollision = function() end
    proxy.SetActorTickEnabled = function() end
    proxy.K2_DetachFromActor = function() end
    proxy.GetAttachParentActor = function() return nil end
    local destroy_calls = 0
    local destroy_dispatched = false
    local post_destroy_accesses = 0
    local original_is_valid = ue.is_valid
    ue.is_valid = function(self, value)
        if value == proxy and destroy_dispatched then
            post_destroy_accesses = post_destroy_accesses + 1
            return Result.err("post_destroy_access", "retired", "test")
        end
        return original_is_valid(self, value)
    end
    proxy.K2_DestroyActor = function()
        destroy_calls = destroy_calls + 1
        if destroy_calls == 1 then
            error("injected dispatch failure")
        end
        destroy_dispatched = true
    end

    assert_equal(service:begin_proxy_cleanup(proxy, "retry_test"), false,
        "a failed destroy dispatch retains bounded cleanup ownership")
    assert_equal(service.proxy_cleanup_actor, proxy,
        "only the pre-boundary wrapper is retained for retry")
    now = 30.11
    assert_equal(service:update_proxy_cleanup(now), false,
        "a successful retry starts the pure next-tick fence")
    assert_equal(service.proxy_cleanup_actor, nil,
        "the wrapper is dropped immediately after successful dispatch")
    service.tick_serial = service.tick_serial + 1
    now = 30.22
    assert_true(service:update_proxy_cleanup(now),
        "the successful retry releases cleanup on the next tick")
    assert_equal(destroy_calls, 2,
        "only the failed dispatch and one successful retry occur")
    assert_equal(post_destroy_accesses, 0,
        "the successful retry wrapper is never accessed again")
    assert_equal(root.helicopter.proxy_cleanup_failures, 0,
        "a recovered dispatch does not enter the hard-stop state")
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

-- The synchronous deploy pre-hook attaches exactly one custom component and
-- only sets its PalSchema row name. Vanilla activation owns the rest.
do
    local service, root, actions = new_fixture()
    local zoe = object("zoe")
    zoe.GetFullName = function()
        return "BP_NPC_GrassBoss_C /Game/Test.zoe"
    end
    local player = object("player")
    local controller = object("player_controller")
    player.GetController = function() return controller end
    local holder = object("holder")
    holder.TryGetOwnerControlledCharacter = function() return player end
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
        accept_lifecycle_context = function(_, observed, active)
            root.zoe.deployment_active = active
            return Result.ok(observed, "accepted", "test")
        end,
    }
    service.active = true
    service:on_otomo_active_changing(holder, zoe, true)
    assert_equal(component.name, "ZoeSupportFire", "partner skill row name")
    assert_equal(service.partner_component_created, true,
        "the custom live-instance component is tracked")
    assert_equal(actions.entries.zsf_helicopter_ui_refresh_first, nil,
        "normal deployment never schedules a HUD refresh")
    service:on_otomo_active_changed(holder, zoe, true)
    service:observe_partner_after_vanilla_activation(zoe, true)
    assert_equal(root.helicopter.partner_skill_ready, true,
        "native active envelope does not block summon readiness")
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
    assert_true(service:suppress_mounted_partner_component_tick(),
        "confirmed mount can suspend inherited partner component Tick")
    assert_equal(component.component_tick_enabled, false,
        "only the mounted interval suppresses partner component Tick")
    assert_equal(root.helicopter.partner_component_tick_suspensions, 1,
        "partner component Tick lease is acquired exactly once")
    service.state = HelicopterService.STATES.RETURNING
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

-- The authored custom component starts with Tick disabled. A mount must never
-- turn that native default on merely because there is no lease to restore.
do
    local service, root = new_fixture()
    local component = object("already_idle_partner_component")
    component.component_tick_enabled = false
    component.IsComponentTickEnabled = function(self)
        return self.component_tick_enabled
    end
    component.SetComponentTickEnabled = function(self, enabled)
        self.component_tick_enabled = enabled
    end
    service.zoe = object("already_idle_partner_zoe")
    service.partner_component = component
    service.state = HelicopterService.STATES.MOUNTED
    assert_true(service:suppress_mounted_partner_component_tick(),
        "an already-disabled partner component satisfies mounted isolation")
    assert_equal(service.mounted_partner_component_tick_snapshot, nil,
        "an already-disabled component creates no restoration lease")
    assert_true(service:restore_mounted_partner_component_tick("test_idle"),
        "an absent Tick lease restores as a no-op")
    assert_equal(component.component_tick_enabled, false,
        "cleanup never enables an authored-disabled component")
    assert_equal(root.helicopter.partner_component_tick_already_disabled, 1,
        "the native idle state is observable")
end

-- Zoe's ordinary follow/combat action tree has no mounted authority. Its
-- native component Tick is leased off without deactivating the AI controller,
-- and an authored-disabled component is never enabled by cleanup.
do
    local service, root = new_fixture()
    local zoe = object("ai_tick_zoe")
    local controller = object("ai_tick_controller")
    local component = object("ai_tick_component")
    component.component_tick_enabled = true
    component.IsComponentTickEnabled = function(self)
        return self.component_tick_enabled
    end
    component.SetComponentTickEnabled = function(self, enabled)
        self.component_tick_enabled = enabled
    end
    -- The live BP_MonsterAIController_Otomo exposes ActionsComp directly; it
    -- does not implement the assumed GetAIActionComponent accessor.
    controller.ActionsComp = component
    zoe.GetController = function()
        return controller
    end
    service.zoe = zoe
    service.state = HelicopterService.STATES.MOUNTED

    assert_true(service:suppress_mounted_ai_action_component_tick(),
        "confirmed mount can suspend Zoe AI action component Tick")
    assert_equal(component.component_tick_enabled, false,
        "mounted interval pauses only the AI action component")
    assert_equal(root.helicopter.ai_action_component_tick_isolated, true,
        "AI action Tick lease is visible while mounted")
    assert_equal(root.helicopter.ai_action_component_tick_suspensions, 1,
        "AI action Tick lease is acquired exactly once")
    assert_true(service:restore_mounted_ai_action_component_tick("test_return"),
        "AI action Tick lease restores")
    assert_equal(component.component_tick_enabled, true,
        "the exact pre-mount AI action Tick state is restored")
    assert_equal(root.helicopter.ai_action_component_tick_restores, 1,
        "AI action Tick lease restores exactly once")

    component.component_tick_enabled = true
    assert_true(service:suppress_mounted_ai_action_component_tick(),
        "a second mount acquires the renewable AI action guard")
    component.component_tick_enabled = true
    assert_true(service:enforce_mounted_ai_action_component_tick(
        "engine_reenabled"
    ), "an engine-side Tick reset is disabled again")
    assert_equal(component.component_tick_enabled, false,
        "the mounted guard repairs a re-enabled AI action Tick")
    assert_equal(root.helicopter.ai_action_component_tick_reapplications, 1,
        "AI action Tick reapplication is observable")
    assert_true(service:restore_mounted_ai_action_component_tick(
        "second_return"
    ), "the renewed AI action guard restores")

    component.component_tick_enabled = false
    assert_true(service:suppress_mounted_ai_action_component_tick(),
        "an authored-disabled AI action component satisfies isolation")
    assert_true(type(service.mounted_ai_action_component_tick_snapshot)
            == "table",
        "an authored-disabled component records its false baseline")
    assert_true(service:restore_mounted_ai_action_component_tick("test_idle"),
        "an authored-disabled AI action baseline restores")
    assert_equal(component.component_tick_enabled, false,
        "cleanup never enables an authored-disabled AI action component")
    assert_equal(root.helicopter.ai_action_component_tick_already_disabled, 1,
        "the native disabled AI action state is observable")
end

-- Combat can replace Zoe's AI controller/component during a long Ride. The
-- previous exact lease is restored and the replacement is disabled without
-- ever deactivating either controller actor.
do
    local service, root = new_fixture()
    local zoe = object("ai_replacement_zoe")
    local first_controller = object("ai_replacement_controller_1")
    local second_controller = object("ai_replacement_controller_2")
    local first_component = object("ai_replacement_component_1")
    local second_component = object("ai_replacement_component_2")
    for _, component in ipairs({ first_component, second_component }) do
        component.component_tick_enabled = true
        component.IsComponentTickEnabled = function(self)
            return self.component_tick_enabled
        end
        component.SetComponentTickEnabled = function(self, enabled)
            self.component_tick_enabled = enabled
        end
    end
    first_controller.ActionsComp = first_component
    second_controller.ActionsComp = second_component
    local active_controller = first_controller
    zoe.GetController = function() return active_controller end
    service.zoe = zoe
    service.state = HelicopterService.STATES.MOUNTED

    assert_true(service:suppress_mounted_ai_action_component_tick("first"),
        "the first AI action component is guarded")
    active_controller = second_controller
    assert_true(service:suppress_mounted_ai_action_component_tick(
        "replacement"
    ), "a replacement AI action component is guarded")
    assert_equal(first_component.component_tick_enabled, true,
        "the retired component receives its exact original Tick state")
    assert_equal(second_component.component_tick_enabled, false,
        "the replacement component is disabled while mounted")
    assert_equal(root.helicopter.ai_action_component_replacements, 1,
        "the controller/component replacement is observable")
    assert_true(service:restore_mounted_ai_action_component_tick("return"),
        "the replacement lease restores")
    assert_equal(second_component.component_tick_enabled, true,
        "the active replacement component restores on dismount")
end

-- The native Zoe deploy boundary publishes an already-prepared component in
-- the same callback. Recall hides it without destroying the Zoe-owned object.
do
    local service, root, actions = new_fixture()
    local zoe = object("lifecycle_zoe")
    local component = object("prepared_partner_component")
    local context = {
        zoe_actor = zoe,
        trainer = object("lifecycle_player"),
        controller = object("lifecycle_controller"),
    }
    local lifecycle_calls = 0
    root.zoe.deployment_active = false
    root.observation_context = context
    root.observer = {
        accept_lifecycle_context = function(_, observed, active)
            assert_equal(observed, context, "current lifecycle context")
            lifecycle_calls = lifecycle_calls + 1
            root.zoe.deployment_active = active
            return Result.ok(context, "lifecycle_accepted", "test")
        end,
    }
    service.active = true
    service.zoe = zoe
    service.partner_component = component
    service.partner_component_verified = true
    service.partner_component_deployment_active = false
    root.helicopter.partner_component_prepared = true

    service:on_otomo_active_changed(object("holder"), zoe, true)
    assert_equal(lifecycle_calls, 1,
        "deploy state is accepted in the native callback")
    assert_equal(root.helicopter.partner_skill_ready, true,
        "prepared component is published immediately")
    assert_equal(actions.entries.zsf_helicopter_ui_refresh_first, nil,
        "vanilla HUD flow is not force-refreshed")

    service:on_otomo_active_changed(object("holder"), zoe, false)
    assert_equal(root.helicopter.partner_skill_ready, false,
        "recall immediately hides the partner skill")
    assert_equal(service.partner_component, component,
        "recall preserves the prepared component instance")
    assert_equal(component.valid, true,
        "recall does not destroy the prepared component")
end

-- Stock GrassBoss has no partner-skill component after removing the crashing
-- whole-Blueprint override. Create one only on the live Zoe instance and tear
-- it down at world/service teardown, not on an ordinary recall.
do
    local service, root, _, ue = new_fixture()
    local zoe = object("zoe_without_partner_component")
    local player = object("player_for_transient_partner")
    local controller = object("controller_for_transient_partner")
    local component_class = object("partner_component_class")
    local component = object("transient_partner_component")
    component.SetName = function(self, name) self.name = name end
    component.GetSkillName = function(self) return self.name or "None" end
    component.IsExistActiveSkill = function() return false end
    component.IsPlayerTrigger = function() return true end
    component.IsToggleKey = function() return true end
    component.CanExec = function() return true end
    component.CanExecCoopSkill = function() return true end
    component.IsRestrictedByItems = function() return false end
    component.IsRunning = function() return false end
    component.K2_DestroyComponent = function(self) self.valid = false end
    zoe.AddComponentByClass = function(_, class, manual, transform, deferred)
        assert_equal(class, component_class, "custom partner component class")
        assert_equal(manual, false, "component attaches automatically")
        assert_equal(deferred, false, "component finishes immediately")
        assert_equal(transform.Translation.X, 0.0, "identity component transform")
        component.valid = true
        return component
    end
    service.get_component = function() return nil end
    service.get_components = function()
        return component.valid and { component } or {}
    end
    service.resolve_partner_component_class = function()
        return component_class
    end
    component.valid = false
    local configured = service:create_session_partner_component(zoe)
    assert_equal(configured, component,
        "custom partner component initializes on the actor")
    assert_equal(service.partner_component_created, true,
        "transient component ownership is tracked")
    service:destroy_session_partner_component()
    assert_equal(component.valid, false,
        "transient partner component is destroyed with deployment")
    assert_equal(root.helicopter.partner_skill_ready, false,
        "destroyed component cannot remain ready")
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
        trainer = object("player_unverified"),
        controller = object("controller_unverified"),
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
    assert_equal(root.helicopter.proxy_mode, "unavailable",
        "missing proxy mode is observable")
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
-- queue on the next stable service tick. There is no physical-key fallback.
do
    local service, root = new_fixture()
    local controller = object("native_request_controller")
    local foreign_controller = object("foreign_request_controller")
    local player = object("native_request_player")
    local zoe = object("native_request_zoe")
    local component = object("native_request_partner_component")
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
    assert_equal(root.helicopter.native_partner_requests, 0,
        "another controller's partner request is ignored")
    assert_equal(service.pending_native_partner_request, nil,
        "foreign controllers cannot enter Zoe's helicopter queue")

    service:on_native_partner_coop_requested(controller)
    assert_equal(root.helicopter.native_partner_requests, 1,
        "the exact local controller queues one native request")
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
    assert_equal(root.helicopter.native_partner_request_coalesces, 1,
        "a same-frame native request burst is coalesced")
    assert_equal(root.helicopter.native_partner_requests, 1,
        "coalescing does not create a second request")
    assert_equal(service:dispatch_pending_native_partner_request(), false,
        "the request cannot run in the hook's current tick")
    service.tick_serial = 5
    local started = service:dispatch_pending_native_partner_request()
    assert_true(started.ok and started.value == true,
        "the next stable tick enters the existing start queue")
    assert_equal(skill_starts, 1,
        "one native partner request starts exactly one helicopter")
    assert_equal(root.helicopter.native_partner_request_dispatches, 1,
        "the stable native dispatch is counted once")
    assert_equal(root.helicopter.partner_toggle_dispatches, 1,
        "native input shares the established toggle dispatcher")
    assert_equal(root.helicopter.native_partner_request_pending, false,
        "the scalar request is cleared before dispatch")
    assert_equal(skill_starts, 1,
        "no physical-key fallback can duplicate the native request")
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
    assert_equal(root.helicopter.partner_toggle_dispatches, 2,
        "start and stop remain the only two accepted toggles")

    service.state = HelicopterService.STATES.ABSENT
    service.tick_serial = 12
    service:on_native_partner_coop_requested(controller)
    root.actor_generation = root.actor_generation + 1
    service.tick_serial = 13
    assert_equal(service:dispatch_pending_native_partner_request(), false,
        "a request from an old actor generation is rejected")
    assert_equal(root.helicopter.native_partner_request_rejections, 1,
        "stale native requests are observable without dispatch")
    assert_equal(skill_starts, 1,
        "a stale request cannot spawn a second helicopter")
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
    interact_component.StartTriggerInteract = function(_, action_type, toggle)
        table.insert(start_calls, {
            action_type = action_type,
            toggle = toggle,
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
    assert_equal(#end_calls, 1,
        "the replayed trigger closes its own key cycle")
    assert_equal(root.helicopter.mounted_interact_dispatches, 1,
        "the replayed dispatch is counted once")
    assert_equal(root.helicopter.mounted_interact_mapping_keys,
        "F,Gamepad_FaceButton_Left",
        "the adapter resolves both current primary-interact mappings")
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
    local service, root = new_fixture()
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

    local initial = service:primary_interact_keys(0.0, false)
    assert_equal(initial[1].KeyName, "F",
        "the first refresh resolves the keyboard interaction key")
    assert_equal(mapping_query_calls, 2,
        "the first refresh queries each semantic action exactly once")
    current_key_name = "G"
    local before_refresh = service:primary_interact_keys(0.9, false)
    assert_equal(before_refresh[1].KeyName, "F",
        "a remap waits for the bounded one-second refresh")
    assert_equal(mapping_query_calls, 2,
        "cached interaction keys perform no reflected mapping query")

    local remapped = service:primary_interact_keys(1.0, false)
    assert_equal(remapped[1].KeyName, "G",
        "a successful refresh adopts the remapped keyboard key")
    assert_equal(mapping_query_calls, 4,
        "the one-second refresh queries both semantic actions once")

    service.mounted_interact_cycle = {
        pressed_at = 1.1,
        native_seen = false,
        held_seconds = 0.8,
    }
    fail_action = "ReloadAndCoop"
    local retained = service:primary_interact_keys(2.0, false)
    assert_equal(retained[1].KeyName, "G",
        "a partial query failure retains the complete verified mapping")
    assert_equal(root.helicopter.mounted_interact_mapping_keys,
        "G,Gamepad_FaceButton_Left",
        "a transient failure does not publish a partial mapping")
    assert_true(service.mounted_interact_cycle ~= nil,
        "a same-PlayerInput transient failure preserves the hold cycle")

    local replacement_input = object("mapping_input_replacement")
    install_mapping(replacement_input)
    controller.PlayerInput = replacement_input
    fail_action = "Coop"
    local failed_replacement = service:primary_interact_keys(3.0, false)
    assert_equal(#failed_replacement, 0,
        "a replacement PlayerInput cannot inherit stale interaction keys")
    assert_equal(service.mounted_interact_cycle, nil,
        "a replacement PlayerInput cancels the old in-progress cycle")

    fail_action = nil
    current_key_name = "H"
    local recovered = service:primary_interact_keys(4.0, false)
    assert_equal(recovered[1].KeyName, "H",
        "the replacement PlayerInput recovers on its next full refresh")
    assert_equal(root.helicopter.mounted_interact_mapping_keys,
        "H,Gamepad_FaceButton_Left",
        "the recovered mapping is published from the new input object")

    empty_mapping = true
    local intentionally_empty = service:primary_interact_keys(5.0, false)
    assert_equal(#intentionally_empty, 0,
        "a successful empty mapping replaces the prior verified keys")
    assert_equal(root.helicopter.mounted_interact_mapping_keys,
        "unavailable",
        "a real empty mapping is distinct from a transient query failure")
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
    service.primary_interact_keys = function()
        return { interact_key }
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
end

-- A mounted combat context aims on first acquisition and whenever the rapid
-- component identity changes. Stable low-frequency lease renewal reuses the
-- already verified aim transform instead of repeating the reflected trace.
do
    local service = new_fixture()
    local first_component = object("aim_lease_component_first")
    local second_component = object("aim_lease_component_second")
    local marker = object("aim_lease_marker")
    local active_slot = object("aim_lease_active_slot")
    local aim_calls = 0
    local active_slot_calls = 0
    marker.GetActiveSkillSlot = function()
        active_slot_calls = active_slot_calls + 1
        return active_slot
    end
    service.mounted_session = {
        combat_context_ready = false,
        machinegun_component_address = nil,
    }
    service.mounted_machinegun_component = first_component
    service.mounted_machinegun_component_address = first_component.address
    service.mounted_machinegun_aim_mesh = object("aim_lease_mesh")
    service.ensure_mounted_machinegun_component = function()
        return true, "machinegun_component_reused"
    end
    service.refresh_mounted_zoe_shoot_block = function()
        return true
    end
    service.update_mounted_machinegun_aim = function()
        aim_calls = aim_calls + 1
        return true
    end

    assert_true(service:cache_mounted_combat_context(marker, 0.0, true),
        "the initially unready context acquires a fresh aim transform")
    assert_equal(aim_calls, 1,
        "first combat-context acquisition aims exactly once")
    assert_equal(active_slot_calls, 1,
        "the initial context log samples ActiveSkillSlot exactly once")
    assert_equal(service.mounted_active_skill_slot_address,
        active_slot.address,
        "the initial context log records the sampled ActiveSkillSlot")

    service.mounted_session.combat_context_ready = true
    assert_true(service:cache_mounted_combat_context(marker, 0.5, true),
        "a stable mounted combat context remains ready")
    assert_equal(aim_calls, 1,
        "stable combat-context renewal does not repeat aim work")
    assert_equal(active_slot_calls, 1,
        "stable context renewal does not repeat ActiveSkillSlot telemetry")

    service.mounted_machinegun_component = second_component
    service.mounted_machinegun_component_address = second_component.address
    assert_true(service:cache_mounted_combat_context(marker, 1.0, true),
        "a replacement rapid component reacquires its aim transform")
    assert_equal(aim_calls, 2,
        "component-address replacement performs exactly one fresh aim update")
    assert_equal(active_slot_calls, 1,
        "component renewal keeps the one-shot ActiveSkillSlot telemetry lease")
end

-- Idle machine-gun input has no need to validate weapon objects when no fire
-- loop is active. The key sampler validates its controller once per poll,
-- regardless of how many resolved action keys it checks.
do
    local service = new_fixture()
    local component = object("idle_input_component")
    local aim_mesh = object("idle_input_aim")
    service.mounted_session = { combat_context_ready = true }
    service.mounted_machinegun_component = component
    service.mounted_machinegun_aim_mesh = aim_mesh
    service.mounted_machinegun_trigger_down = false
    service.refresh_mounted_machinegun_fire_mapping = function()
        return true
    end
    service.mounted_machinegun_fire_input_down = function()
        return false
    end
    local object_validity_calls = 0
    local inherited_is_valid = service.is_valid
    service.is_valid = function(self, value)
        if value == component or value == aim_mesh then
            object_validity_calls = object_validity_calls + 1
        end
        return inherited_is_valid(self, value)
    end

    assert_equal(service:update_mounted_machinegun_input(0.0), false,
        "idle machine-gun input exits without starting a trigger")
    assert_equal(object_validity_calls, 0,
        "idle input skips component and aim-mesh validity reads")

    local controller = object("machinegun_input_controller")
    local input_calls = 0
    local controller_validity_calls = 0
    controller.IsInputKeyDown = function(_, key)
        input_calls = input_calls + 1
        return key.KeyName == "Gamepad_RightTrigger"
    end
    service.player_controller = controller
    service.mounted_machinegun_fire_key_names = {
        "LeftMouseButton",
        "Gamepad_RightTrigger",
    }
    service.mounted_machinegun_fire_input_down =
        HelicopterService.mounted_machinegun_fire_input_down
    service.is_valid = function(self, value)
        if value == controller then
            controller_validity_calls = controller_validity_calls + 1
        end
        return inherited_is_valid(self, value)
    end

    assert_true(service:mounted_machinegun_fire_input_down(),
        "the sampler still accepts a later resolved action key")
    assert_equal(input_calls, 2,
        "the sampler checks resolved keys until the first pressed key")
    assert_equal(controller_validity_calls, 1,
        "one input poll validates the controller exactly once")
end

-- The 0.5-second control-ownership snapshot is diagnostic evidence only.
-- Production OFF skips its nine reflected relationship reads, while warning
-- logging and the performance snapshot retain the established observation.
do
    local service, root = new_fixture()
    local snapshot_calls = 0
    service.mounted_control_snapshot = function()
        snapshot_calls = snapshot_calls + 1
        return { signature = "control_snapshot_" .. snapshot_calls }
    end
    root.performance_metrics_enabled = false
    service.logger.is_enabled = function()
        return false
    end
    assert_equal(
        service:observe_mounted_control_ownership("off", false),
        nil,
        "production OFF skips the diagnostic control snapshot"
    )
    assert_equal(snapshot_calls, 0,
        "OFF performs no control-ownership relationship reads")
    assert_equal(root.helicopter.mounted_control_observations, 0,
        "OFF does not publish a synthetic control observation")

    service.logger.is_enabled = function(_, level)
        return level == "WARN"
    end
    assert_true(
        service:observe_mounted_control_ownership("warn", false) ~= nil,
        "warning diagnostics retain the ownership snapshot"
    )
    assert_equal(snapshot_calls, 1,
        "warning diagnostics take exactly one snapshot")

    service.logger.is_enabled = function()
        return false
    end
    root.performance_metrics_enabled = true
    assert_true(
        service:observe_mounted_control_ownership("metrics", false) ~= nil,
        "performance metrics retain the ownership snapshot under OFF logging"
    )
    assert_equal(snapshot_calls, 2,
        "metrics take the same diagnostic snapshot for profiling")

    root.performance_diagnostics_enabled = false
    assert_equal(
        service:observe_mounted_control_ownership("shipping_profile", false),
        nil,
        "an explicit shipping-parity profile suppresses diagnostics"
    )
    assert_equal(snapshot_calls, 2,
        "shipping-parity timing performs no control relationship reads")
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

-- A second native partner-skill request can arrive while the first proxy is
-- returning and post-GetOff proxy/visibility cleanup is still pending. Preserve
-- one intent; a pending-kill proxy left in UE's object array cannot delay the
-- pure destroy fence or be touched by the replacement spawn.
do
    local service, root, actions, ue = new_fixture()
    local zoe = object("resummon_zoe")
    local controller = object("resummon_controller")
    local component = object("resummon_partner_component")
    local old_proxy = object("resummon_retired_proxy")
    local summon_count = 0
    local active_flag_calls = 0
    local now = 40.0

    zoe.GetActiveActorFlag = function()
        active_flag_calls = active_flag_calls + 1
        error("cached Zoe activity must not be queried")
    end
    old_proxy.SetActorHiddenInGame = function() end
    old_proxy.SetActorEnableCollision = function() end
    old_proxy.SetActorTickEnabled = function() end
    old_proxy.K2_DetachFromActor = function() end
    old_proxy.GetAttachParentActor = function() return nil end
    old_proxy.K2_DestroyActor = function(self)
        self.destroy_dispatched = true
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
    service.state = HelicopterService.STATES.RETURNING
    service.visual_restore_blocked = false
    service.player_visual_restore_snapshot = { actor = object("resummon_player") }
    service.zoe_visual_restore_snapshot = { actor = zoe }
    assert_equal(service:begin_proxy_cleanup(
        old_proxy,
        "return_complete",
        "zsf-heli:1:1:old"
    ), false, "the old proxy receives a one-tick destroy fence")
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
        "the second native request is retained during RETURNING")
    assert_equal(summon_count, 0,
        "a retained request never overlaps the returning session")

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
    assert_true(service:update_proxy_cleanup(now),
        "the retired proxy fence completes without waiting for UObject GC")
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
    assert_equal(root.helicopter.resummon_dispatches, 1,
        "successful queued dispatch is observable")
end

-- A cleanup timeout is a hard stop. A queued intent is dropped without
-- restarting destruction or creating another proxy on top of unknown state.
do
    local service, root = new_fixture()
    local begin_cleanup_calls = 0
    local summon_count = 0
    local zoe = object("blocked_resummon_zoe")
    service.active = true
    service.state = HelicopterService.STATES.ABSENT
    service.zoe = zoe
    service.partner_component = object("blocked_partner_component")
    service.partner_component_verified = true
    service.proxy_cleanup_blocked = true
    root.zoe.deployment_active = false
    root.zoe.actor_address = zoe.address
    service:grant_post_dismount_reboard_lease({
        phase = HelicopterService.STATES.MOUNTED,
        runtime_generation = root.runtime_generation,
        actor_generation = root.actor_generation,
        zoe_address = zoe.address,
    })
    service.begin_proxy_cleanup = function()
        begin_cleanup_calls = begin_cleanup_calls + 1
        return false
    end
    service.on_skill_start = function()
        summon_count = summon_count + 1
        return Result.ok(true, "unexpected_summon", "test")
    end
    service:request_resummon("blocked_cleanup_test")
    service.tick_serial = service.tick_serial + 1
    local blocked = service:try_dispatch_resummon()
    assert_equal(blocked.code, "helicopter_resummon_proxy_cleanup_blocked",
        "cleanup failure expires the queued summon")
    assert_equal(begin_cleanup_calls, 0,
        "resummon never retries destruction of an old wrapper")
    assert_equal(summon_count, 0,
        "cleanup failure cannot create a replacement proxy")
    assert_equal(service.resummon_request, nil,
        "the blocked intent is discarded fail closed")
end

-- GrassBoss has no required item. Override only the exact live Zoe partner
-- component queried by the stock HUD so it is not rendered as locked.
do
    local service, root = new_fixture()
    local component = object("partner_component")
    local foreign = object("foreign_partner_component")
    local restriction_value = true
    service.partner_component = component
    service:on_partner_restriction_query(component, {
        set = function(_, value) restriction_value = value end,
    })
    assert_equal(restriction_value, false,
        "Zoe helicopter is never rendered as locked")
    assert_equal(root.helicopter.partner_restriction_overrides, 1,
        "restriction override is scoped and counted")

    local foreign_value = true
    service:on_partner_restriction_query(foreign, {
        set = function(_, value) foreign_value = value end,
    })
    assert_equal(foreign_value, true,
        "other partner components keep stock item restrictions")
end

-- Zoe is the only mounted damage target. The native bridge scales that same
-- incoming hit before stock HP processing; the Blueprint owns no separate HP.
do
    local service, root = new_fixture()
    local helicopter = object("helicopter")
    local player = object("mounted_player")
    local zoe = object("zoe")
    service.active = true
    service.state = HelicopterService.STATES.MOUNTED
    service.helicopter_actor = helicopter
    service.player = player
    service.zoe = zoe
    service.mounted_damage_mode = "native_bridge"

    assert_equal(service:before_native_damage(helicopter, 1234, 100, 100), false,
        "custom helicopter is never treated as a Pal damage target")
    assert_equal(service:before_native_damage(player, 1234, 100, 100), false,
        "player hits are observed but never modified by Zoe's native bridge")
    assert_equal(root.helicopter.mounted_player_damage_observations, 1,
        "mounted player hits are observable for reaction diagnosis")
    assert_true(service:before_native_damage(zoe, 1234, 100, 100),
        "mounted Zoe enters native reduced-damage path")
    assert_equal(root.helicopter.mounted_zoe_damage_observations, 1,
        "mounted Zoe hits are counted independently from player hits")
    assert_equal(root.helicopter.reduced_damage_hits, 1,
        "reduced Zoe hit is observable")
    service.mounted_damage_mode = "reflected_fallback"
    assert_equal(service:before_native_damage(zoe, 1234, 100, 100), false,
        "reflected fallback never asks native code to scale a second time")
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
        return mounted and marker or nil
    end
    rider.GetOff = function(_, skip_animation, no_animation_cancel)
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
    service.mounted_machinegun_component_address = rapid_component.address
    service.mounted_machinegun_aim_mesh = rapid_aim_mesh
    service.mounted_machinegun_aim_mesh_address = rapid_aim_mesh.address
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
    local stock_collision_profile_calls = 0
    service.pal_utility = object("pal_utility")
    service.pal_utility.GetOffFromPal = function(
        _, rider_actor, skip_animation, no_animation_cancel
    )
        assert_equal(rider_actor, player,
            "stock GetOffFromPal receives the controller's rider character")
        assert_equal(skip_animation, true,
            "stock GetOffFromPal skips the dismount animation")
        assert_equal(no_animation_cancel, false,
            "stock GetOffFromPal matches GetOffSupportPal Blueprint flags")
        assert_equal(zoe_mesh.component_tick_enabled, true,
            "hidden Zoe skeletal evaluation is restored before native GetOff")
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
    assert_equal(service.state, HelicopterService.STATES.BOARDING,
        "native Ride remains BOARDING until the next game-thread sample")
    assert_equal(zoe_ai_action_component.component_tick_enabled, false,
        "accepted Ride pauses the live ActionsComp before the next Tick")
    assert_true(service:confirm_boarding(10.1),
        "native Ride confirms without waiting for combat-owned weapon state")
    assert_equal(service.state, HelicopterService.STATES.MOUNTED,
        "a late combat weapon can never eject a valid native rider")
    assert_equal(zoe_mesh.component_tick_enabled, false,
        "mounted Ride suspends only the invisible Zoe character mesh")
    assert_equal(root.helicopter.mounted_zoe_mesh_tick_suspensions, 1,
        "the hidden Zoe mesh Tick lease is acquired exactly once")
    assert_equal(zoe_ai_action_component.component_tick_enabled, false,
        "confirmed Ride pauses Zoe's ordinary AI action tree")
    assert_equal(root.helicopter.ai_action_component_tick_suspensions, 1,
        "Zoe AI action Tick is isolated exactly once")
    assert_equal(partner_component.component_tick_enabled, false,
        "confirmed Ride suspends inherited partner component Tick")
    assert_equal(root.helicopter.partner_component_tick_suspensions, 1,
        "partner component Tick is isolated exactly once")
    assert_equal(rider.getoff_calls or 0, 0,
        "combat readiness failure never dispatches GetOff")
    assert_equal(service.root.helicopter.mounted_combat_context_retries, 1,
        "the first late weapon sample schedules a non-ejecting retry")
    assert_equal(player_shooter.disabled, true,
        "late Zoe weapon readiness never releases player input isolation")
    mounted_weapon_ready = true
    assert_true(service:try_prepare_mounted_combat_context(10.2),
        "the next valid rapid-component aim sample enables mounted combat")
    assert_equal(service.root.helicopter.boarding_confirmation_retries, 0,
        "combat readiness never consumes native boarding retries")
    assert_equal(service.mounted_machinegun_component_address,
        rapid_component.address,
        "the transient rapid component is the mounted firing authority")
    assert_equal(shooter.weapon, ground_rifle,
        "mounting never replaces Zoe's ordinary ground rifle")
    assert_equal(helicopter_weapon.IsInfinityMagazine, false,
        "the retired Gatling actor is never granted an ammo override")
    assert_equal(service.mounted_active_skill_slot_address, nil,
        "native skill-slot absence never rejects a combat-time mount")
    rawset(_G, "ZSF_NativeBridgeReadyLatched", previous_bridge_latch)
    shooter.target_direction = { X = 0, Y = 1, Z = 0 }
    assert_true(service:queue_mounted_machinegun_shot(),
        "the direct component cadence queues one bonus-rocket trial")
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
    assert_equal(shooter.bIsDisableShootingTemporarily, true,
        "mounting keeps Zoe's unrelated ground rifle trigger quiesced")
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
    service:restore_passengers("test_dismount")
    assert_equal(controller.tick_enabled, true,
        "dismount restores the visual proxy tick for its return phase")
    assert_equal(helicopter_visual.component_tick_enabled, true,
        "dismount restores skeletal evaluation for the return phase")
    assert_equal(zoe_mesh.component_tick_enabled, true,
        "dismount restores Zoe character skeletal evaluation")
    assert_equal(root.helicopter.mounted_zoe_mesh_tick_restores, 1,
        "the hidden Zoe mesh Tick lease is restored exactly once")
    assert_equal(zoe_ai_action_component.component_tick_enabled, true,
        "dismount restores Zoe AI action component Tick")
    assert_equal(root.helicopter.ai_action_component_tick_restores, 1,
        "Zoe AI action Tick lease is restored exactly once")
    assert_equal(partner_component.component_tick_enabled, true,
        "dismount restores inherited partner component Tick")
    assert_equal(root.helicopter.partner_component_tick_restores, 1,
        "partner component Tick lease is restored exactly once")
    assert_equal(stock_getoff_calls, 1,
        "dismount uses PalUtility's stock Blueprint path exactly once")
    assert_equal(rider.getoff_calls or 0, 0,
        "successful stock dismount never uses the low-level fallback")
    assert_equal(root.helicopter.native_getoff_calls, 1,
        "successful stock dismount is observable")
    assert_equal(root.helicopter.fallback_getoff_calls, 0,
        "fallback dismount remains unused")
    assert_equal(hp.IsOverrideTarget, false,
        "the exact Ride lease clears a stale post-GetOff target flag")
    assert_equal(hp.override_target_clear_calls, 1,
        "a GetOff coordinate change cannot masquerade as a new combat owner")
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
    service.pal_utility.GetOffFromPal = function()
        return false
    end
    assert_true(service:native_get_off("stock_getoff_failed"),
        "low-level GetOff remains a validated compatibility fallback")
    assert_equal(rider.getoff_calls, 1,
        "failed stock GetOff invokes the low-level fallback exactly once")
    assert_equal(root.helicopter.fallback_getoff_calls, 1,
        "successful low-level fallback is observable")
end

-- The ride target lease restores a pre-existing combat target only while the
-- parameter still contains the exact value observed during Ride. A newer
-- owner that writes after GetOff always wins.
do
    local service, root = new_fixture()
    local zoe = object("target_lease_zoe")
    local rider = object("target_lease_rider")
    local marker = object("target_lease_marker")
    local target = parameter("target_lease_parameter", 1000)
    target.IsOverrideTarget = true
    target.OverrideTargetLocation = { X = 100, Y = 200, Z = 300 }
    service.zoe = zoe
    service.rider_component = rider
    service.ride_marker = marker
    service.session_token = "target-lease-session"
    service.cached_parameter = function() return target end

    assert_true(service:capture_native_ride_target_override(),
        "pre-Ride combat target is captured")
    target.OverrideTargetLocation = { X = 9000, Y = -500, Z = 700 }
    assert_true(service:observe_native_ride_target_override(true, true),
        "the changed considered point is owned by the exact Ride")
    local lease = service.ride_target_override_lease
    service.mounted_session = {
        token = "target-lease-mount",
        ride_target_override_lease = lease,
    }
    lease.mount_token = service.mounted_session.token
    assert_true(service:clear_native_ride_target_override(),
        "an unchanged mounted target can restore its pre-Ride owner")
    assert_equal(target.IsOverrideTarget, true,
        "pre-existing combat override remains enabled")
    assert_equal(target.OverrideTargetLocation.X, 100,
        "the still-owned ride point restores the original X")
    assert_equal(target.OverrideTargetLocation.Y, 200,
        "the still-owned ride point restores the original Y")
    assert_equal(root.helicopter.ride_target_override_restores, 1,
        "the conditional target restoration is observable")

    local newer_service, newer_root = new_fixture()
    local newer_zoe = object("newer_target_zoe")
    local newer_rider = object("newer_target_rider")
    local newer_marker = object("newer_target_marker")
    local newer_target = parameter("newer_target_parameter", 1000)
    newer_target.IsOverrideTarget = true
    newer_target.OverrideTargetLocation = { X = 10, Y = 20, Z = 30 }
    newer_service.zoe = newer_zoe
    newer_service.rider_component = newer_rider
    newer_service.ride_marker = newer_marker
    newer_service.session_token = "newer-target-session"
    newer_service.cached_parameter = function() return newer_target end
    assert_true(newer_service:capture_native_ride_target_override(),
        "new-owner scenario captures its pre-Ride value")
    newer_target.OverrideTargetLocation = { X = 4000, Y = 5000, Z = 6000 }
    assert_true(newer_service:observe_native_ride_target_override(true, true),
        "new-owner scenario observes the mounted value")
    local newer_lease = newer_service.ride_target_override_lease
    newer_service.mounted_session = {
        token = "newer-target-mount",
        ride_target_override_lease = newer_lease,
    }
    newer_lease.mount_token = newer_service.mounted_session.token
    newer_target.OverrideTargetLocation = { X = 7000, Y = 8000, Z = 9000 }
    assert_true(newer_service:clear_native_ride_target_override(),
        "a newer owner is preserved without blocking dismount")
    assert_equal(newer_target.OverrideTargetLocation.X, 7000,
        "newer combat target X is never overwritten")
    assert_equal(newer_target.override_target_location_set_calls or 0, 0,
        "conditional restore performs no write for a newer owner")
    assert_equal(newer_root.helicopter.ride_target_override_skips, 1,
        "newer-owner preservation is observable")
end

-- A ready mounted session revalidates both exact lightweight leases at 2 Hz.
-- The stable context is reused; no party scan or replacement write occurs.
do
    local service, root = new_fixture()
    service.active = true
    service.state = HelicopterService.STATES.MOUNTED
    service.player = object("ready_guard_player")
    service.zoe = object("ready_guard_zoe")
    service.controller_actor = object("ready_guard_proxy")
    service.helicopter_actor = object("ready_guard_helicopter")
    service.context_actor_generation = root.actor_generation
    service.mounted_session = {
        phase = HelicopterService.STATES.MOUNTED,
        combat_context_ready = true,
    }
    service.next_mounted_combat_context_refresh_at = 0.0
    service.next_mounted_player_shoot_guard_at = 0.0
    service.next_mounted_ai_action_context_check_at = 20.0
    service.next_mounted_control_observe_at = 20.0
    service.next_ride_target_observe_at = 20.0
    service.next_health_check_at = 20.0
    service.clock_now = function() return 10.0 end
    service.is_native_ride_active = function() return true end
    local refreshes = 0
    service.try_prepare_mounted_combat_context = function()
        refreshes = refreshes + 1
        service:refresh_mounted_player_shoot_blocks()
        service.next_mounted_combat_context_refresh_at = 10.5
        service.next_mounted_player_shoot_guard_at = 10.5
        return true
    end
    local player_guard_refreshes = 0
    service.refresh_mounted_player_shoot_blocks = function()
        player_guard_refreshes = player_guard_refreshes + 1
        return true
    end

    service:tick()
    assert_equal(refreshes, 1,
        "a ready Zoe Shooter/weapon context is revalidated once")
    assert_equal(player_guard_refreshes, 1,
        "the independent player weapon guard is renewed")
    service:tick()
    assert_equal(refreshes, 1,
        "the Zoe context guard is limited to its 0.5 second cadence")
    assert_equal(player_guard_refreshes, 1,
        "the player weapon guard is limited to its 0.5 second cadence")
end

-- The player shoot-disable flag is a renewable address-scoped lease. Engine
-- resets and component replacement are repaired while every acquired Shooter
-- remains available for exact teardown restoration.
do
    local service, root = new_fixture()
    local player = object("shoot_guard_player")
    local primary = nil
    local discovered = {}
    local function player_shooter(address)
        local shooter = object(address)
        shooter.disabled = false
        shooter.flag_writes = 0
        shooter.SetDisableShootFlag = function(self, flag, disabled)
            assert_equal(flag, "ZSFHelicopterMounted",
                "the player guard owns one isolated layered flag")
            self.disabled = disabled
            self.flag_writes = self.flag_writes + 1
        end
        return shooter
    end
    local first = player_shooter("shoot_guard_first")
    local extra = player_shooter("shoot_guard_extra")
    local replacement = player_shooter("shoot_guard_replacement")
    service.player = player
    service.get_component = function(_, actor, class_path)
        if actor == player
            and class_path == "/Script/Pal.PalShooterComponent"
        then
            return primary
        end
        return nil
    end
    service.get_components = function(_, actor, class_path)
        if actor == player
            and class_path == "/Script/Pal.PalShooterComponent"
        then
            return discovered
        end
        return {}
    end

    primary = first
    discovered = { first, extra }
    assert_true(service:refresh_mounted_player_shoot_blocks("initial"),
        "all initial player Shooters acquire the mounted flag")
    assert_equal(first.disabled, true, "the primary Shooter is blocked")
    assert_equal(extra.disabled, true, "an additional Shooter is blocked")
    assert_equal(root.helicopter.mounted_player_shoot_blocks, 2,
        "each exact Shooter creates one lease")

    first.disabled = false
    discovered = { first }
    assert_true(service:refresh_mounted_player_shoot_blocks("engine_reset"),
        "the low-frequency guard reapplies a lost engine flag")
    assert_equal(first.disabled, true,
        "an engine-side flag reset is repaired without remounting")
    assert_equal(root.helicopter.mounted_player_shoot_reapplications, 1,
        "same-address reapplication is observable")

    primary = replacement
    discovered = { replacement }
    assert_true(service:refresh_mounted_player_shoot_blocks("replacement"),
        "a replacement Shooter acquires a new lease")
    assert_equal(replacement.disabled, true,
        "the replacement player weapon is blocked")
    assert_equal(first.disabled, true,
        "the retired Shooter remains tracked while mounted")
    assert_equal(root.helicopter.mounted_player_shooter_replacements, 1,
        "the primary Shooter replacement is observable")

    assert_true(service:release_mounted_player_shoot_blocks("dismount"),
        "dismount releases every acquired player Shooter")
    assert_equal(first.disabled, false,
        "the original Shooter flag is removed on dismount")
    assert_equal(extra.disabled, false,
        "the additional Shooter flag is removed on dismount")
    assert_equal(replacement.disabled, false,
        "the replacement Shooter flag is removed on dismount")
    assert_equal(root.helicopter.mounted_player_shoot_restores, 3,
        "all three exact Shooter leases are restored")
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

-- Native Ride may reset or replace Zoe's PalShooter after the pre-Ride raw
-- quiesce. Every exact generation gets the helicopter's compositional base-gun
-- flag, and teardown releases all generations without touching other flags.
do
    local service, root = new_fixture()
    local zoe = object("zoe_base_guard_actor")
    local function zoe_shooter(address)
        local shooter = object(address)
        shooter.disabled = false
        shooter.bIsShooting = true
        shooter.release_calls = 0
        shooter.state_calls = 0
        shooter.SetDisableShootFlag = function(self, flag, disabled)
            assert_equal(flag, "ZSFHelicopterMountedBaseWeapon",
                "the Zoe guard owns one isolated layered flag")
            self.disabled = disabled
        end
        shooter.ReleaseTrigger = function(self)
            self.release_calls = self.release_calls + 1
        end
        shooter.ChangeIsShooting = function(self, shooting, immediate)
            assert_equal(shooting, false,
                "mounted stock-Shooter guard clears the request state")
            assert_equal(immediate, false,
                "mounted stock-Shooter guard uses false/false")
            self.state_calls = self.state_calls + 1
            self.bIsShooting = shooting
        end
        return shooter
    end
    local first = zoe_shooter("zoe_base_guard_first")
    local replacement = zoe_shooter("zoe_base_guard_replacement")
    local active = first
    service.zoe = zoe
    service.get_component = function(_, actor, class_path)
        if actor == zoe
            and class_path == "/Script/Pal.PalShooterComponent"
        then
            return active
        end
        return nil
    end
    service.get_components = function(_, actor, class_path)
        if actor == zoe
            and class_path == "/Script/Pal.PalShooterComponent"
        then
            return { active }
        end
        return {}
    end

    assert_true(service:refresh_mounted_zoe_shoot_block("initial"),
        "the initial Zoe Shooter acquires the base-gun flag")
    assert_equal(first.disabled, true,
        "the initial native rifle is blocked")
    assert_equal(first.release_calls, 1,
        "the initial native burst is released exactly once")
    assert_equal(first.state_calls, 1,
        "the initial native request latch is cleared beside the trigger")
    assert_equal(first.bIsShooting, false,
        "the initial stock Shooter is fully quiesced")

    first.disabled = false
    first.bIsShooting = true
    assert_true(service:refresh_mounted_zoe_shoot_block("engine_reset"),
        "the mounted guard repairs an engine-side flag reset")
    assert_equal(first.disabled, true,
        "the reset Zoe flag is reapplied")
    assert_equal(first.release_calls, 2,
        "every low-frequency reapply releases a reopened stock trigger")
    assert_equal(first.state_calls, 2,
        "every low-frequency reapply also clears a reopened request latch")
    assert_equal(first.bIsShooting, false,
        "the mounted refresh cannot leave a stock firing request alive")

    active = replacement
    assert_true(service:refresh_mounted_zoe_shoot_block("replacement"),
        "a replacement Zoe Shooter acquires the same named flag")
    assert_equal(replacement.disabled, true,
        "the replacement native rifle is blocked")
    assert_equal(replacement.release_calls, 1,
        "a replacement stock Shooter trigger is released")
    assert_equal(replacement.state_calls, 1,
        "a replacement stock Shooter request latch is cleared")
    assert_equal(replacement.bIsShooting, false,
        "the replacement stock Shooter is fully quiesced")
    assert_equal(root.helicopter.mounted_zoe_shooter_replacements, 1,
        "the replacement is observable")

    first.bIsShooting = true
    replacement.bIsShooting = true
    local first_release_before = first.release_calls
    local first_state_before = first.state_calls
    local replacement_release_before = replacement.release_calls
    local replacement_state_before = replacement.state_calls
    assert_true(service:release_mounted_zoe_shoot_blocks("dismount"),
        "dismount releases every Zoe Shooter generation")
    assert_equal(first.disabled, false,
        "the original Zoe Shooter flag is removed")
    assert_equal(replacement.disabled, false,
        "the replacement Zoe Shooter flag is removed")
    assert_true(first.release_calls > first_release_before
        and first.state_calls > first_state_before,
        "teardown pairs both stock-Shooter reset calls on the original lease")
    assert_true(replacement.release_calls > replacement_release_before
        and replacement.state_calls > replacement_state_before,
        "teardown pairs both stock-Shooter reset calls on the replacement lease")
    assert_equal(first.bIsShooting, false,
        "teardown closes the original stock-Shooter latch")
    assert_equal(replacement.bIsShooting, false,
        "teardown closes the replacement stock-Shooter latch")
    assert_equal(root.helicopter.mounted_zoe_shoot_restores, 2,
        "both exact Zoe Shooter leases are restored")
end

-- Shooter and equipped-weapon identities are renewable mounted leases. A
-- same-session replacement restores the old aim state, acquires the new
-- objects and updates both service and hook-session identities atomically.
do
    local service, root = new_fixture()
    local player = object("context_refresh_player")
    local zoe = object("context_refresh_zoe")
    local rider = object("context_refresh_rider")
    local marker = object("context_refresh_marker")
    local player_shooter = object("context_refresh_player_shooter")
    player_shooter.disabled = false
    player_shooter.WalkSpeedMultiplierInAim = 0.2
    player_shooter.SetDisableShootFlag = function(self, flag, disabled)
        assert_equal(flag, "ZSFHelicopterMounted",
            "context refresh uses the isolated player flag")
        self.disabled = disabled
    end
    local first_weapon = weapon_object(
        "context_refresh_weapon_1", 11,
        "BP_GatlingGun_NPC_GrassBoss_C")
    local second_weapon = weapon_object(
        "context_refresh_weapon_2", 11,
        "BP_GatlingGun_NPC_GrassBoss_C")
    local third_weapon = weapon_object(
        "context_refresh_weapon_3", 11,
        "BP_GatlingGun_NPC_GrassBoss_C")
    local function zoe_shooter(address, weapon)
        local shooter = object(address)
        shooter.weapon = weapon
        shooter.WalkSpeedMultiplierInAim = 0.35
        shooter.bIsDisableShootingTemporarily = false
        shooter.base_weapon_disabled = false
        shooter.ReleaseTrigger = function() end
        shooter.SetDisableShootFlag = function(self, flag, disabled)
            assert_equal(flag, "ZSFHelicopterMountedBaseWeapon",
                "context refresh uses the isolated Zoe base-weapon flag")
            self.base_weapon_disabled = disabled
        end
        shooter.GetHasWeapon = function(self) return self.weapon end
        return shooter
    end
    local first_shooter = zoe_shooter(
        "context_refresh_zoe_shooter_1",
        first_weapon
    )
    local second_shooter = zoe_shooter(
        "context_refresh_zoe_shooter_2",
        third_weapon
    )
    local active_shooter = first_shooter
    service.player = player
    service.zoe = zoe
    service.rider_component = rider
    service.ride_marker = marker
    service.state = HelicopterService.STATES.MOUNTED
    service.mounted_session = {
        phase = HelicopterService.STATES.MOUNTED,
        runtime_generation = root.runtime_generation,
        actor_generation = root.actor_generation,
        player_address = service:address(player),
        zoe_address = service:address(zoe),
        rider_address = service:address(rider),
        marker_address = service:address(marker),
    }
    service.try_begin_mounted_sp_session = function() return false end
    service.get_component = function(_, actor, class_path)
        if class_path ~= "/Script/Pal.PalShooterComponent" then
            return nil
        end
        if actor == player then return player_shooter end
        if actor == zoe then return active_shooter end
        return nil
    end
    service.get_components = function(_, actor, class_path)
        if actor == player
            and class_path == "/Script/Pal.PalShooterComponent"
        then
            return { player_shooter }
        end
        return {}
    end

    local first_component = object("context_refresh_rapid_1")
    local second_component = object("context_refresh_rapid_2")
    service.mounted_machinegun_component = first_component
    service.mounted_machinegun_component_address = first_component.address
    service.mounted_machinegun_aim_mesh = object("context_refresh_aim")
    service.update_mounted_machinegun_aim = function() return true end

    assert_true(service:try_prepare_mounted_combat_context(1.0),
        "the first exact mounted combat context is acquired")
    assert_equal(service.mounted_session.machinegun_component_address,
        first_component.address,
        "the first rapid component owns the mounted session")
    assert_equal(first_shooter.WalkSpeedMultiplierInAim, 0.35,
        "the independent gun never changes Zoe's ground Shooter")
    assert_equal(first_shooter.base_weapon_disabled, true,
        "the ground rifle cannot overlap the first rapid component")

    service.mounted_machinegun_component = second_component
    service.mounted_machinegun_component_address = second_component.address
    assert_true(service:try_prepare_mounted_combat_context(1.5),
        "a transient rapid-component replacement is reacquired")
    assert_equal(service.mounted_session.machinegun_component_address,
        second_component.address,
        "the mounted session follows the new component")
    assert_equal(first_shooter.WalkSpeedMultiplierInAim, 0.35,
        "the ground Shooter remains unchanged across component replacement")
    assert_equal(first_shooter.base_weapon_disabled, true,
        "the ground rifle stays blocked across component replacement")
    assert_equal(player_shooter.disabled, true,
        "player input remains blocked across component replacement")

    service:clear_mounted_combat_context()
    assert_equal(player_shooter.disabled, false,
        "context teardown restores the player weapon")
    assert_equal(first_shooter.base_weapon_disabled, false,
        "context teardown releases the Zoe base-weapon flag")
    assert_equal(second_shooter.WalkSpeedMultiplierInAim, 0.35,
        "context teardown never mutates Zoe Shooter aim tuning")
end

-- Combat readiness is recoverable capability state, never boarding authority.
-- A prolonged discovery failure keeps the native rider mounted, retains the
-- independent player guard and continues low-frequency retries.
do
    local service, root = new_fixture()
    local player = object("combat_wait_player")
    local zoe = object("combat_wait_zoe")
    local rider = object("combat_wait_rider")
    local marker = object("combat_wait_marker")
    service.player = player
    service.zoe = zoe
    service.rider_component = rider
    service.ride_marker = marker
    service.state = HelicopterService.STATES.MOUNTED
    service.mounted_session = {
        phase = HelicopterService.STATES.MOUNTED,
        runtime_generation = root.runtime_generation,
        actor_generation = root.actor_generation,
        player_address = service:address(player),
        zoe_address = service:address(zoe),
        rider_address = service:address(rider),
        marker_address = service:address(marker),
        combat_context_attempts = 0,
        combat_context_deadline = 12.0,
    }
    service.try_begin_mounted_sp_session = function()
        return false
    end
    local context_available = false
    local cache_calls = 0
    local recovered_component = object("combat_wait_rapid_component")
    service.cache_mounted_combat_context = function(self)
        cache_calls = cache_calls + 1
        if not context_available then
            return false
        end
        self.mounted_machinegun_component = recovered_component
        self.mounted_machinegun_component_address = recovered_component.address
        return true
    end
    local dismount_calls = 0
    service.restore_passengers = function()
        dismount_calls = dismount_calls + 1
        return true
    end

    assert_equal(service:try_prepare_mounted_combat_context(12.1), false,
        "unavailable combat context enters renewable retry state")
    assert_equal(service.state, HelicopterService.STATES.MOUNTED,
        "combat readiness timeout preserves native Ride")
    assert_equal(dismount_calls, 0,
        "combat readiness timeout never invokes the dismount path")
    assert_equal(service.mounted_session.combat_context_exhausted, false,
        "combat readiness never becomes session-terminal")
    assert_equal(root.helicopter.mounted_combat_context_failures, 0,
        "a short outage is not reported as prolonged")
    service:try_prepare_mounted_combat_context(14.2)
    assert_equal(root.helicopter.mounted_combat_context_failures, 1,
        "one prolonged readiness outage is recorded")
    service:try_prepare_mounted_combat_context(15.0)
    assert_equal(root.helicopter.mounted_combat_context_failures, 1,
        "continued retries do not duplicate the outage report")
    assert_equal(cache_calls, 3,
        "the prolonged outage continues bounded low-frequency attempts")
    context_available = true
    assert_true(service:try_prepare_mounted_combat_context(15.5),
        "the same mounted session recovers when objects become available")
    assert_equal(service.mounted_session.combat_context_ready, true,
        "recovered combat context becomes current")
    assert_equal(root.helicopter.mounted_combat_context_recoveries, 1,
        "recovery after a reported outage is observable")
    assert_equal(dismount_calls, 0,
        "recovery never invokes the dismount path")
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
    assert_equal(root.helicopter.mounted_character_action_preemptions, 1,
        "the boarding action preemption is observable")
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
    assert_equal(root.helicopter.mounted_damage_reaction_restores, 1,
        "reaction lease restoration is observable")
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

-- One native dismount reaches both normalize_zoe_dismount_physics and the
-- finish_session airborne failsafe. Those two callers must share one landing
-- assist lease. Otherwise the retired callback can re-enable ActionsComp under
-- the newer lease and combat root motion will keep Zoe floating while her aim
-- and body heading remain stale.
do
    local service, root, actions = new_fixture()
    root.actions = actions
    local movement = object("landing_assist_movement")
    movement.MovementMode = 3
    local zoe = object("landing_assist_zoe")
    zoe.location_z = 1000
    zoe.K2_GetActorLocation = function(self)
        return { X = 0, Y = 0, Z = self.location_z }
    end
    zoe.GetMovementBaseActor = function()
        return nil
    end
    local controller = object("landing_assist_controller")
    zoe.GetController = function()
        return controller
    end
    local ai_component = object("landing_assist_actions")
    local shooter = object("landing_assist_stock_shooter")
    local restore_order = {}
    shooter.bIsShooting = true
    shooter.release_calls = 0
    shooter.state_calls = 0
    shooter.ReleaseTrigger = function(self)
        self.release_calls = self.release_calls + 1
        restore_order[#restore_order + 1] = "release_trigger"
    end
    shooter.ChangeIsShooting = function(self, shooting, immediate)
        assert_equal(shooting, false,
            "landing cleanup clears the stock Shooter request")
        assert_equal(immediate, false,
            "landing cleanup uses ChangeIsShooting(false, false)")
        self.state_calls = self.state_calls + 1
        self.bIsShooting = shooting
        restore_order[#restore_order + 1] = "change_is_shooting"
    end
    local replacement_zoe = object("landing_assist_replacement_zoe")
    replacement_zoe.location_z = 950
    replacement_zoe.K2_GetActorLocation = zoe.K2_GetActorLocation
    replacement_zoe.GetMovementBaseActor = zoe.GetMovementBaseActor
    replacement_zoe.GetController = zoe.GetController
    local replacement_shooter = object("landing_assist_replacement_shooter")
    replacement_shooter.bIsShooting = true
    replacement_shooter.release_calls = 0
    replacement_shooter.state_calls = 0
    replacement_shooter.ReleaseTrigger = function(self)
        self.release_calls = self.release_calls + 1
    end
    replacement_shooter.ChangeIsShooting = function(self, shooting, immediate)
        assert_equal(shooting, false,
            "replacement Shooter reset would only write false")
        assert_equal(immediate, false,
            "replacement Shooter reset would use false/false")
        self.state_calls = self.state_calls + 1
        self.bIsShooting = shooting
    end
    ai_component.tick_enabled = true
    ai_component.disable_calls = 0
    ai_component.enable_calls = 0
    ai_component.IsComponentTickEnabled = function(self)
        return self.tick_enabled
    end
    ai_component.SetComponentTickEnabled = function(self, enabled)
        self.tick_enabled = enabled
        if enabled then
            self.enable_calls = self.enable_calls + 1
            restore_order[#restore_order + 1] = "enable_ai"
        else
            self.disable_calls = self.disable_calls + 1
        end
    end
    service.zoe = zoe
    service.state = HelicopterService.STATES.ABSENT
    service.movement_component = function(_, actor)
        return (actor == zoe or actor == replacement_zoe) and movement or nil
    end
    service.zoe_ai_action_component = function()
        return ai_component
    end
    service.get_component = function(_, actor, class_path)
        if actor == zoe
            and class_path == "/Script/Pal.PalShooterComponent"
        then
            return shooter
        end
        if actor == replacement_zoe
            and class_path == "/Script/Pal.PalShooterComponent"
        then
            return replacement_shooter
        end
        return nil
    end
    service.get_components = function(_, actor, class_path)
        if actor == zoe
            and class_path == "/Script/Pal.PalShooterComponent"
        then
            return { shooter }
        end
        if actor == replacement_zoe
            and class_path == "/Script/Pal.PalShooterComponent"
        then
            return { replacement_shooter }
        end
        return {}
    end
    service.preempt_zoe_character_action = function()
        return true
    end
    service.dispatch_zoe_ai_all_cancel = function()
        return true, "test_cancel"
    end

    local function scheduled_count()
        local count = 0
        for _ in pairs(actions.entries) do
            count = count + 1
        end
        return count
    end
    local function latest_callback()
        local latest = nil
        local latest_id = -1
        for _, entry in pairs(actions.entries) do
            local action_id = entry.token and entry.token.action_id or -1
            if action_id > latest_id then
                latest_id = action_id
                latest = entry.callback
            end
        end
        return latest
    end

    assert_true(service:begin_post_dismount_landing_assist(
        "native_ride_lost"), "the first airborne path starts one assist")
    local first_assist = service.landing_assist_active
    assert_true(type(first_assist) == "table",
        "the active landing lease is published")
    assert_equal(first_assist.zoe, zoe,
        "the landing lease captures the exact dismounted Zoe generation")
    assert_equal(service.landing_assist_serial, 1,
        "the first assist owns one serial")
    assert_equal(ai_component.tick_enabled, false,
        "combat ActionsComp is suppressed before freefall")
    assert_equal(scheduled_count(), 1,
        "the first assist schedules one continuation")

    assert_true(service:begin_post_dismount_landing_assist(
        "session_finish_airborne"),
        "the finish-session airborne path joins the active assist")
    assert_equal(service.landing_assist_active, first_assist,
        "both callers share the exact same landing lease")
    assert_equal(service.landing_assist_serial, 1,
        "coalescing never retires the live assist")
    assert_equal(first_assist.coalesced, 1,
        "the duplicate caller is observable")
    assert_equal(scheduled_count(), 1,
        "coalescing creates no competing callback")

    -- Simulate native combat code turning ActionsComp back on between samples.
    ai_component.tick_enabled = true
    zoe.location_z = 950
    local callback = latest_callback()
    assert_true(type(callback) == "function",
        "the landing continuation is available")
    callback()
    assert_equal(ai_component.tick_enabled, false,
        "the airborne watchdog renews AI suppression")
    assert_equal(first_assist.ai_reassertions, 1,
        "a native re-enable is counted and repaired")

    movement.MovementMode = 1
    shooter.bIsShooting = true
    -- A deploy/recall flap can replace service.zoe while the old actor's
    -- landing callback is still alive. That callback may clean only its own
    -- captured generation; touching the new partner would cancel valid fire.
    service.zoe = replacement_zoe
    replacement_shooter.bIsShooting = true
    restore_order = {}
    latest_callback()()
    latest_callback()()
    assert_equal(service.landing_assist_active, nil,
        "the landing lease retires after grounded confirmation")
    assert_equal(ai_component.tick_enabled, true,
        "ordinary AI Tick returns only after Zoe is grounded")
    assert_equal(shooter.bIsShooting, false,
        "the landing boundary cannot reopen AI with a stale firing latch")
    assert_equal(replacement_shooter.bIsShooting, true,
        "an old landing assist never clears the replacement Zoe Shooter")
    assert_equal(replacement_shooter.release_calls, 0,
        "an old landing assist never releases the replacement Zoe trigger")
    assert_equal(replacement_shooter.state_calls, 0,
        "an old landing assist never mutates replacement bIsShooting")
    assert_true(shooter.release_calls >= 1 and shooter.state_calls >= 1,
        "landing restore pairs the weapon trigger and PalShooter state resets")
    assert_equal(restore_order[1], "release_trigger",
        "landing restore releases the stock trigger before AI resumes")
    assert_equal(restore_order[2], "change_is_shooting",
        "landing restore clears bIsShooting after the weapon release")
    assert_equal(restore_order[3], "enable_ai",
        "AI resumes only after both stock-Shooter states are quiesced")

    assert_true(service:begin_post_dismount_landing_assist(
        "already_grounded"), "a grounded dismount is accepted")
    assert_equal(service.landing_assist_active, nil,
        "a ground-only probe never leaves a stale active lease")
end

-- The bounded post-dismount idle guard is deliberately retryable. A live
-- character action blocks it, and a failed paired reset must not consume the
-- one successful-reset lease before a later Follow/Standby probe can retry.
do
    local service, root, actions = new_fixture()
    root.actions = actions
    local zoe = object("idle_shooter_retry_zoe")
    zoe.CustomTimeDilation = 1.0
    zoe.K2_GetActorLocation = function()
        return { X = 0, Y = 0, Z = 100 }
    end
    zoe.GetMovementBaseActor = function()
        return nil
    end
    local shooter = object("idle_shooter_retry_stock_shooter")
    shooter.bIsDisableShootingTemporarily = false
    shooter.IsShooting = function()
        return true
    end
    local follow_class = object("idle_shooter_retry_follow_class")
    follow_class.GetFullName = function()
        return "/Script/Pal.PalAIActionOtomoFollow"
    end
    local follow_action = object("idle_shooter_retry_follow_action")
    follow_action.GetClass = function()
        return follow_class
    end
    local ai_component = object("idle_shooter_retry_ai_component")
    ai_component.GetCurrentAction_BP = function()
        return follow_action
    end
    local controller = object("idle_shooter_retry_controller")
    controller.GetAIActionComponent = function()
        return ai_component
    end
    zoe.GetController = function()
        return controller
    end
    local character_component = object("idle_shooter_retry_character_component")
    local busy_action = object("idle_shooter_retry_busy_action")
    busy_action.class = "BP_NPCAction_WeaponUse_C"
    character_component.current = busy_action
    character_component.GetCurrentAction = function(self)
        return self.current
    end
    service.zoe = zoe
    service.state = HelicopterService.STATES.ABSENT
    service.movement_component = function()
        return nil
    end
    service.zoe_action_component = function()
        return character_component
    end
    service.get_component = function(_, actor, class_path)
        if actor == zoe
            and class_path == "/Script/Pal.PalShooterComponent"
        then
            return shooter
        end
        return nil
    end
    service.cached_parameter = function()
        return nil
    end
    local reset_attempts = 0
    service.quiesce_all_zoe_shooter_triggers = function(_, reason, target)
        assert_equal(reason, "post_dismount_idle_action",
            "idle reset uses its narrow diagnostic reason")
        assert_equal(target, nil,
            "the live post-dismount probe uses current Zoe by default")
        reset_attempts = reset_attempts + 1
        return reset_attempts >= 2, 1
    end
    local idle_events = {}
    service.logger.emit = function(_, level, event, fields)
        if event == "helicopter_post_dismount_idle_shooter_reset" then
            idle_events[#idle_events + 1] = {
                level = level,
                reset = fields.reset,
            }
        end
    end
    local function latest_callback()
        local latest = nil
        local latest_id = -1
        for _, entry in pairs(actions.entries) do
            local action_id = entry.token and entry.token.action_id or -1
            if action_id > latest_id then
                latest_id = action_id
                latest = entry.callback
            end
        end
        assert_true(type(latest) == "function",
            "the next post-dismount probe remains scheduled")
        return latest
    end

    service:schedule_post_dismount_probe_chain("idle_retry_unit")
    latest_callback()()
    assert_equal(reset_attempts, 0,
        "an active character action blocks idle Shooter cleanup")
    assert_equal(root.helicopter.post_dismount_idle_shooter_resets, 0,
        "a blocked probe cannot consume the successful-reset lease")

    character_component.current = nil
    latest_callback()()
    assert_equal(reset_attempts, 1,
        "the first truly idle probe attempts one paired reset")
    assert_equal(root.helicopter.post_dismount_idle_shooter_resets, 0,
        "a failed reset is not recorded as done")
    assert_equal(idle_events[1].level, "ERROR",
        "a failed idle reset remains observable")
    assert_equal(idle_events[1].reset, false,
        "the failed probe reports its false reset result")

    latest_callback()()
    assert_equal(reset_attempts, 2,
        "the next idle probe retries after the failed reset")
    assert_equal(root.helicopter.post_dismount_idle_shooter_resets, 1,
        "only the successful retry consumes the bounded reset lease")
    assert_equal(idle_events[2].level, "WARN",
        "the successful corrective reset is observable")
    assert_equal(idle_events[2].reset, true,
        "the retry reports its successful reset result")

    latest_callback()()
    assert_equal(reset_attempts, 2,
        "a successful idle reset prevents later duplicate cleanup")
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
    service.mounted_ai_action_component_tick_snapshot = {
        component = ai_component,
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
    assert_equal(root.helicopter.mounted_hit_reaction_cancels, 1,
        "the reaction cancel is observable")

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
    local service, root = new_fixture()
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
    assert_equal(root.helicopter.mounted_machinegun_aim_point_source,
        "camera_visibility_trace_hit",
        "the selected aim source remains observable")
    assert_equal(root.helicopter.mounted_machinegun_aim_rotation_source,
        "player_camera_manager",
        "the selected camera rotation remains observable")
end

-- The current mounted gun is a Zoe-only enemy-helicopter component whose sole
-- CDO bakes a fixed 50 ms interval and fixed damage before AddComponentByClass.
-- A 20 ms poll with an absolute 50 ms deadline invokes ShootBullet;
-- no generator, equipped weapon or ammunition structure is read or written.
-- CurrentShootCount is deliberately non-authoritative: the user saw projectiles
-- while that exposed value stayed at zero in the real game.
do
    local service, root, actions, ue = new_fixture()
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
    assert_equal(root.helicopter.mounted_machinegun_ammo_model,
        "component_unlimited",
        "the firing path has no magazine or reload state")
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
        machinegun_component_address = rapid.address,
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
    service.update_mounted_machinegun_aim = function() return true end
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
    assert_equal(root.helicopter.mounted_machinegun_fire_mapping_keys,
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
    assert_equal(root.helicopter.mounted_machinegun_direct_shots, 60,
        "each successful ShootBullet dispatch is retained")
    assert_equal(rapid.CurrentShootCount, 0,
        "the non-authoritative Blueprint counter may remain zero while firing")
    service:update_mounted_machinegun_input(10.05)
    assert_equal(#service.pending_machinegun_shots, 0,
        "doubling minigun RPM does not double bonus-rocket trials")
    service:update_mounted_machinegun_input(10.1)
    assert_equal(#service.pending_machinegun_shots, 1,
        "the original 10 Hz bonus-rocket cadence is preserved")
    service:update_mounted_machinegun_input(13.0)
    assert_equal(root.helicopter.mounted_machinegun_cadence_samples, 1,
        "one slow sample observes the owned dispatch loop")
    assert_equal(root.helicopter.mounted_machinegun_cadence_observed_shots, 60,
        "the diagnostic records sixty ShootBullet dispatches")
    assert_equal(root.helicopter.mounted_machinegun_cadence_last_rps, 20,
        "the measured callback cadence is exactly 1200 RPM")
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
    assert_equal(root.helicopter.mounted_machinegun_direct_shots, 62,
        "zero CurrentShootCount never suppresses visible firing")
    assert_equal(service.mounted_machinegun_trigger_down, true,
        "counterless dispatch remains held instead of stopping after three rounds")
    assert_equal(root.helicopter.mounted_machinegun_direct_shot_failures, 0,
        "a successful nil-returning Blueprint dispatch is not a failure")

    held = false
    service:update_mounted_machinegun_input(14.3)

    held = true
    fire_clock = 14.5
    assert_true(service:update_mounted_machinegun_input(14.5),
        "a delayed-frame test starts a fresh direct-fire loop")
    local delayed_entry = actions.entries[fire_key]
    fire_clock = 14.63
    delayed_entry.callback()
    assert_equal(root.helicopter.mounted_machinegun_direct_shots, 64,
        "one delayed poll catches up both elapsed 50 ms shot deadlines")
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
    assert_equal(service:update_mounted_machinegun_input(15.0), false,
        "a remap refresh immediately retires the old gamepad trigger")
    active_fire_key_name = "Gamepad_RightShoulder"
    assert_true(service:update_mounted_machinegun_input(15.01),
        "the remapped WeaponUse key starts the dispatch-failure guard test")
    local failed_entry = actions.entries[fire_key]
    for _ = 1, 9 do
        fire_clock = fire_clock + 0.02
        failed_entry.callback()
    end
    assert_equal(root.helicopter.mounted_machinegun_direct_shot_failures, 3,
        "three real dispatch exceptions are rejected")
    assert_equal(service.mounted_machinegun_trigger_down, false,
        "three dispatch exceptions fail closed")
    assert_equal(actions.entries[fire_key], nil,
        "the failed direct-fire loop removes its native action")
    assert_equal(service.mounted_machinegun_fire_fault_latched, true,
        "the same held input is fault-latched after repeated failure")
    assert_equal(root.helicopter.mounted_machinegun_fire_fault_latches, 1,
        "one failed hold cycle creates exactly one fault latch")
    assert_equal(service:update_mounted_machinegun_input(15.2), false,
        "holding the mapped input cannot restart a failed loop")
    assert_equal(actions.entries[fire_key], nil,
        "the fault latch prevents 100 ms restart churn")
    held = false
    service:update_mounted_machinegun_input(15.3)
    assert_equal(service.mounted_machinegun_fire_fault_latched, false,
        "releasing the mapped input rearms the next input cycle")
    mapped_fire_key_names = {}
    active_fire_key_name = "LeftMouseButton"
    held = true
    assert_equal(service:update_mounted_machinegun_input(16.1), false,
        "an empty action mapping fails closed without a physical-key fallback")
    held = false
    service:release_mounted_machinegun_context("unit_test", false)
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
    local service, root, _, ue = new_fixture()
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
        if class == aim_class then
            return aim_mesh
        elseif class == rapid_class then
            return component
        end
        return nil
    end
    service.ensure_mounted_machinegun_component =
        HelicopterService.ensure_mounted_machinegun_component
    service.zoe = zoe
    service.helicopter_visual = visual

    assert_true(service:ensure_mounted_machinegun_component(),
        "the sole fixed-damage Blueprint is created")
    assert_equal(add_count, 2,
        "the initial context creates exactly one aim mesh and one gun")
    assert_equal(service.mounted_machinegun_fixed_damage, 48,
        "the sole component records fixed damage 48")
    assert_equal(root.helicopter.mounted_machinegun_damage_readback, 48,
        "fixed Blueprint damage reads back as 48")
    assert_equal(aim_mesh.StaticMesh, stock_gun_mesh,
        "the reusable component retains the stock muzzle-bearing mesh")
    assert_equal(root.helicopter.machinegun_muzzle_socket_verified, true,
        "the reusable component records an exact stock muzzle verification")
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
    assert_equal(root.helicopter.mounted_machinegun_damage, 48,
        "obsolete input cannot alter the fixed damage")
    service:release_mounted_machinegun_context("fixed_unit_test", false)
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

-- Shooter restoration is a write lease, not a blind snapshot. If native combat
-- changes the disable flag after the mod's write, its newer value wins.
do
    local service, root = new_fixture()
    local zoe = object("shooter_lease_zoe")
    local shooter = object("shooter_lease_shooter")
    shooter.bIsDisableShootingTemporarily = false
    shooter.ReleaseTrigger = function() end
    service.zoe = zoe
    service.get_component = function(_, actor, class_path)
        if actor == zoe
            and class_path == "/Script/Pal.PalShooterComponent"
        then
            return shooter
        end
        return nil
    end
    service.get_components = function(_, actor, class_path)
        if actor == zoe
            and class_path == "/Script/Pal.PalShooterComponent"
        then
            return { shooter }
        end
        return {}
    end

    assert_true(service:quiesce_zoe_shooter(),
        "the mod owns its successful shoot-disable write")
    assert_equal(shooter.bIsDisableShootingTemporarily, true,
        "quiesce writes the temporary disable flag")
    shooter.bIsDisableShootingTemporarily = false
    assert_true(service:restore_zoe_shooter(),
        "a native ownership change becomes a successful restore no-op")
    assert_equal(shooter.bIsDisableShootingTemporarily, false,
        "native combat's newer disable value is preserved")
    assert_equal(root.helicopter.shooter_disable_restores, 0,
        "no stale flag restoration is claimed")
    assert_equal(root.helicopter.shooter_disable_restore_skips, 1,
        "the ownership mismatch is recorded once")
end

-- The renewable mounted-fire guard keeps the pre-session baseline when a hit
-- transiently disables shooting, so dismount cannot strand Zoe disabled.
do
    local service = new_fixture()
    local zoe = object("mounted_shooter_baseline_zoe")
    local shooter = object("mounted_shooter_baseline_shooter")
    shooter.bIsDisableShootingTemporarily = false
    shooter.ReleaseTrigger = function() end
    service.zoe = zoe
    service.get_component = function(_, actor, class_path)
        if actor == zoe
            and class_path == "/Script/Pal.PalShooterComponent"
        then
            return shooter
        end
        return nil
    end
    assert_true(service:quiesce_zoe_shooter(),
        "summon captures the ordinary enabled baseline")
    assert_true(service:write_zoe_shooter_disabled(shooter, false, true),
        "mounted fire releases the Shooter")
    shooter.bIsDisableShootingTemporarily = true
    assert_true(service:write_zoe_shooter_disabled(shooter, false, true),
        "the mounted guard repairs a hit-side disable")
    assert_true(service:quiesce_zoe_shooter(),
        "dismount quiesces the repaired Shooter")
    assert_true(service:restore_zoe_shooter(),
        "dismount restores the pre-session baseline")
    assert_equal(shooter.bIsDisableShootingTemporarily, false,
        "Zoe is not left unable to shoot after dismount")
end

-- Camera-relative nose turning is owned by the visual proxy Blueprint. The
-- high-frequency Lua loop must not poll movement keys or publish reflected
-- heading properties while mounted.
do
    local source = assert(io.open(
        "zsf/helicopter/service.lua",
        "rb"
    )):read("*a")
    assert_equal(source:find("update_mounted_visual_heading", 1, true), nil,
        "mounted Lua no longer owns visual heading")
    assert_equal(source:find('self:key_down("W")', 1, true), nil,
        "mounted Lua does not poll forward input")
    assert_equal(source:find('self:key_down("A")', 1, true), nil,
        "mounted Lua does not poll strafe input")
    assert_equal(source:find("bTurnToVisualHeading", 1, true), nil,
        "mounted Lua does not publish a reflected heading latch")
    assert_equal(source:find("VisualHeadingRotation", 1, true), nil,
        "mounted Lua does not publish reflected camera yaw")
end

-- Native Ride removes Zoe from the holder's deployed slot. The exact rider
-- marker wins over a stale controller cache, and a lost marker must remain
-- absent for the bounded grace interval before teardown.
do
    local service, root = new_fixture()
    local zoe = object("mounted_observe_zoe")
    local rider = object("mounted_observe_rider")
    local controller = object("mounted_observe_controller")
    local proxy = object("mounted_observe_proxy")
    local marker = object("mounted_observe_marker")
    local riding = true
    local now = 10.0
    rider.GetRideMarker = function()
        return riding and marker or nil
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

    assert_true(service:observe({ zoe_actor = zoe }).ok,
        "mounted observation succeeds while holder reports inactive")
    assert_equal(teardown_reason, nil,
        "exact rider marker overrides the stale controller cache")

    riding = false
    service:observe({ zoe_actor = zoe })
    assert_equal(teardown_reason, nil,
        "one missing marker sample remains inside the ride-loss grace")
    now = 10.2
    service:observe({ zoe_actor = zoe })
    assert_equal(teardown_reason, nil,
        "a transient combat-time marker loss does not eject the player")
    now = 10.31
    service:observe({ zoe_actor = zoe })
    assert_equal(teardown_reason, "native_ride_lost",
        "a persistent native dismount tears down after the bounded grace")
end

-- Return animation owns its proxy for the full configured duration even when
-- native GetOff temporarily removes Zoe from the observer/holder context.
do
    local service, root = new_fixture()
    local proxy = object("return_proxy")
    service.active = true
    service.state = HelicopterService.STATES.RETURNING
    service.controller_actor = proxy
    service.context_actor_generation = root.actor_generation
    root.zoe.deployment_active = false
    local teardown_reason = nil
    service.force_teardown = function(_, reason)
        teardown_reason = reason
    end

    local observed = service:observe(nil)
    assert_true(observed.ok, "missing Zoe context is accepted during return")
    assert_equal(observed.code, "helicopter_return_in_progress",
        "returning proxy reports its dedicated observation state")
    assert_equal(teardown_reason, nil,
        "returning proxy is not torn down as a world loss")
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
    service.mounted_damage_mode = "native_bridge"
    hp.IsImmortality = false

    assert_true(service:before_native_damage(zoe, 0, 100, 100),
        "combat hit enters native mounted path")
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
    local source = assert(io.open("zsf/helicopter/service.lua", "rb")):read("*a")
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
        "WBP_PartnerSkillInfo_C",
    }) do
        assert_equal(source:find(forbidden, 1, true), nil,
            "removed legacy dependency: " .. forbidden)
    end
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
    for _, muzzle_contract in ipairs({
        "/Script/Engine.StaticMeshComponent",
        "Socket_Muzzle",
        '"SetStaticMesh"',
        '"DoesSocketExist"',
        "346.2220925094973",
    }) do
        assert_true(source:find(muzzle_contract, 1, true) ~= nil,
            "stock machine-gun muzzle contract: " .. muzzle_contract)
    end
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
    local approach = source:match(
        "function HelicopterService:update_approach.-\nend\n\nfunction HelicopterService:update_return"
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
    local destroy_actor = source:match(
        "function HelicopterService:destroy_actor.-\nend\n\nfunction HelicopterService:retire_proxy_actors"
    )
    assert_true(destroy_actor ~= nil, "the proxy destroy boundary is present")
    local destroy_dispatch = assert(destroy_actor:find(
        "actor:K2_DestroyActor()",
        1,
        true
    ), "the proxy destroy boundary dispatches K2_DestroyActor")
    assert_equal(destroy_actor:find("self:is_valid", destroy_dispatch, true),
        nil, "the retired proxy wrapper is never validated after destroy")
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
    local resummon_dispatch = source:match(
        "function HelicopterService:try_dispatch_resummon.-\nend\n\nfunction HelicopterService:schedule_partner_toggle"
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
    assert_true(source:find("marker:SetRidingFlag(false)", 1, true) ~= nil,
        "transient marker cleanup clears only its own riding flag")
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
    assert_equal(source:find('"SetActiveAI"', 1, true), nil,
        "mounted isolation never deactivates or replaces Zoe's controller")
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
    local source = assert(io.open("zsf/helicopter/service.lua", "rb")):read("*a")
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
        ~= nil, "transient partner component is explicitly destroyed")
end

-- The packaged localization is the user-facing partner-skill contract.
do
    local ko = assert(io.open(
        "../PalSchema/translations/ko/zoe_support_fire.json",
        "rb"
    )):read("*a")
    assert_true(ko:find('"PARTNERSKILL_ZoeSupportFire": "헬기 탑승"', 1, true)
        ~= nil, "Korean partner-skill name is packaged")
    assert_true(ko:find(
        '"PAL_FIRST_SPAWN_DESC_ZoeSupportFire": "발동하면 조이가 무장헬기를 불러',
        1,
        true
    ) ~= nil, "the 0.8.13 Korean partner-skill description is packaged")
    assert_true(ko:find(
        '"ACTION_SKILL_ZoeHelicopterMachineGun": "기관총 사격"',
        1,
        true
    ) ~= nil, "Korean mounted machine-gun label is packaged")
    -- 언어 설정별 번역 파일이 전부 동봉된다(0.8.13).
    for _, language in ipairs({ "en", "ja", "zh-Hans", "ru" }) do
        local handle = io.open(
            "../PalSchema/translations/" .. language .. "/zoe_support_fire.json",
            "rb"
        )
        assert_true(handle ~= nil,
            "translation file is packaged for " .. language)
        local body = handle:read("*a")
        handle:close()
        assert_true(body:find("PARTNERSKILL_ZoeSupportFire", 1, true) ~= nil,
            "partner-skill rows exist for " .. language)
    end
end

-- Partner-skill toggles come only from the stock controller request. The
-- separate mounted short-interact repair resolves PalPlayerInput mappings and
-- never assumes a physical keyboard key.
do
    local source = assert(io.open("zsf/helicopter/service.lua", "rb")):read("*a")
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
        "the stock partner request is the sole helicopter toggle input")
    assert_equal(source:find("update_partner_hold_adapter", 1, true), nil,
        "the physical-key helicopter toggle fallback is absent")
    assert_equal(source:find('self:key_down("F")', 1, true), nil,
        "mounted interaction never assumes the keyboard F key")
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
    assert_true(source:find("OnChangeOtomoActive", 1, true) ~= nil,
        "native deploy/recall boundary prepares the partner component")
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
    assert_equal(source:find('self:key_down("LeftMouseButton")', 1, true), nil,
        "mounted fire never hard-codes the physical mouse button")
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
        "local MACHINEGUN_FIXED_DAMAGE = 48", 1, true
    ) ~= nil, "the sole Zoe-only Blueprint has fixed damage 48")
    assert_true(source:find(
        'stats_source = "blueprint_cdo_fixed"', 1, true
    ) ~= nil, "mounted stats come from the sole fixed Blueprint CDO")
    assert_true(source:find(
        "MACHINEGUN_FIRE_POLL_MS = 20", 1, true
    ) ~= nil, "the 1200 RPM loop polls every 20 ms")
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
    assert_true(source:find(
        "local aim_ready = self:update_mounted_machinegun_aim()",
        1,
        true
    ) ~= nil, "each due shot batch refreshes the hidden muzzle transform")
    assert_equal(source:find("Const_WeaponDamage =", 1, true), nil,
        "Lua never post-writes the baked Blueprint damage")
    assert_equal(source:find("Const_ShootInterval =", 1, true), nil,
        "Lua never post-writes the baked Blueprint interval")
    assert_true(source:find(
        'firing_route = "mod_local_blueprint_shootbullet_loop"', 1, true
    ) ~= nil, "mounted fire uses the verified direct Blueprint loop")
    assert_true(source:find(
        'self.ue:method(component, "ShootBullet", nil)', 1, true
    ) ~= nil, "the loop invokes the component's public ShootBullet function")
    assert_true(source:find("MACHINEGUN_FIRE_KEY", 1, true) ~= nil,
        "mounted fire has an independently cancellable loop key")
    assert_equal(source:find(
        'firing_route = "mod_local_blueprint_stock_timer"', 1, true
    ), nil, "the proven-nonfiring PullTrigger timer route stays retired")
    assert_equal(source:find(
        'ExecuteUbergraph_BP_CombatHeliRpidWeaponComponent', 1, true
    ), nil, "Lua never dispatches a numeric Blueprint entry point")
    assert_true(source:find("component_unlimited_no_magazine", 1, true)
        ~= nil, "mounted fire has no magazine or reload dependency")
    assert_true(source:find("ZSFHelicopterMountedBaseWeapon", 1, true)
        ~= nil, "Zoe's native rifle has one isolated mounted shoot flag")
    assert_true(source:find("refresh_mounted_zoe_shoot_block", 1, true)
        ~= nil, "the exact Zoe Shooter flag is renewed while mounted")
    assert_true(source:find("release_mounted_zoe_shoot_blocks", 1, true)
        ~= nil, "every Zoe Shooter generation is restored on teardown")
    assert_true(source:find("shooter:ReleaseTrigger()", 1, true) ~= nil,
        "shooter setup and owned-state restoration can release stale fire")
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
    assert_true(source:find(
        "capture_native_ride_target_override",
        1,
        true
    ) ~= nil, "Ride captures an exact native target ownership lease")
    assert_true(source:find(
        '"SetIsOverrideTarget"',
        1,
        true
    ) ~= nil, "a still-owned stale native ride target can be cleared")
    assert_true(source:find(
        "original_considered_location",
        1,
        true
    ) ~= nil, "the lease tracks the ballistic point read by the rifle")
    assert_true(source:find(
        "lease.original_is_override == true",
        1,
        true
    ) ~= nil, "pre-existing targets use conditional snapshot restoration")
    assert_true(source:find(
        "lease.ride_confirmed ~= true and lease.ride_dispatched ~= true",
        1,
        true
    ) ~= nil, "only an exact Ride transition may clear a new override")
    local pre_ride_capture = assert(source:find(
        "if not self:capture_native_ride_target_override() then",
        1,
        true
    ), "pre-Ride target capture exists")
    local native_ride_call = assert(source:find(
        "return rider:Ride(marker, true)",
        1,
        true
    ), "native Ride call exists for target ownership ordering")
    assert_true(pre_ride_capture < native_ride_call,
        "target ownership is captured before native Ride mutates it")
    assert_equal(source:find('zsf_helicopter_zoe_shooter_restore', 1, true),
        nil, "GetOff has no delayed rifle-state reset")
    assert_equal(source:find('ShooterStateLease.capture', 1, true), nil,
        "the retired PalShooter weapon-state lease is absent")
    assert_equal(source:find('target_direction_restore_armed', 1, true), nil,
        "helicopter teardown never restores an unowned ballistic direction")
    assert_true(source:find(
        'current ~= snapshot.disabled_written', 1, true
    ) ~= nil, "shoot-disable restoration checks the mod's last write")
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
        "scale_mounted_damage(native_damage)",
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
        "virtual void on_update()",
        1,
        true
    ))
    local update_finish = assert(source:find(
        "virtual void on_unreal_init()",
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

    local service_source = assert(io.open(
        "zsf/helicopter/service.lua",
        "rb"
    )):read("*a")
    assert_true(service_source:find(
        "parameter.AdditionalEnemyReceiveDamageRate = 0.50",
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
