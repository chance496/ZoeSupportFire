-- The helicopter actor itself: class, spawning, look and removal.
local Result = require("zsf.result")
local Constants = require("zsf.helicopter.constants")
local Support = require("zsf.helicopter.support")
local CONFIG, FLIGHT_MODE = Constants.CONFIG, Constants.FLIGHT_MODE
local add, distance, scaled = Support.add, Support.distance, Support.scaled
local reflected_value_text = Support.reflected_value_text
local spawn_transform, unwrap = Support.spawn_transform, Support.unwrap

local Proxy = {}

local PROXY_PACKAGE =
    "/Game/Mods/ZoeSupportFire/Helicopter/BP_ZSFHelicopterVisualProxy"
local PROXY_CLASS = "BP_ZSFHelicopterVisualProxy_C"
local HELICOPTER_SKELETAL_MESH_ASSET =
    "/Game/Pal/Model/Other/AttackHelicopter/"
        .. "SK_AttackHelicopter.SK_AttackHelicopter"
local HELICOPTER_ANIMATION_ASSET =
    "/Game/Pal/Model/Other/AttackHelicopter/"
        .. "AS_AttackHelicopter.AS_AttackHelicopter"
local ZOE_HELICOPTER_BODY_TEXTURE_ASSET =
    "/Game/Mods/ZoeSupportFire/Helicopter/Textures/"
        .. "T_ZoeAttackHelicopter_B_pink.T_ZoeAttackHelicopter_B_pink"
local ZOE_HELICOPTER_BODY_TEXTURE_PACKAGE =
    "/Game/Mods/ZoeSupportFire/Helicopter/Textures/"
        .. "T_ZoeAttackHelicopter_B_pink"
local ZOE_HELICOPTER_BODY_TEXTURE_NAME =
    "T_ZoeAttackHelicopter_B_pink"
local HELICOPTER_BODY_TEXTURE_PARAMETER = "Base Texture"

function Proxy:resolve_proxy_class(force_reload)
    local generation = self.root.actor_generation or 0
    if not force_reload
        and self.proxy_class_generation == generation
        and self:is_valid(self.proxy_class)
    then
        return self.proxy_class
    end

    -- UObject wrappers can remain truthy after their underlying object has
    -- been invalidated by a world transition. Never reuse a cache entry on
    -- Lua truthiness alone.
    self.proxy_class = nil
    self.proxy_class_generation = nil
    self.logger:emit("WARN", "helicopter_proxy_class_load_begin", {
        requested_class = PROXY_CLASS,
        requested_package = PROXY_PACKAGE,
        world_generation = generation,
    })
    local proxy = self:load_class(PROXY_PACKAGE, PROXY_CLASS)
    if self:is_valid(proxy) then
        self.proxy_class = proxy
        self.proxy_class_generation = generation
        self.logger:emit("WARN", "helicopter_proxy_class_loaded", {
            requested_class = PROXY_CLASS,
            requested_package = PROXY_PACKAGE,
            world_generation = generation,
        })
        return proxy
    end
    return nil
end

function Proxy:ensure_proxy_class()
    local proxy = self:resolve_proxy_class(false)
    if self:is_valid(proxy) then
        return proxy
    end
    -- One forced re-resolution is permitted. A second failed lookup is a
    -- stable class-load failure for this summon attempt.
    proxy = self:resolve_proxy_class(true)
    if self:is_valid(proxy) then
        return proxy
    end
    self.logger:emit("ERROR", "class_load_failed", {
        requested_class = PROXY_CLASS,
        requested_package = PROXY_PACKAGE,
        world_generation = self.root.actor_generation or 0,
    })
    return nil
end

function Proxy:load_stock_visuals()
    if not self:is_valid(self.helicopter_skeletal_mesh) then
        self.helicopter_skeletal_mesh = nil
        self.helicopter_skeletal_mesh =
            self:load_object(HELICOPTER_SKELETAL_MESH_ASSET)
    end
    if not self:is_valid(self.helicopter_animation) then
        self.helicopter_animation = nil
        self.helicopter_animation =
            self:load_object(HELICOPTER_ANIMATION_ASSET)
    end
    if not self:is_valid(self.zoe_helicopter_body_texture) then
        self.zoe_helicopter_body_texture = nil
        local loaded_texture = self.ue:load_packaged_object(
            ZOE_HELICOPTER_BODY_TEXTURE_PACKAGE,
            ZOE_HELICOPTER_BODY_TEXTURE_NAME
        )
        if loaded_texture.ok and self:is_valid(loaded_texture.value) then
            self.zoe_helicopter_body_texture = loaded_texture.value
        else
            -- Retain LoadAsset as a compatibility fallback, but pink livery is
            -- never a prerequisite for the flight proxy itself.
            self.zoe_helicopter_body_texture =
                self:load_object(ZOE_HELICOPTER_BODY_TEXTURE_ASSET)
        end
    end
    return self:is_valid(self.helicopter_skeletal_mesh)
        and self:is_valid(self.helicopter_animation)
end

function Proxy:apply_zoe_helicopter_texture(visual)
    if not self:is_valid(visual)
        or not self:is_valid(self.zoe_helicopter_body_texture)
    then
        return false
    end
    local parameter_name = self.ue:fname(HELICOPTER_BODY_TEXTURE_PARAMETER)
    if not parameter_name.ok then
        return false
    end

    -- The stock skeletal mesh contains a glass material and a body material.
    -- Locate the body by the parameter it actually exposes instead of relying
    -- on a cooked material-slot order that can change between game builds.
    local material_count = 0
    pcall(function()
        material_count = tonumber(unwrap(visual:GetNumMaterials())) or 0
    end)
    local body_slot = nil
    for slot = 0, material_count - 1 do
        local material = nil
        pcall(function()
            material = unwrap(visual:GetMaterial(slot))
        end)
        if self:is_valid(material) then
            local base_texture = nil
            pcall(function()
                base_texture = unwrap(material:K2_GetTextureParameterValue(
                    parameter_name.value
                ))
            end)
            if self:is_valid(base_texture) then
                body_slot = slot
                break
            end
        end
    end
    if body_slot == nil then
        return false
    end

    local dynamic_material = nil
    local dynamic_ok = pcall(function()
        dynamic_material = unwrap(
            visual:CreateAndSetMaterialInstanceDynamic(body_slot)
        )
    end)
    if not dynamic_ok or not self:is_valid(dynamic_material) then
        return false
    end
    local set_ok = pcall(function()
        dynamic_material:SetTextureParameterValue(
            parameter_name.value,
            self.zoe_helicopter_body_texture
        )
    end)
    if not set_ok then
        return false
    end

    local applied_texture = nil
    pcall(function()
        applied_texture = unwrap(dynamic_material:K2_GetTextureParameterValue(
            parameter_name.value
        ))
    end)
    if not self:is_same(applied_texture, self.zoe_helicopter_body_texture) then
        return false
    end
    self.helicopter_body_material = dynamic_material
    self.logger:emit("INFO", "helicopter_zoe_texture_applied", {
        body_slot = body_slot,
        parameter = HELICOPTER_BODY_TEXTURE_PARAMETER,
        texture = ZOE_HELICOPTER_BODY_TEXTURE_ASSET,
    })
    return true
end

function Proxy:make_session_token()
    local action_id = self.root:next_action_id()
    return table.concat({
        "zsf-heli",
        tostring(self.root.runtime_generation or 0),
        tostring(self.root.actor_generation or 0),
        tostring(action_id),
    }, ":")
end

function Proxy:spawn_actor_once(
    class,
    location,
    rotation,
    session_token
)
    if not self:is_valid(self.player)
        or not self:is_valid(class)
        or location == nil
        or rotation == nil
        or session_token == nil
    then
        return Result.err(
            "begin_spawn_failed",
            "invalid deferred-spawn input",
            "helicopter_spawn"
        )
    end
    local statics = self:gameplay_statics_default()
    if not self:is_valid(statics) then
        return Result.err(
            "begin_spawn_failed",
            "GameplayStatics is unavailable",
            "helicopter_spawn"
        )
    end
    local transform = spawn_transform(location, rotation)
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
        return Result.err(
            "begin_spawn_failed",
            begun.message or begun.code or "BeginDeferredActorSpawnFromClass failed",
            "helicopter_spawn"
        )
    end
    if not self:is_valid(begun.value) then
        return Result.err(
            "begin_spawn_failed",
            "BeginDeferredActorSpawnFromClass returned an invalid proxy",
            "helicopter_spawn"
        )
    end
    local initialized = pcall(function()
        begun.value.SessionToken = tostring(session_token)
        begun.value.TargetActor = self.player
        begun.value.MotionSourceActor = nil
        begun.value.FlightMode = FLIGHT_MODE.APPROACH
        begun.value.TargetHeight = CONFIG.boarding_height
        begun.value.MoveSpeed = CONFIG.entry_speed
        begun.value.ArrivalRadius = CONFIG.arrival_distance
        begun.value.bArrived = false
        begun.value.bFailed = false
        begun.value.ApproachOffset = { X = 0.0, Y = 0.0, Z = 0.0 }
    end)
    if not initialized then
        self:begin_proxy_cleanup(
            begun.value,
            "deferred_spawn_initialization_failed"
        )
        return Result.err(
            "post_spawn_invalid",
            "deferred proxy initialization failed",
            "helicopter_spawn"
        )
    end
    local finished = self.ue:method_object(
        statics,
        "FinishSpawningActor",
        begun.value,
        transform
    )
    if not finished.ok then
        self:begin_proxy_cleanup(
            begun.value,
            "finish_spawning_actor_failed"
        )
        return Result.err(
            "finish_spawn_failed",
            finished.message or finished.code or "FinishSpawningActor failed",
            "helicopter_spawn"
        )
    end
    local actor = finished.value
    if not self:is_valid(actor) then
        self:begin_proxy_cleanup(
            begun.value,
            "finished_proxy_invalid"
        )
        return Result.err(
            "post_spawn_invalid",
            "FinishSpawningActor returned an invalid proxy",
            "helicopter_spawn"
        )
    end
    local actual = self:get_location(actor)
    if actual == nil or distance(actual, location) > 5.0 then
        -- Fail closed: never leave a controller at the world origin. This
        -- fallback is only for bindings that finish at a default transform.
        if not self:teleport(actor, location, rotation) then
            self:begin_proxy_cleanup(
                actor,
                "spawn_transform_initialization_failed"
            )
            return Result.err(
                "post_spawn_invalid",
                "proxy transform could not be initialized",
                "helicopter_spawn"
            )
        end
        actual = self:get_location(actor)
    end
    if actual == nil or distance(actual, location) > 5.0 then
        self:begin_proxy_cleanup(
            actor,
            "spawn_transform_verification_failed"
        )
        return Result.err(
            "post_spawn_invalid",
            "proxy spawned outside the requested transform",
            "helicopter_spawn"
        )
    end
    local retained_token = nil
    pcall(function() retained_token = actor.SessionToken end)
    if reflected_value_text(retained_token) ~= tostring(session_token) then
        self:begin_proxy_cleanup(
            actor,
            "spawn_session_token_verification_failed"
        )
        return Result.err(
            "post_spawn_invalid",
            "spawned proxy did not retain its SessionToken",
            "helicopter_spawn"
        )
    end
    return Result.ok(actor, "proxy_spawned", "helicopter_spawn")
end

function Proxy:spawn_actor(class, location, rotation, session_token)
    if self.proxy_spawn_in_progress_token ~= nil then
        return Result.err(
            "duplicate_detected",
            "a helicopter proxy spawn is already in progress",
            "helicopter_spawn",
            {
                active_token = self.proxy_spawn_in_progress_token,
                requested_token = tostring(session_token),
            }
        )
    end
    self.proxy_spawn_in_progress_token = tostring(session_token)
    local ok, result = pcall(
        self.spawn_actor_once,
        self,
        class,
        location,
        rotation,
        session_token
    )
    self.proxy_spawn_in_progress_token = nil
    if not ok then
        return Result.err(
            "begin_spawn_failed",
            tostring(result),
            "helicopter_spawn"
        )
    end
    return result
end

function Proxy:quiesce_proxy_actor(actor)
    actor = unwrap(actor)
    if not self:is_valid(actor) then
        return true
    end
    local quiesced = true
    local function apply(callback)
        if not pcall(callback) then
            quiesced = false
        end
    end
    apply(function() actor.TargetActor = nil end)
    apply(function() actor.MotionSourceActor = nil end)
    apply(function() actor:SetActorHiddenInGame(true) end)
    apply(function() actor:SetActorEnableCollision(false) end)
    apply(function() actor:SetActorTickEnabled(false) end)
    if not self:detach(actor) then
        quiesced = false
    end
    return quiesced
end

-- A Lua reference is an address. If the engine removed our actor by itself, another object can
-- live there by now, so the token on the actor is compared before anything is done to it.
function Proxy:is_session_proxy(actor)
    if not self:is_valid(actor) then
        return false
    end
    if self.proxy_spawn_in_progress_token ~= nil then
        -- Just made by this call; it may have failed before it got its token.
        return true
    end
    local read, token = pcall(function()
        return actor.SessionToken
    end)
    if read and self.session_token ~= nil
        and reflected_value_text(token) == tostring(self.session_token)
    then
        return true
    end
    self.logger:emit("WARN", "helicopter_proxy_already_replaced", {
        session_token = self.session_token or "none",
    })
    return false
end

-- Straight on, and steeper where something stands in the way or not far below it.
function Proxy:departure_course(from, yaw)
    local heading = math.rad(yaw)
    local course = nil
    for _, climb in ipairs(CONFIG.departure_climbs) do
        course = { X = math.cos(heading), Y = math.sin(heading), Z = climb }
        local below = add(from, scaled(course, CONFIG.departure_lookahead))
        below.Z = below.Z - CONFIG.departure_clearance
        if self:trace_line(from, below) ~= true then
            break
        end
    end
    return course
end

-- The ride is over, but the helicopter is still to be seen. It follows a point ahead of itself, and
-- the engine removes it, and its sound with it, when its time is up. It is not ours after this.
function Proxy:fly_off(actor)
    local from, rotation = self:get_location(actor), self:get_rotation(actor)
    if from == nil or rotation == nil or not self:detach(actor) then
        return false
    end
    local course = self:departure_course(from, rotation.Yaw)
    local gone = pcall(function()
        actor.TargetActor = actor
        actor.MotionSourceActor = nil
        actor.TargetHeight = 0
        actor.ApproachOffset = scaled(course, 1000000.0)
        actor.MoveSpeed = CONFIG.departure_speed
        actor.FlightMode = FLIGHT_MODE.APPROACH
        self.helicopter_visual:K2_SetRelativeRotation(
            { Pitch = CONFIG.departure_pitch, Yaw = 0.0, Roll = 0.0 },
            false,
            {},
            true
        )
        actor:SetLifeSpan(CONFIG.departure_seconds)
    end)
    return gone
end

-- Parts with the helicopter of this session. If it does not fly off it is destroyed, and the next one
-- can be made one tick later.
function Proxy:begin_proxy_cleanup(actor, reason, flies_off)
    actor = unwrap(actor)
    local owned = self:is_session_proxy(actor)
    local gone = owned and flies_off == true and self:fly_off(actor)
    -- Everything that hangs on the actor is let go while it still exists.
    self.helicopter_body_material = nil
    if gone then
        self.propeller_actor = nil
        self.propeller_playing_id = nil
    else
        self:stop_propeller_sound(reason or "session_finish")
    end
    self.controller_actor = nil
    self.helicopter_actor = nil
    self.helicopter_visual = nil
    self.movement = nil
    if gone or not owned then
        return true
    end
    self.proxy_cleanup_actor = actor
    self.proxy_cleanup_pending = true
    self.proxy_cleanup_attempts = 0
    return self:destroy_proxy_actor(reason or "session_finish")
end

function Proxy:destroy_proxy_actor(reason)
    local actor = self.proxy_cleanup_actor
    if self:is_valid(actor) then
        self:quiesce_proxy_actor(actor)
        self.proxy_cleanup_attempts = self.proxy_cleanup_attempts + 1
        local destroyed, failure = pcall(function()
            actor:K2_DestroyActor()
        end)
        if not destroyed then
            if self.proxy_cleanup_attempts < CONFIG.proxy_cleanup_retry_limit then
                -- The next tick tries again.
                return false
            end
            -- It is hidden and without collision by now.
            self.logger:emit("ERROR", "helicopter_proxy_destroy_failed", {
                attempts = self.proxy_cleanup_attempts,
                failure = tostring(failure),
                reason = reason or "retry",
            })
        end
    end
    -- Not one access after the destruction: the engine may free the actor at any time.
    self.proxy_cleanup_actor = nil
    self.proxy_cleanup_release_tick = (self.tick_serial or 0) + 1
    return true
end

function Proxy:update_proxy_cleanup()
    if self.proxy_cleanup_pending ~= true then
        return
    end
    if self.proxy_cleanup_actor ~= nil then
        self:destroy_proxy_actor()
    elseif (self.tick_serial or 0) >= self.proxy_cleanup_release_tick then
        self.proxy_cleanup_pending = false
    end
end

function Proxy:configure_proxy_actor(actor)
    if not self:is_valid(actor) then
        return false
    end
    if not self:load_stock_visuals() then
        self.logger:emit("ERROR", "helicopter_visual_dependencies_missing", {
            animation_asset = self:is_valid(self.helicopter_animation),
            mesh_asset = self:is_valid(self.helicopter_skeletal_mesh),
            zoe_body_texture =
                self:is_valid(self.zoe_helicopter_body_texture),
        })
        return false
    end
    local visual = self:get_property(actor, "HelicopterVisual")
    if not self:is_valid(visual) then
        self.logger:emit("ERROR", "helicopter_visual_configuration_failed", {
            blueprint_error = "skeletal_mesh_component_missing",
        })
        return false
    end
    local function configure_step(name, operation)
        local ok, failure = pcall(operation)
        if not ok then
            self.logger:emit("ERROR", "helicopter_visual_configuration_failed", {
                blueprint_error = name,
                failure = tostring(failure),
            })
            return false
        end
        return true
    end

    -- The modding kit cannot deserialize Palworld's unversioned cooked stock
    -- mesh. Bind the already-shipped game assets only to this spawned instance;
    -- never mutate the Blueprint CDO or AssetRegistry at runtime. Palworld's
    -- shipping reflection data exposes SetSkeletalMeshAsset (one argument),
    -- not the editor-facing SetSkeletalMesh overload.
    if not configure_step("set_skeletal_mesh_failed", function()
        visual:SetSkeletalMeshAsset(self.helicopter_skeletal_mesh)
    end) then return false end
    local zoe_texture_applied = false
    if self:is_valid(self.zoe_helicopter_body_texture) then
        zoe_texture_applied = self:apply_zoe_helicopter_texture(visual)
    end
    if not zoe_texture_applied then
        self.logger:emit("WARN", "helicopter_zoe_texture_deferred", {
            summon_continues = true,
            texture_asset =
                self:is_valid(self.zoe_helicopter_body_texture),
        })
    end
    if not configure_step("play_animation_failed", function()
        visual:SetAnimationMode(1)
        visual:PlayAnimation(self.helicopter_animation, true)
    end) then return false end
    if not configure_step("disable_visual_collision_failed", function()
        visual:SetCollisionEnabled(0)
        visual:SetGenerateOverlapEvents(false)
    end) then return false end
    if not configure_step("set_visual_offset_failed", function()
        visual:K2_SetRelativeLocation(
            {
                X = CONFIG.visual_offset_x,
                Y = CONFIG.visual_offset_y,
                Z = CONFIG.visual_offset_z,
            },
            false,
            {},
            true
        )
    end) then return false end
    if not configure_step("initialize_proxy_properties_failed", function()
        actor.TargetActor = self.player
        actor.MotionSourceActor = nil
        actor.FlightMode = FLIGHT_MODE.APPROACH
        actor.TargetHeight = CONFIG.boarding_height
        actor.MoveSpeed = CONFIG.entry_speed
        actor.ArrivalRadius = CONFIG.arrival_distance
        actor.bArrived = false
        actor.bFailed = false
        actor.ApproachOffset = { X = 0.0, Y = 0.0, Z = 0.0 }
    end) then return false end
    pcall(function()
        actor:SetActorHiddenInGame(false)
        actor:SetActorEnableCollision(false)
        actor:SetActorTickEnabled(true)
        actor:SetReplicateMovement(false)
        actor:SetLifeSpan(0.0)
        if self:is_valid(self.player_controller) then
            actor:SetOwner(self.player_controller)
        end
        actor.bCanBeDamaged = false
    end)
    self.helicopter_visual = visual
    self.logger:emit("INFO", "helicopter_original_visual_configured", {
        animation = HELICOPTER_ANIMATION_ASSET,
        mesh = HELICOPTER_SKELETAL_MESH_ASSET,
        owner = "visual_proxy_component",
        texture = ZOE_HELICOPTER_BODY_TEXTURE_ASSET,
        texture_applied = zoe_texture_applied,
    })
    self.logger:emit("INFO", "helicopter_approach_collision_disabled", {
        target = "player_overhead",
    })
    return true
end

return Proxy
