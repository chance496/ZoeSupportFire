local Result = require("zsf.result")
local TacticalWeaponPolicy = require("zsf.combat.tactical_weapon_policy")
local WeaponIdentity = require("zsf.combat.weapon_identity")
local WeaponPreparation = require("zsf.combat.weapon_preparation")
local WeaponState = require("zsf.combat.weapon_state")

local WeaponDirector = {}
WeaponDirector.__index = WeaponDirector

WeaponDirector.STATES = {
    DORMANT = "DORMANT",
    EVALUATING = "EVALUATING",
    WAITING_FOR_STABLE_CONTEXT = "WAITING_FOR_STABLE_CONTEXT",
    REQUESTING_GRENADE = "REQUESTING_GRENADE",
    WAITING_FOR_GRENADE_READY = "WAITING_FOR_GRENADE_READY",
    GRENADE_READY = "GRENADE_READY",
    REQUESTING_MISSILE_LAUNCHER = "REQUESTING_MISSILE_LAUNCHER",
    WAITING_FOR_MISSILE_LAUNCHER_READY =
        "WAITING_FOR_MISSILE_LAUNCHER_READY",
    MISSILE_LAUNCHER_READY = "MISSILE_LAUNCHER_READY",
    ACTION_ACTIVE = "ACTION_ACTIVE",
    RECOVERING = "RECOVERING",
    BLOCKED = "BLOCKED",
}

local S = WeaponDirector.STATES
local W = TacticalWeaponPolicy.WEAPONS
local D = TacticalWeaponPolicy.DECISIONS
local GRENADE = W.GRENADE
local MISSILE = W.ROCKET_LAUNCHER
local ID = WeaponIdentity.STATUS
local PREP = WeaponPreparation.REQUESTS
local PREP_STATES = WeaponState.STATES
local MAX_ACTION_SAMPLES = 30
local OWNER = "WEAPON_DIRECTOR"
local POLICY_ASSAULT = "ASSAULT_RIFLE_POLICY"
local POLICY_MISSILE = "MISSILE_LAUNCHER_POLICY"

local DIRECT_FIRE_ROUTES = {
    ["otomo_default.FindTrainerBattleEnemy"] = true,
    ["otomo_controller.AttackForEnemy"] = true,
    ["npc_otomo.FindTrainerKillEnemy"] = true,
    ["current_action.TargetActor"] = true,
    ["current_action.CombatModule.GetTargetActor"] = true,
    ["current_action.FindTrainerKillEnemy"] = true,
    ["top_action.TargetActor"] = true,
    ["top_action.CombatModule.GetTargetActor"] = true,
    ["top_action.FindTrainerKillEnemy"] = true,
    ["controller.R1AttackTarget"] = true,
}

WeaponDirector.MAX_ACTION_SAMPLES = MAX_ACTION_SAMPLES
WeaponDirector.OWNER = OWNER

local ALLOWED = {
    [S.DORMANT] = { [S.EVALUATING] = true },
    [S.EVALUATING] = {
        [S.DORMANT] = true,
        [S.WAITING_FOR_STABLE_CONTEXT] = true,
        [S.REQUESTING_GRENADE] = true,
        [S.REQUESTING_MISSILE_LAUNCHER] = true,
        [S.GRENADE_READY] = true,
        [S.MISSILE_LAUNCHER_READY] = true,
        [S.ACTION_ACTIVE] = true,
        [S.BLOCKED] = true,
    },
    [S.WAITING_FOR_STABLE_CONTEXT] = {
        [S.DORMANT] = true,
        [S.EVALUATING] = true,
        [S.REQUESTING_GRENADE] = true,
        [S.REQUESTING_MISSILE_LAUNCHER] = true,
        [S.GRENADE_READY] = true,
        [S.MISSILE_LAUNCHER_READY] = true,
        [S.ACTION_ACTIVE] = true,
        [S.RECOVERING] = true,
        [S.BLOCKED] = true,
    },
    [S.REQUESTING_GRENADE] = {
        [S.DORMANT] = true,
        [S.WAITING_FOR_GRENADE_READY] = true,
        [S.RECOVERING] = true,
        [S.BLOCKED] = true,
    },
    [S.WAITING_FOR_GRENADE_READY] = {
        [S.DORMANT] = true,
        [S.GRENADE_READY] = true,
        [S.RECOVERING] = true,
        [S.BLOCKED] = true,
    },
    [S.GRENADE_READY] = {
        [S.DORMANT] = true,
        [S.EVALUATING] = true,
        [S.WAITING_FOR_STABLE_CONTEXT] = true,
        [S.REQUESTING_GRENADE] = true,
        [S.REQUESTING_MISSILE_LAUNCHER] = true,
        [S.ACTION_ACTIVE] = true,
        [S.BLOCKED] = true,
    },
    [S.REQUESTING_MISSILE_LAUNCHER] = {
        [S.DORMANT] = true,
        [S.WAITING_FOR_MISSILE_LAUNCHER_READY] = true,
        [S.RECOVERING] = true,
        [S.BLOCKED] = true,
    },
    [S.WAITING_FOR_MISSILE_LAUNCHER_READY] = {
        [S.DORMANT] = true,
        [S.MISSILE_LAUNCHER_READY] = true,
        [S.RECOVERING] = true,
        [S.BLOCKED] = true,
    },
    [S.MISSILE_LAUNCHER_READY] = {
        [S.DORMANT] = true,
        [S.EVALUATING] = true,
        [S.WAITING_FOR_STABLE_CONTEXT] = true,
        [S.REQUESTING_GRENADE] = true,
        [S.REQUESTING_MISSILE_LAUNCHER] = true,
        [S.ACTION_ACTIVE] = true,
        [S.BLOCKED] = true,
    },
    [S.ACTION_ACTIVE] = {
        [S.DORMANT] = true,
        [S.EVALUATING] = true,
        [S.RECOVERING] = true,
        [S.BLOCKED] = true,
    },
    [S.RECOVERING] = {
        [S.DORMANT] = true,
        [S.EVALUATING] = true,
        [S.BLOCKED] = true,
    },
    [S.BLOCKED] = {
        [S.DORMANT] = true,
        [S.EVALUATING] = true,
    },
}

local function exact_number(value)
    return type(value) == "number", "expected a number"
end

local function nonnegative_number(value)
    return type(value) == "number" and value >= 0,
        "expected a non-negative number"
end

local function weapon_name(status, generator_status)
    if status == ID.ASSAULT_RIFLE then
        return W.ASSAULT_RIFLE
    end
    if status == ID.SHOTGUN or status == ID.SNIPER_RIFLE then
        return W.DISABLED_FIREARM
    end
    if status == ID.GRENADE then
        return GRENADE
    end
    if status == ID.ROCKET_LAUNCHER then
        return MISSILE
    end
    if generator_status == "ABSENT" then
        return W.NONE
    end
    return W.UNKNOWN
end

local function request_for(weapon)
    if weapon == W.ASSAULT_RIFLE then
        return PREP.ASSAULT_RIFLE
    end
    if weapon == MISSILE then
        return PREP.MISSILE_LAUNCHER
    end
    return nil
end

local function target_signature(root)
    local combat = root.combat or {}
    return table.concat({
        tostring(combat.target_epoch or "none"),
        tostring(combat.selected_target_address or "none"),
        tostring(combat.selected_target_source or "none"),
        tostring(combat.selected_target_route or "none"),
    }, ":")
end

function WeaponDirector.new(root, ue, logger, preparation, weapon_action, clock)
    root.weapon_director = {
        action_id = nil,
        action_samples = 0,
        blocked_reason = nil,
        blocked_target_signature = nil,
        cancelled_actions = 0,
        completed_actions = 0,
        grenade_cooldown_remaining_seconds = 0,
        grenade_ready_at = 0,
        last_terminal = "NONE",
        last_weapon_action_terminal_serial = 0,
        missile_cooldown_remaining_seconds = 0,
        missile_ready_at = 0,
        owner = nil,
        owner_count = 0,
        requested_policy = nil,
        requested_weapon = nil,
        state = S.DORMANT,
        target_address = nil,
        target_epoch = nil,
        token = nil,
        target_bound = false,
    }
    return setmetatable({
        active = false,
        clock = clock or os.time,
        logger = logger,
        preparation = preparation,
        root = root,
        ue = ue,
        weapon_action = weapon_action,
    }, WeaponDirector)
end

function WeaponDirector:transition(next_state, reason, fields)
    local director = self.root.weapon_director
    local current = director.state
    if current == next_state then
        return Result.ok(false, "director_state_unchanged", "director_transition")
    end
    if ALLOWED[current] == nil or ALLOWED[current][next_state] ~= true then
        return Result.err(
            "illegal_director_transition",
            tostring(current) .. " -> " .. tostring(next_state),
            "director_transition"
        )
    end
    director.state = next_state
    local details = fields or {}
    details.action_id = director.action_id or "none"
    details.from = current
    details.owner = director.owner or "none"
    details.reason = reason or "unspecified"
    details.to = next_state
    self.logger:emit("INFO", "weapon_director_state_transition", details)
    return Result.ok(true, "director_state_changed", "director_transition")
end

function WeaponDirector:start()
    if self.active == true then
        return Result.ok(false, "weapon_director_already_started", "director_start")
    end
    self.active = true
    local transitioned = self:transition(S.EVALUATING, "director_started")
    if not transitioned.ok then
        return transitioned
    end
    self.logger:emit("INFO", "weapon_director_started", {
        assault_rifle_fire_control = "NATIVE",
        assault_rifle_property_mutation_enabled = false,
        firing_enabled = true,
        grenade_discharge_enabled = false,
        maximum_action_samples = MAX_ACTION_SAMPLES,
        missile_cooldown_seconds =
            TacticalWeaponPolicy.DEFAULTS.missile_cooldown_seconds,
        missile_discharge_enabled = true,
        missile_shots_per_action =
            TacticalWeaponPolicy.DEFAULTS.missile_shots_per_action,
        missile_initial_target_gate = "VALIDATED_ENEMY_ONLY",
        owner = OWNER,
        range_upper_bounds_enabled = false,
        shotgun_discharge_enabled = false,
        sniper_discharge_enabled = false,
    })
    return Result.ok(true, "weapon_director_started", "director_start")
end

function WeaponDirector:current_time()
    return Result.call(
        "weapon_director_clock",
        self.clock,
        nonnegative_number
    )
end

function WeaponDirector:update_cooldowns(now)
    local director = self.root.weapon_director
    director.missile_cooldown_remaining_seconds = math.max(
        0,
        director.missile_ready_at - now
    )
    director.grenade_cooldown_remaining_seconds = 0
end

function WeaponDirector:start_cooldown(weapon, now, reason)
    local director = self.root.weapon_director
    local seconds = nil
    if weapon == MISSILE then
        seconds = TacticalWeaponPolicy.DEFAULTS.missile_cooldown_seconds
        director.missile_ready_at = now + seconds
    else
        return Result.err(
            "cooldown_weapon_unsupported",
            tostring(weapon),
            "weapon_cooldown_start"
        )
    end
    self:update_cooldowns(now)
    self.logger:emit("INFO", "weapon_cooldown_started", {
        cooldown_seconds = seconds,
        reason = reason or "weapon_terminal",
        weapon = weapon,
    })
    return Result.ok(seconds, "weapon_cooldown_started", "weapon_cooldown_start")
end

function WeaponDirector:reserve_automatic_missile(context)
    local director = self.root.weapon_director
    if self.active ~= true or self.root.active ~= true then
        return Result.err(
            "weapon_director_inactive",
            "director is inactive",
            "director_reserve_missile"
        )
    end
    if director.action_id ~= nil
        or (self.root.weapon_action ~= nil
            and self.root.weapon_action.owner_count == 1)
    then
        return Result.ok(
            false,
            "weapon_action_already_reserved",
            "director_reserve_missile"
        )
    end
    if director.blocked_target_signature ~= nil then
        return Result.ok(
            false,
            "weapon_target_blocked",
            "director_reserve_missile"
        )
    end
    if type(context) ~= "table" or context.zoe_actor == nil then
        return Result.err(
            "director_actor_missing",
            "deployed Zoe context is unavailable",
            "director_reserve_missile"
        )
    end
    self.root.weapon_director_actor = context.zoe_actor
    if director.state == S.DORMANT then
        local evaluating = self:transition(S.EVALUATING, "native_attack_observed")
        if not evaluating.ok then
            return evaluating
        end
    elseif director.state == S.BLOCKED then
        local recovered = self:transition(S.EVALUATING, "native_attack_observed")
        if not recovered.ok then
            return recovered
        end
    end
    if director.state ~= S.EVALUATING
        and director.state ~= S.WAITING_FOR_STABLE_CONTEXT
        and director.state ~= S.MISSILE_LAUNCHER_READY
    then
        return Result.ok(
            false,
            "weapon_director_not_reservable",
            "director_reserve_missile"
        )
    end

    local clock = self:current_time()
    if not clock.ok then
        return clock
    end
    self:update_cooldowns(clock.value)
    if director.missile_cooldown_remaining_seconds > 0 then
        return Result.ok(
            false,
            "missile_cooldown_active",
            "director_reserve_missile"
        )
    end
    local target_result = self:target_context(context)
    if not target_result.ok then
        return target_result
    end
    local target = target_result.value
    if target.target_present ~= true
        or target.target_verdict ~= "ALLOW"
        or target.hostile ~= true
        or target.friendly ~= false
        or target.neutral ~= false
        or target.unknown ~= false
        or target.alive ~= true
        or target.stable ~= true
    then
        return Result.err(
            "target_not_explicitly_hostile_safe",
            "validated enemy evidence is incomplete",
            "director_reserve_missile"
        )
    end

    local requesting = self:transition(
        S.REQUESTING_MISSILE_LAUNCHER,
        "native_attack_missile_reserved"
    )
    if not requesting.ok then
        return requesting
    end
    local begun = self:begin_action(MISSILE, target, POLICY_MISSILE)
    if not begun.ok then
        self:transition(S.RECOVERING, begun.code)
        self:transition(S.EVALUATING, begun.code)
        return begun
    end
    local cooldown = self:start_cooldown(
        MISSILE,
        clock.value,
        "AUTOMATIC_MISSILE_ACTION_RESERVED"
    )
    if not cooldown.ok then
        return self:cancel_action(cooldown.code, false, "FAILED")
    end
    local waiting = self:transition(
        S.WAITING_FOR_MISSILE_LAUNCHER_READY,
        "native_attack_deferred_weapon_transition"
    )
    if not waiting.ok then
        return waiting
    end
    self.logger:emit("INFO", "automatic_missile_reserved", {
        action_id = director.action_id,
        followup_delay_ms = 0,
        target_address = target.target_address,
        target_epoch = target.target_epoch,
        target = target.target,
        weapon_mutation_in_pre_hook = false,
    })
    return Result.ok(
        director.action_id,
        "automatic_missile_reserved",
        "director_reserve_missile"
    )
end

function WeaponDirector:sync_weapon_action_terminal(now)
    local director = self.root.weapon_director
    local action = self.root.weapon_action
    if type(action) ~= "table"
        or type(action.terminal_serial) ~= "number"
        or action.terminal_serial <= director.last_weapon_action_terminal_serial
    then
        return Result.ok(false, "weapon_terminal_unchanged", "weapon_terminal_sync")
    end
    director.last_weapon_action_terminal_serial = action.terminal_serial
    return Result.ok(
        action.last_terminal_weapon == ID.ROCKET_LAUNCHER,
        "weapon_terminal_synchronized",
        "weapon_terminal_sync"
    )
end

function WeaponDirector:decorate_callback_token(token)
    local director = self.root.weapon_director
    token.director_action_id = director.action_id
    token.director_owner = director.owner
    return token
end

function WeaponDirector:validate_callback_token(token)
    if type(token) ~= "table" then
        return Result.err(
            "director_token_missing",
            "callback token is missing",
            "validate_director_callback"
        )
    end
    if token.runtime_generation ~= self.root.runtime_generation then
        return Result.err(
            "stale_runtime_generation",
            "runtime generation differs",
            "validate_director_callback"
        )
    end
    if token.actor_generation ~= self.root.actor_generation then
        return Result.err(
            "stale_actor_generation",
            "actor generation differs",
            "validate_director_callback"
        )
    end
    local director = self.root.weapon_director
    if token.director_action_id ~= director.action_id then
        return Result.err(
            "stale_director_action",
            "director action id differs",
            "validate_director_callback"
        )
    end
    if token.director_owner ~= director.owner then
        return Result.err(
            "stale_director_owner",
            "director owner differs",
            "validate_director_callback"
        )
    end
    return Result.ok(true, "director_callback_current", "validate_director_callback")
end

function WeaponDirector:target_context(context)
    local combat = self.root.combat
    if type(combat) ~= "table"
        or combat.selected_target_address == nil
        or combat.selected_target_object == nil
    then
        return Result.ok({
            alive = false,
            friendly = false,
            hostile = false,
            neutral = false,
            stable = true,
            target_present = false,
            target_signature = "none",
            target_verdict = combat and combat.target_verdict or "UNKNOWN",
            unknown = true,
            direct_fire_context_clear = false,
            protected_region_clear = false,
        }, "director_no_target", "director_target_context")
    end
    if combat.target_runtime_generation ~= self.root.runtime_generation
        or combat.target_actor_generation ~= self.root.actor_generation
    then
        return Result.err(
            "stale_target_generation",
            "selected target generation differs",
            "director_target_context"
        )
    end
    local target = combat.selected_target_object
    local valid = self.ue:is_valid(target)
    if not valid.ok then
        return Result.err(
            "director_target_invalid",
            valid.message or valid.code,
            "director_target_context"
        )
    end
    local first = self.ue:address(target)
    local second = self.ue:address(target)
    if not first.ok or not second.ok
        or tostring(first.value) ~= tostring(second.value)
        or tostring(first.value) ~= tostring(combat.selected_target_address)
    then
        return Result.err(
            "director_target_changed",
            "selected target address is unstable",
            "director_target_context"
        )
    end
    local actor = self.root.weapon_director_actor
    if actor == nil then
        return Result.err(
            "director_actor_missing",
            "deployed Zoe actor is unavailable",
            "director_target_context"
        )
    end
    local distance = self.ue:method(actor, "GetDistanceTo", exact_number, target)
    local distance_m = distance.ok and distance.value >= 0
        and distance.value / 100.0 or nil
    local allowed = combat.target_verdict == "ALLOW"
    local route = tostring(combat.selected_target_route or "none")
    local direct_fire_context_clear = allowed
        and DIRECT_FIRE_ROUTES[route] == true
    return Result.ok({
        alive = allowed,
        distance_m = distance_m,
        direct_fire_context_clear = direct_fire_context_clear,
        friendly = false,
        hostile = allowed,
        neutral = false,
        protected_region_clear = allowed,
        stable = true,
        target = target,
        target_address = tostring(first.value),
        target_epoch = combat.target_epoch,
        target_present = true,
        target_signature = target_signature(self.root),
        target_verdict = combat.target_verdict,
        unknown = not allowed,
    }, "director_target_observed", "director_target_context")
end

function WeaponDirector:make_action_token(target)
    local director = self.root.weapon_director
    local token = self.root:make_token(director.action_id)
    token.director_action_id = director.action_id
    token.director_owner = OWNER
    token.target_epoch = target.target_epoch
    token.target_address = target.target_address
    return token
end

function WeaponDirector:validate_action_token(target)
    local director = self.root.weapon_director
    local token = director.token
    local current = self.root:validate_token(token)
    if not current.ok then
        return current
    end
    if token.director_action_id ~= director.action_id
        or token.director_owner ~= director.owner
        or director.owner ~= OWNER
        or director.owner_count ~= 1
    then
        return Result.err(
            "director_action_owner_changed",
            "action id or owner differs",
            "validate_director_action"
        )
    end
    if director.target_bound == true then
        if target.target_present ~= true
            or token.target_epoch ~= target.target_epoch
            or token.target_address ~= target.target_address
        then
            return Result.err(
                "director_action_target_changed",
                "target-bound weapon action target differs",
                "validate_director_action"
            )
        end
    end
    return Result.ok(true, "director_action_current", "validate_director_action")
end

function WeaponDirector:clear_action_fields()
    local director = self.root.weapon_director
    director.action_id = nil
    director.action_samples = 0
    director.owner = nil
    director.owner_count = 0
    director.requested_policy = nil
    director.requested_weapon = nil
    director.target_address = nil
    director.target_epoch = nil
    director.token = nil
    director.target_bound = false
end

function WeaponDirector:begin_action(weapon, target, policy_family)
    local director = self.root.weapon_director
    if director.action_id ~= nil or director.owner_count ~= 0 then
        return Result.err(
            "director_action_already_active",
            tostring(director.action_id),
            "director_action_begin"
        )
    end
    local request = request_for(weapon)
    if request == nil then
        return Result.err(
            "director_weapon_unsupported",
            tostring(weapon),
            "director_action_begin"
        )
    end
    director.action_id = self.root:next_action_id()
    director.action_samples = 0
    director.owner = OWNER
    director.owner_count = 1
    director.requested_policy = policy_family
    director.requested_weapon = weapon
    director.target_address = target.target_address
    director.target_epoch = target.target_epoch
    director.token = self:make_action_token(target)
    director.target_bound = weapon == GRENADE or weapon == MISSILE
    self.logger:emit("INFO", "weapon_director_action_started", {
        action_id = director.action_id,
        owner = OWNER,
        owner_count = director.owner_count,
        requested_identity = request.identity,
        requested_weapon = weapon,
        selection_gate = policy_family == POLICY_MISSILE
                and "VALIDATED_ENEMY_ONLY"
            or "NATIVE_ASSAULT_RIFLE_CONTROL",
        target_address = target.target_address or "none",
        target_epoch = target.target_epoch or "none",
    })
    return Result.ok(director.action_id, "director_action_started", "director_action_begin")
end

function WeaponDirector:finish_action(terminal, reason)
    local director = self.root.weapon_director
    local action_id = director.action_id
    local requested = director.requested_weapon
    director.last_terminal = terminal
    if terminal == "COMPLETED" then
        director.completed_actions = director.completed_actions + 1
    else
        director.cancelled_actions = director.cancelled_actions + 1
    end
    self.logger:emit("INFO", "weapon_director_action_terminal", {
        action_id = action_id or "none",
        owner = director.owner or "none",
        owner_count_after = 0,
        reason = reason,
        requested_weapon = requested or "none",
        terminal = terminal,
    })
    self:clear_action_fields()
end

function WeaponDirector:cancel_action(reason, block_target, terminal)
    local director = self.root.weapon_director
    if director.action_id == nil then
        return Result.ok(false, "director_action_not_active", "director_cancel")
    end
    local preparation = self.preparation:cancel(reason)
    local recovering = self:transition(S.RECOVERING, reason)
    self:finish_action(terminal or "CANCELLED", reason)
    if block_target == true then
        director.blocked_reason = reason
        director.blocked_target_signature = target_signature(self.root)
        self:transition(S.BLOCKED, reason)
    else
        self:transition(S.EVALUATING, reason)
    end
    return Result.combine("director_cancel", { preparation, recovering })
end

function WeaponDirector:preempt_native_assault_fire(
    context,
    weapon_context
)
    if self.root.weapon_director.requested_weapon ~= MISSILE
        or weapon_context.current_identity ~= PREP.ASSAULT_RIFLE.status
    then
        return Result.err(
            "native_assault_preemption_not_allowed",
            "only an owned missile transition may preempt the assault rifle",
            "director_preempt_native_assault"
        )
    end
    if weapon_context.shooting == true then
        local released = self.ue:method(
            self.preparation.shooter,
            "ReleaseTrigger",
            nil
        )
        if not released.ok then
            return released
        end
    end
    local refreshed = self.preparation:inspect_context(context.zoe_actor)
    if not refreshed.ok then
        return refreshed
    end
    self.logger:emit("INFO", "native_assault_preempted_for_missile", {
        reloading_after = refreshed.value.reloading,
        shooting_after = refreshed.value.shooting,
        target_address = self.root.weapon_director.target_address or "none",
    })
    return refreshed
end

function WeaponDirector:process_action(context, target, weapon_context)
    local director = self.root.weapon_director
    local current = self:validate_action_token(target)
    if not current.ok then
        self:cancel_action(current.code, false)
        return Result.ok(false, "director_action_cancelled", "director_action")
    end
    if weapon_context.busy == true then
        if director.requested_weapon == MISSILE
            and weapon_context.current_identity
                == PREP.ASSAULT_RIFLE.status
        then
            local preempted = self:preempt_native_assault_fire(
                context,
                weapon_context
            )
            if not preempted.ok then
                self:cancel_action(
                    "NATIVE_ASSAULT_PREEMPTION_FAILED",
                    true,
                    "FAILED"
                )
                return Result.ok(
                    false,
                    "director_assault_preemption_failed",
                    "director_action"
                )
            end
            weapon_context = preempted.value
            if weapon_context.shooting == true then
                return Result.ok(
                    false,
                    "director_action_waiting_for_assault_release",
                    "director_action"
                )
            end
        else
            return Result.ok(
                false,
                "director_action_waiting_for_quiet",
                "director_action"
            )
        end
    end

    director.action_samples = director.action_samples + 1
    if director.action_samples > MAX_ACTION_SAMPLES then
        self:cancel_action(
            "WEAPON_PREPARATION_TIMED_OUT",
            true,
            "TIMED_OUT"
        )
        return Result.ok(false, "director_action_timed_out", "director_action")
    end
    local request = request_for(director.requested_weapon)
    local prepared = self.preparation:observe(context, request)
    if not prepared.ok or self.root.weapon.state == PREP_STATES.FAILED then
        local failure_reason = self.root.weapon.failure_reason
            or prepared.code
            or "WEAPON_PREPARATION_FAILED"
        local terminal = failure_reason:find("NOT_OBSERVED", 1, true)
                and "TIMED_OUT"
            or failure_reason:find("TIMEOUT", 1, true)
                and "TIMED_OUT"
            or "FAILED"
        self:cancel_action(
            failure_reason,
            true,
            terminal
        )
        return Result.ok(false, "director_action_failed_closed", "director_action")
    end
    if self.root.weapon.state ~= PREP_STATES.READY then
        return Result.ok(false, "director_action_pending", "director_action")
    end

    local observed = self.preparation:inspect_context(context.zoe_actor)
    if not observed.ok then
        self:cancel_action("READY_IDENTITY_UNAVAILABLE", true, "FAILED")
        return Result.ok(false, "director_ready_identity_failed", "director_action")
    end
    local expected = request.status
    if observed.value.current_identity ~= expected then
        self:cancel_action("READY_IDENTITY_MISMATCH", true, "FAILED")
        return Result.ok(false, "director_ready_identity_mismatch", "director_action")
    end

    local requested = director.requested_weapon
    local action_context = {
        actor = context.zoe_actor,
        actor_address = tostring(self.root.zoe.actor_address or "none"),
        shooter = self.preparation.shooter,
        shooter_address = tostring(self.root.weapon.shooter_address or "none"),
        target = target.target,
        target_address = target.target_address,
        target_epoch = target.target_epoch,
        weapon = observed.value.current_identity,
        shots_required = TacticalWeaponPolicy.DEFAULTS.missile_shots_per_action,
    }
    local finalized = self.preparation:complete(
        "director_observable_readiness_completed"
    )
    if not finalized.ok then
        self:cancel_action("PREPARATION_FINALIZATION_FAILED", true, "FAILED")
        return Result.ok(false, "director_preparation_finalize_failed", "director_action")
    end
    self:finish_action("COMPLETED", "OBSERVABLE_WEAPON_READY")
    local ready = nil
    if requested == MISSILE then
        ready = self:transition(
            S.MISSILE_LAUNCHER_READY,
            "observable_missile_launcher_ready",
            {
                current_weapon = requested,
                discharge_enabled = true,
            }
        )
    else
        ready = self:transition(S.EVALUATING, "observable_assault_rifle_ready", {
            current_weapon = requested,
        })
    end
    if not ready.ok then
        return ready
    end
    if requested == W.ASSAULT_RIFLE then
        return ready
    end
    local discharged = self.weapon_action:begin(action_context)
    if not discharged.ok then
        self.logger:result("ERROR", "weapon_action_begin_failed", discharged, {
            requested_weapon = requested,
        })
        return ready
    end
    return Result.combine("director_ready_and_discharge", { ready, discharged })
end

function WeaponDirector:observe(context)
    local director = self.root.weapon_director
    if self.active ~= true or self.root.active ~= true then
        return self:clear("runtime_inactive")
    end
    if self.root.zoe.state ~= "PARTY_ZOE_DEPLOYED"
        or self.root.zoe.deployment_baseline_committed ~= true
        or self.root.zoe.deployment_active ~= true
        or type(context) ~= "table"
        or context.zoe_actor == nil
    then
        if director.action_id ~= nil then
            self:cancel_action("zoe_not_deployed", false)
        end
        if self.root.weapon_action.owner_count == 1 then
            self.weapon_action:cancel("zoe_not_deployed")
        end
        if director.state ~= S.DORMANT then
            return self:transition(S.DORMANT, "zoe_not_deployed")
        end
        return Result.ok(false, "director_dormant", "director_observe")
    end
    self.root.weapon_director_actor = context.zoe_actor
    if director.state == S.DORMANT then
        local evaluating = self:transition(S.EVALUATING, "zoe_deployed")
        if not evaluating.ok then
            return evaluating
        end
    end

    local clock = self:current_time()
    if not clock.ok then
        if director.action_id ~= nil then
            self:cancel_action(clock.code, false)
        end
        if self.root.weapon_action.owner_count == 1 then
            self.weapon_action:cancel(clock.code)
        end
        return self:transition(S.BLOCKED, clock.code)
    end
    local now = clock.value
    self:update_cooldowns(now)

    if self.root.weapon_action.owner_count == 1 then
        return self.weapon_action:observe()
    end
    local synchronized = self:sync_weapon_action_terminal(now)
    if not synchronized.ok then
        return synchronized
    end

    local target_result = self:target_context(context)
    if not target_result.ok then
        if director.action_id ~= nil then
            self:cancel_action(target_result.code, false)
        end
        if self.root.weapon_action.owner_count == 1 then
            self.weapon_action:cancel(target_result.code)
            self:sync_weapon_action_terminal(now)
        end
        return self:transition(S.BLOCKED, target_result.code)
    end
    local target = target_result.value
    self:update_cooldowns(now)
    if director.action_id ~= nil
        and director.target_bound == true
        and (target.target_present ~= true
            or target.target_address ~= director.target_address
            or target.target_epoch ~= director.target_epoch)
    then
        return self:cancel_action("TARGET_CANCELLED_OR_CHANGED", false)
    end

    if director.blocked_target_signature ~= nil then
        if target.target_signature == director.blocked_target_signature then
            if director.state ~= S.BLOCKED then
                self:transition(S.BLOCKED, director.blocked_reason)
            end
            return Result.ok(false, "director_target_remains_blocked", "director_observe")
        end
        director.blocked_reason = nil
        director.blocked_target_signature = nil
        if director.state == S.BLOCKED then
            self:transition(S.EVALUATING, "blocked_target_changed")
        end
    end

    local weapon_context = self.preparation:inspect_context(context.zoe_actor)
    if not weapon_context.ok then
        if director.action_id ~= nil then
            self:cancel_action(weapon_context.code, true)
        end
        return self:transition(S.BLOCKED, weapon_context.code)
    end
    if director.action_id ~= nil then
        return self:process_action(context, target, weapon_context.value)
    end

    local current_weapon = weapon_name(
        weapon_context.value.current_identity,
        weapon_context.value.shooter.status
    )
    local policy = TacticalWeaponPolicy.evaluate({
        alive = target.alive,
        current_weapon = current_weapon,
        distance_m = target.distance_m,
        direct_fire_context_clear = target.direct_fire_context_clear,
        friendly = target.friendly,
        hostile = target.hostile,
        missile_identity = TacticalWeaponPolicy.MISSILE_IDENTITY,
        missile_ready = director.missile_cooldown_remaining_seconds <= 0,
        neutral = target.neutral,
        protected_region_clear = target.protected_region_clear,
        stable = target.stable,
        target_present = target.target_present,
        target_signature = target.target_signature,
        target_verdict = target.target_verdict,
        unknown = target.unknown,
    })

    local policy_family = POLICY_ASSAULT
    if policy.desired_weapon == MISSILE then
        policy_family = POLICY_MISSILE
    end
    self.logger:emit("DEBUG", "weapon_policy_decision", {
        current_weapon = current_weapon,
        decision = policy.decision,
        desired_weapon = policy.desired_weapon,
        distance_m = target.distance_m or "unknown",
        missile_cooldown_remaining_seconds =
            director.missile_cooldown_remaining_seconds,
        policy_family = policy_family,
        reason = policy.reason,
        target_address = target.target_address or "none",
    })

    if policy.decision == D.BLOCKED then
        return self:transition(S.BLOCKED, policy.reason)
    end
    if director.state == S.BLOCKED then
        local recovered = self:transition(
            S.EVALUATING,
            "policy_context_recovered"
        )
        if not recovered.ok then
            return recovered
        end
    end
    if policy.decision == D.KEEP then
        return self:transition(S.EVALUATING, policy.reason)
    end
    if weapon_context.value.busy == true
        and policy.desired_weapon ~= MISSILE
    then
        return self:transition(S.WAITING_FOR_STABLE_CONTEXT, policy.reason, {
            reloading = weapon_context.value.reloading,
            shooting = weapon_context.value.shooting,
        })
    end
    if policy.decision ~= D.SELECT then
        return Result.err(
            "director_policy_decision_unknown",
            tostring(policy.decision),
            "director_observe"
        )
    end

    if policy.desired_weapon == MISSILE then
        local requesting = self:transition(
            S.REQUESTING_MISSILE_LAUNCHER,
            policy.reason
        )
        if not requesting.ok then
            return requesting
        end
    else
        local active = self:transition(S.ACTION_ACTIVE, policy.reason)
        if not active.ok then
            return active
        end
    end
    local begun = self:begin_action(
        policy.desired_weapon,
        target,
        policy_family
    )
    if not begun.ok then
        return begun
    end
    if policy.desired_weapon == MISSILE then
        local cooldown = self:start_cooldown(
            MISSILE,
            now,
            "AUTOMATIC_MISSILE_ACTION_RESERVED"
        )
        if not cooldown.ok then
            return self:cancel_action(
                cooldown.code,
                false,
                "FAILED"
            )
        end
        local waiting = self:transition(
            S.WAITING_FOR_MISSILE_LAUNCHER_READY,
            "missile_launcher_action_serialized"
        )
        if not waiting.ok then
            return waiting
        end
    end
    return self:process_action(context, target, weapon_context.value)
end

function WeaponDirector:clear(reason)
    local director = self.root.weapon_director
    if director.action_id ~= nil then
        self.preparation:cancel(reason or "director_clear")
        self:finish_action("CANCELLED", reason or "director_clear")
    end
    if self.weapon_action ~= nil then
        self.weapon_action:cancel(reason or "director_clear")
    end
    self.active = false
    self.root.weapon_director_actor = nil
    director.blocked_reason = nil
    director.blocked_target_signature = nil
    director.grenade_cooldown_remaining_seconds = 0
    director.grenade_ready_at = 0
    director.missile_cooldown_remaining_seconds = 0
    director.missile_ready_at = 0
    if director.state ~= S.DORMANT then
        local dormant = self:transition(
            S.DORMANT,
            reason or "director_clear"
        )
        return dormant
    end
    return Result.ok(false, "director_already_dormant", "director_clear")
end

function WeaponDirector.allowed_transitions()
    return ALLOWED
end

return WeaponDirector
