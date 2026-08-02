local BaseMock = require("tests.mocks.weapon_director_runtime_mock")

local GrenadeRuntimeMock = {}

local function copy(source)
    local value = {}
    for key, item in pairs(source or {}) do
        if type(item) == "table" then
            value[key] = copy(item)
        else
            value[key] = item
        end
    end
    return value
end

function GrenadeRuntimeMock.new(overrides)
    local settings = copy(overrides)
    local grenade = settings.grenade or {}
    settings.weapon = settings.weapon or {}
    if settings.weapon.generated_weapon_type == nil then
        settings.weapon.generated_weapon_type = 1
    end
    if settings.weapon.generated_weapon_address == nil then
        settings.weapon.generated_weapon_address = 9361
    end
    local api, state = BaseMock.new(settings)
    state.grenade_trajectory_clear = grenade.trajectory_clear ~= false
    state.grenade_actor = nil

    function state.objects.trainer:GetDistanceTo()
        return (grenade.trainer_distance_m or 20) * 100
    end
    function state.objects.pal_utility:LineTraceToTarget_ForAIAttack()
        return state.grenade_trajectory_clear
    end

    local function relation(candidate)
        if candidate == state.objects.target then
            if state.target_friend == true then
                return true, false
            end
            if state.target_enemy == true then
                return false, true
            end
            return false, false
        end
        if candidate.grenade_relation == "friendly" then
            return true, false
        end
        if candidate.grenade_relation == "neutral" then
            return false, false
        end
        if candidate.grenade_relation == "hostile" then
            return false, true
        end
        return nil, nil
    end
    function state.objects.pal_utility:IsFriend(_, candidate)
        if candidate == state.objects.target
            and settings.combat ~= nil
            and settings.combat.friend_mode == "throws"
        then
            error("mock friend dispatch failure")
        end
        local friendly = relation(candidate)
        return friendly
    end
    function state.objects.pal_utility:IsEnemy(_, candidate)
        if candidate == state.objects.target
            and settings.combat ~= nil
            and settings.combat.enemy_mode == "throws"
        then
            error("mock enemy dispatch failure")
        end
        local _, hostile = relation(candidate)
        return hostile
    end

    function state:set_grenade_trajectory(value)
        self.grenade_trajectory_clear = value == true
    end

    function state:set_grenade_protected_actor(actor_relation, distance_m)
        if actor_relation == nil then
            self.grenade_actor = nil
            return
        end
        local actor = {
            address = 9701,
            grenade_relation = actor_relation,
            valid = true,
        }
        function actor:IsValid()
            return self.valid == true
        end
        function actor:GetAddress()
            return self.address
        end
        function actor:GetActiveActorFlag()
            return true
        end
        function actor:GetDistanceTo()
            return (distance_m or 5) * 100
        end
        self.grenade_actor = actor
    end

    if grenade.actor_relation ~= nil then
        state:set_grenade_protected_actor(
            grenade.actor_relation,
            grenade.actor_distance_m
        )
    end
    function api.FindAllOf(class_name)
        if grenade.inventory_missing == true then
            error("mock FindAllOf failure")
        end
        if class_name ~= "PalCharacter" then
            return {}
        end
        local actors = {
            state.objects.target,
            state.objects.actor,
            state.objects.trainer,
        }
        if state.grenade_actor ~= nil then
            actors[#actors + 1] = state.grenade_actor
        end
        return actors
    end

    function state:complete_grenade_generation(address)
        local generated = self:set_generator_weapon(1, address or 9361)
        self:set_shooter_weapon(generated)
        return generated
    end

    return api, state
end

return GrenadeRuntimeMock
