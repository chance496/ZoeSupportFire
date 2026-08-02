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

    function state.objects.pal_utility:LineTraceToTarget_ForAIAttack()
        return state.grenade_trajectory_clear
    end

    function state:set_grenade_trajectory(value)
        self.grenade_trajectory_clear = value == true
    end

    function state:complete_grenade_generation(address)
        local generated = self:set_generator_weapon(1, address or 9361)
        self:set_shooter_weapon(generated)
        return generated
    end

    return api, state
end

return GrenadeRuntimeMock
