local BaseMock = require("tests.mock_ue4ss")

local WeaponDirectorRuntimeMock = {}

local function merge(target, source)
    for key, value in pairs(source or {}) do
        target[key] = value
    end
    return target
end

function WeaponDirectorRuntimeMock.options(overrides)
    local settings = overrides or {}
    local combat = merge({
        candidate_sources = { trainer = true },
        route = "target_member",
        target_active = true,
        target_dead = false,
        target_enemy = true,
        target_friend = false,
        target_present = true,
    }, settings.combat)
    local weapon = merge({
        change_updates_reference = true,
        equip_updates_reference = true,
        generated_weapon_address = 9302,
        generated_weapon_type = 4,
        generation_auto_equips = true,
        generate_immediately = true,
        generator_weapon = true,
        generator_weapon_address = 9301,
        generator_weapon_type = 3,
        shooter_weapon = "generator",
    }, settings.weapon)
    return {
        active_flag = settings.active_flag,
        actor_available = settings.actor_available,
        combat = combat,
        deployed = settings.deployed,
        party_zoe = settings.party_zoe,
        weapon = weapon,
        world_ready = settings.world_ready,
    }
end

function WeaponDirectorRuntimeMock.new(overrides)
    local settings = WeaponDirectorRuntimeMock.options(overrides)
    local api, state = BaseMock.new(settings)
    state.distance_cm = ((overrides or {}).distance_m or 20) * 100
    state.director_reloading = false
    state.director_shooting = false

    function state.objects.actor:GetDistanceTo()
        return state.distance_cm
    end
    function state.objects.shooter:IsShooting()
        return state.director_shooting
    end
    function state.objects.shooter:IsReloading()
        return state.director_reloading
    end

    function state:set_distance_m(value)
        self.distance_cm = value * 100
    end

    function state:set_weapon_busy(shooting, reloading)
        self.director_shooting = shooting == true
        self.director_reloading = reloading == true
    end

    function state:complete_shotgun_generation(address)
        local generated = self:set_generator_weapon(4, address or 9302)
        self:set_shooter_weapon(generated)
        return generated
    end

    return api, state
end

return WeaponDirectorRuntimeMock
