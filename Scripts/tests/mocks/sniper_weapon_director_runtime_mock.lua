local BaseMock = require("tests.mocks.weapon_director_runtime_mock")

local SniperRuntimeMock = {}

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

function SniperRuntimeMock.new(overrides)
    local settings = copy(overrides)
    settings.weapon = settings.weapon or {}
    if settings.weapon.generated_weapon_type == nil then
        settings.weapon.generated_weapon_type = 5
    end
    if settings.weapon.generated_weapon_address == nil then
        settings.weapon.generated_weapon_address = 9355
    end
    local api, state = BaseMock.new(settings)

    function state:complete_sniper_generation(address)
        local generated = self:set_generator_weapon(5, address or 9355)
        self:set_shooter_weapon(generated)
        return generated
    end

    return api, state
end

return SniperRuntimeMock
