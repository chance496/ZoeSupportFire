local BaseMock = require("tests.mocks.weapon_director_runtime_mock")

local RocketLauncherRuntimeMock = {}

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

function RocketLauncherRuntimeMock.new(overrides)
    local settings = copy(overrides)
    local rocket = settings.rocket or {}
    settings.weapon = settings.weapon or {}
    if settings.weapon.generated_weapon_type == nil then
        settings.weapon.generated_weapon_type = 6
    end
    if settings.weapon.generated_weapon_address == nil then
        settings.weapon.generated_weapon_address = 9461
    end
    local api, state = BaseMock.new(settings)
    state.rocket_projectile_path_clear =
        rocket.projectile_path_clear ~= false

    function state.objects.pal_utility:LineTraceToTarget_ForAIAttack()
        return state.rocket_projectile_path_clear
    end

    function state:set_rocket_projectile_path(value)
        self.rocket_projectile_path_clear = value == true
    end

    function state:complete_rocket_generation(address)
        local generated = self:set_generator_weapon(6, address or 9461)
        self:set_shooter_weapon(generated)
        return generated
    end

    return api, state
end

return RocketLauncherRuntimeMock
