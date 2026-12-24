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
        deployment_serial = 3, map_loading = false,
    }
    local ue = {}
    function ue:is_valid(object)
        if object == nil then return Result.err("absent", "absent", "test") end
        if object.poison then
            object.poison_reads = (object.poison_reads or 0) + 1
            error("retired UObject was inspected")
        end
        return object.valid == true and Result.ok(true, "live", "test")
            or Result.err("invalid", "invalid", "test")
    end
    function ue:address(object)
        return Result.ok(object.address, "address", "test")
    end
    local logger = { emit = function() end, result = function() end }
    local actions = { cancel = function() return Result.ok(true, "cancel", "test") end }
    local service = HelicopterService.new(root, ue, logger, {}, actions)
    local calls = {}
    local shooter = { valid = true, address = "shooter", poison_reads = 0 }
    function shooter:ReleaseTrigger() calls[#calls + 1] = "release" end
    function shooter:ChangeIsShooting(shooting, replicated)
        calls[#calls + 1] = "reset"
        equal(shooting, false, "reset clears the Shooter latch")
        equal(replicated, false, "reset preserves the existing dispatch flags")
    end
    function shooter:IsShooting() calls[#calls + 1] = "observe"; return false end
    return service, root, shooter, calls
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

test("healthy_trigger_pair", function()
    local service, _, shooter, calls = fixture()
    equal(service:quiesce_zoe_shooter_trigger(shooter, "healthy"), true,
        "a live Shooter still clears both trigger states")
    equal(table.concat(calls, ","), "release,reset,observe", "native order is preserved")
end)

for _, boundary in ipairs({ "release", "reset" }) do
    test("invalid_after_" .. boundary, function()
        local service, _, shooter, calls = fixture()
        local method = boundary == "release" and "ReleaseTrigger" or "ChangeIsShooting"
        local original = shooter[method]
        shooter[method] = function(self, ...)
            original(self, ...)
            self.valid = false
        end
        equal(service:quiesce_zoe_shooter_trigger(shooter, "invalidated"), false,
            "a retired Shooter cannot count as successfully reset")
        equal(table.concat(calls, ","), boundary == "release" and "release" or "release,reset",
            "the next native method is never dispatched on an invalid Shooter")
    end)
end

for _, field in ipairs({ "runtime_generation", "actor_generation", "deployment_serial" }) do
    test("retired_" .. field, function()
        local service, root, shooter, calls = fixture()
        shooter.ReleaseTrigger = function(self)
            calls[#calls + 1] = "release"
            root[field] = root[field] + 1
            self.poison = true
        end
        equal(service:quiesce_zoe_shooter_trigger(shooter, "retired"), false,
            "an old lifetime is rejected after native dispatch")
        equal(table.concat(calls, ","), "release", "retirement prevents further dispatch")
        equal(shooter.poison_reads, 0, "scalar retirement precedes even IsValid")
    end)
end

test("recursive_trigger_release", function()
    local service, _, shooter, calls = fixture()
    local nested
    shooter.ReleaseTrigger = function(self)
        calls[#calls + 1] = "release"
        if #calls == 1 then
            nested = service:quiesce_zoe_shooter_trigger(self, "nested")
        end
    end
    equal(service:quiesce_zoe_shooter_trigger(shooter, "outer"), true,
        "the outer trigger operation completes")
    equal(nested, false, "the synchronous nested operation defers")
    equal(table.concat(calls, ","), "release,reset,observe", "each method runs exactly once")
end)

test("release_error_preserves_independent_reset", function()
    local service, _, shooter, calls = fixture()
    shooter.ReleaseTrigger = function()
        calls[#calls + 1] = "release"
        error("binding failure")
    end
    equal(service:quiesce_zoe_shooter_trigger(shooter, "release_error"), false,
        "the native failure remains visible")
    equal(table.concat(calls, ","), "release,reset,observe",
        "the independent live Shooter latch still resets after a release error")
end)

test("observation_failure_is_not_success", function()
    local service, _, shooter = fixture()
    shooter.IsShooting = function() error("readback unavailable") end
    equal(service:quiesce_zoe_shooter_trigger(shooter, "readback_error"), false,
        "unobserved trigger state cannot be reported successfully quiesced")
end)

local function retiring_shooters()
    local service, root, shooter = fixture()
    local second = { valid = true, address = "second", poison_reads = 0 }
    service.zoe = { valid = true, address = "zoe" }
    service.get_component = function() return shooter end
    service.get_components = function() return { shooter, second } end
    service.write_mounted_zoe_shoot_flag = function() return Result.ok(true, "flag", "test") end
    shooter.ReleaseTrigger = function(self)
        root.deployment_serial = root.deployment_serial + 1
        self.poison = true
        second.poison = true
    end
    return service, root, shooter, second
end

for _, route in ipairs({ "aggregate", "raw", "acquire", "refresh", "release" }) do
    test("caller_retirement_" .. route, function()
        local service, _, shooter, second = retiring_shooters()
        local flag_calls = 0
        service.write_mounted_zoe_shoot_flag = function()
            flag_calls = flag_calls + 1
            return Result.ok(true, "flag", "test")
        end
        local returned
        if route == "aggregate" then returned = service:quiesce_all_zoe_shooter_triggers("retired")
        elseif route == "raw" then returned = service:quiesce_zoe_shooter()
        elseif route == "acquire" then returned = service:acquire_mounted_zoe_shoot_block(shooter, "retired")
        elseif route == "refresh" then returned = service:refresh_mounted_zoe_shoot_block("retired")
        else
            service.mounted_zoe_shoot_leases = { shooter = { object = shooter, address = "shooter" } }
            returned = service:release_mounted_zoe_shoot_blocks("retired")
            equal(flag_calls, 0, "retired trigger cleanup cannot dispatch a named flag write")
        end
        equal(returned, false, "the retired caller stops")
        equal(shooter.poison_reads, 0, "the caller never reacquires the retired Shooter")
        equal(second.poison_reads, 0, "the next enumerated Shooter is never inspected")
        if route == "acquire" or route == "refresh" then
            equal(service.mounted_zoe_shoot_leases.shooter, nil,
                "a retired wrapper is never published as a new lease")
        end
    end)
end

local function finish_fixture()
    local service, root = fixture()
    root.active = false
    service.user_enabled = true
    service.zoe = nil
    for _, method in ipairs({
        "set_partner_toggle_ui_state", "restore_mounted_ai_action_component_tick",
        "restore_mounted_zoe_mesh_tick", "restore_mounted_partner_component_tick",
        "restore_mounted_aim_speed_override", "restore_mounted_camera_framing",
        "clear_mounted_combat_context", "restore_zoe_camera_collision",
        "restore_zoe_shooter", "destroy_session_ride_marker", "stop_propeller_sound",
        "restore_pending_landing_ai", "schedule_post_dismount_probe_chain",
    }) do
        service[method] = function() end
    end
    service.set_bp_state = function(self, state) self.state = state end
    service.zoe_airborne_snapshot = function() return nil end
    return service
end

local function disable_lease_fixture(original)
    local service = finish_fixture()
    local shooter = { valid = true, address = "shooter", poison_reads = 0 }
    local flag = { value = original, read_failures = 0, write_failures = 0, reads = 0, writes = 0 }
    setmetatable(shooter, {
        __index = function(_, name)
            if name ~= "bIsDisableShootingTemporarily" then return nil end
            flag.reads = flag.reads + 1
            if flag.read_failures > 0 then
                flag.read_failures = flag.read_failures - 1
                error("injected flag read failure")
            end
            return flag.value
        end,
        __newindex = function(self, name, value)
            if name ~= "bIsDisableShootingTemporarily" then rawset(self, name, value); return end
            flag.writes = flag.writes + 1
            if flag.write_failures > 0 then
                flag.write_failures = flag.write_failures - 1
                error("injected flag write failure")
            end
            flag.value = value
        end,
    })
    shooter.ReleaseTrigger = function() end
    shooter.ChangeIsShooting = function() end
    shooter.IsShooting = function() return false end
    service.zoe = { valid = true, address = "zoe" }
    service.restore_zoe_shooter = nil
    service.stop_mounted_machinegun_fire = function() end
    service.movement_component = function() return nil end
    service.get_component = function(_, _, class)
        if class:find("Shooter", 1, true) then return shooter end
    end
    service.get_components = function(_, _, class)
        if class:find("Shooter", 1, true) then return { shooter } end
        return {}
    end
    return service, shooter, flag
end

test("foreign_true_baseline_preserved", function()
    local service, shooter, flag = disable_lease_fixture(true)
    equal(service:write_zoe_shooter_disabled(shooter, true), true, "pre-existing block is observed")
    equal(service.zoe_shooter_snapshot.disabled_owned, false, "ZSF did not write the existing true")
    equal(service:finish_session("foreign_baseline"), true, "ordinary finish remains available")
    equal(flag.value, true, "another owner's pre-existing disable is preserved")
    equal(flag.writes, 0, "cleanup performs no raw false write without ownership")
end)

test("absent_lease_does_not_clear_foreign_shooter", function()
    local service, _, flag = disable_lease_fixture(true)
    equal(service:finish_session("no_lease"), true, "an unowned finish completes")
    equal(flag.value, true, "a discovered Shooter alone grants no disable-write authority")
    equal(flag.writes, 0, "no lease means no raw flag write")
end)

for _, fault in ipairs({ "read", "write" }) do
    test("disable_" .. fault .. "_failure_retry_and_new_session", function()
        local service, shooter, flag = disable_lease_fixture(false)
        equal(service:write_zoe_shooter_disabled(shooter, true), true, "the original session owns its block")
        flag[fault .. "_failures"] = 1
        equal(service:finish_session("first_restore"), false, "a failed owned restore keeps cleanup pending")
        assert(service.zoe_shooter_snapshot ~= nil, "the failed owned lease survives")
        local reads, writes = flag.reads, flag.writes
        equal(service:finish_session("same_tick"), false, "same-tick retries are fenced")
        equal(flag.reads, reads, "same-tick retry reads no retained flag")
        equal(flag.writes, writes, "same-tick retry repeats no native write")
        service.tick_serial = service.tick_serial + 1
        equal(service:finish_session("next_tick"), true, "the next tick restores and finishes")
        equal(flag.value, false, "ordinary Zoe shooting is restored")
        equal(service.zoe_shooter_snapshot, nil, "successful restore consumes the lease")
        service.session_token = "new_session"
        equal(service:write_zoe_shooter_disabled(shooter, true), true, "resummon can acquire a fresh lease")
        equal(service:restore_zoe_shooter(), true, "the new session restores independently")
        equal(flag.value, false, "repeated sessions preserve the enabled baseline")
    end)
end

test("disable_retry_is_bounded", function()
    local service, shooter, flag = disable_lease_fixture(false)
    equal(service:write_zoe_shooter_disabled(shooter, true), true, "the mod owns the temporary block")
    flag.write_failures = 1000
    for _ = 1, 50 do
        service.tick_serial = service.tick_serial + 1
        equal(service:restore_zoe_shooter(), false, "permanent failure remains pending")
    end
    equal(service.zoe_shooter_snapshot.restore_attempts, 20, "existing dismount retry limit bounds dispatch")
    equal(flag.writes, 21, "one acquisition plus at most twenty restore writes")
    equal(flag.value, true, "failure cannot be reported as restored")
end)

test("retired_disable_lease_is_wrapper_free", function()
    local service, shooter = disable_lease_fixture(false)
    equal(service:write_zoe_shooter_disabled(shooter, true), true, "the old lifetime owns a block")
    service.root.actor_generation = service.root.actor_generation + 1
    shooter.poison = true
    equal(service:restore_zoe_shooter(), true, "the old lifetime retires without restoration")
    equal(shooter.poison_reads, 0, "not even IsValid inspects the retired component")
    equal(service.zoe_shooter_snapshot, nil, "no retired lease blocks the replacement")
end)

test("replacement_shooter_keeps_its_own_flag", function()
    local service, shooter, flag = disable_lease_fixture(false)
    equal(service:write_zoe_shooter_disabled(shooter, true), true, "the old component is owned")
    local replacement = { valid = true, address = "replacement", bIsDisableShootingTemporarily = true,
        ReleaseTrigger = function() end, ChangeIsShooting = function() end, IsShooting = function() return false end }
    service.get_component = function(_, _, class) if class:find("Shooter", 1, true) then return replacement end end
    service.get_components = function(_, _, class) if class:find("Shooter", 1, true) then return { replacement } end return {} end
    equal(service:finish_session("replacement"), true, "replacement discovery does not block cleanup")
    equal(flag.value, false, "the exact old owned component is restored")
    equal(replacement.bIsDisableShootingTemporarily, true, "the unowned replacement is not modified")
end)

test("recursive_finish_cleanup", function()
    local service = finish_fixture()
    local stops, nested = 0, nil
    service.stop_mounted_machinegun_fire = function(self)
        stops = stops + 1
        if stops == 1 then nested = self:finish_session("native_release_callback") end
    end
    equal(service:finish_session("outer"), true, "the outer finish completes")
    equal(nested, false, "a callback cannot synchronously enter finish cleanup again")
    equal(stops, 1, "native release and teardown run once")
end)

test("finish_error_does_not_latch", function()
    local service = finish_fixture()
    service.stop_mounted_machinegun_fire = function() error("injected cleanup failure") end
    local succeeded, failure = pcall(service.finish_session, service, "first")
    equal(succeeded, false, "the original error remains visible to the caller")
    assert(tostring(failure):find("injected cleanup failure", 1, true))
    service.stop_mounted_machinegun_fire = function() end
    equal(service:finish_session("retry"), true, "a later finish can retry after an exception")
end)

test("pending_getoff_does_not_latch", function()
    local service = finish_fixture()
    service.stop_mounted_machinegun_fire = function() end
    service.mounted_session = {}
    service.restore_passengers = function() return false end
    equal(service:finish_session("waiting"), false, "unconfirmed GetOff stays pending")
    service.restore_passengers = function(self) self.mounted_session = nil; return true end
    equal(service:finish_session("confirmed"), true, "the next confirmation is not blocked")
end)

assert(count > 0, "unknown selected case")
print("PASS p3_helicopter_shooter_lifetime_test cases=" .. count)
