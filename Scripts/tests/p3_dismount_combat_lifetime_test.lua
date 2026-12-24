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
        combat_context_ready = true,
    }
    service.mounted_machinegun_component = component
    service.mounted_machinegun_aim_mesh = aim
    return service, root, component, aim, calls
end

-- What LoadMapPre does: from here on no object of the old world may be touched.
local function leave_world(service, reason)
    local root = service.root
    root.map_loading, root.map_retirement_active = true, true
    root.map_retirement_epoch = root.map_transition_serial
    equal(service:retire_map_loading_session_references(reason), true,
        "the map change drops the session synchronously")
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

-- A recall does not destroy anything of ours, so the clean-up that is running goes on.
test("recall_during_trigger_release", function()
    local service, _, component, aim, calls = fixture()
    function component:ReleaseTrigger()
        calls[#calls + 1] = "release"
        service:on_recall()
    end
    service:release_mounted_machinegun_context("recalled_at_release", false)
    equal(table.concat(calls, ","), "release,destroy_machinegun,destroy_aim",
        "both transient components are destroyed exactly once")
    equal(component.valid or aim.valid, false, "nothing is left on Zoe")
    equal(service.retiring, true, "the session is ended by the next ticks")
end)

test("map_change_during_trigger_release", function()
    local service, _, component, aim, calls = fixture()
    function component:ReleaseTrigger()
        calls[#calls + 1] = "release"
        leave_world(service, "release_callback")
        aim.poison = true
    end
    service:release_mounted_machinegun_context("left_at_release", false)
    equal(aim.poison_reads, 0, "the aim mesh of the old world is not inspected")
    equal(table.concat(calls, ","), "release", "nothing is destroyed after the map change")
end)

test("map_change_during_component_destroy", function()
    local service, _, component, aim, calls = fixture()
    component.on_destroy = function()
        leave_world(service, "destroy_callback")
        aim.poison = true
    end
    service:release_mounted_machinegun_context("retired")
    equal(aim.poison_reads, 0, "the aim mesh of the old world is not looked at")
    equal(table.concat(calls, ","), "release,destroy_machinegun",
        "nothing is destroyed after the map change")
end)

test("replacement_session_during_aim_destroy", function()
    local service, _, _, aim, calls = fixture()
    local replacement = {
        token = "replacement:mount:2", combat_context_ready = true,
    }
    aim.on_destroy = function()
        leave_world(service, "aim_destroy_callback")
        service.root.map_loading, service.root.map_retirement_active = false, false
        service.session_token = "replacement"
        service.mounted_session = replacement
        service.state = HelicopterService.STATES.MOUNTED
    end
    service:release_mounted_machinegun_context("old_context")
    equal(table.concat(calls, ","), "release,destroy_machinegun,destroy_aim",
        "both original components are destroyed exactly once")
    equal(replacement.combat_context_ready, true,
        "old cleanup cannot reset the replacement session's readiness")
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
        "restore_mounted_damage_reaction_lease", "start_ride_components",
        "restore_mounted_aim_speed_override", "release_mounted_machinegun_context",
        "restore_mounted_camera_framing", "restore_zoe_camera_collision",
    }) do service[method] = function() return true end end
    service.native_get_off = function() return true end
    local ok, failure = pcall(function() service:restore_passengers("native_off") end)
    equal(map_retirements, 1, "the real SP restoration crossed the native boundary")
    equal(player.poison_reads, 0,
        "SP retirement must stop the caller before its old visual snapshot is queried")
    equal(ok, true, "map retirement returns cleanly: " .. tostring(failure))
end)

test("recall_during_sp_restore", function()
    local service, root = fixture()
    local session, zoe = service.mounted_session, service.zoe
    local parameter = { valid = true, address = "parameter", poison_reads = 0 }
    local calls = {}
    service.zoe_parameter = parameter
    session.sp_snapshot = {
        owner_root = root, zoe = zoe, parameter = parameter,
        parameter_address = "parameter", map_transition_serial = root.map_transition_serial,
        sp = { Value = 2500 }, infinity = false, overheat = false,
    }
    function parameter:SetSP(value)
        self.sp = value.Value
        root.deployment_serial = root.deployment_serial + 1
        service:on_recall()
    end
    for _, method in ipairs({
        "restore_mounted_damage_reaction_lease", "start_ride_components",
        "release_mounted_machinegun_context", "restore_mounted_camera_framing",
        "restore_zoe_camera_collision", "destroy_session_ride_marker", "detach",
        "restore_zoe_flight", "restore_native_zoe_dismount_collision",
        "normalize_zoe_dismount_physics", "character_hidden", "release_ride_aim",
        "quiesce_all_zoe_shooter_triggers", "restore_mounted_aim_speed_override",
    }) do
        service[method] = function() calls[method] = (calls[method] or 0) + 1 return true end
    end
    local released = {}
    service.release_weapon = function(_, who) released[who] = (released[who] or 0) + 1 end
    service.native_get_off = function() return true end
    service.session_deployment_serial = 3
    equal(service:restore_passengers("native_off"), true,
        "a recall does not interrupt putting player and Zoe back")
    equal(parameter.sp, 2500, "her stamina is restored")
    equal(parameter.bIsInfinitySP, false, "the endless stamina of the ride is switched off")
    equal(calls.restore_zoe_flight, 1, "her flight values are restored")
    equal(released.zoe, 1, "she can shoot again")
    equal(released.player, 1, "and so can the player")
    equal(service.mounted_session, nil, "the ride is over")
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
        "restore_mounted_damage_reaction_lease", "start_ride_components",
        "restore_mounted_aim_speed_override", "restore_mounted_camera_framing",
        "restore_zoe_camera_collision", "destroy_session_ride_marker", "detach",
        "restore_zoe_flight", "restore_native_zoe_dismount_collision",
        "normalize_zoe_dismount_physics", "character_hidden", "release_ride_aim",
        "quiesce_all_zoe_shooter_triggers",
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
