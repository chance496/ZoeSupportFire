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
    function ue:fname(name)
        return Result.ok(name, "fname", "test")
    end
    function ue:method(object, name, _, ...)
        if not self:is_valid(object).ok then return Result.err("invalid", name, "test") end
        local called, value = pcall(object[name], object, ...)
        return called and Result.ok(value, name, "test") or Result.err("failed", name, "test")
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

-- Zoe with two weapon components, whose flags are noted by name.
local function armed_fixture()
    local service, root, shooter, calls = fixture()
    local second = { valid = true, address = "second", poison_reads = 0 }
    for _, one in ipairs({ shooter, second }) do
        one.shoot, one.aim = {}, {}
        function one:SetDisableShootFlag(flag, disabled) self.shoot[flag] = disabled end
        function one:SetDisableAimFlag(flag, disabled) self.aim[flag] = disabled end
        one.ReleaseTrigger = one.ReleaseTrigger or function() end
        one.ChangeIsShooting = one.ChangeIsShooting or function() end
        one.IsShooting = one.IsShooting or function() return false end
    end
    service.zoe = { valid = true, address = "zoe" }
    service.player = { valid = true, address = "player" }
    service.get_components = function() return { shooter, second } end
    return service, root, shooter, second, calls
end

local ZOE_FLAG = "ZSFHelicopterMountedBaseWeapon"

test("block_and_release", function()
    local service, _, shooter, second = armed_fixture()
    shooter.shoot.Foreign, shooter.aim.Foreign = true, true
    equal(service:block_weapon("zoe", "test"), true, "her weapon is blocked")
    for _, one in ipairs({ shooter, second }) do
        equal(one.shoot[ZOE_FLAG], true, "she cannot shoot")
        equal(one.aim[ZOE_FLAG], true, "her aim does not slow her down")
    end
    service:release_weapon("zoe", "test")
    for _, one in ipairs({ shooter, second }) do
        equal(one.shoot[ZOE_FLAG], false, "she can shoot again")
        equal(one.aim[ZOE_FLAG], false, "she can aim again")
    end
    equal(shooter.shoot.Foreign, true, "another block of the same weapon stays")
    equal(shooter.aim.Foreign, true, "and so does another block of her aim")
    equal(next(service.blocked_weapons.zoe), nil, "nothing is left to release")
    shooter.shoot[ZOE_FLAG] = nil
    service:release_weapon("zoe", "again")
    equal(shooter.shoot[ZOE_FLAG], nil, "what is not blocked is not touched")
end)

-- The player's trigger and aim are their own: only shooting is blocked, with a flag of its own.
test("weapon_of_the_player", function()
    local service, _, shooter, second = armed_fixture()
    shooter.ReleaseTrigger = function() error("the trigger is not touched") end
    shooter.SetDisableAimFlag = function() error("the aim is not touched") end
    equal(service:block_weapon("player", "test"), true, "the player's weapon is blocked")
    equal(shooter.shoot.ZSFHelicopterMounted, true, "with a flag of its own")
    equal(shooter.shoot[ZOE_FLAG], nil, "and not with that of Zoe")
    -- The game took the flag away or gave the player another weapon component.
    shooter.shoot.ZSFHelicopterMounted, second.shoot.ZSFHelicopterMounted = false, false
    service.get_components = function() return { shooter } end
    equal(service:block_weapon("player", "again"), true, "it is blocked again")
    equal(shooter.shoot.ZSFHelicopterMounted, true, "half a second later at the latest")
    second.shoot.ZSFHelicopterMounted = true
    service:release_weapon("player", "test")
    equal(shooter.shoot.ZSFHelicopterMounted, false, "the player can shoot again")
    equal(second.shoot.ZSFHelicopterMounted, false, "with the earlier component as well")
    equal(service:block_weapon("player", "test"), true, "a second ride blocks it again")
    service.get_components = function() return {} end
    equal(service:block_weapon("player", "test"), false, "without a weapon nothing is blocked")
end)

-- Whatever happens during the call: a weapon that may be blocked is released in the end.
for _, fault in ipairs({ "recalled_during_block", "failed_release", "recalled_after_failure" }) do
    test("never_blocked_for_good_" .. fault, function()
        local service, root, shooter, second = armed_fixture()
        local set = shooter.SetDisableShootFlag
        if fault == "recalled_during_block" then
            shooter.SetDisableShootFlag = function(self, ...)
                set(self, ...)
                root.deployment_serial = root.deployment_serial + 1
            end
            equal(service:block_weapon("zoe", fault), false, "the caller stops")
            equal(second.shoot[ZOE_FLAG], nil, "the next weapon is not touched")
            shooter.SetDisableShootFlag = set
        else
            equal(service:block_weapon("zoe", fault), true, "her weapon is blocked")
            shooter.SetDisableShootFlag = function() error("injected") end
            service:release_weapon("zoe", fault)
            equal(shooter.shoot[ZOE_FLAG], true, "it could not be released")
            equal(second.shoot[ZOE_FLAG], false, "the other one is released all the same")
            shooter.SetDisableShootFlag = set
            if fault == "recalled_after_failure" then
                service:empty_deployment_fields()
                service.zoe = { valid = true, address = "zoe" }
            end
        end
        service:release_weapon("zoe", "next_time")
        equal(shooter.shoot[ZOE_FLAG], false, "she can shoot again")
        equal(next(service.blocked_weapons.zoe), nil, "nothing is left to release")
    end)
end

-- A call into the game that ends the deployment. What was known before is not looked at again.
for _, route in ipairs({ "quiesce", "block", "release" }) do
    test("caller_retirement_" .. route, function()
        local service, root, shooter, second = armed_fixture()
        local method = route == "release" and "SetDisableShootFlag" or "ReleaseTrigger"
        service.blocked_weapons.zoe = route == "release" and { shooter = shooter } or {}
        shooter[method] = function(self)
            root.deployment_serial = root.deployment_serial + 1
            self.poison, second.poison = true, true
        end
        if route == "quiesce" then
            equal(service:quiesce_all_zoe_shooter_triggers("retired"), false, "the caller stops")
        elseif route == "block" then
            equal(service:block_weapon("zoe", "retired"), false, "the caller stops")
        else
            service:release_weapon("zoe", "retired")
        end
        equal(shooter.poison_reads, 0, "the weapon is not looked at again")
        equal(second.poison_reads, 0, "and neither is the next one")
    end)
end

local function finish_fixture()
    local service, root = fixture()
    root.active = false
    service.zoe = nil
    for _, method in ipairs({
        "set_partner_toggle_ui_state", "start_ride_components",
        "restore_mounted_aim_speed_override", "restore_mounted_camera_framing",
        "restore_zoe_camera_collision",
        "destroy_session_ride_marker", "stop_propeller_sound",
        "watch_weapon_after_ride",
    }) do
        service[method] = function() end
    end
    service.set_bp_state = function(self, state) self.state = state end
    service.zoe_airborne_snapshot = function() return nil end
    return service
end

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
