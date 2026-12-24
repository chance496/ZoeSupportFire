package.path = "./?.lua;./?/init.lua;" .. package.path
local Bootstrap = require("zsf.bootstrap")
local Mock = require("tests.mocks.native_target_runtime_mock")

local EQUIP = "missile_salvo:equip_step"
local NEXT = "missile_salvo:next_pulse"
local TIMEOUT = "missile_salvo:shot_timeout"
local TERMINAL = "missile_salvo:burst_terminal"
local RESTORE = "missile_salvo:restore_step"
local SHOT = "/Script/Pal.PalShooterComponent:OnShootBullet"
local function eq(actual, expected, why)
    assert(actual == expected, why .. ": expected=" .. tostring(expected)
        .. " actual=" .. tostring(actual))
end
local function near(actual, expected, why)
    assert(type(actual) == "number" and math.abs(actual - expected) < 0.001,
        why .. ": expected=" .. tostring(expected) .. " actual=" .. tostring(actual))
end
local function fixture(sequence)
    local f = { now = 1000, writes = {}, actual_yaws = {}, logs = {}, stops = 0,
        target = { X = 200, Y = 200, Z = 300 },
        rotation = { Pitch = 12, Yaw = 180, Roll = -7 } }
    local api, mock = Mock.new({
        combat = { candidate_sources = { zoe_native_action = true }, target_present = false },
        distance_m = 20,
        weapon = { generate_immediately = true, generation_native_equips = true,
            missile_pull_shot_sequence = sequence },
    })
    f.mock = mock
    f.root = assert(Bootstrap.start({ api = api, environment = {},
        clock = function() return f.now end,
        sink = function(line) f.logs[#f.logs + 1] = line end,
    }).value)
    function f:invoke(key)
        local entry = assert(self.root.actions.entries[key], "missing " .. key)
        self.scheduled = true
        local result = mock:invoke(entry.handle)
        self.scheduled = false
        assert(result.ok, "scheduled action failed: " .. key)
    end
    for _ = 1, 6 do
        f:invoke(f.root.observation_key)
        if f.root.zoe.state == "PARTY_ZOE_DEPLOYED" then break end
    end
    f.actor = f.root.observation_context.zoe_actor
    function mock.objects.zoe_movement:StopMovementImmediately()
        f.stops = f.stops + 1
    end
    function f.actor:K2_GetActorRotation()
        if f.fail_read then error("rotation read failed") end
        return f.rotation
    end
    function f.actor:K2_SetActorRotation(rotation, teleport)
        assert(f.scheduled and not f.native_callback,
            "body rotation must happen at a scheduled pulse boundary")
        f.writes[#f.writes + 1] = { Pitch = rotation.Pitch, Yaw = rotation.Yaw,
            Roll = rotation.Roll, teleport = teleport }
        f.rotation = { Pitch = rotation.Pitch, Yaw = rotation.Yaw, Roll = rotation.Roll }
        return true
    end
    function mock.objects.target:K2_GetActorLocation() return f.target end
    -- A missile hunts the enemy nearest to this point. Her AI would move it along; it is paused.
    f.parameter = mock.objects.parameter_component
    f.parameter.OverrideTargetLocation = { X = -5000, Y = -5000, Z = -5000 }
    f.points = {}
    local original_hook = mock.invoke_hook
    function mock:invoke_hook(path, boundary, ...)
        local shot_callback = path == SHOT and boundary == "after"
        if shot_callback then
            f.native_callback = true
            f.actual_yaws[#f.actual_yaws + 1] = f.rotation.Yaw
            f.points[#f.points + 1] = f.parameter.OverrideTargetLocation
        end
        local result = original_hook(self, path, boundary, ...)
        if shot_callback then f.native_callback = false end
        return result
    end
    mock:set_target_present(true)
    mock:invoke_native_target("otomo_controller.AttackForEnemy")
    f:invoke("zsf_native_target_reserve")
    f.now = f.now + 6
    assert(f.root:observe_weapon_service(f.root.observation_context, "facing_test").ok)
    eq(#f.writes, 0, "reserving a salvo never rotates inside a native target hook")
    return f
end

-- Initial native pull can be delayed. Both a moving target and another native
-- rotation between attempts must be observed afresh before the actual retry.
do
    local f = fixture({ false, true, true, true, true })
    f:invoke(EQUIP)
    f:invoke(NEXT)
    near(f.rotation.Yaw, 0, "initial pulse faces the east target")
    local equip_stops = f.stops
    eq(#f.actual_yaws, 0, "the first native pull has not fired yet")
    f.target = { X = 100, Y = 400, Z = 300 }
    f.rotation.Yaw = -70
    f:invoke(TIMEOUT)
    near(f.actual_yaws[1], 90, "retry corrects a native overwrite and moving target")
    local positions = {
        { X = 0, Y = 200, Z = 900, yaw = 180 },
        { X = 100, Y = 0, Z = -50, yaw = -90 },
        { X = 200, Y = 200, Z = 300, yaw = 0 },
    }
    for index, target in ipairs(positions) do
        f.target = target
        f.rotation.Yaw = 47
        f:invoke(NEXT)
        near(f.actual_yaws[index + 1], target.yaw, "each actual shot follows current target")
        for _, axis in ipairs({ "X", "Y", "Z" }) do
            near(f.points[index + 1][axis], target[axis], "the missile is sent to where it is now")
        end
    end
    eq(#f.writes, 5, "one write per bounded pulse attempt includes the first retry")
    eq(f.stops, equip_stops, "firing attempts never clear movement or knockback velocity")
    for _, write in ipairs(f.writes) do
        eq(write.Pitch, 12, "pitch is preserved")
        eq(write.Roll, -7, "roll is preserved")
        eq(write.teleport, false, "body turn does not teleport physics")
    end
    f:invoke(TERMINAL)
    f:invoke(RESTORE)
    eq(f.root.missile_salvo.last_terminal, "COMPLETED", "four actual shots complete")
    eq(#f.writes, 5, "release never restores an obsolete pre-salvo yaw")
    assert(f.root:teardown("facing_moving_target").ok)
end

-- Reflected getters can reenter lifecycle hooks between the first guard and
-- the write. Retire without accessing the old binding or rotating after recall.
for _, mode in ipairs({ "recall", "helicopter", "actor_identity" }) do
    local f = fixture()
    f:invoke(EQUIP)
    f:invoke(NEXT)
    local before, pulls = #f.writes, f.mock.missile_pull_requests
    function f.actor:K2_GetActorRotation()
        if mode == "recall" then
            f.root.missile_salvo_service:on_zoe_recalled({ deployment_serial = 3 })
        elseif mode == "actor_identity" then
            f.root.zoe.actor_address = "999999"
        else
            f.root.helicopter_service.state = "APPROACHING"
        end
        return f.rotation
    end
    f:invoke(NEXT)
    eq(#f.writes, before, mode .. " during a reflected read prevents the yaw write")
    if mode == "recall" then
        eq(f.mock.missile_pull_requests, pulls, "reentrant recall prevents a cached weapon pull")
    end
    assert(f.root:teardown("facing_reentrant_" .. mode).ok)
end

-- A missing/malformed/friendly target or reflection failure cannot turn Zoe
-- toward an unverified object, or prevent the existing atomic four-shot tail.
for _, mode in ipairs({ "friendly", "missing", "wrong_target", "nonfinite", "rotation_read" }) do
    local f = fixture()
    f:invoke(EQUIP)
    f:invoke(NEXT)
    local before = #f.writes
    f.parameter.OverrideTargetLocation = nil
    if mode == "friendly" then f.root.combat.target_verdict = "DENY"
    elseif mode == "missing" then f.root.combat.selected_target_object = nil
    elseif mode == "wrong_target" then f.root.combat.selected_target_address = "999999"
    elseif mode == "nonfinite" then f.target.X = 0 / 0
    else f.fail_read = true end
    for _ = 1, 3 do f:invoke(NEXT) end
    eq(#f.writes, before, mode .. " does not write body rotation")
    eq(f.parameter.OverrideTargetLocation, nil, mode .. " sends no missile there")
    f:invoke(TERMINAL)
    f:invoke(RESTORE)
    eq(f.root.missile_salvo.shots_fired_total, 4, mode .. " preserves four actual confirmations")
    local warnings = 0
    for _, line in ipairs(f.logs) do
        if line:find("event=missile_salvo_facing_skipped", 1, true) then warnings = warnings + 1 end
    end
    eq(warnings, 1, mode .. " repeats one bounded diagnostic per cause")
    assert(f.root:teardown("facing_" .. mode).ok)
end

-- A same-address claim is insufficient if the recorded actor changed, and
-- native recall or helicopter takeover must never run a late yaw write.
for _, mode in ipairs({ "wrong_actor", "stale_token", "quarantine", "dodge", "helicopter", "recall" }) do
    local f = fixture()
    f:invoke(EQUIP)
    f:invoke(NEXT)
    local record = f.root.missile_salvo_service.record
    local before = #f.writes
    if mode == "wrong_actor" then
        record.zoe_actor = f.mock.objects.target
    elseif mode == "stale_token" then
        record.token.runtime_generation = -1
    elseif mode == "quarantine" then
        f.root.zoe.context_quarantined = true
    elseif mode == "dodge" then
        f.root.dodge_counter_service.is_rolling = function() return true end
    elseif mode == "helicopter" then
        f.root.helicopter_service.state = "APPROACHING"
    else
        f.root.missile_salvo_service:on_zoe_recalled({ deployment_serial = 3 })
    end
    f:invoke(NEXT)
    eq(#f.writes, before, mode .. " prevents a late body turn")
    assert(f.root:teardown("facing_guard_" .. mode).ok)
end

-- Even the pathological successful fourth attempt of every shot is bounded
-- by the existing sequencer; no new timer or rotation loop is introduced.
do
    local sequence = {}
    for attempt = 1, 16 do sequence[attempt] = attempt % 4 == 0 end
    local f = fixture(sequence)
    f:invoke(EQUIP)
    f:invoke(NEXT)
    for shot = 1, 4 do
        for _ = 1, 3 do f:invoke(TIMEOUT) end
        if shot < 4 then f:invoke(NEXT) end
    end
    eq(#f.writes, 16, "at most sixteen existing bounded attempts write yaw")
    f:invoke(TERMINAL)
    f:invoke(RESTORE)
    eq(f.root.missile_salvo.shots_fired_total, 4, "retry budget still counts only actual shots")
    assert(f.root:teardown("facing_bounded_retries").ok)
end

print("P2_SALVO_PULSE_FACING_TEST PASS moving_target=true target_point=true first_retry=true "
    .. "identity_guards=true native_hook_writes=0 read_failure_atomic=true "
    .. "recall_helicopter_guards=true max_attempts=16")
