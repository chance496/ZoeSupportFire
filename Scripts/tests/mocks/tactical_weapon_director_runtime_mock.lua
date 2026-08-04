local BaseMock = require("tests.mocks.weapon_director_runtime_mock")

local TacticalWeaponDirectorRuntimeMock = {}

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

function TacticalWeaponDirectorRuntimeMock.new(overrides)
    local settings = copy(overrides)
    local tactical = settings.tactical or {}
    local api, state = BaseMock.new(settings)
    state.grenade_trajectory_clear =
        tactical.grenade_trajectory_clear ~= false
    state.missile_firing_angle_clear =
        tactical.missile_firing_angle_clear ~= false
    state.missile_projectile_path_clear =
        tactical.missile_projectile_path_clear ~= false
    state.explosive_trace_requests = 0

    function state.objects.pal_utility:LineTraceToTarget_ForAIAttack(
        _,
        _,
        trace_radius
    )
        state.explosive_trace_requests = state.explosive_trace_requests + 1
        if trace_radius == 30.0 then
            return state.grenade_trajectory_clear
        end
        return state.missile_projectile_path_clear
    end

    function state.objects.pal_utility:InFanShapAimTarget()
        return state.missile_firing_angle_clear
    end

    function state:set_grenade_trajectory(value)
        self.grenade_trajectory_clear = value == true
    end

    function state:set_missile_firing_angle(value)
        self.missile_firing_angle_clear = value == true
    end

    function state:set_missile_projectile_path(value)
        self.missile_projectile_path_clear = value == true
    end

    return api, state
end

return TacticalWeaponDirectorRuntimeMock
