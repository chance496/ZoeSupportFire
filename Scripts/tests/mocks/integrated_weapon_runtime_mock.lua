local TacticalMock =
    require("tests.mocks.tactical_weapon_director_runtime_mock")

local IntegratedWeaponRuntimeMock = {}

local DAMAGE_PATH =
    "/Script/Pal.PalCharacterParameterComponent:AddHP"
local SHOT_PATH = "/Script/Pal.PalShooterComponent:OnShootBullet"
local BULLET_CREATOR_CLASS = "/Script/Pal.PalBulletCreator"
local GRENADE_WEAPON_ASSET =
    "/Game/Mods/ZoeSupportFire/Weapons/ZoePinkFragGrenade/Blueprints/"
    .. "BP_ZoePinkFragGrenadeWeapon_NPC"
local GRENADE_WEAPON_CLASS = GRENADE_WEAPON_ASSET
    .. ".BP_ZoePinkFragGrenadeWeapon_NPC_C"

local function object(fields)
    local value = fields or {}
    value.valid = true
    function value:IsValid()
        return self.valid == true
    end
    function value:GetAddress()
        return self.address
    end
    return value
end

local function parameter(value)
    local wrapper = object({ current = value })
    function wrapper:get()
        return self.current
    end
    function wrapper:set(next_value)
        self.current = next_value
        return true
    end
    return wrapper
end

function IntegratedWeaponRuntimeMock.new(overrides)
    local settings = overrides or {}
    local api, state = TacticalMock.new(settings)
    local original_register_hook = api.RegisterHook
    function api.RegisterHook(path, before, after)
        assert(
            type(before) == "function",
            "current UE4SS requires a pre-callback Lua function"
        )
        return original_register_hook(path, before, after)
    end
    local old_static_find = api.StaticFindObject
    local damage_boundary = object({ address = 9901 })
    local grenade_projectile_class = object({ address = 9902 })
    local grenade_weapon_class = object({ address = 9905 })
    local grenade_weapon_cdo = object({ address = 9906 })
    local bullet_creator_class = object({ address = 9903 })
    local bullet_creator = object({ address = 9904 })
    function grenade_weapon_class:GetCDO()
        return grenade_weapon_cdo
    end
    function grenade_weapon_cdo:GetThrowObjectClass()
        return grenade_projectile_class
    end
    function bullet_creator_class:GetCDO()
        return bullet_creator
    end
    state.grenade_asset_loaded = settings.grenade_asset_preloaded == true
    state.next_bullet_address = 10000
    state.spawned_bullets = {}
    state.roll_active = false
    state.roll_active_sequence = settings.roll_active_sequence or {}
    state.roll_active_sequence_index = 0
    state.roll_cancel_requests = 0
    state.roll_play_requests = 0
    state.damage_invocations = 0
    state.damage_set_calls = 0
    state.hp_delta_set_calls = 0
    function api.StaticFindObject(path)
        if path == DAMAGE_PATH then
            return damage_boundary
        end
        if path == BULLET_CREATOR_CLASS then
            return bullet_creator_class
        end
        if path == GRENADE_WEAPON_CLASS
            and state.grenade_asset_loaded == true
        then
            return grenade_weapon_class
        end
        return old_static_find(path)
    end
    function api.LoadAsset(path)
        if path == GRENADE_WEAPON_ASSET then
            state.grenade_asset_loaded = true
        end
        return true
    end

    local action_component = object({ address = 9910 })
    function action_component:HasAction(action_type)
        return action_type == 14
    end
    function action_component:IsActiveActionType(action_type)
        if action_type ~= 14 or state.roll_active ~= true then
            return false
        end
        if #state.roll_active_sequence > 0 then
            state.roll_active_sequence_index =
                state.roll_active_sequence_index + 1
            local sequence_index = math.min(
                state.roll_active_sequence_index,
                #state.roll_active_sequence
            )
            return state.roll_active_sequence[sequence_index] == true
        end
        return true
    end
    function action_component:PlayActionByType(_, action_type)
        assert(action_type == 14, "unexpected rolling action type")
        state.roll_play_requests = state.roll_play_requests + 1
        state.roll_active = true
        return object({ address = 9911 })
    end
    function action_component:CancelActionByType(action_type)
        assert(action_type == 14, "unexpected rolling cancel type")
        state.roll_cancel_requests = state.roll_cancel_requests + 1
        state.roll_active = false
        return true
    end
    local zoe = state.objects.actor
    local parameter_component = object({
        address = 9912,
        hp_value = settings.zoe_hp_value or 4900000,
        owner = settings.parameter_component_owner or zoe,
    })
    function parameter_component:GetOwner()
        return self.owner
    end
    function parameter_component:GetHP()
        return { Value = self.hp_value }
    end
    state.objects.parameter_component = parameter_component
    local foreign_parameter_component = object({
        address = 9913,
        hp_value = 4900000,
        owner = state.objects.target,
    })
    function foreign_parameter_component:GetOwner()
        return self.owner
    end
    function foreign_parameter_component:GetHP()
        return { Value = self.hp_value }
    end
    state.objects.foreign_parameter_component = foreign_parameter_component
    state.aim_requests = 0
    state.last_actor_rotation = nil
    state.last_control_rotation = nil
    state.last_target_direction = nil
    function zoe:GetActionComponent()
        return action_component
    end
    function zoe:GetCharacterParameterComponent()
        return parameter_component
    end
    function zoe:K2_GetActorLocation()
        return { X = 100.0, Y = 200.0, Z = 300.0 }
    end
    function zoe:K2_SetActorRotation(rotation)
        state.last_actor_rotation = rotation
        return true
    end
    function state.zoe_controller:SetControlRotation(rotation)
        state.last_control_rotation = rotation
    end
    function zoe:GetTransform()
        return {
            Rotation = { X = 0.0, Y = 0.0, Z = 0.0, W = 1.0 },
            Scale3D = { X = 1.0, Y = 1.0, Z = 1.0 },
            Translation = self:K2_GetActorLocation(),
        }
    end
    function state.objects.target:K2_GetActorLocation()
        return { X = 2100.0, Y = 1200.0, Z = 500.0 }
    end

    function bullet_creator:SpawnBullet(
        _,
        bullet_class_value,
        transform,
        collision,
        owner,
        instigator
    )
        assert(
            bullet_class_value == grenade_projectile_class,
            "unexpected grenade projectile class"
        )
        state.next_bullet_address = state.next_bullet_address + 1
        local movement = object({
            address = state.next_bullet_address + 1000,
            Velocity = { X = 0.0, Y = 0.0, Z = 0.0 },
        })
        function movement:SetVelocityInLocalSpace(velocity)
            self.Velocity = {
                X = velocity.X,
                Y = velocity.Y,
                Z = velocity.Z,
            }
        end
        function movement:Activate()
            self.activated = true
        end
        local bullet = object({
            address = state.next_bullet_address,
            ProjectileMovement = movement,
            collision = collision,
            instigator = instigator,
            owner = owner,
            spawn_transform = transform,
        })
        function bullet:RegisterIgnoreActor(actor)
            self.ignored_actor = actor
        end
        function bullet:SetWeaponDamage(value)
            self.weapon_damage = value
        end
        function bullet:K2_SetActorRotation(rotation)
            self.rotation = rotation
            return true
        end
        function bullet:K2_DestroyActor()
            self.destroyed = true
            self.valid = false
        end
        state.spawned_bullets[#state.spawned_bullets + 1] = bullet
        return bullet
    end
    state.auto_shot = settings.auto_shot ~= false
    state.can_shoot = settings.can_shoot ~= false
    state.can_shoot_by_weapon_serial =
        settings.can_shoot_by_weapon_serial or {}
    state.can_shoot_sequence = settings.can_shoot_sequence or {}
    state.can_shoot_sequence_index = 0
    state.can_shoot_requests = 0
    state.can_shoot_values = {}
    state.can_shoot_infinite_values = {}
    state.fire_animation_samples_remaining = 0
    state.reload_active = false
    state.reload_sequence = nil
    state.reload_sequence_index = 0
    state.reload_sequences = settings.reload_sequences or {}
    state.reload_samples_remaining = 0
    state.weapon_reload_stop_requests = 0
    state.pull_requests = 0
    state.pull_while_reload_active = 0
    state.pull_infinite_values = {}
    state.release_requests = 0
    state.trigger_held = false
    state.native_attack_requests = 0
    function state.zoe_controller:AttackForEnemy(target)
        state.native_attack_requests = state.native_attack_requests + 1
        state.last_native_attack_target = target
        if state.auto_shot == true then
            state:invoke_hook(SHOT_PATH, "after", state.objects.shooter)
        end
    end
    local shooter = state.objects.shooter
    shooter.bIsDisableShootingTemporarily =
        settings.shooter_temporarily_disabled == true
    function shooter:CanShoot()
        state.can_shoot_requests = state.can_shoot_requests + 1
        local weapon = state.shooter_weapon
        state.can_shoot_infinite_values[
            #state.can_shoot_infinite_values + 1
        ] = weapon ~= nil and weapon.IsInfinityMagazine == true
        local serial_value = state.can_shoot_by_weapon_serial[
            state.generated_weapon_serial
        ]
        if serial_value ~= nil then
            local value = serial_value == true
            state.can_shoot_values[#state.can_shoot_values + 1] = value
            return value
        end
        if #state.can_shoot_sequence > 0 then
            state.can_shoot_sequence_index =
                state.can_shoot_sequence_index + 1
            local sequence_index = math.min(
                state.can_shoot_sequence_index,
                #state.can_shoot_sequence
            )
            local value = state.can_shoot_sequence[sequence_index] == true
            state.can_shoot_values[#state.can_shoot_values + 1] = value
            return value
        end
        if state.can_shoot ~= true then
            state.can_shoot_values[#state.can_shoot_values + 1] = false
            return false
        end
        if self.bIsShooting == true then
            state.can_shoot_values[#state.can_shoot_values + 1] = false
            return false
        end
        if state.reload_active == true
            or weapon == nil
            or (weapon.IsInfinityMagazine ~= true
                and type(weapon.remaining_bullets) == "number"
                and weapon.remaining_bullets <= 0)
        then
            state.can_shoot_values[#state.can_shoot_values + 1] = false
            return false
        end
        state.can_shoot_values[#state.can_shoot_values + 1] = true
        return true
    end
    function shooter:SetOverrideRotationFlags(override, update)
        state.override_rotation = override
        state.update_rotation = update
    end
    function shooter:SetTargetDirection(direction)
        state.last_target_direction = direction
    end
    function shooter:SetRequestAiming(index, aiming)
        state.request_aim_index = index
        state.request_aiming = aiming
    end
    function shooter:SetAiming(index, aiming)
        state.aim_index = index
        state.aiming = aiming
    end
    function shooter:IsAiming()
        if settings.aim_evidence_throws == true then
            error("mock IsAiming failure")
        end
        return settings.aim_never_ready ~= true and state.aiming == true
    end
    function shooter:GetTargetDirection()
        if settings.aim_evidence_throws == true then
            error("mock GetTargetDirection failure")
        end
        local direction = state.last_target_direction
        if direction == nil then
            return nil
        end
        if settings.aim_direction_mismatch == true then
            return { X = -direction.X, Y = -direction.Y, Z = -direction.Z }
        end
        return {
            X = direction.X,
            Y = direction.Y,
            Z = direction.Z,
        }
    end
    function shooter:StartAim()
        state.aim_requests = state.aim_requests + 1
    end
    function shooter:IsPlayShootingAnimation()
        if settings.fire_animation_throws == true then
            error("mock IsPlayShootingAnimation failure")
        end
        if settings.fire_animation_never_starts == true then
            return false
        end
        if state.fire_animation_samples_remaining > 0 then
            state.fire_animation_samples_remaining =
                state.fire_animation_samples_remaining - 1
            return true
        end
        return false
    end
    function shooter:IsShooting()
        return self.bIsShooting == true
    end
    function shooter:IsReloading()
        if settings.shooter_reloading == true then
            return true
        end
        if type(state.reload_sequence) == "table" then
            state.reload_sequence_index = state.reload_sequence_index + 1
            local step = state.reload_sequence[state.reload_sequence_index]
            if step == "ACTIVE" then
                state.reload_active = true
                return true
            end
            if step == "FALSE_FLICKER" then
                return false
            end
            if step == "COMPLETE" then
                local was_active = state.reload_active == true
                state.reload_active = false
                if was_active then
                    local weapon = state.shooter_weapon
                    if weapon ~= nil
                        and type(weapon.remaining_bullets) == "number"
                    then
                        weapon.remaining_bullets = settings.reload_bullets or 1
                    end
                    state.weapon_reload_completions =
                        state.weapon_reload_completions + 1
                end
                return false
            end
        end
        if state.reload_active ~= true then
            return false
        end
        if settings.reload_never_completes == true then
            return true
        end
        if state.reload_samples_remaining > 0 then
            state.reload_samples_remaining =
                state.reload_samples_remaining - 1
            return true
        end
        state.reload_active = false
        local weapon = state.shooter_weapon
        if weapon ~= nil and type(weapon.remaining_bullets) == "number" then
            weapon.remaining_bullets = settings.reload_bullets or 1
        end
        state.weapon_reload_completions =
            state.weapon_reload_completions + 1
        return false
    end
    function shooter:CanReload()
        if settings.shooter_can_reload == false or state.reload_active == true then
            return false
        end
        local weapon = state.shooter_weapon
        return weapon ~= nil
            and type(weapon.remaining_bullets) == "number"
            and weapon.remaining_bullets < 1
    end
    function shooter:ReloadWeapon()
        state.weapon_reload_requests = state.weapon_reload_requests + 1
        if settings.shooter_reload_throws == true then
            error("mock ReloadWeapon failure")
        end
        local noops = settings.reload_noop_request_numbers or {}
        if noops[state.weapon_reload_requests] == true then
            return
        end
        if settings.reload_never_starts == true then
            return
        end
        state.reload_active = true
        state.reload_sequence =
            state.reload_sequences[state.weapon_reload_requests]
        state.reload_sequence_index = 0
        state.reload_samples_remaining = settings.reload_samples or 2
    end
    function shooter:StopReload()
        state.weapon_reload_stop_requests =
            state.weapon_reload_stop_requests + 1
        state.reload_active = false
        state.reload_sequence = nil
        state.reload_sequence_index = 0
        state.reload_samples_remaining = 0
    end
    function shooter:PullTrigger()
        state.pull_requests = state.pull_requests + 1
        if state.reload_active == true then
            state.pull_while_reload_active =
                state.pull_while_reload_active + 1
        end
        state.pull_infinite_values[#state.pull_infinite_values + 1] =
            state.shooter_weapon ~= nil
            and state.shooter_weapon.IsInfinityMagazine == true
        if settings.pull_throws == true then
            error("mock PullTrigger failure")
        end
        state.trigger_held = true
        self.bIsRequestPullTrigger = true
        self.bIsHoldTrigger = true
        self.bIsShootingHold = true
        self.bIsShooting = true
        if state.auto_shot == true then
            local maximum = settings.auto_shots_per_pull
            if maximum == nil then
                local weapon = state.shooter_weapon
                maximum = weapon ~= nil
                        and type(weapon.remaining_bullets) == "number"
                        and weapon.remaining_bullets
                    or 1
            end
            for _ = 1, maximum do
                if state.trigger_held ~= true then
                    break
                end
                state:invoke_shot(self)
            end
        end
    end
    function shooter:ReleaseTrigger()
        if settings.release_throws == true then
            error("mock ReleaseTrigger failure")
        end
        state.release_requests = state.release_requests + 1
        state.trigger_held = false
        state.director_shooting = false
        if settings.release_flags_stay_true ~= true then
            self.bIsRequestPullTrigger = false
            self.bIsHoldTrigger = false
            self.bIsShootingHold = false
            self.bIsShooting = false
        end
    end
    function shooter:ChangeIsShooting(is_shooting)
        state.release_requests = state.release_requests + 1
        state.trigger_held = false
        state.director_shooting = false
        if settings.release_flags_stay_true ~= true then
            self.bIsRequestPullTrigger = false
            self.bIsHoldTrigger = false
            self.bIsShootingHold = false
            self.bIsShooting = is_shooting == true
        end
    end

    function state:invoke_shot(shooter_value)
        local current_weapon = self.shooter_weapon
        if current_weapon ~= nil
            and current_weapon.IsInfinityMagazine ~= true
            and type(current_weapon.remaining_bullets) == "number"
        then
            current_weapon.remaining_bullets = math.max(
                0,
                current_weapon.remaining_bullets - 1
            )
        end
        self.fire_animation_samples_remaining =
            settings.fire_animation_samples or 2
        return self:invoke_hook(
            SHOT_PATH,
            "after",
            shooter_value or self.objects.shooter
        )
    end

    function state:invoke_damage(options)
        local damage = type(options) == "table" and options or {}
        self.damage_invocations = self.damage_invocations + 1
        local defender = damage.defender or self.objects.actor
        local scale = damage.scale or settings.probe_damage_scale or 1000
        local plus_hp = damage.plus_hp
            or -(damage.native_damage or 240) * scale
        local delta = damage.fixed_point or { Value = plus_hp }
        local original_delta = { Value = delta.Value }
        local delta_parameter = parameter(delta)
        local original_set = delta_parameter.set
        function delta_parameter:set(next_value)
            state.damage_set_calls = state.damage_set_calls + 1
            state.hp_delta_set_calls = state.hp_delta_set_calls + 1
            if settings.damage_set_ignored == true then
                self.current = original_delta
                return true
            end
            return original_set(self, next_value)
        end
        local hook = self.hooks[DAMAGE_PATH]
        assert(hook ~= nil and hook.before ~= nil, "damage hook unavailable")
        local component = defender == self.objects.actor
            and self.objects.parameter_component
            or self.objects.foreign_parameter_component
        if damage.component ~= nil then
            component = damage.component
        end
        hook.before(parameter(component), delta_parameter)
        local effective_delta = delta_parameter.current
        if component == self.objects.parameter_component
            and component.owner == self.objects.actor
            and type(effective_delta.Value) == "number"
        then
            component.hp_value = component.hp_value
                + effective_delta.Value
        end
        if hook.after ~= nil then
            hook.after(parameter(component), delta_parameter)
        end
        return delta_parameter.current, defender
    end

    function state:invoke_functional_damage(service, options)
        assert(type(service) == "table", "dodge service is required")
        local damage = type(options) == "table" and options or {}
        return self:invoke_damage(damage)
    end

    function state:finish_roll()
        self.roll_active = false
    end

    function state:find_delayed_by_delay(delay_ms)
        for handle, action in pairs(self.delayed) do
            if action.delay_ms == delay_ms then
                return handle, action
            end
        end
        return nil, nil
    end

    return api, state
end

IntegratedWeaponRuntimeMock.SHOT_PATH = SHOT_PATH
IntegratedWeaponRuntimeMock.DAMAGE_PATH = DAMAGE_PATH
IntegratedWeaponRuntimeMock.GRENADE_WEAPON_CLASS = GRENADE_WEAPON_CLASS

return IntegratedWeaponRuntimeMock
