package.path = "./?.lua;./?/init.lua;" .. package.path

local MissileSalvo = require("zsf.combat.missile_salvo")
local UE = require("zsf.ue")

local function eq(actual, expected, why)
    assert(actual == expected, why .. ": expected=" .. tostring(expected)
        .. " actual=" .. tostring(actual))
end

local function fixture()
    local state = { flags = {}, calls = 0, logs = {}, reads = 0, info = true }
    local movement = { address = "202" }
    function movement:IsValid() return true end
    function movement:GetAddress() return self.address end
    function movement:SetMoveDisableFlag(flag, disabled)
        state.calls = state.calls + 1
        if not disabled and state.fail_release then error("release failed") end
        state.flags[flag] = disabled
        if disabled and state.partial_acquire then error("partial write") end
    end
    function movement:IsMoveDisabled()
        for _, disabled in pairs(state.flags) do
            if disabled then return true end
        end
        return false
    end
    function movement:SetBlowVelocityDisableFlag() end
    function movement:SetLeanBackDisableFlag() end
    local actions = { tick = true }
    local function action_named(name)
        local class = { IsValid = function() return true end,
            GetFullName = function() return name end }
        return { IsValid = function() return true end,
            GetClass = function() return class end }
    end
    function actions:IsValid() return true end
    function actions:IsComponentTickEnabled() return self.tick end
    function actions:SetComponentTickEnabled(value) self.tick = value end
    function actions:GetCurrentAction_BP() return action_named("Class /Mock/AIReaction") end
    local npc_actions = { IsValid = function() return true end }
    function npc_actions:GetCurrentAction() return action_named("Class /Mock/NPCStep") end
    local controller = { ActionsComp = actions }
    function controller:IsValid() return true end
    local actor = { address = "101" }
    function actor:IsValid() return true end
    function actor:GetAddress() return self.address end
    function actor:GetCharacterMovement()
        if not state.movement_gap then return movement end
    end
    function actor:GetController() return controller end
    function actor:GetActionComponent() return npc_actions end
    function actor:GetVelocity()
        state.reads = state.reads + 1
        if state.bad_probe then error("velocity unreadable") end
        return { X = 3, Y = 4, Z = 0 }
    end
    function actor:K2_GetActorRotation() return { Yaw = 180 } end
    function actor:K2_GetActorLocation() return { X = 0, Y = 0, Z = 0 } end
    local target = {}
    function target:IsValid() return true end
    function target:GetAddress() return "303" end
    function target:K2_GetActorLocation() return { X = 100, Y = 0, Z = 0 } end
    local shooter = {}
    function shooter:IsValid() return true end
    function shooter:GetTargetDirection() return { X = 1, Y = 0, Z = 0 } end
    local logger = {
        is_enabled = function() return state.info end,
        emit = function(_, _, event, fields)
            state.logs[#state.logs + 1] = { event = event, fields = fields }
        end,
    }
    local root = {
        deployment_serial = 1, runtime_generation = 1, actor_generation = 1,
        zoe = { actor_address = "101", context_authorized = true },
        missile_salvo_actor = actor, observation_context = { zoe_actor = actor },
        combat = {
            selected_target_address = "303", selected_target_object = target,
            target_runtime_generation = 1, target_actor_generation = 1,
            target_deployment_serial = 1, target_verdict = "ALLOW",
        },
    }
    local ue = UE.new({ FindOrAddFName = function(name) return name end })
    local service = MissileSalvo.new(root, ue, logger)
    state.root, state.service, state.actor, state.movement = root, service, actor, movement
    state.ue, state.logger, state.shooter = ue, logger, shooter
    function state:acquire()
        service:acquire_protection(actor)
        return service:acquire_move_hold(actor)
    end
    return state
end

-- Acquisition is bounded; a partially successful native setter is rolled back.
do
    local f = fixture()
    f.partial_acquire = true
    eq(f:acquire(), false, "partial setter reports failed acquisition")
    eq(f.flags.ZSFMissileSalvo, false, "partial write is rolled back immediately")
    eq(f.service.protection.move_owned, false, "successful rollback drops ownership")
    f.service:acquire_move_hold(f.actor)
    eq(f.calls, 2, "equip does not repeatedly acquire a failed flag")
end

-- Failed rollback retains ownership until a terminal, with external keys intact.
do
    local f = fixture()
    f.partial_acquire, f.fail_release = true, true
    f.flags.ExternalMod = true
    eq(f:acquire(), false, "partial acquire and rollback failure")
    eq(f.service.protection.move_owned, true, "failed rollback retains responsibility")
    f.fail_release = false
    f.service:clear("failed_equip")
    eq(f.flags.ZSFMissileSalvo, false, "live failure clear releases partial hold")
    eq(f.flags.ExternalMod, true, "failure cleanup preserves external owner")
end

-- A failed normal release keeps only exact scalar identities, then retries on
-- an existing confirmed-context boundary without introducing a timer.
do
    local f = fixture()
    assert(f:acquire())
    f.fail_release = true
    f.service:release_protection()
    local lease = f.service.protection_dirty_lease
    eq(lease.move_owned, true, "release failure retains a scalar lease")
    eq(lease.movement, nil, "release failure retains no movement wrapper")
    f.service:authorize_context(f.root.observation_context)
    eq(f.service.protection_dirty_lease.move_owned, true, "repeated failure remains owned")
    f.fail_release = false
    f.service:authorize_context(f.root.observation_context)
    eq(f.flags.ZSFMissileSalvo, false, "confirmed owner releases recovered setter")
    eq(f.service.protection_dirty_lease, nil, "successful retry consumes lease")
end

-- Native recall/UNKNOWN and live reload cannot read an expired cached wrapper.
for _, boundary in ipairs({ "recall", "quarantine", "reload" }) do
    local f = fixture()
    assert(f:acquire())
    local poison_reads = 0
    local poison = setmetatable({}, { __index = function()
        poison_reads = poison_reads + 1
        error("expired protection wrapper")
    end })
    f.service.protection.movement = poison
    f.service.protection.flag = poison
    if boundary == "recall" then
        f.service:on_zoe_recalled({ reason = "recall", deployment_serial = 2 })
    elseif boundary == "quarantine" then
        f.service:on_context_quarantined({ reason = "unknown" })
    else
        f.service:clear("reload", { discard_uobjects = true })
        local new_root = {
            pending_salvo_move_release = f.root.pending_salvo_move_release,
            zoe = f.root.zoe, deployment_serial = 2,
        }
        f.service = MissileSalvo.new(new_root, f.ue, f.logger)
        eq(new_root.pending_salvo_move_release, nil, "constructor consumes reload handoff")
    end
    eq(poison_reads, 0, boundary .. " cleanup is scalar only")
    eq(f.flags.ZSFMissileSalvo, true, boundary .. " defers native cleanup until confirmation")
    f.service:authorize_context({ zoe_actor = f.actor })
    eq(f.flags.ZSFMissileSalvo, false, boundary .. " releases exact confirmed component")
    eq(poison_reads, 0, boundary .. " repair never touches expired wrapper")
end

-- Missing or changed identity never grants access to a replacement actor.
for _, replacement in ipairs({ "actor", "context_actor", "movement", "gap" }) do
    local f = fixture()
    assert(f:acquire())
    f.service:on_context_quarantined({ reason = "unknown" })
    local calls = f.calls
    if replacement == "actor" then
        f.root.zoe.actor_address, f.actor.address = "999", "999"
    elseif replacement == "context_actor" then
        f.actor.address = "999"
    elseif replacement == "movement" then
        f.movement.address = "999"
    else
        f.movement_gap = true
    end
    f.service:authorize_context(f.root.observation_context)
    eq(f.calls, calls, replacement .. " does not clear an unconfirmed component")
    if replacement == "gap" then
        eq(f.service.protection_dirty_lease.move_owned, true, "temporary gap retains cleanup")
        f.movement_gap = false
        f.service:authorize_context(f.root.observation_context)
        eq(f.flags.ZSFMissileSalvo, false, "same component returning is cleaned")
    else
        eq(f.service.protection_dirty_lease, nil, "replacement retires old identity")
    end
end

do
    local f = fixture()
    assert(f:acquire())
    f.service:on_context_quarantined({ reason = "unknown" })
    f.service:authorize_context(nil)
    eq(f.service.protection_dirty_lease.move_owned, true,
        "absent context does not silently discard pending movement cleanup")
end

for _, field in ipairs({ "map_loading", "map_retirement_active" }) do
    local f = fixture()
    assert(f:acquire())
    f.root[field] = true
    f.service:clear("map_retirement", { discard_uobjects = true })
    eq(f.root.pending_salvo_move_release, nil, "map retirement never carries a move lease")
    eq(f.service.protection_dirty_lease, nil, "retired world has no cleanup debt")
end

-- An idle handoff can still carry a failed terminal release from the same actor.
do
    local f = fixture()
    assert(f:acquire())
    f.fail_release = true
    f.service:release_protection()
    f.fail_release = false
    f.flags.Helicopter = true
    f.service:quiesce_for_helicopter("handoff")
    eq(f.flags.ZSFMissileSalvo, false, "helicopter handoff retries the pending own flag")
    eq(f.flags.Helicopter, true, "helicopter movement ownership remains intact")
end

do
    local f = fixture()
    assert(f:acquire())
    f.service.record = { zoe_actor = f.actor, triggered = true,
        shots_fired = 1, started_at = 1, weapon_mutated = false, serial = 1 }
    f.flags.Helicopter = true
    f.service:quiesce_for_helicopter("mid_salvo_handoff")
    eq(f.service.record, nil, "active salvo is retired for helicopter handoff")
    eq(f.flags.ZSFMissileSalvo, false, "active salvo releases its own movement hold")
    eq(f.flags.Helicopter, true, "active salvo release leaves helicopter key intact")
end

-- Four actual-shot samples distinguish backwards body aim from shooter aim.
do
    local f = fixture()
    assert(f:acquire())
    local record = { serial = 1, zoe_actor = f.actor, shooter = f.shooter }
    local before = #f.logs
    for shot = 1, 5 do
        record.shots_fired = shot
        f.service:emit_motion_probe(record)
        f.service:emit_motion_probe(record)
    end
    eq(#f.logs - before, 4, "diagnostics cap at four confirmed-shot samples")
    local fields = f.logs[#f.logs].fields
    eq(fields.speed_cm_s, 5, "velocity magnitude is reported")
    eq(fields.velocity_x, 3, "horizontal velocity X is reported")
    eq(fields.velocity_y, 4, "horizontal velocity Y is reported")
    eq(fields.velocity_z, 0, "vertical velocity is distinguished from horizontal speed")
    eq(fields.body_yaw, 180, "body rotation is observed")
    eq(fields.body_target_angle_deg, -180, "behind-target body angle is reported")
    eq(fields.facing_dot, -1, "body points away from enemy")
    eq(fields.shooter_target_dot, 1, "shooter target direction is separately aligned")
    eq(fields.shooter_direction_status, "ok", "successful nonzero direction is identified")
    eq(fields.ai_action_class, "Class /Mock/AIReaction", "AI action owner is identified")
    eq(fields.npc_action_class, "Class /Mock/NPCStep", "NPC movement action is identified")
    eq(fields.move_disabled, true, "sample reports actual movement aggregate")
    eq(fields.actions_tick, true, "sample reports running AI evaluation")
    f.info = false
    record.motion_probe_shot, record.shots_fired = nil, 1
    local reads = f.reads
    f.service:emit_motion_probe(record)
    eq(f.reads, reads, "INFO-off adds no diagnostic object reads")
    f.info, f.bad_probe = true, true
    f.service:emit_motion_probe(record)
    eq(f.logs[#f.logs].fields.speed_cm_s, "unreadable", "read failure is diagnostic only")
    function f.shooter:GetTargetDirection() return { X = 0, Y = 0, Z = 0 } end
    record.motion_probe_shot = nil
    f.service:emit_motion_probe(record)
    eq(f.logs[#f.logs].fields.shooter_direction_status, "zero_xy",
        "valid zero direction differs from failed reflection")
    eq(f.logs[#f.logs].fields.shooter_target_dot, "unreadable",
        "zero direction does not fabricate a facing dot")
    function f.shooter:GetTargetDirection() error("direction unreadable") end
    record.motion_probe_shot = nil
    f.service:emit_motion_probe(record)
    eq(f.logs[#f.logs].fields.shooter_direction_status, "dispatch_failed",
        "failed direction getter has a distinct diagnostic")
    assert(f.logs[#f.logs].fields.shooter_direction_error:find("direction unreadable", 1, true),
        "diagnostic preserves the bounded native getter failure")
end

print("P2_SALVO_MOVE_HOLD_TEST PASS partial_write=true failed_release=true "
    .. "recall=true quarantine=true reload=true identity_guards=true "
    .. "foreign_flags=true bounded_motion_samples=4")
