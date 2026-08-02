local GrenadeMock = require("tests.mocks.grenade_weapon_director_runtime_mock")
local RocketMock = require("tests.mocks.rocket_launcher_weapon_director_runtime_mock")
local SniperMock = require("tests.mocks.sniper_weapon_director_runtime_mock")
local WeaponDirectorMock = require("tests.mocks.weapon_director_runtime_mock")

local IntegratedWeaponRuntimeMock = {}

local DAMAGE_PATH =
    "/Script/Pal.PalUtility:ProcessDamageAndPlayEffectsByDamageInfo"
local SHOT_PATH = "/Script/Pal.PalShooterComponent:OnShootBullet"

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

local function base_for(mode)
    if mode == "grenade" then
        return GrenadeMock
    end
    if mode == "rocket" then
        return RocketMock
    end
    if mode == "sniper" then
        return SniperMock
    end
    return WeaponDirectorMock
end

function IntegratedWeaponRuntimeMock.new(overrides)
    local settings = overrides or {}
    local mode = settings.mode or "shotgun"
    local api, state = base_for(mode).new(settings)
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
    function api.StaticFindObject(path)
        if path == DAMAGE_PATH then
            return damage_boundary
        end
        return old_static_find(path)
    end

    state.auto_shot = settings.auto_shot ~= false
    state.can_shoot = settings.can_shoot ~= false
    state.pull_requests = 0
    state.release_requests = 0
    state.damage_invocations = 0
    state.damage_set_calls = 0
    local shooter = state.objects.shooter
    function shooter:CanShoot()
        return state.can_shoot
    end
    function shooter:PullTrigger()
        state.pull_requests = state.pull_requests + 1
        if settings.pull_throws == true then
            error("mock PullTrigger failure")
        end
        if state.auto_shot == true then
            state:invoke_hook(SHOT_PATH, "after", self)
        end
    end
    function shooter:ReleaseTrigger()
        if settings.release_throws == true then
            error("mock ReleaseTrigger failure")
        end
        state.release_requests = state.release_requests + 1
    end
    function shooter:ChangeIsShooting()
        state.release_requests = state.release_requests + 1
    end

    local original_friend = state.objects.pal_utility.IsFriend
    local original_enemy = state.objects.pal_utility.IsEnemy
    function state.objects.pal_utility:IsFriend(attacker, defender)
        if type(defender) == "table" and defender.relation ~= nil then
            return defender.relation == "ALLY"
        end
        return original_friend(self, attacker, defender)
    end
    function state.objects.pal_utility:IsEnemy(attacker, defender)
        if type(defender) == "table" and defender.relation ~= nil then
            return defender.relation == "HOSTILE"
        end
        return original_enemy(self, attacker, defender)
    end

    function state:invoke_shot(shooter_value)
        return self:invoke_hook(
            SHOT_PATH,
            "after",
            shooter_value or self.objects.shooter
        )
    end

    function state:make_defender(relation, address)
        return object({
            address = address or (9700 + self.damage_invocations),
            relation = relation,
        })
    end

    function state:invoke_damage(relation, options)
        local damage = options or {}
        self.damage_invocations = self.damage_invocations + 1
        local attacker = damage.attacker or self.objects.actor
        local defender = damage.defender
            or self:make_defender(relation, 9700 + self.damage_invocations)
        local info = damage.info or {
            Attacker = attacker,
            BasePower = damage.base_power or 120,
            NativeDamageValue = damage.native_damage or 240,
            NoDamage = false,
            RedirectDamageValue = damage.redirect_damage or 30,
            WeaponType = damage.weapon_type
                or (mode == "grenade" and 1 or 6),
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

    return api, state
end

IntegratedWeaponRuntimeMock.DAMAGE_PATH = DAMAGE_PATH
IntegratedWeaponRuntimeMock.SHOT_PATH = SHOT_PATH

return IntegratedWeaponRuntimeMock
