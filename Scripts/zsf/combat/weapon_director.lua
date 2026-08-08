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
local MISSILE = W.MISSILE_LAUNCHER
local ID = WeaponIdentity.STATUS
local PREP = WeaponPreparation.REQUESTS
local PREP_STATES = WeaponState.STATES
local MAX_ACTION_SAMPLES = 30
local MAX_ASSAULT_RESTORE_ANIMATION_SAMPLES = 10
local MAX_NATIVE_QUIET_SAMPLES = 10
local WEAPON_CHANGE_WEIGHT_EPSILON = 0.01
local ASSAULT_COMBAT_RESTART_KEY =
    "weapon_director:assault_combat_restart"
local ASSAULT_COMBAT_RESTART_DELAY_MS = 100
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
WeaponDirector.MAX_NATIVE_QUIET_SAMPLES = MAX_NATIVE_QUIET_SAMPLES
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

local function exact_boolean(value)
    return type(value) == "boolean", "expected a boolean"
end

local function finite_number(value)
    return type(value) == "number"
            and value == value
            and value > -math.huge
            and value < math.huge,
        "expected a finite number"
end

local function nonnegative_number(value)
    return type(value) == "number" and value >= 0,
        "expected a non-negative number"
end

local function valid_bullet_count(value)
    return type(value) == "number"
            and value >= 0
            and value == math.floor(value),
        "expected a non-negative integer bullet count"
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
    if status == ID.MISSILE_LAUNCHER then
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
        assault_restore_animation_completions = 0,
        assault_restore_animation_samples = 0,
        assault_restore_last_elapsed = nil,
        assault_restore_last_interp = nil,
        assault_restore_last_weight = nil,
        blocked_reason = nil,
        blocked_target_signature = nil,
        cancelled_actions = 0,
        completed_actions = 0,
        grenade_cooldown_remaining_seconds = 0,
        grenade_ready_at = 0,
        last_terminal = "NONE",
        last_weapon_action_terminal_serial = 0,
        missile_completed_target_address = nil,
        missile_completed_target_presence_epoch = nil,
        missile_cooldown_remaining_seconds = 0,
        missile_failed_target_address = nil,
        missile_failed_target_epoch = nil,
        missile_failed_target_presence_epoch = nil,
        missile_ready_at = 0,
        missile_retry_backoff_remaining_seconds = 0,
        missile_retry_ready_at = 0,
        native_missile_initial_bullets = nil,
        native_missile_last_bullets = nil,
        native_missile_target_address = nil,
        native_missile_target_presence_epoch = nil,
        native_missile_weapon_address = nil,
        native_quiet_completions = 0,
        native_quiet_observed = false,
        native_quiet_release_requested = false,
        native_quiet_release_requests = 0,
        native_quiet_samples = 0,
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
        assault_rifle_fire_control = "NATIVE_ACTION_RESTART",
        assault_rifle_property_mutation_enabled = false,
        firing_enabled = true,
        grenade_discharge_enabled = false,
        maximum_action_samples = MAX_ACTION_SAMPLES,
        missile_cooldown_enabled = true,
        missile_cooldown_seconds =
            TacticalWeaponPolicy.DEFAULTS.missile_cooldown_seconds,
        missile_initial_cooldown_enabled = true,
        missile_discharge_enabled = true,
        missile_completion_rule = "REMAINING_BULLETS_ZERO",
        missile_default_weapon = W.ASSAULT_RIFLE,
        missile_initial_target_gate = "VALIDATED_ENEMY_ONLY",
        native_fire_quiet_required_before_missile = true,
        native_fire_quiet_sample_limit = MAX_NATIVE_QUIET_SAMPLES,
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
    director.missile_retry_backoff_remaining_seconds = math.max(
        0,
        director.missile_retry_ready_at - now
    )
    director.grenade_cooldown_remaining_seconds = 0
end

function WeaponDirector:start_cooldown(weapon, now, reason)
    local director = self.root.weapon_director
    local seconds = nil
    if weapon == MISSILE then
        seconds = TacticalWeaponPolicy.DEFAULTS.missile_cooldown_seconds
        director.missile_ready_at = now + seconds
        director.missile_retry_ready_at = 0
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
    then
        return Result.ok(
            false,
            "weapon_director_not_reservable",
            "director_reserve_missile"
        )
    end

    local target_result = self:target_context(context)
    if not target_result.ok then
        return target_result
    end
    local target = target_result.value
    local clock = self:current_time()
    if not clock.ok then
        return clock
    end
    if director.missile_ready_at == 0 then
        local initial_cooldown = self:start_cooldown(
            MISSILE,
            clock.value,
            "FIRST_HOSTILE_OBSERVED_DEFAULT_ASSAULT_RIFLE"
        )
        if not initial_cooldown.ok then
            return initial_cooldown
        end
        return Result.ok(
            false,
            "initial_missile_cooldown_active",
            "director_reserve_missile"
        )
    end
    self:update_cooldowns(clock.value)
    if director.missile_cooldown_remaining_seconds > 0 then
        return Result.ok(
            false,
            "missile_cooldown_active",
            "director_reserve_missile"
        )
    end
    if director.missile_retry_backoff_remaining_seconds > 0 then
        return Result.ok(
            false,
            "missile_retry_backoff_active",
            "director_reserve_missile"
        )
    end
    if director.missile_completed_target_address ~= nil then
        self.logger:emit("INFO", "weapon_completed_target_latch_cleared", {
            reason = "MISSILE_COOLDOWN_ELAPSED",
            previous_target_address =
                director.missile_completed_target_address,
            previous_target_presence_epoch =
                director.missile_completed_target_presence_epoch,
            target_address = target.target_address,
            target_presence_epoch = target.target_presence_epoch,
        })
        director.missile_completed_target_address = nil
        director.missile_completed_target_presence_epoch = nil
    end
    if director.missile_failed_target_address ~= nil then
        if target.target_address == director.missile_failed_target_address
            and target.target_presence_epoch ==
                director.missile_failed_target_presence_epoch
        then
            return Result.ok(
                false,
                "missile_failed_target_latched",
                "director_reserve_missile"
            )
        end
        self.logger:emit("INFO", "weapon_failed_target_latch_cleared", {
            previous_target_address = director.missile_failed_target_address,
            previous_target_epoch = director.missile_failed_target_epoch,
            previous_target_presence_epoch =
                director.missile_failed_target_presence_epoch,
            target_address = target.target_address,
            target_epoch = target.target_epoch,
            target_presence_epoch = target.target_presence_epoch,
        })
        director.missile_failed_target_address = nil
        director.missile_failed_target_epoch = nil
        director.missile_failed_target_presence_epoch = nil
    end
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

    director.native_missile_initial_bullets = nil
    director.native_missile_last_bullets = nil
    director.native_missile_target_address = nil
    director.native_missile_target_presence_epoch = nil
    director.native_missile_weapon_address = nil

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
        target_presence_epoch = target.target_presence_epoch,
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
    local completed_magazine =
        action.last_terminal_weapon == ID.MISSILE_LAUNCHER
        and action.last_terminal == "COMPLETED"
        and action.last_terminal_magazine_empty == true
    local partial_burst = action.last_terminal_weapon == ID.MISSILE_LAUNCHER
        and type(action.last_terminal_shots_observed) == "number"
        and action.last_terminal_shots_observed > 0
        and action.last_terminal_magazine_empty ~= true
    if completed_magazine == true then
        director.missile_completed_target_address =
            action.last_terminal_target_address
        director.missile_completed_target_presence_epoch =
            action.last_terminal_target_presence_epoch
        director.missile_failed_target_address = nil
        director.missile_failed_target_epoch = nil
        director.missile_failed_target_presence_epoch = nil
        self.logger:emit("INFO", "weapon_completed_target_latched", {
            reason = "ONE_NATURAL_ROCKET_SALVO_PER_TARGET_PRESENCE",
            shots_observed = action.last_terminal_shots_observed,
            magazine_empty = true,
            target_address = action.last_terminal_target_address or "none",
            target_presence_epoch =
                action.last_terminal_target_presence_epoch or "none",
            terminal = action.last_terminal,
            weapon = MISSILE,
        })
    end
    if action.last_terminal_weapon == ID.MISSILE_LAUNCHER
        and completed_magazine ~= true
    then
        director.missile_failed_target_address =
            action.last_terminal_target_address
        director.missile_failed_target_epoch =
            action.last_terminal_target_epoch
        director.missile_failed_target_presence_epoch =
            action.last_terminal_target_presence_epoch
        director.missile_retry_ready_at = 0
        self:update_cooldowns(now)
        self.logger:emit("WARN", "weapon_failed_target_latched", {
            reason = "INCOMPLETE_ROCKET_BURST_MUST_NOT_REPEAT_DRAW",
            shots_observed = action.last_terminal_shots_observed,
            shots_required = action.last_terminal_shots_required,
            target_address = action.last_terminal_target_address or "none",
            target_epoch = action.last_terminal_target_epoch or "none",
            target_presence_epoch =
                action.last_terminal_target_presence_epoch or "none",
            terminal = action.last_terminal,
            weapon = MISSILE,
        })
        if partial_burst == true then
            self.logger:emit("WARN", "weapon_partial_burst_cooldown_guard", {
                reason = "OBSERVED_ROCKETS_MUST_NOT_TRIGGER_IMMEDIATE_NEW_BURST",
                shots_observed = action.last_terminal_shots_observed,
                shots_required = action.last_terminal_shots_required,
                terminal = action.last_terminal,
                weapon = MISSILE,
            })
        end
    end
    return Result.ok(
        completed_magazine or partial_burst,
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
        target_presence_epoch = combat.selected_target_presence_epoch,
        target_present = true,
        target_signature = target_signature(self.root),
        target_verdict = combat.target_verdict,
        unknown = not allowed,
    }, "director_target_observed", "director_target_context")
end

function WeaponDirector:unbound_assault_restore_target()
    local combat = self.root.combat or {}
    return {
        alive = false,
        direct_fire_context_clear = false,
        friendly = false,
        hostile = false,
        neutral = false,
        protected_region_clear = false,
        stable = true,
        target = nil,
        target_address = tostring(combat.selected_target_address or "none"),
        target_epoch = combat.target_epoch or 0,
        target_present = false,
        target_signature = target_signature(self.root),
        target_verdict = "UNKNOWN",
        unknown = true,
    }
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
    director.assault_restore_animation_samples = 0
    director.native_quiet_observed = false
    director.native_quiet_release_requested = false
    director.native_quiet_samples = 0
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
    director.assault_restore_animation_samples = 0
    director.native_quiet_observed = false
    director.native_quiet_release_requested = false
    director.native_quiet_samples = 0
    director.owner = OWNER
    director.owner_count = 1
    director.requested_policy = policy_family
    director.requested_weapon = weapon
    director.target_address = target.target_address
    director.target_epoch = target.target_epoch
    director.token = self:make_action_token(target)
    director.target_bound = weapon == GRENADE or weapon == MISSILE
    if director.target_bound ~= true then
        director.token.target_epoch = nil
        director.token.target_address = nil
    end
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

function WeaponDirector:observe_native_quiet_before_missile(weapon_context)
    local director = self.root.weapon_director
    if director.native_quiet_observed == true then
        return Result.ok(
            true,
            "native_fire_quiet_already_observed",
            "native_fire_quiet_before_missile"
        )
    end

    director.native_quiet_samples = director.native_quiet_samples + 1
    local shooter = self.preparation.shooter
    local request_pull = self.ue:member(
        shooter,
        "bIsRequestPullTrigger",
        exact_boolean
    )
    local hold_trigger = self.ue:member(
        shooter,
        "bIsHoldTrigger",
        exact_boolean
    )
    local shooting_hold = self.ue:member(
        shooter,
        "bIsShootingHold",
        exact_boolean
    )
    if not request_pull.ok or not hold_trigger.ok or not shooting_hold.ok then
        return Result.err(
            "native_fire_quiet_evidence_unavailable",
            "native trigger state is not observable before missile switching",
            "native_fire_quiet_before_missile",
            {
                hold_trigger = hold_trigger,
                request_pull = request_pull,
                shooting_hold = shooting_hold,
            }
        )
    end

    local trigger_active = request_pull.value == true
        or hold_trigger.value == true
        or shooting_hold.value == true
    local quiet = weapon_context.shooting == false
        and weapon_context.reloading == false
        and trigger_active == false
    if quiet then
        director.native_quiet_observed = true
        director.native_quiet_completions = director.native_quiet_completions + 1
        self.logger:emit("INFO", "native_fire_quiet_observed_before_missile", {
            action_id = director.action_id,
            previous_weapon = weapon_context.current_identity,
            release_requested = director.native_quiet_release_requested,
            samples = director.native_quiet_samples,
        })
        return Result.ok(
            true,
            "native_fire_quiet_observed",
            "native_fire_quiet_before_missile"
        )
    end

    if director.native_quiet_release_requested ~= true
        and (weapon_context.shooting == true or trigger_active == true)
    then
        local released = self.ue:method(shooter, "ReleaseTrigger", nil)
        if not released.ok then
            return Result.err(
                "native_fire_release_failed_before_missile",
                released.message or released.code,
                "native_fire_quiet_before_missile",
                { release = released }
            )
        end
        director.native_quiet_release_requested = true
        director.native_quiet_release_requests =
            director.native_quiet_release_requests + 1
        self.logger:emit("INFO", "native_fire_release_requested_before_missile", {
            action_id = director.action_id,
            previous_weapon = weapon_context.current_identity,
            reloading = weapon_context.reloading,
            samples = director.native_quiet_samples,
            shooting = weapon_context.shooting,
        })
        return Result.ok(
            false,
            "native_fire_release_observation_pending",
            "native_fire_quiet_before_missile"
        )
    end

    if director.native_quiet_samples >= MAX_NATIVE_QUIET_SAMPLES then
        return Result.err(
            "native_fire_quiet_not_observed_before_missile",
            "native firing or reloading did not become quiet before timeout",
            "native_fire_quiet_before_missile",
            {
                reloading = weapon_context.reloading,
                samples = director.native_quiet_samples,
                shooting = weapon_context.shooting,
                trigger_active = trigger_active,
            }
        )
    end
    return Result.ok(
        false,
        "native_fire_quiet_pending",
        "native_fire_quiet_before_missile"
    )
end

function WeaponDirector:observe_assault_restore_animation()
    local director = self.root.weapon_director
    director.assault_restore_animation_samples =
        director.assault_restore_animation_samples + 1
    local shooter = self.preparation.shooter
    local elapsed = self.ue:member(
        shooter,
        "ElapsedTimeSinceWeaponChange",
        finite_number
    )
    local interp = self.ue:member(
        shooter,
        "ChangeWeaponInterpTime",
        finite_number
    )
    local weight = self.ue:method(
        shooter,
        "GetChangeWeaponAnimationWeight",
        finite_number
    )
    if not elapsed.ok or not interp.ok or not weight.ok then
        return Result.err(
            "assault_restore_animation_evidence_unavailable",
            "assault-rifle weapon-change animation is not observable",
            "assault_restore_animation"
        )
    end
    director.assault_restore_last_elapsed = elapsed.value
    director.assault_restore_last_interp = interp.value
    director.assault_restore_last_weight = weight.value
    local endpoint = weight.value <= WEAPON_CHANGE_WEIGHT_EPSILON
        or weight.value >= 1.0 - WEAPON_CHANGE_WEIGHT_EPSILON
    local complete = elapsed.value >= math.max(0.0, interp.value)
        and endpoint
    if complete then
        director.assault_restore_animation_completions =
            director.assault_restore_animation_completions + 1
        self.logger:emit("INFO", "assault_restore_animation_completed", {
            action_id = director.action_id,
            elapsed = elapsed.value,
            interp = interp.value,
            samples = director.assault_restore_animation_samples,
            weight = weight.value,
        })
        return Result.ok(true, "assault_restore_animation_completed",
            "assault_restore_animation")
    end
    if director.assault_restore_animation_samples >=
        MAX_ASSAULT_RESTORE_ANIMATION_SAMPLES
    then
        return Result.err(
            "assault_restore_animation_not_completed",
            "assault-rifle weapon-change animation timed out",
            "assault_restore_animation"
        )
    end
    return Result.ok(false, "assault_restore_animation_pending",
        "assault_restore_animation")
end

function WeaponDirector:initialize_generated_weapon_magazine(
    shooter_ref,
    requested_weapon
)
    if type(shooter_ref) ~= "table"
        or shooter_ref.status ~= "PRESENT"
        or shooter_ref.object == nil
    then
        return Result.err(
            "generated_weapon_reference_unavailable",
            tostring(requested_weapon),
            "generated_weapon_magazine"
        )
    end
    if requested_weapon == MISSILE then
        local salvo_active = self.ue:member(
            shooter_ref.object,
            "bSalvoActive_Zoe",
            exact_boolean
        )
        local salvo_remaining = self.ue:member(
            shooter_ref.object,
            "SalvoRemaining_Zoe",
            valid_bullet_count
        )
        if not salvo_active.ok or not salvo_remaining.ok then
            return Result.err(
                "generated_weapon_salvo_blueprint_unavailable",
                tostring(salvo_active.message or salvo_active.code)
                    .. "|" .. tostring(salvo_remaining.message
                        or salvo_remaining.code),
                "generated_weapon_salvo"
            )
        end
        self.logger:emit("INFO", "generated_weapon_salvo_blueprint_ready", {
            interval_seconds = 0.5,
            requested_weapon = requested_weapon,
            salvo_rounds = 4,
            weapon_address = shooter_ref.address or "none",
        })
        return Result.ok({
            magazine_size = 4,
            remaining_bullets = 4,
            weapon_address = tostring(shooter_ref.address or "none"),
        }, "generated_weapon_salvo_blueprint_ready",
            "generated_weapon_salvo")
    end

    local before = self.ue:method(
        shooter_ref.object,
        "GetRemainBulletCount",
        valid_bullet_count
    )
    local magazine = self.ue:method(
        shooter_ref.object,
        "GetMagazineSize",
        valid_bullet_count
    )
    if not before.ok or not magazine.ok or magazine.value < 1 then
        return Result.err(
            "generated_weapon_magazine_unavailable",
            (before.message or before.code)
                .. "|" .. (magazine.message or magazine.code),
            "generated_weapon_magazine"
        )
    end
    local after = self.ue:method(
        shooter_ref.object,
        "GetRemainBulletCount",
        valid_bullet_count
    )
    if not after.ok then
        return Result.err(
            "generated_weapon_magazine_unobservable",
            tostring(after.message or after.code),
            "generated_weapon_magazine"
        )
    end
    self.logger:emit("INFO", "generated_npc_weapon_magazine_observed", {
        after_bullets = after.value,
        before_bullets = before.value,
        magazine_full = after.value == magazine.value,
        magazine_size = magazine.value,
        requested_weapon = requested_weapon,
        weapon_address = shooter_ref.address or "none",
    })
    return Result.ok({
        magazine_size = magazine.value,
        remaining_bullets = after.value,
        weapon_address = tostring(shooter_ref.address or "none"),
    }, "generated_weapon_magazine_ready", "generated_weapon_magazine")
end

function WeaponDirector:restart_native_assault_combat(
    context,
    target,
    shooter_ref,
    shooter_component
)
    local controller = self.ue:method_object(
        context.zoe_actor,
        "GetController"
    )
    if not controller.ok then
        return controller
    end
    local action_component = self.ue:method_object(
        controller.value,
        "GetAIActionComponent"
    )
    if not action_component.ok then
        return action_component
    end

    local top_action = self.ue:method_object(
        action_component.value,
        "GetCurrentTopParentAction_BP"
    )
    local current_action = self.ue:method_object(
        action_component.value,
        "GetCurrentAction_BP"
    )
    local top_description = top_action.ok
        and self.ue:describe_object(top_action.value) or nil
    local current_description = current_action.ok
        and self.ue:describe_object(current_action.value) or nil

    -- Keep PalAIActionCombat_Standard alive.  Removing the top action leaves
    -- the Otomo controller with no action tree, and AttackForEnemy only
    -- refreshes its target; it does not synchronously rebuild that tree.
    -- End only the current child action so the living combat parent can choose
    -- its normal reload/shoot action for the newly generated rifle.
    local separate_child = current_action.ok
        and top_action.ok
        and current_description.address ~= top_description.address
    if separate_child then
        local current_action_class = self.ue:method_object(
            current_action.value,
            "GetClass"
        )
        if not current_action_class.ok then
            return current_action_class
        end
        local terminated = self.ue:method(
            action_component.value,
            "TerminateCurrentActionByClass",
            nil,
            current_action_class.value
        )
        if not terminated.ok then
            return terminated
        end
        self.logger:emit(
            "INFO",
            "assault_rifle_stale_child_action_terminated",
            {
                action = current_description.full_name,
                top_action = top_description.full_name,
                target_address = target.target_address,
                weapon_address = shooter_ref.address or "none",
            }
        )
    end

    if shooter_component == nil then
        return Result.err(
            "assault_rifle_shooter_component_missing",
            "captured Shooter component is unavailable",
            "assault_combat_restart"
        )
    end

    if top_action.ok then
        local rebound = self.ue:method(
            shooter_component,
            "OnStartOwnerAction",
            nil,
            top_action.value
        )
        if not rebound.ok then
            self.logger:result(
                "WARN",
                "assault_rifle_shooter_rebind_failed",
                rebound,
                { weapon_address = shooter_ref.address or "none" }
            )
        else
            self.logger:emit("INFO", "assault_rifle_shooter_rebound", {
                action = top_description.full_name,
                target_address = target.target_address,
                weapon_address = shooter_ref.address or "none",
            })
        end
    else
        self.logger:result(
            "WARN",
            "assault_rifle_top_combat_action_unavailable",
            top_action,
            { weapon_address = shooter_ref.address or "none" }
        )
    end

    local reload_requested = false
    local remaining = self.ue:method(
        shooter_ref.object,
        "GetRemainBulletCount",
        valid_bullet_count
    )
    if remaining.ok and remaining.value == 0 then
        local reload = self.ue:method(
            shooter_component,
            "ReloadWeapon",
            nil
        )
        if not reload.ok then
            self.logger:result(
                "WARN",
                "assault_rifle_native_reload_request_failed",
                reload,
                { weapon_address = shooter_ref.address or "none" }
            )
        else
            reload_requested = true
            self.logger:emit("INFO", "assault_rifle_native_reload_requested", {
                magazine_size = 15,
                remaining_bullets = remaining.value,
                route = "PalShooterComponent.ReloadWeapon",
                weapon_address = shooter_ref.address or "none",
            })
        end
    end

    if target.target == nil then
        self.logger:emit("INFO", "assault_rifle_restored_without_target", {
            reload_requested = reload_requested,
            shooter_rebound = top_action.ok,
            weapon_address = shooter_ref.address or "none",
        })
        return Result.ok(
            true,
            "assault_rifle_restored_without_target",
            "assault_combat_restart"
        )
    end

    local restart_token = self.root:make_token(
        self.root:next_action_id()
    )
    local scheduled = self.root.actions:schedule(
        ASSAULT_COMBAT_RESTART_KEY,
        ASSAULT_COMBAT_RESTART_DELAY_MS,
        restart_token,
        function()
            local resumed = self.ue:method(
                controller.value,
                "AttackForEnemy",
                nil,
                target.target
            )
            if not resumed.ok then
                self.logger:result(
                    "WARN",
                    "assault_rifle_combat_resume_failed_native_fallback",
                    resumed,
                    { weapon_address = shooter_ref.address or "none" }
                )
                return resumed
            end

            -- ReloadWeapon can dispatch successfully before AttackForEnemy
            -- reconnects the native combat action yet still leave the new
            -- rifle at 0 bullets.  Retry once, in this same restore cycle,
            -- only when the first request did not start a reload.
            local reload_retry_requested = false
            if reload_requested then
                local retry_remaining = self.ue:method(
                    shooter_ref.object,
                    "GetRemainBulletCount",
                    valid_bullet_count
                )
                if retry_remaining.ok and retry_remaining.value == 0 then
                    local reloading = self.ue:method(
                        shooter_component,
                        "IsReloading",
                        exact_boolean
                    )
                    if reloading.ok and reloading.value == false then
                        local retry = self.ue:method(
                            shooter_component,
                            "ReloadWeapon",
                            nil
                        )
                        if retry.ok then
                            reload_retry_requested = true
                            self.logger:emit(
                                "INFO",
                                "assault_rifle_native_reload_retried_after_combat_resume",
                                {
                                    remaining_bullets = retry_remaining.value,
                                    route = "PalShooterComponent.ReloadWeapon",
                                    weapon_address = shooter_ref.address
                                        or "none",
                                }
                            )
                        else
                            self.logger:result(
                                "WARN",
                                "assault_rifle_native_reload_retry_failed_after_combat_resume",
                                retry,
                                {
                                    weapon_address = shooter_ref.address
                                        or "none",
                                }
                            )
                        end
                    end
                end
            end
            self.logger:emit("INFO", "assault_rifle_combat_resumed", {
                action = top_description ~= nil
                    and top_description.full_name or "unavailable",
                reload_retry_requested = reload_retry_requested,
                route = "BP_MonsterAIController_Otomo.AttackForEnemy",
                shooter_rebound = top_action.ok,
                target_address = target.target_address,
                weapon_address = shooter_ref.address or "none",
            })
            return Result.ok(
                true,
                "assault_rifle_combat_resumed",
                "assault_combat_restart"
            )
        end
    )
    if scheduled.ok then
        self.logger:emit("INFO", "assault_rifle_combat_restart_scheduled", {
            delay_ms = ASSAULT_COMBAT_RESTART_DELAY_MS,
            target_address = target.target_address,
            weapon_address = shooter_ref.address or "none",
        })
    end
    return scheduled
end

function WeaponDirector:process_action(context, target, weapon_context)
    local director = self.root.weapon_director
    local current = self:validate_action_token(target)
    if not current.ok then
        self:cancel_action(current.code, false)
        return Result.ok(false, "director_action_cancelled", "director_action")
    end
    if director.requested_weapon == MISSILE then
        local quiet = self:observe_native_quiet_before_missile(weapon_context)
        if not quiet.ok then
            local terminal = quiet.code ==
                    "native_fire_quiet_not_observed_before_missile"
                and "TIMED_OUT" or "FAILED"
            self:cancel_action(quiet.code, true, terminal)
            return Result.ok(
                false,
                "director_native_fire_quiet_failed",
                "director_action"
            )
        end
        if quiet.value ~= true then
            return quiet
        end
    elseif weapon_context.busy == true then
        return Result.ok(
            false,
            "director_action_waiting_for_quiet",
            "director_action"
        )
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
    if requested == W.ASSAULT_RIFLE or requested == MISSILE then
        local animation = self:observe_assault_restore_animation()
        if not animation.ok then
            self:cancel_action(animation.code, true, "TIMED_OUT")
            return Result.ok(false, "director_assault_restore_failed",
                "director_action")
        end
        if animation.value ~= true then
            return animation
        end
    end
    local shooter_ref = observed.value.shooter
    local loaded = self:initialize_generated_weapon_magazine(
        shooter_ref,
        requested
    )
    if not loaded.ok and requested == MISSILE then
        self:cancel_action(loaded.code, true, "FAILED")
        return Result.ok(false, "director_missile_load_failed",
            "director_action")
    end
    if not loaded.ok then
        self.logger:result("WARN", "assault_magazine_initialization_failed",
            loaded, {})
    end
    local initial_missile_bullets = requested == MISSILE
        and loaded.value.remaining_bullets or nil
    local missile_weapon_address = requested == MISSILE
        and loaded.value.weapon_address or nil
    -- complete() intentionally clears the preparation service's transient
    -- Shooter reference.  Preserve the verified live component for the
    -- assault handoff that runs after preparation ownership is released.
    local equipped_shooter_component = self.preparation.shooter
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
        director.native_missile_initial_bullets = initial_missile_bullets
        director.native_missile_last_bullets = nil
        director.native_missile_target_address = target.target_address
        director.native_missile_target_presence_epoch =
            target.target_presence_epoch
        director.native_missile_weapon_address = missile_weapon_address
        ready = self:transition(
            S.MISSILE_LAUNCHER_READY,
            "native_missile_salvo_ready",
            {
                current_weapon = requested,
                initial_bullets = initial_missile_bullets,
                expected_bullets = 4,
                firing_owner = "WEAPON_BLUEPRINT",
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
    if requested == MISSILE then
        local triggered = self.ue:method(
            shooter_ref.object,
            "OnPullTrigger",
            nil
        )
        if not triggered.ok then
            self.logger:result(
                "WARN",
                "blueprint_salvo_start_failed_native_fallback",
                triggered,
                { weapon_address = missile_weapon_address }
            )
            return ready
        end
        self.logger:emit("INFO", "blueprint_salvo_started_after_equip", {
            requested_weapon = requested,
            weapon_address = missile_weapon_address,
        })
    else
        -- GenerateWeapn replaces the actor while the top native combat action
        -- remains alive. Rebind its verified Shooter component and request
        -- the stock reload path without destroying that combat owner.
        local restarted = self:restart_native_assault_combat(
            context,
            target,
            shooter_ref,
            equipped_shooter_component
        )
        if not restarted.ok then
            self.logger:result(
                "WARN",
                "assault_rifle_combat_restart_failed_native_fallback",
                restarted,
                { weapon_address = shooter_ref.address or "none" }
            )
            return ready
        end
    end
    return ready
end

function WeaponDirector:observe_native_missile_magazine(context)
    local director = self.root.weapon_director
    local components = self.preparation:discover_components(context.zoe_actor)
    if not components.ok then
        return components
    end
    local shooter_ref = self.preparation:read_shooter_weapon()
    if not shooter_ref.ok
        or shooter_ref.value.status ~= "PRESENT"
        or shooter_ref.value.object == nil
        or type(shooter_ref.value.identity) ~= "table"
        or shooter_ref.value.identity.status ~= ID.MISSILE_LAUNCHER
    then
        return Result.err(
            "native_missile_weapon_reference_changed",
            "the equipped weapon is not the active missile launcher",
            "native_missile_magazine"
        )
    end
    local address = tostring(shooter_ref.value.address or "none")
    if director.native_missile_weapon_address ~= nil
        and address ~= director.native_missile_weapon_address
    then
        return Result.err(
            "native_missile_weapon_instance_changed",
            address,
            "native_missile_magazine"
        )
    end
    local active = self.ue:member(
        shooter_ref.value.object,
        "bSalvoActive_Zoe",
        exact_boolean
    )
    local remaining = self.ue:member(
        shooter_ref.value.object,
        "SalvoRemaining_Zoe",
        valid_bullet_count
    )
    if not active.ok or not remaining.ok then
        return Result.err(
            "native_missile_salvo_state_unavailable",
            tostring(active.message or active.code)
                .. "|" .. tostring(remaining.message or remaining.code),
            "native_missile_salvo"
        )
    end
    if active.value == true or remaining.value > 0 then
        if director.native_missile_last_bullets ~= remaining.value then
            self.logger:emit("INFO", "native_missile_salvo_changed", {
                active = active.value,
                remaining_bullets = remaining.value,
                weapon_address = address,
            })
        end
        director.native_missile_last_bullets = remaining.value
        return Result.ok(
            math.max(1, remaining.value),
            "native_missile_salvo_active",
            "native_missile_salvo"
        )
    end
    if director.native_missile_last_bullets == nil then
        return Result.ok(
            1,
            "native_missile_salvo_waiting_for_trigger",
            "native_missile_salvo"
        )
    end
    return Result.ok(
        0,
        "native_missile_salvo_completed",
        "native_missile_salvo"
    )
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
    local deployment_started = director.state == S.DORMANT
        or director.missile_ready_at == 0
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
    if deployment_started then
        local initial_cooldown = self:start_cooldown(
            MISSILE,
            now,
            "ZOE_DEPLOYED_DEFAULT_ASSAULT_RIFLE"
        )
        if not initial_cooldown.ok then
            return initial_cooldown
        end
    else
        self:update_cooldowns(now)
    end

    if self.root.weapon_action.owner_count == 1 then
        return self.weapon_action:observe()
    end
    local restoring_assault = director.state == S.MISSILE_LAUNCHER_READY
        or (director.action_id ~= nil
            and director.requested_weapon == W.ASSAULT_RIFLE)
    local target_result = self:target_context(context)
    if not target_result.ok and restoring_assault then
        target_result = Result.ok(
            self:unbound_assault_restore_target(),
            "unbound_assault_restore_target",
            "director_observe"
        )
    end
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
    if director.action_id ~= nil
        and director.target_bound == true
        and (target.target_present ~= true
            or target.target_address ~= director.target_address
            or target.target_epoch ~= director.target_epoch)
    then
        return self:cancel_action("TARGET_CANCELLED_OR_CHANGED", false)
    end

    if director.action_id == nil
        and director.state == S.MISSILE_LAUNCHER_READY
    then
        local magazine = self:observe_native_missile_magazine(context)
        if not magazine.ok then
            return magazine
        end
        if magazine.value > 0 then
            return Result.ok(
                false,
                "weapon_blueprint_running_missile_salvo",
                "director_observe"
            )
        end
        director.missile_completed_target_address =
            director.native_missile_target_address
        director.missile_completed_target_presence_epoch =
            director.native_missile_target_presence_epoch
        local cooldown = self:start_cooldown(
            MISSILE,
            now,
            "BLUEPRINT_FULL_SALVO_COMPLETED"
        )
        if not cooldown.ok then
            return cooldown
        end
        self.logger:emit("INFO", "native_missile_salvo_completed", {
            cooldown_seconds = cooldown.value,
            initial_bullets = director.native_missile_initial_bullets,
            remaining_bullets = magazine.value,
            restore_weapon = W.ASSAULT_RIFLE,
            weapon_address = director.native_missile_weapon_address,
        })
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
    local restore_assault = director.state == S.MISSILE_LAUNCHER_READY
    if not restore_assault then
        return Result.ok(false, "director_waiting_for_native_target_event",
            "director_observe")
    end
    if current_weapon == W.ASSAULT_RIFLE then
        return self:transition(
            S.EVALUATING,
            "native_assault_rifle_already_restored"
        )
    end
    local active = self:transition(
        S.ACTION_ACTIVE,
        "MISSILE_MAGAZINE_EMPTY_RESTORE_NATIVE_ASSAULT_RIFLE"
    )
    if not active.ok then
        return active
    end
    local begun = self:begin_action(
        W.ASSAULT_RIFLE,
        target,
        POLICY_ASSAULT
    )
    if not begun.ok then
        return begun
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
    director.missile_completed_target_address = nil
    director.missile_completed_target_presence_epoch = nil
    director.missile_cooldown_remaining_seconds = 0
    director.missile_failed_target_address = nil
    director.missile_failed_target_epoch = nil
    director.missile_failed_target_presence_epoch = nil
    director.missile_ready_at = 0
    director.missile_retry_backoff_remaining_seconds = 0
    director.missile_retry_ready_at = 0
    director.native_missile_initial_bullets = nil
    director.native_missile_last_bullets = nil
    director.native_missile_target_address = nil
    director.native_missile_target_presence_epoch = nil
    director.native_missile_weapon_address = nil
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
