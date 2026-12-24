-- The extra rockets fired along with the machine gun.
local Result = require("zsf.result")
local Constants = require("zsf.helicopter.constants")
local Support = require("zsf.helicopter.support")
local CONFIG = Constants.CONFIG
local MACHINE_GUN_GUIDE_LOCAL_LOCATION =
    Constants.MACHINE_GUN_GUIDE_LOCAL_LOCATION
local ROCKET_GRAVITY_SCALE = Constants.ROCKET_GRAVITY_SCALE
local ROCKET_INITIAL_SPEED = Constants.ROCKET_INITIAL_SPEED
local ROCKET_MAX_MUZZLE_DISTANCE_FROM_CONTROLLER =
    Constants.ROCKET_MAX_MUZZLE_DISTANCE_FROM_CONTROLLER
local ROCKET_MUZZLE_CLEARANCE = Constants.ROCKET_MUZZLE_CLEARANCE
local ROCKET_MUZZLE_SOCKETS = Constants.ROCKET_MUZZLE_SOCKETS
local ROCKET_PROJECTILE_CLASS = Constants.ROCKET_PROJECTILE_CLASS
local ROCKET_PROJECTILE_CLASS_NAME = Constants.ROCKET_PROJECTILE_CLASS_NAME
local ROCKET_PROJECTILE_PACKAGE = Constants.ROCKET_PROJECTILE_PACKAGE
local ROCKET_WEAPON_CLASS = Constants.ROCKET_WEAPON_CLASS
local ROCKET_WEAPON_CLASS_NAME = Constants.ROCKET_WEAPON_CLASS_NAME
local ROCKET_WEAPON_PACKAGE = Constants.ROCKET_WEAPON_PACKAGE
local add, copy_vector = Support.add, Support.copy_vector
local direction_transform = Support.direction_transform
local distance, length = Support.distance, Support.length
local log_enabled, non_nil = Support.log_enabled, Support.non_nil
local normalized_direction = Support.normalized_direction
local scaled, subtract = Support.scaled, Support.subtract
local unwrap = Support.unwrap

local Rockets = {}

local BULLET_CREATOR_PACKAGE =
    "/Game/Pal/Blueprint/System/BP_PalBulletCreator"
local BULLET_CREATOR_CLASS_NAME = "BP_PalBulletCreator_C"
local ROCKET_MAX_POSITION_ERROR = 25.0

local function direction_rotation(direction)
    local horizontal = math.sqrt(
        direction.X * direction.X + direction.Y * direction.Y
    )
    return {
        Pitch = math.deg(math.atan(direction.Z, horizontal)),
        Roll = 0.0,
        Yaw = math.deg(math.atan(direction.Y, direction.X)),
    }
end

local function rounded_integer(value)
    value = value or 0.0
    if value >= 0.0 then
        return math.floor(value + 0.5)
    end
    return math.ceil(value - 0.5)
end

function Rockets:random_sample()
    local ok, value = pcall(self.random)
    value = ok and tonumber(value) or nil
    if value == nil or value < 0 then
        return nil
    end
    if value >= 1.0 then
        return 0.999999
    end
    return value
end

function Rockets:load_rocket_projectile_class()
    if self:is_valid(self.rocket_projectile_class) then
        return self.rocket_projectile_class
    end
    -- The current cooked BP_RocketLauncher_NPC.GetBulletClass bytecode returns
    -- BP_RocketBullet_NPC_C. UE4SS does not return that Blueprint class output
    -- when invoking GetBulletClass on the CDO, so resolve the verified class
    -- directly. BP_Ammo_Rocket is only the launcher's decorative child Actor.
    self.rocket_projectile_class = self:load_class(ROCKET_PROJECTILE_PACKAGE, ROCKET_PROJECTILE_CLASS_NAME)
    return self.rocket_projectile_class
end

function Rockets:load_rocket_weapon_cdo()
    if self:is_valid(self.rocket_weapon) then
        return self.rocket_weapon
    end
    local class = self:load_class(ROCKET_WEAPON_PACKAGE, ROCKET_WEAPON_CLASS_NAME)
    if not self:is_valid(class) then
        return nil
    end
    local weapon = self.ue:method_object(class, "GetCDO")
    self.rocket_weapon = weapon.ok and weapon.value or nil
    return self.rocket_weapon
end

function Rockets:get_bullet_creator()
    if self:is_valid(self.bullet_creator) then
        return self.bullet_creator
    end
    local class = self:load_class(BULLET_CREATOR_PACKAGE, BULLET_CREATOR_CLASS_NAME)
    if not self:is_valid(class) then
        return nil
    end
    local creator = self.ue:method_object(class, "GetCDO")
    self.bullet_creator = creator.ok and creator.value or nil
    return self.bullet_creator
end

function Rockets:helicopter_socket_location(socket_name_text)
    if not self:is_valid(self.helicopter_visual) then
        return nil
    end
    local socket_name = self.ue:fname(socket_name_text)
    if not socket_name.ok then
        return nil
    end
    local socket = self.ue:method(
        self.helicopter_visual,
        "GetSocketTransform",
        non_nil,
        socket_name.value,
        0
    )
    if not socket.ok or socket.value == nil then
        return nil
    end
    local ok, translation = pcall(function()
        return copy_vector(socket.value.Translation)
    end)
    return ok and translation or nil
end

function Rockets:machinegun_guide_location()
    return self:component_local_location(
        self.helicopter_visual,
        MACHINE_GUN_GUIDE_LOCAL_LOCATION
    )
end

function Rockets:rocket_muzzle_location(socket_name_text)
    local index = math.floor(tonumber(self.next_rocket_muzzle_index) or 1)
    if index < 1 or index > #ROCKET_MUZZLE_SOCKETS then
        index = 1
    end
    return self:helicopter_socket_location(
        socket_name_text or ROCKET_MUZZLE_SOCKETS[index]
    )
end

function Rockets:current_rocket_muzzle()
    local count = #ROCKET_MUZZLE_SOCKETS
    local first = math.floor(tonumber(self.next_rocket_muzzle_index) or 1)
    if first < 1 or first > count then
        first = 1
    end
    for offset = 0, count - 1 do
        local index = ((first - 1 + offset) % count) + 1
        local socket_name = ROCKET_MUZZLE_SOCKETS[index]
        local location = self:rocket_muzzle_location(socket_name)
        if location ~= nil then
            return location, socket_name, index
        end
    end
    return nil, nil, nil
end

function Rockets:advance_rocket_muzzle(index)
    local count = #ROCKET_MUZZLE_SOCKETS
    local used = math.floor(tonumber(index) or 1)
    if used < 1 or used > count then
        used = 1
    end
    self.next_rocket_muzzle_index = (used % count) + 1
end

function Rockets:apply_stock_rocket_defaults(bullet, weapon)
    if not self:is_valid(bullet) or not self:is_valid(weapon) then
        return Result.err(
            "bonus_rocket_stock_defaults_invalid",
            "the ordinary rocket or stock rocket launcher default is invalid",
            "helicopter_bonus_rocket_stock_defaults"
        )
    end

    -- BP_PalBulletCreator.CreateBullet normally copies these values after its
    -- position-correcting trace. We intentionally use the native SpawnBullet
    -- primitive below, so mirror the stock launcher's scalar combat defaults
    -- without reintroducing that trace from a class-default weapon at world
    -- origin. Explosion type and lifetime remain native to BP_RocketBullet_NPC.
    -- 피해 기저(0.8.16 사용자 지정): 조이 살보 미사일의 아이템 기저
    -- 계수와 동일값(PalSchema json AttackValue 1600 과 쌍 유지).
    local damage = CONFIG.bonus_rocket_damage
    local damage_set = self.ue:method(
        bullet,
        "SetWeaponDamage",
        nil,
        rounded_integer(damage)
    )
    if not damage_set.ok then
        return Result.err(
            "bonus_rocket_stock_damage_apply_failed",
            damage_set.message or damage_set.code,
            "helicopter_bonus_rocket_stock_defaults",
            { damage_set = damage_set }
        )
    end

    local applied = { damage = true }
    local function copy_numeric_method(getter, setter, key)
        local read = self.ue:method(weapon, getter, nil)
        local value = read.ok and tonumber(unwrap(read.value)) or nil
        if value == nil then
            applied[key] = false
            return
        end
        applied[key] = self.ue:method(bullet, setter, nil, value).ok
    end
    local pvp_damage = self.ue:member(weapon, "PvPDamageRate", non_nil)
    local pvp_damage_value = pvp_damage.ok
        and tonumber(unwrap(pvp_damage.value)) or nil
    if pvp_damage_value ~= nil then
        applied.pvp_weapon = self.ue:method(
            bullet,
            "SetPvPWeaponDamageRate",
            nil,
            pvp_damage_value
        ).ok
    else
        applied.pvp_weapon = false
    end
    copy_numeric_method(
        "GetPvPBuildingDamageRate",
        "SetPvPBuildingDamageRate",
        "pvp_building"
    )
    copy_numeric_method(
        "GetPvPPlayerToGuildPalDamageRate",
        "SetPvPPlayerToGuildPalDamageRate",
        "pvp_guild_pal"
    )
    copy_numeric_method(
        "GetSneakAttackRate",
        "SetSneakAttackRate",
        "sneak_attack"
    )

    local reaction = self.ue:member(
        weapon,
        "weaponBulletDamageReactionType",
        non_nil
    )
    if reaction.ok then
        applied.damage_reaction = Result.call(
            "helicopter_bonus_rocket_damage_reaction",
            function()
                bullet.weaponBulletDamageReactionType = unwrap(reaction.value)
                return true
            end,
            function(value)
                return value == true, "damage reaction was not copied"
            end
        ).ok
    else
        applied.damage_reaction = false
    end

    -- Preserve the stock item attribution when its reflected struct is
    -- available. This is supplementary metadata; failure here must not turn a
    -- correctly spawned ordinary rocket into another retry/explosion path.
    local item_id = self.ue:method(weapon, "GetItemId", nil)
    local static_id = nil
    if item_id.ok and item_id.value ~= nil then
        local static_id_ok, value = pcall(function()
            return unwrap(item_id.value.StaticId)
        end)
        static_id = static_id_ok and value or nil
    end
    applied.owner_item = static_id ~= nil and self.ue:method(
        bullet,
        "SetOwnerStaticItemId",
        nil,
        static_id
    ).ok or false

    return Result.ok(
        bullet,
        "bonus_rocket_stock_defaults_applied",
        "helicopter_bonus_rocket_stock_defaults",
        {
            applied = applied,
            damage = rounded_integer(damage),
        }
    )
end

function Rockets:bonus_rocket_component(
    bullet,
    candidates,
    operation
)
    local failures = {}
    for _, member_name in ipairs(candidates) do
        local member = self.ue:member(bullet, member_name, non_nil)
        if member.ok and self:is_valid(member.value) then
            return Result.ok(
                member.value,
                "bonus_rocket_component_found",
                operation,
                { member = member_name }
            ), member_name
        end
        failures[#failures + 1] = member
    end
    return Result.err(
        "bonus_rocket_component_unavailable",
        table.concat(candidates, ",") .. " is not a valid component",
        operation,
        { failures = failures }
    ), "none"
end

function Rockets:initialize_bonus_rocket(
    bullet,
    launch_location,
    direction
)
    if not self:is_valid(bullet) then
        return Result.err(
            "bonus_rocket_projectile_invalid",
            "SpawnBullet returned an invalid projectile",
            "helicopter_bonus_rocket_initialize"
        )
    end
    direction = normalized_direction(direction)
    if launch_location == nil or direction == nil then
        return Result.err(
            "bonus_rocket_launch_transform_invalid",
            "the launch position or direction is unavailable",
            "helicopter_bonus_rocket_initialize"
        )
    end

    -- BP_AttackBulletBase assigns these public pointers to the generated SCS
    -- components.  Prefer the concrete Blueprint member first because a
    -- pooled rocket can retain a cleared inherited pointer after impact.
    local movement, movement_member = self:bonus_rocket_component(
        bullet,
        { "ProjectileComp", "ProjectileMovement" },
        "helicopter_bonus_rocket_movement"
    )
    local collision, collision_member = self:bonus_rocket_component(
        bullet,
        { "SphereComp", "CollisionComp" },
        "helicopter_bonus_rocket_collision"
    )
    local mesh, mesh_member = self:bonus_rocket_component(
        bullet,
        { "StaticMesh", "StaticMesh_GEN_VARIABLE" },
        "helicopter_bonus_rocket_mesh"
    )
    local effect, effect_member = self:bonus_rocket_component(
        bullet,
        { "Niagara", "Niagara_GEN_VARIABLE" },
        "helicopter_bonus_rocket_effect"
    )
    local components = Result.combine(
        "helicopter_bonus_rocket_components",
        { movement, collision, mesh, effect }
    )
    if not components.ok then
        return Result.err(
            "bonus_rocket_components_unavailable",
            "the ordinary rocket's movement, collision, mesh, or trail is unavailable",
            "helicopter_bonus_rocket_initialize",
            { components = components }
        )
    end

    local collision_pointer = Result.call(
        "helicopter_bonus_rocket_collision_pointer",
        function()
            bullet.CollisionComp = collision.value
            return bullet.CollisionComp
        end,
        function(value)
            return self:is_valid(value),
                "CollisionComp did not retain SphereComp"
        end
    )
    local movement_pointer = Result.call(
        "helicopter_bonus_rocket_movement_pointer",
        function()
            bullet.ProjectileMovement = movement.value
            return bullet.ProjectileMovement
        end,
        function(value)
            return self:is_valid(value),
                "ProjectileMovement did not retain ProjectileComp"
        end
    )
    local base_pointers = Result.combine(
        "helicopter_bonus_rocket_base_pointers",
        { collision_pointer, movement_pointer }
    )
    if not base_pointers.ok then
        return Result.err(
            "bonus_rocket_base_pointer_restore_failed",
            "the ordinary rocket's native collision or movement pointer was not restored",
            "helicopter_bonus_rocket_initialize",
            { base_pointers = base_pointers }
        )
    end

    -- SpawnBullet can hand back a previously exploded pooled object.  Keep
    -- it hidden and collisionless while its stock state is restored, then
    -- expose it only after placement and ownership exclusions are complete.
    local hidden_for_setup = self.ue:method(
        bullet,
        "SetActorHiddenInGame",
        nil,
        true
    )
    local collision_disabled_for_setup = self.ue:method(
        bullet,
        "SetActorEnableCollision",
        nil,
        false
    )
    local tick_enabled = self.ue:method(
        bullet,
        "SetActorTickEnabled",
        nil,
        true
    )
    local exploded_reset = Result.call(
        "helicopter_bonus_rocket_reset_exploded",
        function()
            bullet.IsExploded = false
            return bullet.IsExploded
        end,
        function(value)
            return value == false, "rocket remained exploded"
        end
    )
    local life_reset = self.ue:method(
        bullet,
        "ResetLifeTimer",
        nil
    )
    local setup_state = Result.combine(
        "helicopter_bonus_rocket_setup_state",
        {
            hidden_for_setup,
            collision_disabled_for_setup,
            tick_enabled,
            exploded_reset,
            life_reset,
        }
    )
    if not setup_state.ok then
        return Result.err(
            "bonus_rocket_pool_state_reset_failed",
            "the pooled ordinary rocket could not be reset",
            "helicopter_bonus_rocket_initialize",
            { setup_state = setup_state }
        )
    end

    local rotation = direction_rotation(direction)
    local positioned = Result.call(
        "helicopter_bonus_rocket_position",
        function()
            return self:teleport(bullet, launch_location, rotation)
        end,
        function(value)
            return value == true, "rocket teleport was not confirmed"
        end
    )
    local actual_location = self:get_location(bullet)
    local position_error = actual_location ~= nil
        and distance(actual_location, launch_location) or math.huge
    if not positioned.ok or position_error > ROCKET_MAX_POSITION_ERROR then
        return Result.err(
            "bonus_rocket_positioning_failed",
            "the ordinary rocket was not placed at its helicopter muzzle",
            "helicopter_bonus_rocket_initialize",
            {
                position_error = position_error,
                positioned = positioned,
            }
        )
    end

    local collision_mode = self.ue:method(
        collision.value,
        "SetCollisionEnabled",
        nil,
        1
    )
    local overlaps_enabled = self.ue:method(
        collision.value,
        "SetGenerateOverlapEvents",
        nil,
        true
    )
    local collision_activated = self.ue:method(
        collision.value,
        "Activate",
        nil,
        true
    )
    local updated_component = self.ue:method(
        movement.value,
        "SetUpdatedComponent",
        nil,
        collision.value
    )
    local movement_tick = self.ue:method(
        movement.value,
        "SetComponentTickEnabled",
        nil,
        true
    )
    local world_velocity = scaled(direction, ROCKET_INITIAL_SPEED)
    local velocity_set = Result.call(
        "helicopter_bonus_rocket_velocity",
        function()
            movement.value.InitialSpeed = ROCKET_INITIAL_SPEED
            movement.value.MaxSpeed = math.max(
                tonumber(movement.value.MaxSpeed) or 0.0,
                ROCKET_INITIAL_SPEED
            )
            movement.value.ProjectileGravityScale = ROCKET_GRAVITY_SCALE
            movement.value.bSimulationEnabled = true
            movement.value.bSweepCollision = true
            movement.value.bIsHomingProjectile = false
            movement.value.bInitialVelocityInLocalSpace = false
            movement.value.Velocity = world_velocity
            return movement.value.Velocity
        end,
        non_nil
    )
    local movement_activated = self.ue:method(
        movement.value,
        "Activate",
        nil,
        true
    )
    local observed_velocity = self.ue:member(
        movement.value,
        "Velocity",
        non_nil
    )
    local observed_speed = 0.0
    if observed_velocity.ok then
        local read_ok, value = pcall(function()
            return length(observed_velocity.value)
        end)
        observed_speed = read_ok and value or 0.0
    end
    local movement_ready = Result.combine(
        "helicopter_bonus_rocket_movement_ready",
        {
            collision_mode,
            overlaps_enabled,
            collision_activated,
            updated_component,
            movement_tick,
            velocity_set,
            movement_activated,
            observed_velocity,
        }
    )
    if not movement_ready.ok or observed_speed <= 1.0 then
        return Result.err(
            "bonus_rocket_movement_initialization_failed",
            "the ordinary rocket did not retain a non-zero stock velocity",
            "helicopter_bonus_rocket_initialize",
            {
                movement_ready = movement_ready,
                observed_speed = observed_speed,
            }
        )
    end

    local mesh_visible = self.ue:method(
        mesh.value,
        "SetVisibility",
        nil,
        true,
        true
    )
    local mesh_unhidden = self.ue:method(
        mesh.value,
        "SetHiddenInGame",
        nil,
        false,
        true
    )
    local effect_visible = self.ue:method(
        effect.value,
        "SetVisibility",
        nil,
        true,
        true
    )
    local effect_unhidden = self.ue:method(
        effect.value,
        "SetHiddenInGame",
        nil,
        false,
        true
    )
    -- ResetSystem is useful for a reused Niagara component but not required on
    -- first allocation. Activate(true) is the authoritative trail start.
    local effect_reset = self.ue:method(
        effect.value,
        "ResetSystem",
        nil
    )
    local effect_activated = self.ue:method(
        effect.value,
        "Activate",
        nil,
        true
    )
    local actor_visible = self.ue:method(
        bullet,
        "SetActorHiddenInGame",
        nil,
        false
    )
    local actor_collision = self.ue:method(
        bullet,
        "SetActorEnableCollision",
        nil,
        true
    )
    local visuals_ready = Result.combine(
        "helicopter_bonus_rocket_visuals_ready",
        {
            mesh_visible,
            mesh_unhidden,
            effect_visible,
            effect_unhidden,
            effect_activated,
            actor_visible,
            actor_collision,
        }
    )
    if not visuals_ready.ok then
        return Result.err(
            "bonus_rocket_visual_initialization_failed",
            "the ordinary rocket mesh, trail, or collision did not activate",
            "helicopter_bonus_rocket_initialize",
            {
                effect_reset = effect_reset,
                visuals_ready = visuals_ready,
            }
        )
    end

    if log_enabled(self.logger, "DEBUG") then
        local description = self.ue:describe_object(bullet)
        self.logger:emit("DEBUG", "helicopter_bonus_rocket_initialized", {
            collision_component = collision_member,
            effect_component = effect_member,
            effect_reset = effect_reset.ok,
            mesh_component = mesh_member,
            movement_component = movement_member,
            position_error = position_error,
            projectile_address = description.address,
            projectile_class = description.class,
            projectile_full_name = description.full_name,
            speed = observed_speed,
        })
    end
    return Result.ok(
        bullet,
        "bonus_rocket_initialized",
        "helicopter_bonus_rocket_initialize",
        {
            launch_location = actual_location,
            speed = observed_speed,
        }
    )
end

function Rockets:spawn_bonus_rocket(context)
    local weapon = self:load_rocket_weapon_cdo()
    local projectile = self:load_rocket_projectile_class()
    local creator = self:get_bullet_creator()
    local muzzle, muzzle_socket, muzzle_index = self:current_rocket_muzzle()
    local aim_point = type(context) == "table" and context.aim_point or nil
    local direction = aim_point ~= nil and muzzle ~= nil
        and normalized_direction(subtract(aim_point, muzzle))
        or (type(context) == "table" and context.direction or nil)
    local controller_location = self:get_location(self.controller_actor)
    local muzzle_distance = muzzle ~= nil and controller_location ~= nil
        and distance(muzzle, controller_location) or math.huge
    local dependency_state = {
        projectile = self:is_valid(projectile),
        weapon = self:is_valid(weapon),
        creator = self:is_valid(creator),
        muzzle = muzzle ~= nil,
        direction = direction ~= nil,
        controller_location = controller_location ~= nil,
        muzzle_distance = muzzle_distance,
        muzzle_near_controller = muzzle_distance
            <= ROCKET_MAX_MUZZLE_DISTANCE_FROM_CONTROLLER,
        zoe = self:is_valid(self.zoe),
    }
    if not dependency_state.projectile
        or not dependency_state.weapon
        or not dependency_state.creator
        or not dependency_state.muzzle
        or not dependency_state.direction
        or not dependency_state.controller_location
        or not dependency_state.muzzle_near_controller
        or not dependency_state.zoe
    then
        self.logger:emit(
            "WARN",
            "helicopter_bonus_rocket_dependency_unavailable",
            dependency_state
        )
        return Result.err(
            "bonus_rocket_dependency_unavailable",
            "stock rocket projectile, launcher defaults, creator, helicopter-local muzzle, or Zoe is unavailable",
            "helicopter_bonus_rocket",
            dependency_state
        )
    end
    -- BP_Ammo_Rocket is only the visible ChildActor mounted on the launcher; it
    -- derives directly from Actor and is not a PalBullet. The cooked stock
    -- launcher fires BP_RocketBullet_NPC, the ordinary non-guided projectile.
    -- Its Blueprint CreateBullet wrapper traces from the weapon shoot root to
    -- the requested transform before spawning. A CDO has no helicopter-local
    -- shoot root, so that wrapper can relocate and explode the projectile near
    -- world geometry before Lua receives it. Call the same creator's native
    -- SpawnBullet primitive at the verified helicopter socket instead.
    local launch_location = add(
        muzzle,
        scaled(direction, ROCKET_MUZZLE_CLEARANCE)
    )
    self.logger:emit("DEBUG", "helicopter_bonus_rocket_create_started", {
        attacker = "Zoe",
        direction_x = direction.X,
        direction_y = direction.Y,
        direction_z = direction.Z,
        launch_x = launch_location.X,
        launch_y = launch_location.Y,
        launch_z = launch_location.Z,
        muzzle_distance = muzzle_distance,
        muzzle_x = muzzle.X,
        muzzle_y = muzzle.Y,
        muzzle_z = muzzle.Z,
        muzzle = muzzle_socket,
        projectile_class = ROCKET_PROJECTILE_CLASS,
        route = "PalBulletCreator.SpawnBullet",
        weapon_class = ROCKET_WEAPON_CLASS,
    })
    local bullet = self.ue:method_object(
        creator,
        "SpawnBullet",
        self.zoe,
        projectile,
        direction_transform(launch_location, direction),
        1,
        self.zoe,
        self.zoe
    )
    if not bullet.ok then
        return bullet
    end
    local stock_defaults = self:apply_stock_rocket_defaults(
        bullet.value,
        weapon
    )
    if not stock_defaults.ok then
        self.ue:method(bullet.value, "K2_DestroyActor", nil)
        return stock_defaults
    end
    local ignore_results = {}
    for _, actor in ipairs({ self.zoe, self.player, self.controller_actor }) do
        if self:is_valid(actor) then
            ignore_results[#ignore_results + 1] = self.ue:method(
                bullet.value,
                "RegisterIgnoreActor",
                nil,
                actor
            )
        end
    end
    for _, ignored in ipairs(ignore_results) do
        if not ignored.ok then
            self.ue:method(bullet.value, "K2_DestroyActor", nil)
            return Result.err(
                "bonus_rocket_self_collision_exclusion_failed",
                ignored.message or ignored.code,
                "helicopter_bonus_rocket",
                { ignore = ignored }
            )
        end
    end
    local initialized = self:initialize_bonus_rocket(
        bullet.value,
        launch_location,
        direction
    )
    if not initialized.ok then
        self.ue:method(bullet.value, "K2_DestroyActor", nil)
        return initialized
    end
    self.root.helicopter.rockets_fired =
        self.root.helicopter.rockets_fired + 1
    self:advance_rocket_muzzle(muzzle_index)
    self.logger:emit("DEBUG", "helicopter_bonus_rocket_fired", {
        attacker = "Zoe",
        chance = CONFIG.bonus_rocket_chance,
        direction_x = direction.X,
        direction_y = direction.Y,
        direction_z = direction.Z,
        initialization = "stock_pooled_projectile_restored",
        launch_x = initialized.meta.launch_location.X,
        launch_y = initialized.meta.launch_location.Y,
        launch_z = initialized.meta.launch_location.Z,
        muzzle = muzzle_socket,
        muzzle_distance = muzzle_distance,
        projectile_class = ROCKET_PROJECTILE_CLASS,
        route = "PalBulletCreator.SpawnBullet",
        speed = initialized.meta.speed,
        stock_damage = stock_defaults.meta.damage,
        weapon_class = ROCKET_WEAPON_CLASS,
    })
    return Result.ok(
        bullet.value,
        "bonus_rocket_fired",
        "helicopter_bonus_rocket"
    )
end

-- While the gun fires, a rocket follows now and then.
function Rockets:try_bonus_rocket()
    local sample = self:random_sample()
    if sample == nil or sample >= CONFIG.bonus_rocket_chance or self.view_snapshot == nil then
        return
    end
    local fired = self:spawn_bonus_rocket(self.view_snapshot)
    if not fired.ok then
        self.logger:result("WARN", "helicopter_bonus_rocket_failed", fired, {})
    end
end

return Rockets
