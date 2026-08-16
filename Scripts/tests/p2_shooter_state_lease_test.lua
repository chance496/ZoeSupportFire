package.path = "./?.lua;./?/init.lua;" .. package.path

local ShooterStateLease = require("zsf.combat.shooter_state_lease")
local UE = require("zsf.ue")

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

local function direction_equal(actual, expected, message)
    assert_true(type(actual) == "table", message or "direction missing")
    for _, key in ipairs({ "X", "Y", "Z" }) do
        assert_equal(actual[key], expected[key], message or key)
    end
end

local function fixture()
    local counters = {
        actor_sets = 0,
        control_sets = 0,
        target_sets = 0,
        request_sets = 0,
        aiming_sets = 0,
        resets = 0,
        starts = 0,
        ends = 0,
    }
    local controller = {
        valid = true,
        rotation = { Pitch = 4.0, Yaw = 5.0, Roll = 6.0 },
    }
    function controller:IsValid() return self.valid end
    function controller:GetControlRotation() return self.rotation end
    function controller:SetControlRotation(value)
        counters.control_sets = counters.control_sets + 1
        self.rotation = value
    end

    local actor = {
        valid = true,
        rotation = { Pitch = 1.0, Yaw = 2.0, Roll = 3.0 },
    }
    function actor:IsValid() return self.valid end
    function actor:GetController() return controller end
    function actor:K2_GetActorRotation() return self.rotation end
    function actor:K2_SetActorRotation(value)
        counters.actor_sets = counters.actor_sets + 1
        self.rotation = value
        return true
    end

    local shooter = {
        valid = true,
        target = { X = 1.0, Y = 0.0, Z = 0.0 },
        request = false,
        request_priority = 7,
        aiming = false,
        aiming_priority = 8,
    }
    function shooter:IsValid() return self.valid end
    function shooter:GetTargetDirection() return self.target end
    function shooter:SetTargetDirection(value)
        counters.target_sets = counters.target_sets + 1
        self.target = value
    end
    function shooter:IsRequestAiming() return self.request end
    function shooter:GetRequestAimingPriority() return self.request_priority end
    function shooter:SetRequestAiming(priority, value)
        counters.request_sets = counters.request_sets + 1
        self.request_priority = priority
        self.request = value
    end
    function shooter:IsAiming() return self.aiming end
    function shooter:GetAimingPriority() return self.aiming_priority end
    function shooter:SetAiming(priority, value)
        counters.aiming_sets = counters.aiming_sets + 1
        self.aiming_priority = priority
        self.aiming = value
    end
    function shooter:SetOverrideRotationFlags()
        self.override = true
    end
    function shooter:ResetOverrideRotationFlags()
        counters.resets = counters.resets + 1
        self.override = false
    end
    function shooter:StartAim()
        counters.starts = counters.starts + 1
    end
    function shooter:EndAim()
        counters.ends = counters.ends + 1
    end

    return UE.new({}), actor, controller, shooter, counters
end

do
    local ue, actor, _, shooter, counters = fixture()
    local captured = ShooterStateLease.capture(ue, actor, shooter)
    assert_true(captured.ok, "empty lease capture")
    assert_true(captured.value:restore("no_writes").ok, "empty lease restore")
    assert_equal(counters.actor_sets, 0,
        "an untouched mounted lease cannot rotate the actor")
    assert_equal(counters.control_sets, 0,
        "an untouched mounted lease cannot rotate the controller")
    assert_equal(counters.target_sets, 0,
        "an untouched mounted lease cannot rewrite shooter direction")
end

do
    local ue, actor, controller, shooter, counters = fixture()
    local original_target = shooter.target
    local lease = assert(ShooterStateLease.capture(ue, actor, shooter).value)
    assert_true(lease:set_target_direction(
        { X = 0.0, Y = 1.0, Z = 0.0 }).ok)
    assert_true(lease:set_request_aiming(0, true).ok)
    assert_true(lease:set_aiming(0, true).ok)
    assert_true(lease:set_override_rotation_flags(true, false).ok)
    assert_true(lease:start_aim().ok)
    local restored = lease:restore("owned_values_unchanged")
    assert_true(restored.ok, "owned state restoration")
    assert_equal(counters.actor_sets, 0,
        "shooter lease never rotates the actor")
    assert_equal(counters.control_sets, 0,
        "shooter lease never rotates the controller")
    direction_equal(shooter.target, original_target,
        "target direction restored")
    assert_equal(shooter.request, false, "request aiming restored")
    assert_equal(shooter.request_priority, 7,
        "request aiming priority restored")
    assert_equal(shooter.aiming, false, "aiming restored")
    assert_equal(shooter.aiming_priority, 8, "aiming priority restored")
    assert_equal(counters.resets, 1, "owned override flags reset once")
    assert_equal(counters.ends, 1, "owned aim lifecycle ended once")
    assert_equal(lease.set_actor_rotation, nil,
        "actor rotation is not part of the lease contract")
    assert_equal(lease.set_control_rotation, nil,
        "control rotation is not part of the lease contract")
end

do
    local ue, actor, _, shooter, counters = fixture()
    local lease = assert(ShooterStateLease.capture(ue, actor, shooter).value)
    assert_true(lease:set_target_direction(
        { X = 0.0, Y = 1.0, Z = 0.0 }).ok)
    assert_true(lease:set_override_rotation_flags(true, false).ok)
    shooter.target = { X = 0.0, Y = 0.0, Z = 1.0 }
    assert_true(lease:restore("external_owner_won").ok,
        "externally changed state is a successful no-op")
    direction_equal(shooter.target, { X = 0.0, Y = 0.0, Z = 1.0 },
        "external target direction must survive lease teardown")
    assert_equal(counters.target_sets, 1,
        "teardown cannot rewrite a value no longer owned by the mod")
    assert_equal(counters.resets, 0,
        "write-only override flags are not reset after ownership is lost")
end

print("PASS p2_shooter_state_lease_test")
