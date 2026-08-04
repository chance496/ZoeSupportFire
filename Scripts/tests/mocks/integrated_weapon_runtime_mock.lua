local TacticalMock =
    require("tests.mocks.tactical_weapon_director_runtime_mock")

local IntegratedWeaponRuntimeMock = {}

local DAMAGE_PATH =
    "/Script/Pal.PalUtility:ProcessDamageAndPlayEffectsByDamageInfo"
local SHOT_PATH = "/Script/Pal.PalShooterComponent:OnShootBullet"
local BULLET_CREATOR_CLASS = "/Script/Pal.PalBulletCreator"
local GRENADE_ASSET =
    "/Game/Pal/Blueprint/Weapon/Bullet/BP_ThrowObject_FragGrenade_NPC"
local GRENADE_CLASS = GRENADE_ASSET
    .. ".BP_ThrowObject_FragGrenade_NPC_C"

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
    local grenade_class = object({ address = 9902 })
    local bullet_creator_class = object({ address = 9903 })
    local bullet_creator = object({ address = 9904 })
    function bullet_creator_class:GetCDO()
        return bullet_creator
    end
    state.grenade_asset_loaded = settings.grenade_asset_preloaded == true
    state.next_bullet_address = 10000
    state.spawned_bullets = {}
    state.roll_active = false
    state.roll_cancel_requests = 0
    state.roll_play_requests = 0
    state.damage_invocations = 0
    state.damage_set_calls = 0
    function api.StaticFindObject(path)
        if path == DAMAGE_PATH then
            return damage_boundary
        end
        if path == BULLET_CREATOR_CLASS then
            return bullet_creator_class
        end
        if path == GRENADE_CLASS and state.grenade_asset_loaded == true then
            return grenade_class
        end
        return old_static_find(path)
    end
    function api.LoadAsset(path)
        if path == GRENADE_ASSET then
            state.grenade_asset_loaded = true
        end
        return true
    end

    local action_component = object({ address = 9910 })
    function action_component:HasAction(action_type)
        return action_type == 14
    end
    function action_component:IsActiveActionType(action_type)
        return action_type == 14 and state.roll_active == true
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
    function zoe:GetActionComponent()
        return action_component
    end
    function zoe:K2_GetActorLocation()
        return { X = 100.0, Y = 200.0, Z = 300.0 }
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
        assert(bullet_class_value == grenade_class, "unexpected grenade class")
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
    state.pull_requests = 0
    state.release_requests = 0
    state.trigger_held = false
    local shooter = state.objects.shooter
    function shooter:CanShoot()
        return state.can_shoot
    end
    function shooter:PullTrigger()
        state.pull_requests = state.pull_requests + 1
        if settings.pull_throws == true then
            error("mock PullTrigger failure")
        end
        state.trigger_held = true
        if state.auto_shot == true then
            local maximum = settings.auto_shots_per_pull or 1
            for _ = 1, maximum do
                if state.trigger_held ~= true then
                    break
                end
                state:invoke_hook(SHOT_PATH, "after", self)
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
    end
    function shooter:ChangeIsShooting()
        state.release_requests = state.release_requests + 1
        state.trigger_held = false
        state.director_shooting = false
    end

    function state:invoke_shot(shooter_value)
        return self:invoke_hook(
            SHOT_PATH,
            "after",
            shooter_value or self.objects.shooter
        )
    end

    function state:invoke_damage(options)
        local damage = type(options) == "table" and options or {}
        self.damage_invocations = self.damage_invocations + 1
        local attacker = damage.attacker or self.objects.target
        local defender = damage.defender or self.objects.actor
        local info = damage.info or {
            Attacker = attacker,
            BasePower = damage.base_power or 120,
            NativeDamageValue = damage.native_damage or 240,
            NoDamage = false,
            RedirectDamageValue = damage.redirect_damage or 30,
            WeaponType = damage.weapon_type or 6,
            bAttackableToFriend = true,
        }
        local hook = self.hooks[DAMAGE_PATH]
        assert(hook ~= nil and hook.before ~= nil, "damage hook unavailable")
        local info_parameter = parameter(info)
        local original_set = info_parameter.set
        function info_parameter:set(next_value)
            state.damage_set_calls = state.damage_set_calls + 1
            return original_set(self, next_value)
        end
        hook.before(
            parameter(self.objects.pal_utility),
            parameter(attacker),
            parameter(defender),
            info_parameter
        )
        return info_parameter.current, defender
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
IntegratedWeaponRuntimeMock.GRENADE_CLASS = GRENADE_CLASS

return IntegratedWeaponRuntimeMock
