package.path = "./?.lua;./?/init.lua;" .. package.path

local HelicopterService = require("zsf.helicopter.service")
local Result = require("zsf.result")
local UE = require("zsf.ue")

local function equal(actual, expected, message)
    assert(actual == expected, message .. ": expected=" .. tostring(expected)
        .. " actual=" .. tostring(actual))
end

-- Even IsValid is a native wrapper access. Count accesses after a synchronous
-- native callback destroys/replaces its owner; pcall swallowing the injected
-- Lua exception must not hide the unsafe access from this regression test.
local function object(name, properties)
    local state = { poison = false, poison_reads = 0, writes = 0 }
    local methods = {}
    local values = properties or {}
    local function touch()
        if state.poison then
            state.poison_reads = state.poison_reads + 1
            error("retired native wrapper accessed: " .. name)
        end
    end
    local value = setmetatable({}, {
        __index = function(_, key)
            touch()
            return methods[key] or values[key]
        end,
        __newindex = function(_, key, item)
            touch()
            state.writes = state.writes + 1
            values[key] = item
        end,
    })
    rawset(value, "IsValid", function() touch(); return true end)
    methods.GetAddress = function() touch(); return name end
    methods.GetFullName = function() touch(); return name end
    methods.GetClass = function() touch(); return value end
    return value, state, methods
end

local function fixture(info)
    local root = {
        active = true, runtime_generation = 1, actor_generation = 2,
        deployment_serial = 3, map_loading = false, map_transition_serial = 0,
        zoe = { actor_address = "zoe" },
    }
    local logs, queued = {}, {}
    local logger = {
        is_enabled = function(_, level) return level ~= "INFO" or info == true end,
        emit = function(_, level, event, report)
            logs[#logs + 1] = { level = level, event = event, report = report }
        end,
        result = function() end,
    }
    local actions = {
        cancel = function() return Result.ok(true, "cancel", "test") end,
        schedule = function(_, key, delay, token, callback)
            queued[#queued + 1] = { key = key, delay = delay, token = token, callback = callback }
            return Result.ok(true, "scheduled", "test")
        end,
    }
    root.actions = actions
    function root:next_action_id() self.action_id = (self.action_id or 0) + 1; return self.action_id end
    function root:make_actor_token(id) return { action_id = id } end
    local service = HelicopterService.new(root, UE.new({}), logger, {}, actions)
    local zoe, zoe_state, zoe_methods = object("zoe", { CustomTimeDilation = 1 })
    local action, action_state = object("ride_action")
    local component, component_state, component_methods = object("action_component")
    local movement, movement_state, movement_methods = object("movement", { GravityScale = 1 })
    local current = action
    component_methods.ActionIsEmpty = function() return current == nil end
    component_methods.GetCurrentAction = function() return current end
    component_methods.CancelAllAction = function() current = nil end
    zoe_methods.GetActionComponent = function() return component end
    zoe_methods.IsActorTickEnabled = function() return true end
    movement_methods.IsComponentTickEnabled = function() return true end
    movement_methods.SetComponentTickEnabled = function() movement_state.writes = movement_state.writes + 1 end
    service.zoe = zoe
    service.movement_component = function() return movement end
    service.cached_parameter = function() return nil end
    service.get_component = function() return nil end
    local landing_started = 0
    service.begin_post_dismount_landing_assist = function()
        landing_started = landing_started + 1
        return true
    end
    return {
        service = service, root = root, logs = logs, queued = queued,
        zoe = zoe, zoe_state = zoe_state, zoe_methods = zoe_methods,
        action = action, action_state = action_state,
        component = component, component_state = component_state,
        component_methods = component_methods,
        movement = movement, movement_state = movement_state,
        clear_action = function() current = nil end,
        set_action = function(value) current = value end,
        landing_started = function() return landing_started end,
    }
end

local selected = arg and arg[1]
local passed, failed = 0, 0
local function test(name, body)
    if selected ~= nil and selected ~= name then return end
    local ok, failure = xpcall(body, debug.traceback)
    if ok then
        passed = passed + 1
        print("PASS " .. name)
    else
        failed = failed + 1
        print("FAIL " .. name .. "\n" .. tostring(failure))
    end
end

test("healthy_action_cancel", function()
    local f = fixture(true)
    equal(f.service:preempt_zoe_character_action("healthy"), true, "live cancellation succeeds")
    equal(f.component:ActionIsEmpty(), true, "live action is cleared")
    local report = f.logs[#f.logs].report
    equal(report.previous_action_full_name, "ride_action", "diagnostic identity is preserved")
end)

test("cancelled_action_diagnostic_never_reads_retired_wrapper", function()
    local f = fixture(true)
    f.component_methods.CancelAllAction = function()
        f.clear_action()
        f.action_state.poison = true
    end
    equal(f.service:preempt_zoe_character_action("action_destroyed"), true,
        "cancelling an action that destroys itself still succeeds")
    equal(f.action_state.poison_reads, 0, "diagnostic data must be captured before CancelAllAction")
    equal(f.logs[#f.logs].report.previous_action_full_name, "ride_action",
        "the scalar pre-cancel description survives destruction")
end)

for _, field in ipairs({ "runtime_generation", "actor_generation", "deployment_serial" }) do
    test("cancel_retires_" .. field, function()
        local f = fixture(false)
        f.component_methods.CancelAllAction = function()
            f.clear_action()
            f.root[field] = f.root[field] + 1
            f.component_state.poison = true
        end
        local result = f.service:preempt_zoe_character_action("retired")
        equal(f.component_state.poison_reads, 0,
            "a retired cancellation cannot even validate the old component")
        equal(result, false, "a superseded cancellation stops")
    end)
end

test("normalization_stops_after_cancel_retires_owner", function()
    local f = fixture(false)
    f.component_methods.CancelAllAction = function()
        f.clear_action()
        f.root.actor_generation = f.root.actor_generation + 1
        f.movement_state.poison = true
        f.zoe_state.poison = true
    end
    f.service:normalize_zoe_dismount_physics("retired_cancel")
    equal(f.movement_state.poison_reads + f.zoe_state.poison_reads, 0,
        "post-cancel normalization cannot access the retired character or movement")
    equal(f.landing_started(), 0, "retired dismount cannot start landing recovery")
end)

test("normalization_never_mutates_replacement_zoe", function()
    local f = fixture(false)
    local replacement, replacement_state, replacement_methods = object("replacement", {
        CustomTimeDilation = 0,
    })
    replacement_methods.IsActorTickEnabled = function() return false end
    replacement_methods.SetActorTickEnabled = function()
        replacement_state.writes = replacement_state.writes + 1
    end
    f.component_methods.CancelAllAction = function()
        f.clear_action()
        f.root.actor_generation = f.root.actor_generation + 1
        f.root.zoe.actor_address = "replacement"
        f.service.zoe = replacement
    end
    f.service:normalize_zoe_dismount_physics("replaced_cancel")
    equal(replacement_state.writes, 0, "old normalization cannot change replacement actor state")
    equal(f.landing_started(), 0, "old normalization cannot start recovery on replacement")
end)

local function airborne_fixture()
    local f = fixture(false)
    f.service.begin_post_dismount_landing_assist = nil
    local controller, _, controller_methods = object("controller")
    local component, component_state, methods = object("ai_actions")
    local enabled = true
    methods.IsComponentTickEnabled = function() return enabled end
    methods.SetComponentTickEnabled = function(_, value) enabled = value end
    methods.AllCancelAction_Logic_HardScript_Reaction = function() end
    controller_methods.GetAIActionComponent = function() return component end
    f.zoe_methods.GetController = function() return controller end
    f.service.zoe_ai_action_component = function() return component end
    f.service.preempt_zoe_character_action = function() return true end
    f.service.zoe_airborne_snapshot = function()
        return { airborne_mode = true, base_present = false, z = 1000 }
    end
    f.ai_component, f.ai_state, f.ai_methods = component, component_state, methods
    return f
end

test("healthy_airborne_assist", function()
    local f = airborne_fixture()
    equal(f.service:begin_post_dismount_landing_assist("healthy"), true,
        "healthy airborne recovery begins")
    equal(f.ai_component:IsComponentTickEnabled(), false, "AI is suppressed while falling")
    equal(#f.queued, 1, "one bounded continuation is scheduled")
end)

test("ai_cancel_stops_after_owner_retirement", function()
    local f = airborne_fixture()
    f.ai_methods.AllCancelAction_Logic_HardScript_Reaction = function()
        f.root.deployment_serial = f.root.deployment_serial + 1
        f.ai_state.poison = true
    end
    f.service:begin_post_dismount_landing_assist("ai_cancel_retired")
    equal(f.ai_state.poison_reads, 0,
        "AI cancel cannot re-enable or suppress the component after owner retirement")
    equal(#f.queued, 0, "a retired assist cannot publish a new delayed continuation")
end)

test("failed_ai_cancel_retirement_cannot_try_fallback", function()
    local f = airborne_fixture()
    local fallback_calls = 0
    f.ai_methods.AllCancelAction_Logic_HardScript_Reaction = function()
        f.root.actor_generation = f.root.actor_generation + 1
        f.ai_state.poison = true
        error("native cancellation failed after retiring its owner")
    end
    f.ai_methods.AllCancelActionPriorThanSoftScript = function()
        fallback_calls = fallback_calls + 1
    end
    local cancelled = f.service:dispatch_zoe_ai_all_cancel(f.ai_component)
    equal(f.ai_state.poison_reads, 0, "a failed retired call cannot even resolve the fallback")
    equal(fallback_calls, 0, "a failed retired call cannot dispatch the fallback")
    equal(cancelled, false, "a failed retired cancellation does not claim success")
end)

test("ai_tick_restore_retirement_does_not_report_live_cancel", function()
    local f = airborne_fixture()
    f.ai_methods.IsComponentTickEnabled = function() return false end
    f.ai_methods.SetComponentTickEnabled = function(_, enabled)
        equal(enabled, true, "successful cancellation restores the orphaned AI tick")
        f.root.deployment_serial = f.root.deployment_serial + 1
        f.ai_state.poison = true
    end
    local cancelled = f.service:dispatch_zoe_ai_all_cancel(f.ai_component)
    equal(f.ai_state.poison_reads, 0, "restoration retirement prevents stale verification reads")
    equal(cancelled, false, "retirement inside tick restoration propagates to the caller")
end)

for _, phase in ipairs({ "initial", "delayed" }) do
    test("landing_character_cancel_retires_" .. phase, function()
        local f = airborne_fixture()
        f.service.preempt_zoe_character_action = nil
        local cancellation_count = 0
        f.component_methods.CancelAllAction = function()
            f.clear_action()
            cancellation_count = cancellation_count + 1
            if phase == "initial" or cancellation_count == 2 then
                f.root.actor_generation = f.root.actor_generation + 1
                f.zoe_state.poison = true
                f.component_state.poison = true
                f.ai_state.poison = true
            end
        end
        local started = f.service:begin_post_dismount_landing_assist("character_cancel_retired")
        if phase == "delayed" then
            equal(started, true, "initial live landing recovery succeeds")
            f.set_action(f.action)
            -- The first callback captures height; two following stationary
            -- falling samples invoke the real character cancellation again.
            for i = 1, 3 do f.queued[i].callback() end
        else
            equal(started, false, "synchronous retirement aborts initial landing recovery")
        end
        equal(f.zoe_state.poison_reads + f.component_state.poison_reads
            + f.ai_state.poison_reads, 0,
            "the complete landing caller stops before retired actor/controller/AI access")
        equal(#f.queued, phase == "delayed" and 3 or 0,
            "retired landing cleanup adds no new continuation")
        equal(f.service.landing_assist_active, nil, "retired landing ownership is dropped")
    end)
end

test("healthy_landing_restores_ai_and_finishes", function()
    local f = airborne_fixture()
    f.service.quiesce_all_zoe_shooter_triggers = function() return true, 1 end
    equal(f.service:begin_post_dismount_landing_assist("healthy_grounding"), true,
        "airborne recovery begins")
    f.service.zoe_airborne_snapshot = function()
        return { airborne_mode = false, base_present = true, z = 0 }
    end
    f.queued[1].callback()
    equal(f.ai_component:IsComponentTickEnabled(), true, "first ground sample restores AI")
    equal(#f.queued, 2, "second ground sample remains scheduled")
    f.queued[2].callback()
    equal(f.service.landing_assist_active, nil, "second ground sample retires assist normally")
    equal(#f.queued, 2, "finished landing does not poll again")
end)

print("DISMOUNT_ACTION_LIFETIME passed=" .. passed .. " failed=" .. failed)
assert(passed + failed > 0, "no dismount action lifetime tests selected")
assert(failed == 0, "dismount action lifetime regressions failed")
