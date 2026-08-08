local IntegratedMock = require("tests.mocks.integrated_weapon_runtime_mock")
local NativeTargetObserver = require("zsf.combat.native_target_observer")

local NativeTargetRuntimeMock = {}

local function mock_action(address, character)
    local action = { address = address, valid = true }
    function action:IsValid()
        return self.valid == true
    end
    function action:GetAddress()
        return self.address
    end
    function action:GetCharacter()
        return character
    end
    return action
end

local function boundary_by_route(route)
    for _, boundary in ipairs(NativeTargetObserver.BOUNDARIES) do
        if boundary.route == route then
            return boundary
        end
    end
    error("unknown native target route: " .. tostring(route))
end

function NativeTargetRuntimeMock.new(overrides)
    local api, state = IntegratedMock.new(overrides)
    local settings = overrides or {}
    local original_static_find = api.StaticFindObject
    local original_register_hook = api.RegisterHook
    state.native_target_boundary_loaded =
        settings.native_target_boundary_loaded ~= false
    state.native_target_hook_failures_remaining =
        settings.native_target_hook_failures_remaining or 0
    state.native_attack_body_calls = 0
    state.objects.native_target_action = mock_action(
        8801,
        state.objects.actor
    )
    state.objects.foreign_target_action = mock_action(
        8802,
        state.objects.active_party_actor
    )
    function state.zoe_controller:K2_GetPawn()
        return state.objects.actor
    end
    function state.zoe_controller:GetPawn()
        return state.objects.actor
    end
    function state.objects.active_party_controller:K2_GetPawn()
        return state.objects.active_party_actor
    end
    function state.objects.active_party_controller:GetPawn()
        return state.objects.active_party_actor
    end

    function api.StaticFindObject(path)
        for _, boundary in ipairs(NativeTargetObserver.BOUNDARIES) do
            if path == boundary.path
                and state.native_target_boundary_loaded == true
            then
                return state.objects.target
            end
        end
        return original_static_find(path)
    end

    function api.RegisterHook(path, before, after)
        for _, boundary in ipairs(NativeTargetObserver.BOUNDARIES) do
            if path == boundary.path
                and state.native_target_hook_failures_remaining > 0
            then
                state.native_target_hook_failures_remaining =
                    state.native_target_hook_failures_remaining - 1
                error(
                    "Was unable to register a hook; "
                        .. "UFunction::Func: 0x0"
                )
            end
        end
        return original_register_hook(path, before, after)
    end

    function state:invoke_native_target(route, owner, target)
        local boundary = boundary_by_route(
            route or "otomo_default.FindTrainerBattleEnemy"
        )
        local selected_owner = owner
        if selected_owner == nil then
            if boundary.route == "otomo_controller.AttackForEnemy" then
                selected_owner = self.zoe_controller
            else
                selected_owner = self.objects.native_target_action
            end
        end
        local selected_target = target
        if selected_target == nil then
            selected_target = self.objects.target
        end
        local before_result = self:invoke_hook(
            boundary.path,
            boundary.phase,
            selected_owner,
            selected_target
        )
        if boundary.route == "otomo_controller.AttackForEnemy"
            and boundary.phase == "before"
        then
            self.native_attack_body_calls = self.native_attack_body_calls + 1
        end
        return before_result
    end

    return api, state
end

NativeTargetRuntimeMock.BOUNDARIES = NativeTargetObserver.BOUNDARIES
NativeTargetRuntimeMock.HOOK_PATH = NativeTargetObserver.HOOK_PATH
NativeTargetRuntimeMock.SHOT_PATH = IntegratedMock.SHOT_PATH

return NativeTargetRuntimeMock
