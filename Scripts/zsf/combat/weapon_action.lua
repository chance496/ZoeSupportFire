local Result = require("zsf.result")
local WeaponIdentity = require("zsf.combat.weapon_identity")

local WeaponAction = {}
WeaponAction.__index = WeaponAction

WeaponAction.STATES = {
    DORMANT = "DORMANT",
    WAITING_FOR_CAN_SHOOT = "WAITING_FOR_CAN_SHOOT",
    WAITING_FOR_NEXT_PULL = "WAITING_FOR_NEXT_PULL",
    WAITING_FOR_RELEASE = "WAITING_FOR_RELEASE",
    WAITING_FOR_SHOT = "WAITING_FOR_SHOT",
}

local OWNER = "WEAPON_ACTION"
local HOOK_KEY = "p2_weapon_shot_boundary"
local HOOK_PATH = "/Script/Pal.PalShooterComponent:OnShootBullet"
local MAX_CAN_SHOOT_SAMPLES = 8
local MAX_SHOT_SAMPLES = 8
local MISSILE_PULSE_INTERVAL_MS = 450
local PULSE_KEY_PREFIX = "p2_missile_burst_pulse:"
local ID = WeaponIdentity.STATUS

local SUPPORTED = {
    [ID.MISSILE_LAUNCHER] = true,
}

local function exact_boolean(value)
    return type(value) == "boolean", "expected an exact boolean"
end

local function valid_shot_count(value)
    return type(value) == "number"
        and value >= 1
        and value <= 4
        and value == math.floor(value)
end

function WeaponAction:stable_address(object, operation)
    local first = self.ue:address(object)
    local second = self.ue:address(object)
    if not first.ok or not second.ok then
        return Result.err("weapon_action_address_unavailable", operation, operation)
    end
    local first_text = tostring(first.value)
    local second_text = tostring(second.value)
    if first_text ~= second_text then
        return Result.err(
            "weapon_action_address_unstable",
            first_text .. " -> " .. second_text,
            operation
        )
    end
    return Result.ok(first_text, "weapon_action_address_stable", operation)
end

function WeaponAction.new(root, ue, logger, hooks, actions)
    root.weapon_action = {
        action_id = nil,
        completed_actions = 0,
        last_terminal_action_id = nil,
        last_terminal_shot_observed = false,
        last_terminal_shots_observed = 0,
        last_terminal_shots_required = 0,
        last_terminal = "NONE",
        last_terminal_weapon = nil,
        owner = nil,
        owner_count = 0,
        pulse_requests = 0,
        pull_requests = 0,
        release_requests = 0,
        shot_events = 0,
        shots_observed = 0,
        shots_required = 0,
        state = WeaponAction.STATES.DORMANT,
        terminal_serial = 0,
        weapon = nil,
    }
    return setmetatable({
        actions = actions,
        hooks = hooks,
        logger = logger,
        record = nil,
        root = root,
        ue = ue,
    }, WeaponAction)
end

function WeaponAction:start()
    local state = self.root.weapon_action
    if state.active == true then
        return Result.ok(false, "weapon_action_already_started", "weapon_action_start")
    end
    local boundary = self.ue:static_find(HOOK_PATH)
    if not boundary.ok then
        return Result.err(
            "shot_boundary_unavailable",
            boundary.message or boundary.code,
            "weapon_action_start",
            { cause = boundary }
        )
    end
    local registered = self.hooks:register_hook(
        HOOK_KEY,
        HOOK_PATH,
        nil,
        function(shooter)
            return self:on_shot(shooter)
        end
    )
    if not registered.ok then
        return registered
    end
    state.active = true
    self.logger:emit("INFO", "weapon_action_started", {
        boundary = HOOK_PATH,
        owner = OWNER,
        supported = "MISSILE_LAUNCHER",
    })
    return Result.ok(true, "weapon_action_started", "weapon_action_start")
end

function WeaponAction:core_current(record)
    if self.root.active ~= true
        or type(record) ~= "table"
        or self.record ~= record
        or record.runtime_generation ~= self.root.runtime_generation
        or record.actor_generation ~= self.root.actor_generation
        or self.root.weapon_action.action_id ~= record.action_id
        or self.root.weapon_action.owner ~= OWNER
        or self.root.weapon_action.owner_count ~= 1
    then
        return Result.err("stale_weapon_action", "action ownership differs", "weapon_action_validate")
    end
    return Result.ok(true, "weapon_action_current", "weapon_action_validate")
end

function WeaponAction:target_current(record)
    local current = self:core_current(record)
    if not current.ok then
        return current
    end
    local combat = self.root.combat
    if type(combat) ~= "table"
        or combat.target_epoch ~= record.target_epoch
        or tostring(combat.selected_target_address or "none")
            ~= record.target_address
    then
        return Result.err("stale_weapon_action_target", "target differs", "weapon_action_validate")
    end
    return current
end

function WeaponAction:release(record, reason)
    if record == nil or record.released == true then
        return Result.ok(false, "weapon_action_already_released", "weapon_action_release")
    end
    if record.runtime_generation ~= self.root.runtime_generation
        or record.actor_generation ~= self.root.actor_generation
    then
        record.released = true
        return Result.ok(
            false,
            "stale_weapon_release_skipped",
            "weapon_action_release"
        )
    end
    local valid = self.ue:is_valid(record.shooter)
    if not valid.ok then
        record.released = true
        return Result.ok(
            false,
            "invalid_weapon_release_skipped",
            "weapon_action_release"
        )
    end
    local released = self.ue:method(record.shooter, "ReleaseTrigger", nil)
    if not released.ok then
        local recovered = self.ue:method(
            record.shooter,
            "ChangeIsShooting",
            nil,
            false,
            false
        )
        if recovered.ok then
            released = recovered
        end
    end
    if released.ok then
        record.released = true
        self.root.weapon_action.release_requests =
            self.root.weapon_action.release_requests + 1
    end
    self.logger:result(
        released.ok and "INFO" or "ERROR",
        "weapon_action_release",
        released,
        { action_id = record.action_id, reason = reason or "unspecified" }
    )
    return released
end

function WeaponAction:pull(record, reason)
    local current = nil
    if record.shots_observed == 0 then
        current = self:target_current(record)
    else
        current = self:core_current(record)
    end
    if not current.ok then
        return current
    end
    if record.shots_observed == 0 then
        local can_shoot = self.ue:method(
            record.shooter,
            "CanShoot",
            exact_boolean
        )
        if not can_shoot.ok then
            return can_shoot
        end
        if can_shoot.value ~= true then
            self.root.weapon_action.state =
                WeaponAction.STATES.WAITING_FOR_CAN_SHOOT
            return Result.ok(
                false,
                "weapon_action_waiting_for_can_shoot",
                "weapon_action_pull"
            )
        end
    end
    record.awaiting_shot = true
    record.released = false
    self.root.weapon_action.state = WeaponAction.STATES.WAITING_FOR_SHOT
    local requested_shot_number = record.shots_observed + 1
    local pulled = self.ue:method(record.shooter, "PullTrigger", nil)
    if pulled.ok then
        self.root.weapon_action.pull_requests =
            self.root.weapon_action.pull_requests + 1
    else
        record.awaiting_shot = false
    end
    self.logger:result(
        pulled.ok and "INFO" or "ERROR",
        "weapon_action_pull",
        pulled,
        {
            action_id = record.action_id,
            reason = reason or "unspecified",
            shot_number = requested_shot_number,
            shots_required = record.shots_required,
            weapon = record.weapon,
        }
    )
    if not pulled.ok then
        return pulled
    end
    return Result.ok(
        true,
        "weapon_action_pull_dispatched",
        "weapon_action_pull",
        { dispatch = pulled }
    )
end

function WeaponAction:schedule_next_pull(record)
    local current = self:core_current(record)
    if not current.ok then
        return current
    end
    if self.actions == nil or type(self.actions.schedule) ~= "function" then
        return Result.err(
            "weapon_action_scheduler_unavailable",
            "central async registry is unavailable",
            "weapon_action_schedule_next_pull"
        )
    end
    local key = PULSE_KEY_PREFIX .. tostring(record.action_id)
    local token = {
        action_id = record.action_id,
        actor_generation = record.actor_generation,
        runtime_generation = record.runtime_generation,
    }
    record.pulse_key = key
    record.pulse_scheduled = true
    self.root.weapon_action.state =
        WeaponAction.STATES.WAITING_FOR_NEXT_PULL
    local scheduled = self.actions:schedule(
        key,
        MISSILE_PULSE_INTERVAL_MS,
        token,
        function()
            record.pulse_key = nil
            record.pulse_scheduled = false
            local callback_current = self:core_current(record)
            if not callback_current.ok then
                return Result.ok(
                    false,
                    callback_current.code,
                    "weapon_action_pulse_noop"
                )
            end
            if record.shots_observed >= record.shots_required then
                return self:finish(
                    "COMPLETED",
                    "REQUIRED_SHOTS_OBSERVED"
                )
            end
            self.root.weapon_action.pulse_requests =
                self.root.weapon_action.pulse_requests + 1
            local pulled = self:pull(record, "rapid_burst_pulse")
            if not pulled.ok then
                self:finish("FAILED", pulled.code)
            end
            return pulled
        end
    )
    if not scheduled.ok then
        record.pulse_key = nil
        record.pulse_scheduled = false
        return scheduled
    end
    self.logger:emit("INFO", "weapon_action_pulse_scheduled", {
        action_id = record.action_id,
        delay_ms = MISSILE_PULSE_INTERVAL_MS,
        next_shot_number = record.shots_observed + 1,
        shots_required = record.shots_required,
        weapon = record.weapon,
    })
    return scheduled
end

function WeaponAction:finish(terminal, reason)
    local state = self.root.weapon_action
    local record = self.record
    if record == nil then
        return Result.ok(false, "weapon_action_not_active", "weapon_action_finish")
    end
    if record.pulse_key ~= nil and self.actions ~= nil then
        local cancelled = self.actions:cancel(
            record.pulse_key,
            reason or "weapon_action_finish"
        )
        if not cancelled.ok then
            self.logger:result(
                "ERROR",
                "weapon_action_pulse_cancel_failed",
                cancelled,
                { action_id = record.action_id }
            )
        end
        record.pulse_key = nil
        record.pulse_scheduled = false
    end
    local released = self:release(record, reason)
    if terminal == "COMPLETED" then
        state.completed_actions = state.completed_actions + 1
    end
    state.terminal_serial = state.terminal_serial + 1
    state.last_terminal = terminal
    state.last_terminal_action_id = record.action_id
    state.last_terminal_shot_observed = record.shots_observed > 0
    state.last_terminal_shots_observed = record.shots_observed
    state.last_terminal_shots_required = record.shots_required
    state.last_terminal_weapon = record.weapon
    self.logger:emit("INFO", "weapon_action_terminal", {
        action_id = record.action_id,
        owner_count_after = 0,
        reason = reason,
        shots_observed = record.shots_observed,
        shots_required = record.shots_required,
        terminal = terminal,
        weapon = record.weapon,
    })
    state.action_id = nil
    state.owner = nil
    state.owner_count = 0
    state.state = WeaponAction.STATES.DORMANT
    state.weapon = nil
    state.shots_observed = 0
    state.shots_required = 0
    self.record = nil
    return released
end

function WeaponAction:begin(context)
    local state = self.root.weapon_action
    if state.active ~= true or self.record ~= nil or state.owner_count ~= 0 then
        return Result.err("weapon_action_unavailable", "action service is inactive or busy", "weapon_action_begin")
    end
    if type(context) ~= "table"
        or SUPPORTED[context.weapon] ~= true
        or context.actor == nil
        or type(context.actor_address) ~= "string"
        or context.shooter == nil
        or type(context.shooter_address) ~= "string"
        or type(context.target_address) ~= "string"
        or type(context.target_epoch) ~= "number"
        or not valid_shot_count(context.shots_required)
    then
        return Result.err("weapon_action_context_invalid", "context is incomplete", "weapon_action_begin")
    end
    local actor_valid = self.ue:is_valid(context.actor)
    local shooter_valid = self.ue:is_valid(context.shooter)
    local actor_address = self:stable_address(
        context.actor,
        "weapon_action_actor_address"
    )
    local shooter_address = self:stable_address(
        context.shooter,
        "weapon_action_shooter_address"
    )
    if not actor_valid.ok or not shooter_valid.ok
        or not actor_address.ok or not shooter_address.ok
        or actor_address.value ~= tostring(context.actor_address)
        or shooter_address.value ~= context.shooter_address
    then
        return Result.err(
            "weapon_action_capability_blocked",
            "actor or shooter evidence failed",
            "weapon_action_begin"
        )
    end
    local action_id = self.root:next_action_id()
    local record = {
        action_id = action_id,
        actor_generation = self.root.actor_generation,
        attacker = context.actor,
        attacker_address = actor_address.value,
        awaiting_shot = false,
        can_shoot_samples = 0,
        pulse_key = nil,
        pulse_scheduled = false,
        released = true,
        release_samples = 0,
        runtime_generation = self.root.runtime_generation,
        shooter = context.shooter,
        shooter_address = shooter_address.value,
        shot_samples = 0,
        shots_observed = 0,
        shots_required = context.shots_required,
        target_address = context.target_address,
        target_epoch = context.target_epoch,
        weapon = context.weapon,
    }
    self.record = record
    state.action_id = action_id
    state.owner = OWNER
    state.owner_count = 1
    state.state = WeaponAction.STATES.WAITING_FOR_CAN_SHOOT
    state.weapon = context.weapon
    state.shots_observed = 0
    state.shots_required = context.shots_required
    local pulled = self:pull(record, "initial_shot")
    if not pulled.ok then
        self:finish("FAILED", pulled.code)
        return pulled
    end
    if pulled.value ~= true then
        return Result.ok(
            action_id,
            "weapon_action_waiting_for_can_shoot",
            "weapon_action_begin",
            { dispatch = pulled }
        )
    end
    return Result.ok(action_id, "weapon_action_dispatched", "weapon_action_begin")
end

function WeaponAction:on_shot(shooter_param)
    local record = self.record
    if record == nil then
        return nil
    end
    local current = self:core_current(record)
    local shooter = self.ue:unwrap_once(shooter_param)
    if not current.ok or not shooter.ok then
        return nil
    end
    local address = self.ue:address(shooter.value)
    local valid = self.ue:is_valid(shooter.value)
    local second_address = self.ue:address(shooter.value)
    if not valid.ok or not address.ok or not second_address.ok
        or tostring(address.value) ~= record.shooter_address
        or tostring(second_address.value) ~= record.shooter_address
    then
        return nil
    end
    if record.awaiting_shot ~= true then
        self.logger:emit("DEBUG", "weapon_action_duplicate_shot_noop", {
            action_id = record.action_id,
        })
        return nil
    end
    record.shots_observed = record.shots_observed + 1
    record.shot_samples = 0
    local state = self.root.weapon_action
    state.shot_events = state.shot_events + 1
    state.shots_observed = record.shots_observed
    self.logger:emit("INFO", "weapon_action_shot_observed", {
        action_id = record.action_id,
        shots_observed = record.shots_observed,
        shots_required = record.shots_required,
        weapon = record.weapon,
    })
    if record.shots_observed == 1
        and self.root.combat_observer ~= nil
    then
        local released_target =
            self.root.combat_observer:release_native_target_evidence(
                "MISSILE_FIRST_SHOT_OBSERVED"
            )
        if not released_target.ok then
            self.logger:result(
                "ERROR",
                "native_target_evidence_release_failed",
                released_target,
                { action_id = record.action_id }
            )
        end
    end
    if record.shots_observed >= record.shots_required then
        self:finish("COMPLETED", "REQUIRED_SHOTS_OBSERVED")
    else
        record.awaiting_shot = false
        local released = self:release(record, "rapid_burst_between_shots")
        if not released.ok then
            self:finish("FAILED", released.code)
            return nil
        end
        local scheduled = self:schedule_next_pull(record)
        if not scheduled.ok then
            self:finish("FAILED", scheduled.code)
        end
    end
    return nil
end

function WeaponAction:observe()
    local record = self.record
    if record == nil then
        return Result.ok(false, "weapon_action_dormant", "weapon_action_observe")
    end
    local core = self:core_current(record)
    if not core.ok then
        return self:finish("CANCELLED", core.code)
    end
    local actor_valid = self.ue:is_valid(record.attacker)
    local shooter_valid = self.ue:is_valid(record.shooter)
    if not actor_valid.ok or not shooter_valid.ok then
        return self:finish("CANCELLED", "ACTION_OBJECT_INVALID")
    end
    if record.released ~= true and record.awaiting_shot ~= true then
        record.release_samples = record.release_samples + 1
        local released = self:release(record, "release_recovery")
        if not released.ok then
            self.root.weapon_action.state =
                WeaponAction.STATES.WAITING_FOR_RELEASE
            if record.release_samples >= MAX_SHOT_SAMPLES then
                return self:finish("FAILED", "RELEASE_NOT_VERIFIED")
            end
            return released
        end
    end
    if record.shots_observed >= record.shots_required then
        return self:finish("COMPLETED", "REQUIRED_SHOTS_OBSERVED")
    end
    if record.pulse_scheduled == true then
        return Result.ok(
            false,
            "weapon_action_waiting_for_next_pull",
            "weapon_action_observe"
        )
    end
    if record.awaiting_shot == true then
        record.shot_samples = record.shot_samples + 1
        if record.shot_samples >= MAX_SHOT_SAMPLES then
            return self:finish("TIMED_OUT", "SHOT_NOT_OBSERVED")
        end
        return Result.ok(false, "weapon_action_waiting_for_shot", "weapon_action_observe")
    end
    if record.shots_observed > 0 then
        return self:finish("FAILED", "BURST_PULSE_MISSING")
    end
    record.can_shoot_samples = record.can_shoot_samples + 1
    local pulled = self:pull(record, "next_shot")
    if not pulled.ok then
        self:finish("FAILED", pulled.code)
        return pulled
    end
    if pulled.value == true then
        record.can_shoot_samples = 0
        return pulled
    end
    if record.can_shoot_samples >= MAX_CAN_SHOOT_SAMPLES then
        return self:finish("TIMED_OUT", "CAN_SHOOT_NOT_OBSERVED")
    end
    return pulled
end

function WeaponAction:cancel(reason)
    if self.record == nil then
        return Result.ok(false, "weapon_action_not_active", "weapon_action_cancel")
    end
    return self:finish("CANCELLED", reason or "weapon_action_cancel")
end

function WeaponAction:clear(reason)
    local finished = self:cancel(reason or "weapon_action_clear")
    self.root.weapon_action.active = false
    local unregistered = self.hooks:unregister(
        HOOK_KEY,
        reason or "weapon_action_clear"
    )
    return Result.combine("weapon_action_clear", { finished, unregistered })
end

WeaponAction.HOOK_PATH = HOOK_PATH
WeaponAction.MAX_CAN_SHOOT_SAMPLES = MAX_CAN_SHOOT_SAMPLES
WeaponAction.MAX_SHOT_SAMPLES = MAX_SHOT_SAMPLES
WeaponAction.MISSILE_PULSE_INTERVAL_MS = MISSILE_PULSE_INTERVAL_MS
WeaponAction.OWNER = OWNER

return WeaponAction
