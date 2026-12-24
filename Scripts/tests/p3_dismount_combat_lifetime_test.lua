package.path = "./?.lua;./?/init.lua;" .. package.path

local HelicopterService = require("zsf.helicopter.service")
local Result = require("zsf.result")

local function equal(actual, expected, message)
    assert(actual == expected, message .. ": expected=" .. tostring(expected)
        .. " actual=" .. tostring(actual))
end

local function fixture()
    local root = {
        active = true, runtime_generation = 1, actor_generation = 2,
        deployment_serial = 3, map_transition_serial = 4, map_loading = false,
    }
    local ue = {}
    function ue:is_valid(object)
        if object == nil then return Result.err("absent", "absent", "test") end
        if object.poison then
            object.poison_reads = object.poison_reads + 1
            error("retired UObject was inspected: " .. object.address)
        end
        return object.valid == true and Result.ok(true, "live", "test")
            or Result.err("invalid", "invalid", "test")
    end
    function ue:address(object) return Result.ok(object.address, "address", "test") end
    function ue:method(object, method, _, ...)
        local ok, value = pcall(object[method], object, ...)
        return ok and Result.ok(value, "called", "test")
            or Result.err("native_error", value, "test")
    end
    local logger = { emit = function() end, result = function() end }
    local actions = { cancel = function() return Result.ok(true, "cancel", "test") end }
    local service = HelicopterService.new(root, ue, logger, {}, actions)
    local calls = {}
    local component = { valid = true, address = "machinegun", poison_reads = 0 }
    local aim = { valid = true, address = "aim_mesh", poison_reads = 0 }
    function component:ReleaseTrigger() calls[#calls + 1] = "release" end
    function component:K2_DestroyComponent()
        calls[#calls + 1] = "destroy_machinegun"
        self.valid = false
        if self.on_destroy then self.on_destroy() end
    end
    function aim:K2_DestroyComponent()
        calls[#calls + 1] = "destroy_aim"
        self.valid = false
        if self.on_destroy then self.on_destroy() end
    end
    service.state = HelicopterService.STATES.DISMOUNTING
    service.session_token = "test_flight"
    service.zoe = { valid = true, address = "zoe", poison_reads = 0 }
    service.mounted_session = {
        token = "test_flight:mount:1", owner_session_token = "test_flight",
        runtime_generation = 1, actor_generation = 2, deployment_serial = 3,
        phase = HelicopterService.STATES.DISMOUNTING,
        machinegun_component_address = component.address, combat_context_ready = true,
    }
    service.mounted_machinegun_component = component
    service.mounted_machinegun_component_address = component.address
    service.mounted_machinegun_component_created = true
    service.mounted_machinegun_aim_mesh = aim
    service.mounted_machinegun_aim_mesh_address = aim.address
    service.mounted_machinegun_aim_mesh_created = true
    return service, root, component, aim, calls
end

local selected = arg and arg[1]
local count = 0
local function test(name, body)
    if selected == nil or selected == name then
        body()
        count = count + 1
        print("PASS " .. name)
    end
end

test("healthy_component_cleanup", function()
    local service, _, component, aim, calls = fixture()
    service:release_mounted_machinegun_context("healthy", false)
    equal(table.concat(calls, ","), "release,destroy_machinegun,destroy_aim",
        "healthy dismount releases the trigger and destroys both transient components")
    equal(component.valid, false, "machinegun is destroyed")
    equal(aim.valid, false, "aim mesh is destroyed")
    equal(service.mounted_session.combat_context_ready, false, "combat session closes")
end)

test("recall_during_trigger_release", function()
    local service, _, component, aim, calls = fixture()
    function component:ReleaseTrigger()
        calls[#calls + 1] = "release"
        equal(service:retire_recalled_deployment("release_callback"), true,
            "native trigger release can synchronously retire this deployment")
        aim.poison = true
    end
    service:release_mounted_machinegun_context("retired_at_release", false)
    equal(aim.poison_reads, 0, "trigger retirement avoids the stale aim wrapper")
    equal(table.concat(calls, ","), "release", "retirement suppresses all subsequent destruction")
end)

for _, route in ipairs({ "direct", "combat_context" }) do
    test("recall_during_component_destroy_" .. route, function()
        local service, _, component, aim, calls = fixture()
        component.on_destroy = function()
            -- The real pre-recall boundary retires the deployment and all
            -- public aliases. The native teardown then invalidates siblings.
            equal(service:retire_recalled_deployment("destroy_callback"), true,
                "production recall retirement runs synchronously")
            aim.poison = true
        end
        local ok, failure = pcall(function()
            if route == "direct" then
                service:release_mounted_machinegun_context("retired", false)
            else
                service:clear_mounted_combat_context()
            end
        end)
        equal(aim.poison_reads, 0,
            "after native destruction retires the deployment, the retained sibling is never validated")
        equal(ok, true, "retirement returns without a stale UObject read: " .. tostring(failure))
        equal(table.concat(calls, ","), "release,destroy_machinegun",
            "old cleanup never dispatches another component destruction")
    end)
end

test("replacement_session_during_aim_destroy", function()
    local service, _, _, aim, calls = fixture()
    local replacement = {
        token = "replacement:mount:2", machinegun_component_address = "new_machinegun",
        combat_context_ready = true, combat_context_exhausted = true,
    }
    aim.on_destroy = function()
        equal(service:retire_recalled_deployment("aim_destroy_callback"), true,
            "aim destruction retires the original mounted lifetime")
        service.session_token = "replacement"
        service.mounted_session = replacement
        service.state = HelicopterService.STATES.MOUNTED
        service.root.helicopter.mounted_combat_context_ready = true
    end
    service:release_mounted_machinegun_context("old_context", false)
    equal(table.concat(calls, ","), "release,destroy_machinegun,destroy_aim",
        "both original components are destroyed exactly once")
    equal(replacement.machinegun_component_address, "new_machinegun",
        "old cleanup cannot remove the replacement session's weapon identity")
    equal(replacement.combat_context_ready, true,
        "old cleanup cannot reset the replacement session's readiness")
    equal(replacement.combat_context_exhausted, true,
        "old cleanup cannot rewrite the replacement session's retry status")
    equal(service.root.helicopter.mounted_combat_context_ready, true,
        "replacement readiness remains published")
end)

test("healthy_sp_restore", function()
    local service, root = fixture()
    local session = service.mounted_session
    local parameter = { valid = true, address = "parameter", poison_reads = 0,
        sp = 100000, bIsInfinitySP = true, IsSPOverheat = false, writes = 0 }
    function parameter:SetSP(value)
        self.writes = self.writes + 1
        self.sp = value.Value
    end
    service.zoe_parameter = parameter
    session.sp_snapshot = {
        owner_root = root, zoe = service.zoe, parameter = parameter,
        parameter_address = "parameter", map_transition_serial = root.map_transition_serial,
        sp = { Value = 2500 }, infinity = false, overheat = true,
    }
    equal(service:restore_mounted_sp_session(session), true, "healthy SP restore completes")
    equal(parameter.sp, 2500, "the pre-mount SP value is restored")
    equal(parameter.bIsInfinitySP, false, "the pre-mount infinity flag is restored")
    equal(parameter.IsSPOverheat, true, "the pre-mount overheat flag is restored")
    equal(parameter.writes, 1, "SetSP dispatches once")
    equal(service:restore_mounted_sp_session(session), true, "repeated cleanup is harmless")
    equal(parameter.writes, 1, "the consumed snapshot does not repeat SetSP")
end)

test("map_retirement_during_sp_restore", function()
    local service, root = fixture()
    local session, zoe = service.mounted_session, service.zoe
    local player = { valid = true, address = "retired_player", poison_reads = 0 }
    local parameter = { valid = true, address = "parameter", poison_reads = 0 }
    service.player = player
    service.zoe_parameter = parameter
    service.player_visual_snapshot = { actor = player, actor_hidden = false }
    session.sp_snapshot = {
        owner_root = root, zoe = zoe, parameter = parameter,
        parameter_address = "parameter", map_transition_serial = root.map_transition_serial,
        sp = { Value = 2500 }, infinity = false, overheat = false,
    }
    local map_retirements = 0
    function parameter:SetSP()
        -- SetSP broadcasts native delegates. Exercise synchronous LoadMapPre
        -- retirement while the outer dismount still retains its visual copy.
        root.map_loading, root.map_retirement_active = true, true
        root.map_retirement_epoch = root.map_transition_serial
        equal(service:retire_map_loading_session_references("sp_delegate"), true,
            "production map retirement consumes the old public aliases")
        map_retirements = map_retirements + 1
        player.poison = true
    end
    for _, method in ipairs({
        "restore_mounted_damage_reaction_lease", "restore_mounted_ai_action_component_tick",
        "restore_mounted_zoe_mesh_tick", "restore_mounted_partner_component_tick",
        "restore_mounted_aim_speed_override", "clear_mounted_combat_context",
        "restore_mounted_camera_framing", "restore_zoe_camera_collision",
    }) do service[method] = function() return true end end
    service.native_get_off = function() return true end
    local ok, failure = pcall(function() service:restore_passengers("native_off") end)
    equal(map_retirements, 1, "the real SP restoration crossed the native boundary")
    equal(player.poison_reads, 0,
        "SP retirement must stop the caller before its old visual snapshot is queried")
    equal(ok, true, "map retirement returns cleanly: " .. tostring(failure))
end)

test("actor_retirement_during_sp_restore", function()
    local service, root = fixture()
    local session, zoe = service.mounted_session, service.zoe
    local parameter = { valid = true, address = "parameter", poison_reads = 0 }
    local restored_after_retirement = 0
    service.zoe_parameter = parameter
    session.sp_snapshot = {
        owner_root = root, zoe = zoe, parameter = parameter,
        parameter_address = "parameter", map_transition_serial = root.map_transition_serial,
        sp = { Value = 2500 }, infinity = false, overheat = false,
    }
    function parameter:SetSP()
        equal(service:retire_recalled_deployment("sp_recall_delegate"), true,
            "production recall retirement runs during SP restoration")
        zoe.poison = true
    end
    for _, method in ipairs({
        "restore_mounted_damage_reaction_lease", "restore_mounted_ai_action_component_tick",
        "restore_mounted_zoe_mesh_tick", "restore_mounted_partner_component_tick",
    }) do service[method] = function() return true end end
    service.native_get_off = function() return true end
    service.restore_mounted_aim_speed_override = function()
        restored_after_retirement = restored_after_retirement + 1
        -- This sentinel is an observation, not another simulated native error.
        -- A retired passenger operation must not start its next shared restore.
    end
    service.clear_mounted_combat_context = function() return true end
    service.restore_mounted_camera_framing = function() return true end
    service.restore_zoe_camera_collision = function() return true end
    local ok, result = pcall(function() return service:restore_passengers("native_off") end)
    equal(restored_after_retirement, 0,
        "actor retirement stops the old passenger operation before its next shared restore")
    equal(zoe.poison_reads, 0, "recall never reacquires the retired Zoe")
    equal(ok, true, "actor retirement returns without a Lua or UObject failure")
    equal(result, false, "a retired passenger operation cannot claim successful dismount")
end)

test("healthy_getoff_deployment_change", function()
    local service, root, component, aim = fixture()
    local session = service.mounted_session
    local parameter = { valid = true, address = "parameter", poison_reads = 0,
        sp = 100000, bIsInfinitySP = true, IsSPOverheat = false }
    function parameter:SetSP(value) self.sp = value.Value end
    service.zoe_parameter = parameter
    session.sp_snapshot = {
        owner_root = root, zoe = service.zoe, parameter = parameter,
        parameter_address = "parameter", map_transition_serial = root.map_transition_serial,
        sp = { Value = 2500 }, infinity = false, overheat = false,
    }
    for _, method in ipairs({
        "restore_mounted_damage_reaction_lease", "restore_mounted_ai_action_component_tick",
        "restore_mounted_zoe_mesh_tick", "restore_mounted_partner_component_tick",
        "restore_mounted_aim_speed_override", "restore_mounted_camera_framing",
        "restore_zoe_camera_collision", "destroy_session_ride_marker", "detach",
        "restore_zoe_flight", "restore_native_zoe_dismount_collision",
        "normalize_zoe_dismount_physics", "character_hidden", "restore_zoe_shooter",
        "quiesce_all_zoe_shooter_triggers", "release_mounted_zoe_shoot_blocks",
        "release_mounted_player_shoot_blocks",
    }) do service[method] = function() return true end end
    service.native_get_off = function()
        -- Stock GetOff can finish its deployment bookkeeping synchronously.
        -- The post-confirmation lifetime must start after this valid change.
        root.deployment_serial = root.deployment_serial + 1
        return true
    end
    equal(service:restore_passengers("stock_getoff"), true,
        "legitimate GetOff deployment change does not abort passenger restoration")
    equal(root.deployment_serial, 4, "the fixture actually changed native deployment bookkeeping")
    equal(parameter.sp, 2500, "SP restoration completes after the native generation change")
    equal(component.valid, false, "old machinegun cleanup completes")
    equal(aim.valid, false, "old aim cleanup completes")
    equal(service.mounted_session, nil, "the mounted session finishes normally")
    equal(root.helicopter.dismount_count, 1, "one normal dismount is counted")
end)

print("PASS p3_dismount_combat_lifetime_test cases=" .. count)
