local Result = require("zsf.result")
local WeaponIdentity = require("zsf.combat.weapon_identity")
local WeaponState = require("zsf.combat.weapon_state")

local WeaponPreparation = {}
WeaponPreparation.__index = WeaponPreparation

local function log_enabled(logger, level)
    return type(logger) == "table"
        and (type(logger.is_enabled) ~= "function"
            or logger:is_enabled(level))
end

local S = WeaponState.STATES
local ID = WeaponIdentity.STATUS
local SHOOTER_COMPONENT_CLASS = "/Script/Pal.PalShooterComponent"
local PAL_UTILITY_CDO = "/Script/Pal.Default__PalUtility"
local MAX_WAIT_SAMPLES = 20
local CUSTOM_MISSILE_ITEM_ID = "ZoeMultiGuidedMissileLauncher_NPC"
local CUSTOM_MISSILE_ASSET =
    "/Game/Mods/ZoeSupportFire/Weapons/ZoeMultiGuidedMissileLauncher/"
    .. "Blueprints/BP_ZoeMultiGuidedMissileLauncher_Salvo_NPC"
local CUSTOM_MISSILE_CLASS_NAME =
    "BP_ZoeMultiGuidedMissileLauncher_Salvo_NPC_C"
local CUSTOM_MISSILE_CLASS = CUSTOM_MISSILE_ASSET
    .. "." .. CUSTOM_MISSILE_CLASS_NAME
local CUSTOM_MISSILE_MATERIAL_ASSET =
    "/Game/Mods/ZoeSupportFire/Weapons/ZoeMultiGuidedMissileLauncher/"
    .. "Materials/MI_ZoeMultiGuidedMissileLauncher"
local CUSTOM_MISSILE_MATERIAL_OBJECT = CUSTOM_MISSILE_MATERIAL_ASSET
    .. ".MI_ZoeMultiGuidedMissileLauncher"
local CUSTOM_MISSILE_TEXTURE_ASSET =
    "/Game/Mods/ZoeSupportFire/Weapons/ZoeMultiGuidedMissileLauncher/"
    .. "Textures/T_ZoeMultiGuidedMissileLauncher_B"
local CUSTOM_MISSILE_TEXTURE_OBJECT = CUSTOM_MISSILE_TEXTURE_ASSET
    .. ".T_ZoeMultiGuidedMissileLauncher_B"
local SKELETAL_MESH_COMPONENT_CLASS = "/Script/Engine.SkeletalMeshComponent"

WeaponPreparation.REQUESTS = {
    ASSAULT_RIFLE = {
        identity = "EPalWeaponType::AssaultRifle(3)",
        key = "ASSAULT_RIFLE",
        status = ID.ASSAULT_RIFLE,
        weapon_type = 3,
    },
    MISSILE_LAUNCHER = {
        expected_class_fragment =
            "BP_ZoeMultiGuidedMissileLauncher_Salvo_NPC",
        identity = "EPalWeaponType::MissileLauncher(14)",
        item_key = "ZoeMultiGuidedMissileLauncher_NPC",
        key = "MISSILE_LAUNCHER",
        status = ID.MISSILE_LAUNCHER,
        weapon_type = 14,
    },
}

WeaponPreparation.POLICIES = {
    ADOPT_EXISTING_ONLY = "ADOPT_EXISTING_ONLY",
    ALLOW_PREPARATION_MUTATIONS = "ALLOW_PREPARATION_MUTATIONS",
}

local function object_reference(status, route, extra)
    local reference = extra or {}
    reference.route = route
    reference.status = status
    return reference
end

local function exact_boolean(value)
    return type(value) == "boolean", "expected an exact boolean"
end

local function non_nil_value(value)
    return value ~= nil, "expected a non-nil value"
end

local function request_or_default(request)
    local selected = request or WeaponPreparation.REQUESTS.ASSAULT_RIFLE
    if (selected ~= WeaponPreparation.REQUESTS.ASSAULT_RIFLE
            and selected ~= WeaponPreparation.REQUESTS.MISSILE_LAUNCHER)
        or type(selected) ~= "table"
        or type(selected.weapon_type) ~= "number"
        or type(selected.status) ~= "string"
        or type(selected.identity) ~= "string"
        or (selected.expected_class_fragment ~= nil
            and type(selected.expected_class_fragment) ~= "string")
    then
        return nil
    end
    return selected
end

function WeaponPreparation.new(root, ue, logger, options)
    local settings = options or {}
    local weapon_state = WeaponState.new(root, logger)
    root.weapon.missile_visual_asset_blocked = false
    root.weapon.missile_visual_asset_failures =
        root.weapon.missile_visual_asset_failures or 0
    root.weapon.core_asset_blocked = false
    root.weapon.core_asset_failures = root.weapon.core_asset_failures or 0
    return setmetatable({
        active = false,
        actor = nil,
        generator = nil,
        generator_weapon_maps_key = nil,
        generator_weapon_maps_value = nil,
        identity = WeaponIdentity.new(ue),
        last_component_signature = nil,
        custom_missile_class = nil,
        custom_missile_item_id = nil,
        custom_static_item = nil,
        custom_static_item_actor_generation = nil,
        missile_visual_assets = nil,
        missile_visual_asset_failure = nil,
        core_asset_failure = nil,
        missile_visual_ready_address = nil,
        last_weapon_signature = nil,
        logger = logger,
        policy = settings.policy
            or WeaponPreparation.POLICIES.ALLOW_PREPARATION_MUTATIONS,
        pal_utility_cdo = nil,
        root = root,
        shooter = nil,
        shooter_class = nil,
        state = weapon_state,
        ue = ue,
        weapon = nil,
    }, WeaponPreparation)
end

function WeaponPreparation:start()
    self.active = true
    self.logger:emit("INFO", "weapon_preparation_started", {
        approved_weapon_types = "3,14",
        exact_identity_route = "PalWeaponBase.WeaponType",
        generator_reference_route = "PalNPCWeaponGenerator.WeaponActorBP",
        shooter_reference_route = "PalShooterComponent.GetHasWeapon",
        weapon_preparation_policy = self.policy,
        watchdog_samples = MAX_WAIT_SAMPLES,
    })
    return Result.ok(true, "weapon_preparation_started", "weapon_preparation_start")
end

function WeaponPreparation:clear_cached_objects()
    self.actor = nil
    self.generator = nil
    self.shooter = nil
    self.weapon = nil
    self.last_component_signature = nil
    self.missile_visual_ready_address = nil
    self.last_weapon_signature = nil
end

function WeaponPreparation:block_core_asset_service(path, operation, failure)
    if self.core_asset_failure == nil then
        self.core_asset_failure = {
            operation = operation,
            path = path,
            reason = failure and (failure.code or failure.message)
                or "CACHE_MISS",
        }
        self.missile_visual_asset_failure = self.core_asset_failure.reason
        self.root.weapon.core_asset_blocked = true
        self.root.weapon.core_asset_failures =
            self.root.weapon.core_asset_failures + 1
        self.root.weapon.missile_visual_asset_blocked = true
        self.root.weapon.missile_visual_asset_failures =
            self.root.weapon.missile_visual_asset_failures + 1
        self.logger:emit("ERROR", "weapon_core_asset_service_blocked", {
            operation = operation,
            path = path,
            reason = self.core_asset_failure.reason,
            synchronous_retry = false,
        })
    end
    return Result.err(
        "WEAPON_CORE_ASSET_NOT_WARMED",
        tostring(self.core_asset_failure.path),
        operation,
        { failure = self.core_asset_failure }
    )
end

function WeaponPreparation:load_custom_missile_visual_assets()
    local cached = self.missile_visual_assets
    if type(cached) == "table"
        and self.ue:is_valid(cached.material).ok
        and self.ue:is_valid(cached.texture).ok
        and self.ue:is_valid(cached.skeletal_mesh_component_class).ok
    then
        return Result.ok(
            cached,
            "custom_missile_visual_assets_cached",
            "custom_missile_visual_assets"
        )
    end

    if self.core_asset_failure ~= nil then
        return self:block_core_asset_service(
            CUSTOM_MISSILE_MATERIAL_OBJECT,
            "custom_missile_visual_assets"
        )
    end

    local material = self.ue:static_find(CUSTOM_MISSILE_MATERIAL_OBJECT)
    local texture = self.ue:static_find(CUSTOM_MISSILE_TEXTURE_OBJECT)
    local component_class = self.ue:static_find(SKELETAL_MESH_COMPONENT_CLASS)
    local loaded = material.ok and texture.ok and component_class.ok

    self.logger:emit(loaded and "INFO" or "ERROR", "custom_missile_visual_assets", {
        component_class_found = component_class.ok,
        material_found = material.ok,
        material_object = CUSTOM_MISSILE_MATERIAL_OBJECT,
        synchronous_load = false,
        texture_found = texture.ok,
        texture_object = CUSTOM_MISSILE_TEXTURE_OBJECT,
    })
    if not loaded then
        return self:block_core_asset_service(
            CUSTOM_MISSILE_MATERIAL_OBJECT,
            "custom_missile_visual_assets",
            not material.ok and material
                or (not texture.ok and texture or component_class)
        )
    end

    self.missile_visual_assets = {
        material = material.value,
        skeletal_mesh_component_class = component_class.value,
        texture = texture.value,
    }
    return Result.ok(
        self.missile_visual_assets,
        "custom_missile_visual_assets_ready",
        "custom_missile_visual_assets"
    )
end

function WeaponPreparation:apply_custom_missile_material(reference, phase)
    local assets = self:load_custom_missile_visual_assets()
    if not assets.ok then
        return assets
    end
    local mesh = self.ue:method_object(
        reference.object,
        "GetComponentByClass",
        assets.value.skeletal_mesh_component_class
    )
    if not mesh.ok then
        return Result.err(
            "CUSTOM_MISSILE_MESH_UNAVAILABLE",
            mesh.message or mesh.code,
            "custom_missile_visual_apply"
        )
    end
    local applied = self.ue:method(
        mesh.value,
        "SetMaterial",
        nil,
        0,
        assets.value.material
    )
    if not applied.ok then
        return Result.err(
            "CUSTOM_MISSILE_MATERIAL_APPLY_FAILED",
            applied.message or applied.code,
            "custom_missile_visual_apply"
        )
    end
    local observed = self.ue:method_object(mesh.value, "GetMaterial", 0)
    local description = observed.ok
        and self.ue:describe_object(observed.value) or nil
    local exact_material = observed.ok
        and type(description.full_name) == "string"
        and description.full_name:find(
            CUSTOM_MISSILE_MATERIAL_OBJECT,
            1,
            true
        ) ~= nil
    if not exact_material then
        return Result.err(
            "CUSTOM_MISSILE_MATERIAL_READBACK_MISMATCH",
            description and description.full_name or observed.code,
            "custom_missile_visual_apply"
        )
    end
    return Result.ok({
        material_full_name = description.full_name,
        mesh = mesh.value,
        phase = phase,
    }, "custom_missile_material_applied", "custom_missile_visual_apply")
end

function WeaponPreparation:hide_and_prime_custom_missile(reference)
    local hidden = self.ue:method(
        reference.object,
        "SetActorHiddenInGame",
        nil,
        true
    )
    if not hidden.ok then
        return Result.err(
            "CUSTOM_MISSILE_HIDE_FAILED",
            hidden.message or hidden.code,
            "custom_missile_visual_prime"
        )
    end
    local applied = self:apply_custom_missile_material(reference, "PRE_EQUIP")
    if not applied.ok then
        return applied
    end
    return Result.ok(
        applied.value,
        "custom_missile_hidden_and_primed",
        "custom_missile_visual_prime"
    )
end

function WeaponPreparation:finalize_custom_missile_visual(reference)
    local applied = self:apply_custom_missile_material(reference, "POST_EQUIP")
    if not applied.ok then
        return applied
    end
    local revealed = self.ue:method(
        reference.object,
        "SetActorHiddenInGame",
        nil,
        false
    )
    if not revealed.ok then
        return Result.err(
            "CUSTOM_MISSILE_REVEAL_FAILED",
            revealed.message or revealed.code,
            "custom_missile_visual_finalize"
        )
    end
    self.missile_visual_ready_address = reference.address
    self.logger:emit("INFO", "custom_missile_visual_ready", {
        material_full_name = applied.value.material_full_name,
        texture_object = CUSTOM_MISSILE_TEXTURE_OBJECT,
        visibility_sequence = "HIDE>APPLY>CHANGE>EQUIP>REAPPLY>SHOW",
        weapon_address = reference.address,
    })
    return Result.ok(
        true,
        "custom_missile_visual_ready",
        "custom_missile_visual_finalize"
    )
end

function WeaponPreparation:cancel(reason)
    local weapon = self.root.weapon
    local action_id = weapon.weapon_action_id
    local actor_generation = weapon.actor_generation
    local generation_requests = weapon.generation_requests
    local change_requests = weapon.change_requests
    local equip_requests = weapon.equip_requests
    if action_id ~= nil then
        weapon.cancelled_weapon_actions = weapon.cancelled_weapon_actions + 1
    end
    self:clear_cached_objects()
    local dormant = self.state:dormant(reason or "lifecycle_boundary")
    if action_id ~= nil then
        self.logger:emit("INFO", "weapon_action_cancelled", {
            actor_generation = actor_generation or "none",
            change_requests = change_requests,
            equip_requests = equip_requests,
            generation_requests = generation_requests,
            pending_weapon_actions = 0,
            reason = reason or "lifecycle_boundary",
            state = S.DORMANT,
            unexpected_gameplay_mutation_count =
                weapon.unexpected_gameplay_mutation_count,
            weapon_action_id = action_id,
        })
    end
    return dormant
end

function WeaponPreparation:clear(reason)
    self.active = false
    local cancelled = self:cancel(reason or "clear")
    self.custom_missile_class = nil
    self.custom_missile_item_id = nil
    self.custom_static_item = nil
    self.custom_static_item_actor_generation = nil
    self.generator_weapon_maps_key = nil
    self.generator_weapon_maps_value = nil
    self.pal_utility_cdo = nil
    self.shooter_class = nil
    self.core_asset_failure = nil
    self.missile_visual_asset_failure = nil
    self.root.weapon.core_asset_blocked = false
    self.root.weapon.missile_visual_asset_blocked = false
    return cancelled
end

function WeaponPreparation:complete(reason)
    local weapon = self.root.weapon
    if weapon.state ~= S.READY or weapon.weapon_action_id == nil then
        return Result.err(
            "weapon_preparation_not_ready",
            tostring(weapon.state),
            "weapon_preparation_complete"
        )
    end
    local action_id = weapon.weapon_action_id
    local requested_identity = weapon.requested_identity
    local requested_weapon_type = weapon.requested_weapon_type
    self:clear_cached_objects()
    local dormant = self.state:dormant(
        reason or "observable_readiness_completed"
    )
    if not dormant.ok then
        return dormant
    end
    self.logger:emit("INFO", "weapon_preparation_terminal", {
        requested_identity = requested_identity,
        requested_weapon_type = requested_weapon_type,
        terminal = "COMPLETED",
        weapon_action_id = action_id,
    })
    return Result.ok(
        true,
        "weapon_preparation_completed",
        "weapon_preparation_complete"
    )
end

function WeaponPreparation:decorate_callback_token(token)
    if type(token) ~= "table" then
        return token
    end
    local weapon = self.root.weapon
    token.weapon_action_id = weapon.weapon_action_id
    token.requested_weapon_type = weapon.requested_weapon_type
    token.expected_generator_address = weapon.expected_generator_address
    token.expected_weapon_address = weapon.expected_weapon_address
    return token
end

function WeaponPreparation:validate_callback_token(token)
    if self.active ~= true then
        return Result.err(
            "weapon_preparation_inactive",
            "weapon preparation is inactive",
            "validate_weapon_callback_token"
        )
    end
    if type(token) ~= "table" then
        return Result.err(
            "weapon_token_missing",
            "callback token is missing",
            "validate_weapon_callback_token"
        )
    end
    if token.runtime_generation ~= self.root.runtime_generation then
        return Result.err(
            "stale_runtime_generation",
            "runtime generation differs",
            "validate_weapon_callback_token"
        )
    end
    if token.actor_generation ~= self.root.actor_generation then
        return Result.err(
            "stale_actor_generation",
            "actor generation differs",
            "validate_weapon_callback_token"
        )
    end

    local weapon = self.root.weapon
    if token.weapon_action_id ~= weapon.weapon_action_id then
        return Result.err(
            "stale_weapon_action",
            "weapon action id differs",
            "validate_weapon_callback_token"
        )
    end
    if token.requested_weapon_type ~= weapon.requested_weapon_type then
        return Result.err(
            "stale_requested_weapon_type",
            "requested weapon type differs",
            "validate_weapon_callback_token"
        )
    end
    if token.expected_generator_address
        ~= weapon.expected_generator_address
    then
        return Result.err(
            "stale_generator_address",
            "expected generator address differs",
            "validate_weapon_callback_token"
        )
    end
    if token.expected_weapon_address ~= weapon.expected_weapon_address then
        return Result.err(
            "stale_weapon_address",
            "expected weapon address differs",
            "validate_weapon_callback_token"
        )
    end
    return Result.ok(true, "weapon_token_current", "validate_weapon_callback_token")
end

function WeaponPreparation:callback_noop(result)
    local weapon = self.root.weapon
    weapon.stale_callback_noops = weapon.stale_callback_noops + 1
    self.logger:result("DEBUG", "weapon_callback_noop", result, {
        weapon_action_id = weapon.weapon_action_id or "none",
    })
    if result.code == "stale_actor_generation"
        or result.code == "stale_runtime_generation"
    then
        return self:cancel(result.code)
    end
    return Result.ok(false, "stale_weapon_callback_noop", "weapon_callback_noop")
end

function WeaponPreparation:get_shooter_class()
    if self.shooter_class ~= nil then
        local valid = self.ue:is_valid(self.shooter_class)
        if valid.ok then
            return Result.ok(
                self.shooter_class,
                "cached_shooter_class",
                "get_shooter_class"
            )
        end
        self.shooter_class = nil
    end
    local found = self.ue:static_find(SHOOTER_COMPONENT_CLASS)
    if found.ok then
        self.shooter_class = found.value
    end
    return found
end

function WeaponPreparation:valid_member_object(owner, member_name)
    local member = self.ue:member(owner, member_name, nil)
    if not member.ok then
        return Result.err(
            "member_dispatch_failed",
            member.message or member.code,
            "weapon_member_object:" .. member_name,
            { member = member }
        )
    end
    if member.value == nil then
        return Result.ok(nil, "object_reference_absent", "weapon_member_object:" .. member_name)
    end
    local valid = self.ue:is_valid(member.value)
    if not valid.ok then
        return Result.err(
            "object_reference_invalid",
            valid.message or valid.code,
            "weapon_member_object:" .. member_name,
            { member = member, validation = valid }
        )
    end
    return Result.ok(
        member.value,
        "object_reference_valid",
        "weapon_member_object:" .. member_name
    )
end

function WeaponPreparation:stable_component_address(object, label)
    local observed = self.identity:stable_address(
        object,
        "component_address:" .. label
    )
    if not observed.ok then
        return Result.err(
            "unstable_component_reference",
            observed.message or observed.code,
            observed.operation,
            { cause = observed }
        )
    end
    return observed
end

function WeaponPreparation:discover_components(actor)
    local shooter_class = self:get_shooter_class()
    if not shooter_class.ok then
        return Result.err(
            "shooter_class_unavailable",
            shooter_class.message or shooter_class.code,
            "weapon_components"
        )
    end
    local shooter = self.ue:method_object(
        actor,
        "GetComponentByClass",
        shooter_class.value
    )
    if not shooter.ok then
        return Result.err(
            "shooter_component_unavailable",
            shooter.message or shooter.code,
            "weapon_components"
        )
    end
    local generator = self:valid_member_object(actor, "WeaponGenerator")
    if not generator.ok or generator.value == nil then
        return Result.err(
            "weapon_generator_unavailable",
            generator.message or generator.code,
            "weapon_components"
        )
    end
    local shooter_address = self:stable_component_address(
        shooter.value,
        "shooter"
    )
    local generator_address = self:stable_component_address(
        generator.value,
        "generator"
    )
    if not shooter_address.ok then
        return shooter_address
    end
    if not generator_address.ok then
        return generator_address
    end

    self.actor = actor
    self.shooter = shooter.value
    self.generator = generator.value
    local weapon = self.root.weapon
    weapon.shooter_address = shooter_address.value
    weapon.generator_address = generator_address.value
    weapon.expected_generator_address = generator_address.value
    local signature = shooter_address.value .. "|" .. generator_address.value
    if self.last_component_signature ~= signature then
        self.last_component_signature = signature
        if log_enabled(self.logger, "INFO") then
            local shooter_info = self.ue:describe_object(shooter.value)
            local generator_info = self.ue:describe_object(generator.value)
            self.logger:emit("INFO", "weapon_components_observed", {
                actor_generation = self.root.actor_generation,
                generator_address = generator_address.value,
                generator_class = generator_info.class,
                generator_full_name = generator_info.full_name,
                shooter_address = shooter_address.value,
                shooter_class = shooter_info.class,
                shooter_full_name = shooter_info.full_name,
                weapon_action_id = weapon.weapon_action_id,
            })
        end
    end
    return Result.ok({
        generator = generator.value,
        generator_address = generator_address.value,
        shooter = shooter.value,
        shooter_address = shooter_address.value,
    }, "weapon_components_ready", "weapon_components")
end

function WeaponPreparation:inspect_context(actor)
    local valid = self.ue:is_valid(actor)
    if not valid.ok then
        return Result.err(
            "weapon_actor_invalid",
            valid.message or valid.code,
            "weapon_context"
        )
    end
    local components = self:discover_components(actor)
    if not components.ok then
        return components
    end
    local generator_result = self:read_generator_weapon()
    local shooter_result = self:read_shooter_weapon()
    if not generator_result.ok or not shooter_result.ok then
        return Result.err(
            "weapon_reference_observation_failed",
            "generator or shooter reference could not be observed",
            "weapon_context"
        )
    end

    local generator_ref = generator_result.value
    local shooter_ref = shooter_result.value
    local current_identity = ID.UNKNOWN
    if shooter_ref.status == "PRESENT"
        and type(shooter_ref.identity) == "table"
    then
        current_identity = shooter_ref.identity.status
    end
    local shooting = self.ue:method(
        self.shooter,
        "IsShooting",
        exact_boolean
    )
    local reloading = self.ue:method(
        self.shooter,
        "IsReloading",
        exact_boolean
    )
    if not shooting.ok or not reloading.ok then
        return Result.err(
            "weapon_busy_state_unknown",
            "IsShooting and IsReloading must both be observable booleans",
            "weapon_context",
            { reloading = reloading, shooting = shooting }
        )
    end
    return Result.ok({
        busy = shooting.value == true or reloading.value == true,
        current_identity = current_identity,
        generator = generator_ref,
        reloading = reloading.value,
        shooter = shooter_ref,
        shooting = shooting.value,
    }, "weapon_context_observed", "weapon_context")
end

function WeaponPreparation:observe_reference_object(object, route)
    if object == nil then
        return Result.ok(
            object_reference("ABSENT", route),
            "weapon_reference_absent",
            "observe_weapon_reference"
        )
    end
    local valid = self.ue:is_valid(object)
    if not valid.ok then
        return Result.ok(
            object_reference("UNKNOWN", route, {
                reason = "INVALID_OBJECT",
            }),
            "weapon_reference_invalid",
            "observe_weapon_reference"
        )
    end
    local identity = self.identity:observe(object)
    if not identity.ok then
        return Result.ok(
            object_reference("UNKNOWN", route, {
                object = object,
                reason = identity.code,
            }),
            "weapon_identity_unavailable",
            "observe_weapon_reference"
        )
    end
    return Result.ok(
        object_reference("PRESENT", route, {
            address = identity.value.address,
            identity = identity.value,
            object = object,
        }),
        "weapon_reference_present",
        "observe_weapon_reference"
    )
end

function WeaponPreparation:read_generator_weapon()
    local member = self.ue:member(self.generator, "WeaponActorBP", nil)
    if not member.ok then
        return Result.ok(
            object_reference("UNKNOWN", "generator.WeaponActorBP", {
                reason = member.code,
            }),
            "generator_weapon_unknown",
            "read_generator_weapon"
        )
    end
    return self:observe_reference_object(
        member.value,
        "generator.WeaponActorBP"
    )
end

function WeaponPreparation:read_shooter_weapon()
    local method = self.ue:method(self.shooter, "GetHasWeapon", nil)
    if method.ok then
        return self:observe_reference_object(
            method.value,
            "shooter.GetHasWeapon"
        )
    end
    local member = self.ue:member(self.shooter, "HasWeapon", nil)
    if member.ok then
        return self:observe_reference_object(
            member.value,
            "shooter.HasWeapon"
        )
    end
    return Result.ok(
        object_reference("UNKNOWN", "shooter.GetHasWeapon|HasWeapon", {
            reason = "EQUIP_VERIFICATION_BOUNDARY",
        }),
        "shooter_weapon_route_unavailable",
        "read_shooter_weapon"
    )
end

function WeaponPreparation:reset_verification()
    local weapon = self.root.weapon
    weapon.verification_consecutive = 0
    weapon.verification_signature = nil
end

local function map_fname_text(value)
    local current = value
    local unwrapped_ok, unwrapped = pcall(function()
        return value:get()
    end)
    if unwrapped_ok and unwrapped ~= nil then
        current = unwrapped
    end
    return current:ToString()
end

function WeaponPreparation:get_custom_missile_class()
    if self.custom_missile_class ~= nil then
        local valid = self.ue:is_valid(self.custom_missile_class)
        if valid.ok then
            return Result.ok(
                self.custom_missile_class,
                "custom_missile_class_cached",
                "custom_missile_blueprint_probe"
            )
        end
        self.custom_missile_class = nil
    end
    local found = self.ue:static_find(CUSTOM_MISSILE_CLASS)
    if found.ok then
        self.custom_missile_class = found.value
    end
    return found
end

function WeaponPreparation:get_pal_utility_cdo()
    if self.pal_utility_cdo ~= nil then
        local valid = self.ue:is_valid(self.pal_utility_cdo)
        if valid.ok then
            return Result.ok(
                self.pal_utility_cdo,
                "pal_utility_cdo_cached",
                "custom_static_item_probe"
            )
        end
        self.pal_utility_cdo = nil
    end
    local found = self.ue:static_find(PAL_UTILITY_CDO)
    if found.ok then
        self.pal_utility_cdo = found.value
    end
    return found
end

function WeaponPreparation:validate_custom_static_item()
    local actor_generation = self.root.actor_generation
    if self.custom_static_item_actor_generation ~= actor_generation then
        self.custom_static_item = nil
        self.custom_static_item_actor_generation = nil
    end
    if self.custom_static_item ~= nil then
        local cached_valid = self.ue:is_valid(self.custom_static_item)
        if cached_valid.ok then
            return Result.ok(
                self.custom_static_item,
                "custom_static_item_cached",
                "custom_static_item_probe"
            )
        end
        self.custom_static_item = nil
        self.custom_static_item_actor_generation = nil
    end

    local utility = self:get_pal_utility_cdo()
    local manager = utility.ok
        and self.ue:method_object(
            utility.value,
            "GetItemIDManager",
            self.actor
        )
        or Result.err(
            "pal_utility_unavailable",
            utility.message or utility.code,
            "custom_static_item_probe"
        )
    local item_id = self.custom_missile_item_id ~= nil
        and Result.ok(
            self.custom_missile_item_id,
            "custom_missile_item_id_cached",
            "custom_static_item_probe"
        )
        or self.ue:fname(CUSTOM_MISSILE_ITEM_ID)
    if item_id.ok then
        self.custom_missile_item_id = item_id.value
    end
    local static_item = manager.ok and item_id.ok
        and self.ue:method_object(
            manager.value,
            "GetStaticItemData",
            item_id.value
        )
        or Result.err(
            "custom_static_item_unavailable",
            (manager.message or manager.code)
                .. "|" .. (item_id.message or item_id.code),
            "custom_static_item_probe"
        )
    local has_actor = static_item.ok
        and self.ue:method(static_item.value, "HasActorClass", exact_boolean)
        or Result.err(
            "custom_static_item_unavailable",
            static_item.message or static_item.code,
            "custom_static_item_probe"
        )
    local magazine = static_item.ok
        and self.ue:method(
            static_item.value,
            "GetMaxMagazineSize",
            function(value)
                return type(value) == "number" and value == 4,
                    "expected custom magazine size 4"
            end
        )
        or Result.err(
            "custom_static_item_unavailable",
            static_item.message or static_item.code,
            "custom_static_item_probe"
        )
    local valid = static_item.ok
        and has_actor.ok and has_actor.value == true
        and magazine.ok and magazine.value == 4
    self.logger:emit(valid and "INFO" or "ERROR", "custom_static_item_probe", {
        has_actor_class = has_actor.ok and has_actor.value or false,
        item_id = CUSTOM_MISSILE_ITEM_ID,
        magazine_size = magazine.ok and magazine.value or "unavailable",
        manager_ok = manager.ok,
        static_item_ok = static_item.ok,
    })
    if not valid then
        return Result.err(
            "CUSTOM_STATIC_ITEM_INVALID",
            "custom item, actor class, or magazine size was invalid",
            "custom_static_item_probe"
        )
    end
    self.custom_static_item = static_item.value
    self.custom_static_item_actor_generation = actor_generation
    return Result.ok(static_item.value, "custom_static_item_valid", "custom_static_item_probe")
end

function WeaponPreparation:patch_generator_weapon_maps()
    local generator_address = self.root.weapon.expected_generator_address
    local cache_key = generator_address ~= nil
        and table.concat({
            tostring(self.root.actor_generation),
            tostring(generator_address),
        }, "|") or nil
    if cache_key ~= nil and self.generator_weapon_maps_key == cache_key then
        return Result.ok(
            self.generator_weapon_maps_value,
            "generator_weapon_maps_cached",
            "generator_weapon_maps_patch"
        )
    end
    local item_id = self.custom_missile_item_id ~= nil
        and Result.ok(
            self.custom_missile_item_id,
            "custom_missile_item_id_cached",
            "generator_weapon_maps_patch"
        )
        or self.ue:fname(CUSTOM_MISSILE_ITEM_ID)
    if item_id.ok then
        self.custom_missile_item_id = item_id.value
    end
    local normal_map = self.ue:member(
        self.generator,
        "WeaponIDMap",
        non_nil_value
    )
    local otomo_map = self.ue:member(
        self.generator,
        "WeaponIDMap_Otomo",
        non_nil_value
    )
    if not item_id.ok or not normal_map.ok or not otomo_map.ok then
        return Result.err(
            "GENERATOR_WEAPON_MAP_UNAVAILABLE",
            (item_id.message or item_id.code)
                .. "|" .. (normal_map.message or normal_map.code)
                .. "|" .. (otomo_map.message or otomo_map.code),
            "generator_weapon_maps_patch"
        )
    end
    local patched = Result.call(
        "generator_weapon_maps_patch",
        function()
            normal_map.value:Add(14, item_id.value)
            otomo_map.value:Add(14, item_id.value)
            return {
                normal = map_fname_text(normal_map.value:Find(14)),
                otomo = map_fname_text(otomo_map.value:Find(14)),
            }
        end,
        function(value)
            return type(value) == "table"
                and value.normal == CUSTOM_MISSILE_ITEM_ID
                and value.otomo == CUSTOM_MISSILE_ITEM_ID,
                "both generator maps must contain the custom item ID"
        end
    )
    self.logger:emit(patched.ok and "INFO" or "ERROR", "generator_weapon_maps_patch", {
        item_id = CUSTOM_MISSILE_ITEM_ID,
        normal_map = patched.ok and patched.value.normal or "unavailable",
        otomo_map = patched.ok and patched.value.otomo or "unavailable",
        patch_code = patched.code,
    })
    if not patched.ok then
        return Result.err(
            "GENERATOR_WEAPON_MAP_PATCH_FAILED",
            patched.message or patched.code,
            "generator_weapon_maps_patch"
        )
    end
    self.generator_weapon_maps_key = cache_key
    self.generator_weapon_maps_value = patched.value
    return patched
end

function WeaponPreparation:request_generation(preexisting_address)
    if self.policy == WeaponPreparation.POLICIES.ADOPT_EXISTING_ONLY then
        return self.state:fail("ADOPT_EXISTING_ONLY_GENERATION_BLOCKED")
    end
    local weapon = self.root.weapon
    local requested_type = weapon.requested_weapon_type
    local requested_identity = weapon.requested_identity
    if type(requested_type) ~= "number"
        or type(requested_identity) ~= "string"
    then
        return self.state:fail("REQUESTED_WEAPON_INVALID")
    end
    if weapon.generation_requests >= 1 then
        return self.state:fail("GENERATION_ALREADY_REQUESTED")
    end
    local transitioned = self.state:transition(
        S.REQUESTING_GENERATION,
        "exact_requested_weapon_absent",
        {
            requested_identity = requested_identity,
            requested_weapon_type = requested_type,
        }
    )
    if not transitioned.ok then
        return transitioned
    end

    if requested_type == WeaponPreparation.REQUESTS.MISSILE_LAUNCHER.weapon_type then
        local found = self:get_custom_missile_class()
        local level = found.ok and "INFO" or "ERROR"
        if log_enabled(self.logger, level) then
            local description = found.ok
                and self.ue:describe_object(found.value) or nil
            self.logger:emit(level, "custom_missile_blueprint_probe", {
                asset_path = CUSTOM_MISSILE_ASSET,
                class_found = found.ok,
                class_full_name = description
                    and description.full_name or "none",
                class_path = CUSTOM_MISSILE_CLASS,
                load_dispatched = false,
                load_route = "WARMUP_CACHE_ONLY",
                probe_code = found.code,
            })
        end
        if not found.ok then
            local blocked = self:block_core_asset_service(
                CUSTOM_MISSILE_CLASS,
                "custom_missile_blueprint_probe",
                found
            )
            return self.state:fail(blocked.code)
        end
        local visuals = self:load_custom_missile_visual_assets()
        if not visuals.ok then
            return self.state:fail(visuals.code)
        end
        local static_item = self:validate_custom_static_item()
        if not static_item.ok then
            return self.state:fail(static_item.code)
        end
        local maps = self:patch_generator_weapon_maps()
        if not maps.ok then
            return self.state:fail(maps.code)
        end
    end

    weapon.preexisting_weapon_address = preexisting_address
    weapon.generation_requests = weapon.generation_requests + 1
    weapon.approved_weapon_mutation_count =
        weapon.approved_weapon_mutation_count + 1
    local dispatched = self.ue:method(
        self.generator,
        "GenerateWeapn",
        nil,
        requested_type,
        false
    )
    self.logger:emit(dispatched.ok and "INFO" or "ERROR", "weapon_generation_request", {
        actor_generation = weapon.actor_generation,
        dispatch_code = dispatched.code,
        dispatch_ok = dispatched.ok,
        default_equip = false,
        equip_route = "ChangeWeapon+EquipWeapon",
        preexisting_weapon_address = preexisting_address or "none",
        request_dispatched = dispatched.ok,
        requested_identity = requested_identity,
        target_weapon_type = requested_type,
        verification_status = "REQUEST_DISPATCH_ONLY",
        unexpected_gameplay_mutation_count =
            weapon.unexpected_gameplay_mutation_count,
        weapon_action_id = weapon.weapon_action_id,
    })
    if not dispatched.ok then
        return self.state:fail("WEAPON_GENERATION_DISPATCH_FAILED")
    end
    weapon.wait_samples = 0
    return self.state:transition(
        S.WAITING_FOR_WEAPON_ACTOR,
        "generation_request_dispatched"
    )
end

-- 장착 요청 직전, 소유 캐릭터의 액션 슬롯을 비운다. 살보 소진 뒤 인접
-- 적에게 맨손 근접·스텝이 도는 동안에는 ChangeWeapon/EquipWeapon 이
-- 반영되지 않아 검증 20 샘플(2초)이 그대로 소진되고
-- (EQUIPPED_REFERENCE_NOT_OBSERVED → 디렉터 BLOCKED), 조이는 발사 불능
-- 무기로 계속 주먹질만 한다 (2026-08-18 실게임: 소총 복원 실패 → 맨손
-- 폴백 → 헬기 접근 타임아웃 연쇄의 기점). 슬롯이 비어 있으면 아무것도
-- 하지 않고, 회피 구르기 중에는 그 액션을 존중해 개입하지 않는다.
function WeaponPreparation:clear_owner_character_action()
    local rolling = type(self.root.dodge_counter_service) == "table"
        and type(self.root.dodge_counter_service.is_rolling) == "function"
        and self.root.dodge_counter_service:is_rolling()
    if rolling then
        return false
    end
    local owner = self.ue:method_object(self.shooter, "GetOwner")
    if not owner.ok then
        return false
    end
    local component = self.ue:method_object(owner.value, "GetActionComponent")
    if not component.ok then
        component = self.ue:member(
            owner.value,
            "ActionComponent",
            function(value)
                return value ~= nil, "action component is nil"
            end
        )
    end
    if not component.ok then
        return false
    end
    local empty = self.ue:method(component.value, "ActionIsEmpty", nil)
    if empty.ok and empty.value == true then
        return true
    end
    local previous = self.ue:method_object(component.value, "GetCurrentAction")
    local cancelled = self.ue:method(component.value, "CancelAllAction", nil)
    local verified = self.ue:method(component.value, "ActionIsEmpty", nil)
    local cleared = cancelled.ok and verified.ok and verified.value == true
    local description = previous.ok
        and self.ue:describe_object(previous.value) or {}
    self.logger:emit(cleared and "INFO" or "WARN",
        "weapon_equip_action_preempted", {
            cleared = cleared,
            previous_action_class = description.class or "unavailable",
            requested_weapon_type = self.root.weapon.requested_weapon_type,
        })
    return cleared
end

function WeaponPreparation:request_equip(reference, readiness_path)
    if self.policy == WeaponPreparation.POLICIES.ADOPT_EXISTING_ONLY then
        return self.state:fail("ADOPT_EXISTING_ONLY_EQUIP_BLOCKED")
    end
    local weapon = self.root.weapon
    local requested_type = weapon.requested_weapon_type
    local requested_identity = weapon.requested_identity
    if weapon.change_requests >= 1 or weapon.equip_requests >= 1 then
        return self.state:fail("EQUIP_ALREADY_REQUESTED")
    end
    local transitioned = self.state:transition(
        S.REQUESTING_EQUIP,
        "verified_requested_weapon_observed",
        {
            requested_identity = requested_identity,
            requested_weapon_type = requested_type,
            weapon_address = reference.address,
        }
    )
    if not transitioned.ok then
        return transitioned
    end

    local custom_missile_visual = requested_type
            == WeaponPreparation.REQUESTS.MISSILE_LAUNCHER.weapon_type
        and self:hide_and_prime_custom_missile(reference) or nil
    if custom_missile_visual ~= nil and not custom_missile_visual.ok then
        self.logger:result(
            "ERROR",
            "custom_missile_visual_prime_failed",
            custom_missile_visual,
            { weapon_address = reference.address }
        )
        return self.state:fail(custom_missile_visual.code)
    end

    weapon.readiness_path = readiness_path
    weapon.change_requests = weapon.change_requests + 1
    weapon.approved_weapon_mutation_count =
        weapon.approved_weapon_mutation_count + 1
    local changed = self.ue:method(
        self.shooter,
        "ChangeWeapon",
        nil,
        reference.object,
        true
    )
    self.logger:emit(changed.ok and "INFO" or "ERROR", "weapon_change_request", {
        actor_generation = weapon.actor_generation,
        dispatch_code = changed.code,
        dispatch_ok = changed.ok,
        requested_identity = requested_identity,
        target_weapon_type = requested_type,
        verification_status = "REQUEST_DISPATCH_ONLY",
        unexpected_gameplay_mutation_count =
            weapon.unexpected_gameplay_mutation_count,
        weapon_action_id = weapon.weapon_action_id,
        weapon_address = reference.address,
    })
    if not changed.ok then
        return self.state:fail("WEAPON_CHANGE_DISPATCH_FAILED")
    end

    weapon.equip_requests = weapon.equip_requests + 1
    weapon.approved_weapon_mutation_count =
        weapon.approved_weapon_mutation_count + 1
    local equipped = self.ue:method(self.generator, "EquipWeapon", nil)
    self.logger:emit(equipped.ok and "INFO" or "ERROR", "weapon_equip_request", {
        actor_generation = weapon.actor_generation,
        dispatch_code = equipped.code,
        dispatch_ok = equipped.ok,
        requested_identity = requested_identity,
        target_weapon_type = requested_type,
        verification_status = "REQUEST_DISPATCH_ONLY",
        unexpected_gameplay_mutation_count =
            weapon.unexpected_gameplay_mutation_count,
        weapon_action_id = weapon.weapon_action_id,
        weapon_address = reference.address,
    })
    if not equipped.ok then
        return self.state:fail("WEAPON_EQUIP_DISPATCH_FAILED")
    end
    if custom_missile_visual ~= nil then
        local finalized = self:finalize_custom_missile_visual(reference)
        if not finalized.ok then
            self.logger:result(
                "ERROR",
                "custom_missile_visual_finalize_failed",
                finalized,
                { weapon_address = reference.address }
            )
            return self.state:fail(finalized.code)
        end
    end
    weapon.wait_samples = 0
    return self.state:transition(
        S.VERIFYING_READY,
        "equip_requests_dispatched"
    )
end

function WeaponPreparation:record_complete_sample(generator_ref, shooter_ref)
    local weapon = self.root.weapon
    local identity = generator_ref.identity
    local signature = table.concat({
        tostring(self.root.runtime_generation),
        tostring(self.root.actor_generation),
        tostring(weapon.weapon_action_id),
        tostring(generator_ref.address),
        tostring(shooter_ref.address),
        tostring(identity.identity),
        tostring(identity.full_name),
        tostring(weapon.requested_weapon_type),
    }, "|")
    if weapon.state == S.READY then
        if weapon.ready_signature == signature then
            return Result.ok(false, "weapon_ready_unchanged", "weapon_readiness")
        end
        return self.state:fail("READY_EVIDENCE_CHANGED")
    end
    if weapon.verification_signature == signature then
        weapon.verification_consecutive = weapon.verification_consecutive + 1
    else
        weapon.verification_signature = signature
        weapon.verification_consecutive = 1
        weapon.readiness_epoch = weapon.readiness_epoch + 1
    end
    if weapon.state ~= S.VERIFYING_READY then
        local transitioned = self.state:transition(
            S.VERIFYING_READY,
            "complete_readiness_evidence"
        )
        if not transitioned.ok then
            return transitioned
        end
    end

    if weapon.verification_consecutive == 1 then
        self.logger:emit("INFO", "weapon_readiness_evidence", {
            actor_generation = weapon.actor_generation,
            consecutive_complete_samples = weapon.verification_consecutive,
            generator_reference_address = generator_ref.address,
            identity = identity.identity,
            requested_identity = weapon.requested_identity,
            requested_weapon_type = weapon.requested_weapon_type,
            readiness_epoch = weapon.readiness_epoch,
            readiness_path = weapon.readiness_path,
            required_complete_samples = 1,
            shooter_reference_address = shooter_ref.address,
            weapon_action_id = weapon.weapon_action_id,
            weapon_address = generator_ref.address,
        })
    end
    local ready = self.state:transition(S.READY, "complete_readiness_observed")
    if not ready.ok and ready.code ~= "state_unchanged" then
        return ready
    end
    weapon.ready_signature = signature
    self.logger:emit("INFO", "weapon_ready", {
        actor_generation = weapon.actor_generation,
        change_requests = weapon.change_requests,
        class = identity.class,
        equip_requests = weapon.equip_requests,
        full_name = identity.full_name,
        generation_requests = weapon.generation_requests,
        generator_reference_address = generator_ref.address,
        identity = identity.identity,
        requested_identity = weapon.requested_identity,
        requested_weapon_type = weapon.requested_weapon_type,
        readiness_path = weapon.readiness_path,
        shooter_reference_address = shooter_ref.address,
        unexpected_gameplay_mutation_count =
            weapon.unexpected_gameplay_mutation_count,
        weapon_action_id = weapon.weapon_action_id,
        weapon_address = generator_ref.address,
    })
    return Result.ok(true, "weapon_ready", "weapon_readiness")
end

function WeaponPreparation:emit_weapon_observed(reference)
    local identity = reference.identity
    local weapon = self.root.weapon
    local signature = table.concat({
        tostring(reference.address),
        tostring(identity.status),
        tostring(identity.weapon_type),
    }, "|")
    if self.last_weapon_signature == signature then
        return
    end
    self.last_weapon_signature = signature
    local reused = weapon.generation_requests > 0
        and weapon.preexisting_weapon_address ~= nil
        and weapon.preexisting_weapon_address == reference.address
    self.logger:emit("INFO", "weapon_actor_observed", {
        actor_generation = weapon.actor_generation,
        address_reused = reused,
        class = identity.class,
        exact_identity = identity.exact,
        full_name = identity.full_name,
        identity = identity.identity,
        weapon_action_id = weapon.weapon_action_id,
        weapon_address = reference.address,
        weapon_type = identity.weapon_type,
    })
end

function WeaponPreparation:wait_or_fail(reason)
    local weapon = self.root.weapon
    weapon.wait_samples = weapon.wait_samples + 1
    -- 장착이 반영되지 않은 채 검증 창의 절반이 지났다면, 활성 캐릭터
    -- 액션(맨손 근접·스텝)이 장착을 막고 있을 가능성이 높다. 이때 한 번만
    -- 슬롯을 비워 남은 1초 안에 장착이 붙게 한다. 처음부터(디스패치
    -- 시점에) 선점하면 정상 사이클마다 전투 액션을 끊어 조이가 맞으면서
    -- 미끄러지는 문워크가 생겼다 (2026-08-18 실게임: 선점 15회 남발).
    -- 정상 장착은 1~3샘플에 관측되므로 이 경로는 평소에 돌지 않는다.
    if reason == "EQUIPPED_REFERENCE_NOT_OBSERVED"
        and weapon.wait_samples == math.floor(MAX_WAIT_SAMPLES / 2)
    then
        self:clear_owner_character_action()
    end
    if weapon.wait_samples >= MAX_WAIT_SAMPLES then
        return self.state:fail(reason, {
            observed_samples = weapon.wait_samples,
            watchdog_samples = MAX_WAIT_SAMPLES,
        })
    end
    return Result.ok(false, "weapon_watchdog_pending", "weapon_preparation")
end

function WeaponPreparation:inspect()
    local weapon = self.root.weapon
    local generator_result = self:read_generator_weapon()
    local shooter_result = self:read_shooter_weapon()
    if not generator_result.ok or not shooter_result.ok then
        return self.state:fail("WEAPON_REFERENCE_OBSERVATION_FAILED")
    end
    local generator_ref = generator_result.value
    local shooter_ref = shooter_result.value
    if generator_ref.status == "UNKNOWN" then
        if weapon.generation_requests > 0
            and weapon.preexisting_weapon_address ~= nil
        then
            return self:wait_or_fail("UNKNOWN_WEAPON_IDENTITY")
        end
        return self.state:fail("UNKNOWN_WEAPON_IDENTITY")
    end
    if generator_ref.status == "ABSENT" then
        self:reset_verification()
        if self.policy == WeaponPreparation.POLICIES.ADOPT_EXISTING_ONLY then
            return self.state:fail("ADOPT_EXISTING_ONLY_WEAPON_ABSENT")
        end
        if weapon.generation_requests == 0 then
            return self:request_generation(nil)
        end
        return self:wait_or_fail("WEAPON_ACTOR_NOT_OBSERVED")
    end

    self:emit_weapon_observed(generator_ref)
    self.weapon = generator_ref.object
    weapon.weapon_address = generator_ref.address
    weapon.expected_weapon_address = generator_ref.address
    local identity = generator_ref.identity
    local expected_class = weapon.expected_class_fragment
    local exact_class = expected_class == nil
        or (type(identity.full_name) == "string"
            and identity.full_name:find(expected_class, 1, true) ~= nil)
        or (type(identity.class) == "string"
            and identity.class:find(expected_class, 1, true) ~= nil)
    if identity.status ~= weapon.requested_status or not exact_class then
        self:reset_verification()
        if self.policy == WeaponPreparation.POLICIES.ADOPT_EXISTING_ONLY then
            return self.state:fail(
                "ADOPT_EXISTING_ONLY_EXACT_REQUESTED_WEAPON_UNAVAILABLE"
            )
        end
        if weapon.generation_requests == 0 then
            if identity.status ~= ID.UNKNOWN then
                return self:request_generation(generator_ref.address)
            end
            return self.state:fail("UNKNOWN_WEAPON_IDENTITY")
        end
        if weapon.preexisting_weapon_address == generator_ref.address then
            return self:wait_or_fail("WEAPON_ACTOR_NOT_OBSERVED")
        end
        if identity.status == weapon.requested_status and not exact_class then
            return self.state:fail("GENERATED_WEAPON_WRONG_CLASS")
        end
        if identity.status ~= ID.UNKNOWN then
            return self.state:fail("GENERATED_WEAPON_WRONG_TYPE")
        end
        return self.state:fail("UNKNOWN_WEAPON_IDENTITY")
    end

    if shooter_ref.status == "UNKNOWN" then
        self:reset_verification()
        -- READY 확정 직후 장착 애니메이션 스왑 중 사수 무기 참조가 한
        -- 순간 비는 블립이 있다 (2026-08-18 22:56 로그: 소총 복원이
        -- complete_readiness_evidence 로 READY 가 된 다음 관찰에서 UNKNOWN
        -- → request_equip 이 READY 에서 불법 전이를 시도 → 액션 취소·
        -- 디렉터 15초 BLOCKED → 그동안 맨손 접근). READY 에서는 새 장착을
        -- 디스패치하지 않고 잠깐 기다린다. 블립이 지나면 다음 관찰이
        -- references_match 로 돌아오고, 지속되면 감시가 실패 처리한다.
        if weapon.state == S.READY then
            return self:wait_or_fail("READY_REFERENCE_BLIP")
        end
        if weapon.generation_requests > 0
            and self.policy ~= WeaponPreparation.POLICIES.ADOPT_EXISTING_ONLY
        then
            if weapon.change_requests == 0 and weapon.equip_requests == 0 then
                return self:request_equip(
                    generator_ref,
                    "GENERATED_AND_EQUIPPED"
                )
            end
            if weapon.change_requests == 1 and weapon.equip_requests == 1 then
                return self:wait_or_fail(
                    "EQUIPPED_REFERENCE_NOT_OBSERVED"
                )
            end
        end
        return self.state:fail("EQUIP_VERIFICATION_BOUNDARY")
    end
    local references_match = shooter_ref.status == "PRESENT"
        and shooter_ref.address == generator_ref.address
    if references_match then
        if weapon.readiness_path == nil then
            if weapon.generation_requests > 0 then
                weapon.readiness_path = "GENERATED_AND_EQUIPPED"
            elseif weapon.change_requests > 0 or weapon.equip_requests > 0 then
                weapon.readiness_path = "EQUIPPED_EXISTING"
            else
                weapon.readiness_path = "ADOPTED_EXISTING"
            end
        end
        return self:record_complete_sample(generator_ref, shooter_ref)
    end

    self:reset_verification()
    if weapon.state == S.READY then
        return self.state:fail("READY_REFERENCE_CHANGED")
    end
    if self.policy == WeaponPreparation.POLICIES.ADOPT_EXISTING_ONLY then
        return self.state:fail("ADOPT_EXISTING_ONLY_REFERENCE_MISMATCH")
    end
    if weapon.change_requests == 0 and weapon.equip_requests == 0 then
        local path = weapon.generation_requests > 0
            and "GENERATED_AND_EQUIPPED" or "EQUIPPED_EXISTING"
        return self:request_equip(generator_ref, path)
    end
    return self:wait_or_fail("EQUIPPED_REFERENCE_NOT_OBSERVED")
end

function WeaponPreparation:enter_quiet_window()
    local weapon = self.root.weapon
    if weapon.state == S.READY or weapon.state == S.FAILED then
        return Result.ok(false, "terminal_weapon_state", "weapon_quiet_window")
    end
    if weapon.state ~= S.WAITING_FOR_QUIET_WINDOW then
        weapon.quiet_resume_state = weapon.state
        return self.state:transition(
            S.WAITING_FOR_QUIET_WINDOW,
            "validated_target_active"
        )
    end
    return Result.ok(false, "quiet_window_unchanged", "weapon_quiet_window")
end

function WeaponPreparation:leave_quiet_window()
    local weapon = self.root.weapon
    if weapon.state ~= S.WAITING_FOR_QUIET_WINDOW then
        return Result.ok(false, "not_waiting_for_quiet", "weapon_quiet_window")
    end
    local resume = weapon.quiet_resume_state
    weapon.quiet_resume_state = nil
    if resume == S.WAITING_FOR_WEAPON_ACTOR
        and weapon.generation_requests > 0
    then
        return self.state:transition(
            S.WAITING_FOR_WEAPON_ACTOR,
            "target_cleared_after_generation"
        )
    end
    if resume == S.VERIFYING_READY then
        return self.state:transition(
            S.VERIFYING_READY,
            "target_cleared_during_verification"
        )
    end
    return self.state:transition(
        S.INSPECTING_EXISTING,
        "quiet_window_available"
    )
end

function WeaponPreparation:observe(context, request)
    if self.active ~= true or self.root.active ~= true then
        return self:cancel("runtime_inactive")
    end
    if self.root.zoe.state == "WAITING_FOR_WORLD" then
        return self:cancel("world_unavailable")
    end
    if self.root.zoe.state == "WAITING_FOR_CONTROLLER" then
        return self:cancel("controller_unavailable")
    end
    if self.root.zoe.state ~= "PARTY_ZOE_DEPLOYED"
        or self.root.zoe.deployment_baseline_committed ~= true
        or self.root.zoe.deployment_active ~= true
    then
        return self:cancel("zoe_not_deployed")
    end
    local actor = type(context) == "table" and context.zoe_actor or nil
    if actor == nil then
        return self:cancel("zoe_actor_unavailable")
    end
    local actor_valid = self.ue:is_valid(actor)
    if not actor_valid.ok then
        return self:cancel("zoe_actor_invalid")
    end

    local actor_address = tostring(self.root.zoe.actor_address or "none")
    local weapon = self.root.weapon
    local requested = request_or_default(request)
    if requested == nil then
        return Result.err(
            "weapon_request_invalid",
            "requested weapon descriptor is invalid",
            "weapon_preparation"
        )
    end
    if weapon.weapon_action_id ~= nil
        and (weapon.actor_generation ~= self.root.actor_generation
            or weapon.actor_address ~= actor_address)
    then
        self:cancel("actor_generation_changed")
        weapon = self.root.weapon
    end
    if weapon.weapon_action_id ~= nil
        and weapon.requested_weapon_type ~= requested.weapon_type
    then
        self:cancel("requested_weapon_changed")
        weapon = self.root.weapon
    end
    if weapon.weapon_action_id == nil then
        local begun = self.state:begin(
            self.root.actor_generation,
            actor_address,
            requested
        )
        if not begun.ok then
            return begun
        end
    end
    if self.root.weapon.state == S.FAILED then
        return Result.ok(false, "weapon_action_failed", "weapon_preparation")
    end

    if request == nil
        and self.root.combat ~= nil
        and self.root.combat.selected_target_address ~= nil
    then
        return self:enter_quiet_window()
    end
    if request == nil then
        local left_quiet = self:leave_quiet_window()
        if not left_quiet.ok then
            return left_quiet
        end
    elseif self.root.weapon.state == S.WAITING_FOR_QUIET_WINDOW then
        local resumed = self:leave_quiet_window()
        if not resumed.ok then
            return resumed
        end
    end

    local components = self:discover_components(actor)
    if not components.ok then
        if self.root.weapon.state == S.READY then
            return self.state:fail("READY_COMPONENTS_UNAVAILABLE")
        end
        if self.root.weapon.state ~= S.WAITING_FOR_COMPONENTS then
            local waiting = self.state:transition(
                S.WAITING_FOR_COMPONENTS,
                components.code
            )
            if not waiting.ok then
                return waiting
            end
        end
        return Result.ok(false, "weapon_components_pending", "weapon_preparation")
    end
    if self.root.weapon.state == S.WAITING_FOR_COMPONENTS then
        local inspecting = self.state:transition(
            S.INSPECTING_EXISTING,
            "components_ready"
        )
        if not inspecting.ok then
            return inspecting
        end
    end
    return self:inspect()
end

WeaponPreparation.MAX_WAIT_SAMPLES = MAX_WAIT_SAMPLES

return WeaponPreparation
