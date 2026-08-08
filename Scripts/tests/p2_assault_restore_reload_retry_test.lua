package.path = "./?.lua;./?/init.lua;" .. package.path

local UE = require("zsf.ue")
local WeaponDirector = require("zsf.combat.weapon_director")

local function assert_equal(actual, expected, message)
    if actual ~= expected then
        error((message or "values differ") .. ": expected="
            .. tostring(expected) .. " actual=" .. tostring(actual))
    end
end

local function assert_true(value, message)
    if value ~= true then
        error(message or "expected true")
    end
end

local function new_valid_object(name, address)
    local object = {}
    function object:IsValid()
        return true
    end
    function object:GetFullName()
        return name
    end
    function object:GetAddress()
        return address
    end
    function object:GetClass()
        return self
    end
    return object
end

local function run_restore(options)
    local settings = options or {}
    local state = {
        attack_requests = 0,
        calls = {},
        events = {},
        reload_active = false,
        reload_requests = 0,
        scheduled = 0,
    }

    local top_action = new_valid_object(
        "PalAIActionCombat_Standard /Mock/TopAction",
        4101
    )
    local action_component = new_valid_object(
        "PalAIActionComponent /Mock/ActionComponent",
        4102
    )
    function action_component:GetCurrentTopParentAction_BP()
        return top_action
    end
    function action_component:GetCurrentAction_BP()
        return top_action
    end

    local target = new_valid_object("PalCharacter /Mock/Target", 4201)
    local controller = new_valid_object(
        "BP_MonsterAIController_Otomo /Mock/Controller",
        4202
    )
    function controller:GetAIActionComponent()
        return action_component
    end
    function controller:AttackForEnemy(value)
        state.attack_requests = state.attack_requests + 1
        state.calls[#state.calls + 1] = "attack"
        state.attack_target = value
    end

    local zoe = new_valid_object("BP_Zoe /Mock/Zoe", 4301)
    function zoe:GetController()
        return controller
    end

    local rifle = new_valid_object("BP_AssaultRifle /Mock/Rifle", 4401)
    function rifle:GetRemainBulletCount()
        return 0
    end

    local shooter = new_valid_object("PalShooterComponent /Mock/Shooter", 4402)
    function shooter:OnStartOwnerAction(action)
        state.rebound_action = action
    end
    function shooter:IsReloading()
        state.calls[#state.calls + 1] = "is_reloading"
        return state.reload_active
    end
    function shooter:ReloadWeapon()
        state.reload_requests = state.reload_requests + 1
        state.calls[#state.calls + 1] = "reload_"
            .. tostring(state.reload_requests)
        local noops = settings.reload_noop_request_numbers or {}
        if noops[state.reload_requests] ~= true then
            state.reload_active = true
        end
    end

    local logger = {}
    function logger:emit(_, event, fields)
        state.events[#state.events + 1] = {
            event = event,
            fields = fields or {},
        }
    end
    function logger:result(_, event, result, fields)
        state.events[#state.events + 1] = {
            event = event,
            fields = fields or {},
            result = result,
        }
    end

    local root = {
        actions = {},
        action_serial = 0,
    }
    function root:next_action_id()
        self.action_serial = self.action_serial + 1
        return self.action_serial
    end
    function root:make_token(action_id)
        return { action_id = action_id }
    end
    function root.actions:schedule(_, _, _, callback)
        state.scheduled = state.scheduled + 1
        return callback()
    end

    local director = WeaponDirector.new(
        root,
        UE.new({}),
        logger,
        nil,
        nil,
        function()
            return 1000
        end
    )
    local result = director:restart_native_assault_combat(
        { zoe_actor = zoe },
        {
            target = target,
            target_address = "4201",
        },
        {
            address = "4401",
            object = rifle,
        },
        shooter
    )
    return result, state, target, top_action
end

local function find_event(state, name)
    for _, entry in ipairs(state.events) do
        if entry.event == name then
            return entry
        end
    end
    return nil
end

do
    local result, state, target, top_action = run_restore({})
    assert_true(result.ok, "normal assault restore")
    assert_equal(state.reload_requests, 1,
        "an active first reload is not requested twice")
    assert_equal(state.attack_requests, 1, "native combat resumes once")
    assert_equal(state.attack_target, target, "native target is preserved")
    assert_equal(state.rebound_action, top_action,
        "the existing combat parent remains rebound")
    assert_equal(find_event(
        state,
        "assault_rifle_native_reload_retried_after_combat_resume"
    ), nil, "active reload has no retry event")
    local resumed = find_event(state, "assault_rifle_combat_resumed")
    assert_true(resumed ~= nil, "normal resume event")
    assert_equal(resumed.fields.reload_retry_requested, false,
        "normal resume reports no retry")
end

do
    local result, state = run_restore({
        reload_noop_request_numbers = { [1] = true },
    })
    assert_true(result.ok, "no-op reload assault restore")
    assert_equal(state.reload_requests, 2,
        "a no-op first reload receives one retry")
    assert_equal(state.attack_requests, 1,
        "combat reconnect still happens exactly once")
    assert_equal(state.calls[1], "reload_1", "first reload precedes reconnect")
    assert_equal(state.calls[2], "attack", "combat reconnect precedes retry check")
    assert_equal(state.calls[3], "is_reloading", "reload state is sampled once")
    assert_equal(state.calls[4], "reload_2", "retry follows combat reconnect")
    assert_true(find_event(
        state,
        "assault_rifle_native_reload_retried_after_combat_resume"
    ) ~= nil, "no-op reload retry event")
    local resumed = find_event(state, "assault_rifle_combat_resumed")
    assert_true(resumed ~= nil, "retry resume event")
    assert_equal(resumed.fields.reload_retry_requested, true,
        "retry resume reports the bounded second request")
end

do
    local result, state = run_restore({
        reload_noop_request_numbers = { [1] = true, [2] = true },
    })
    assert_true(result.ok, "persistent no-op reload assault restore")
    assert_equal(state.reload_requests, 2,
        "a persistent no-op never creates a reload loop")
    assert_equal(state.scheduled, 1, "only one combat restart is scheduled")
end

io.write("P2_ASSAULT_RESTORE_RELOAD_RETRY_TEST PASS\n")
