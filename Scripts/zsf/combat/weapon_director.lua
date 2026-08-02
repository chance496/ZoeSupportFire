local Result = require("zsf.result")
local GrenadePolicy = require("zsf.combat.grenade_policy")
local RocketLauncherPolicy = require("zsf.combat.rocket_launcher_policy")
local ShotgunPolicy = require("zsf.combat.shotgun_policy")
local SniperPolicy = require("zsf.combat.sniper_policy")
local WeaponIdentity = require("zsf.combat.weapon_identity")
local WeaponPreparation = require("zsf.combat.weapon_preparation")
local WeaponState = require("zsf.combat.weapon_state")

local WeaponDirector = {}
WeaponDirector.__index = WeaponDirector

WeaponDirector.STATES = {
    DORMANT = "DORMANT",
    EVALUATING = "EVALUATING",
    WAITING_FOR_STABLE_CONTEXT = "WAITING_FOR_STABLE_CONTEXT",
    REQUESTING_SHOTGUN = "REQUESTING_SHOTGUN",
    WAITING_FOR_SHOTGUN_READY = "WAITING_FOR_SHOTGUN_READY",
    SHOTGUN_READY = "SHOTGUN_READY",
    REQUESTING_SNIPER = "REQUESTING_SNIPER",
    WAITING_FOR_SNIPER_READY = "WAITING_FOR_SNIPER_READY",
    SNIPER_READY = "SNIPER_READY",
    REQUESTING_GRENADE = "REQUESTING_GRENADE",
    WAITING_FOR_GRENADE_READY = "WAITING_FOR_GRENADE_READY",
    GRENADE_READY = "GRENADE_READY",
    REQUESTING_ROCKET_LAUNCHER = "REQUESTING_ROCKET_LAUNCHER",
    WAITING_FOR_ROCKET_LAUNCHER_READY =
        "WAITING_FOR_ROCKET_LAUNCHER_READY",
    ROCKET_LAUNCHER_READY = "ROCKET_LAUNCHER_READY",
    ACTION_ACTIVE = "ACTION_ACTIVE",
    RECOVERING = "RECOVERING",
    BLOCKED = "BLOCKED",
}

local S = WeaponDirector.STATES
local W = ShotgunPolicy.WEAPONS
local D = ShotgunPolicy.DECISIONS
local SNIPER = SniperPolicy.WEAPONS.SNIPER_RIFLE
local GRENADE = GrenadePolicy.WEAPONS.GRENADE
local ROCKET = RocketLauncherPolicy.WEAPONS.ROCKET_LAUNCHER
local ID = WeaponIdentity.STATUS
local PREP = WeaponPreparation.REQUESTS
local PREP_STATES = WeaponState.STATES
local MAX_ACTION_SAMPLES = 8
local OWNER = "WEAPON_DIRECTOR"
local POLICY_SHOTGUN = "SHOTGUN_POLICY"
local POLICY_SNIPER = "SNIPER_POLICY"
local POLICY_GRENADE = "GRENADE_POLICY"
local POLICY_ROCKET = "ROCKET_LAUNCHER_POLICY"
local PAL_UTILITY_CLASS = "/Script/Pal.PalUtility"

local DIRECT_FIRE_ROUTES = {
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
        [S.REQUESTING_SHOTGUN] = true,
        [S.REQUESTING_SNIPER] = true,
        [S.REQUESTING_GRENADE] = true,
        [S.REQUESTING_ROCKET_LAUNCHER] = true,
        [S.SHOTGUN_READY] = true,
        [S.SNIPER_READY] = true,
        [S.GRENADE_READY] = true,
        [S.ROCKET_LAUNCHER_READY] = true,
        [S.ACTION_ACTIVE] = true,
        [S.BLOCKED] = true,
    },
    [S.WAITING_FOR_STABLE_CONTEXT] = {
        [S.DORMANT] = true,
        [S.EVALUATING] = true,
        [S.REQUESTING_SHOTGUN] = true,
        [S.REQUESTING_SNIPER] = true,
        [S.REQUESTING_GRENADE] = true,
        [S.REQUESTING_ROCKET_LAUNCHER] = true,
        [S.SHOTGUN_READY] = true,
        [S.SNIPER_READY] = true,
        [S.GRENADE_READY] = true,
        [S.ROCKET_LAUNCHER_READY] = true,
        [S.ACTION_ACTIVE] = true,
        [S.RECOVERING] = true,
        [S.BLOCKED] = true,
    },
    [S.REQUESTING_SHOTGUN] = {
        [S.DORMANT] = true,
        [S.WAITING_FOR_SHOTGUN_READY] = true,
        [S.RECOVERING] = true,
        [S.BLOCKED] = true,
    },
    [S.WAITING_FOR_SHOTGUN_READY] = {
        [S.DORMANT] = true,
        [S.SHOTGUN_READY] = true,
        [S.RECOVERING] = true,
        [S.BLOCKED] = true,
    },
    [S.SHOTGUN_READY] = {
        [S.DORMANT] = true,
        [S.EVALUATING] = true,
        [S.WAITING_FOR_STABLE_CONTEXT] = true,
        [S.REQUESTING_SNIPER] = true,
        [S.REQUESTING_GRENADE] = true,
        [S.REQUESTING_ROCKET_LAUNCHER] = true,
        [S.ACTION_ACTIVE] = true,
        [S.BLOCKED] = true,
    },
    [S.REQUESTING_SNIPER] = {
        [S.DORMANT] = true,
        [S.WAITING_FOR_SNIPER_READY] = true,
        [S.RECOVERING] = true,
        [S.BLOCKED] = true,
    },
    [S.WAITING_FOR_SNIPER_READY] = {
        [S.DORMANT] = true,
        [S.SNIPER_READY] = true,
        [S.RECOVERING] = true,
        [S.BLOCKED] = true,
    },
    [S.SNIPER_READY] = {
        [S.DORMANT] = true,
        [S.EVALUATING] = true,
        [S.WAITING_FOR_STABLE_CONTEXT] = true,
        [S.REQUESTING_SHOTGUN] = true,
        [S.REQUESTING_GRENADE] = true,
        [S.REQUESTING_ROCKET_LAUNCHER] = true,
        [S.ACTION_ACTIVE] = true,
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
        [S.REQUESTING_SHOTGUN] = true,
        [S.REQUESTING_SNIPER] = true,
        [S.REQUESTING_ROCKET_LAUNCHER] = true,
        [S.ACTION_ACTIVE] = true,
        [S.BLOCKED] = true,
    },
    [S.REQUESTING_ROCKET_LAUNCHER] = {
        [S.DORMANT] = true,
        [S.WAITING_FOR_ROCKET_LAUNCHER_READY] = true,
        [S.RECOVERING] = true,
        [S.BLOCKED] = true,
    },
    [S.WAITING_FOR_ROCKET_LAUNCHER_READY] = {
        [S.DORMANT] = true,
        [S.ROCKET_LAUNCHER_READY] = true,
        [S.RECOVERING] = true,
        [S.BLOCKED] = true,
    },
    [S.ROCKET_LAUNCHER_READY] = {
        [S.DORMANT] = true,
        [S.EVALUATING] = true,
        [S.WAITING_FOR_STABLE_CONTEXT] = true,
        [S.REQUESTING_SHOTGUN] = true,
        [S.REQUESTING_SNIPER] = true,
        [S.REQUESTING_GRENADE] = true,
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
    return type(value) == "boolean", "expected an exact boolean"
end

local function weapon_name(status, generator_status)
    if status == ID.ASSAULT_RIFLE then
        return W.ASSAULT_RIFLE
    end
    if status == ID.SHOTGUN then
        return W.SHOTGUN
    end
    if status == ID.SNIPER_RIFLE then
        return SNIPER
    end
    if status == ID.GRENADE then
        return GRENADE
    end
    if status == ID.ROCKET_LAUNCHER then
        return ROCKET
    end
    if generator_status == "ABSENT" then
        return W.NONE
    end
    return "UNKNOWN"
end

local function request_for(weapon)
    if weapon == W.SHOTGUN then
        return PREP.SHOTGUN
    end
    if weapon == W.ASSAULT_RIFLE then
        return PREP.ASSAULT_RIFLE
    end
    if weapon == SNIPER then
        return PREP.SNIPER_RIFLE
    end
    if weapon == GRENADE then
        return PREP.GRENADE
    end
    if weapon == ROCKET then
        return PREP.ROCKET_LAUNCHER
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

local function grenade_context_current(target)
    return target.target_present == true
        and target.target_verdict == "ALLOW"
        and target.alive == true
        and target.hostile == true
        and target.friendly == false
        and target.neutral == false
        and target.unknown == false
        and target.stable == true
        and target.grenade_self_distance_clear == true
        and target.grenade_trajectory_clear == true
        and type(target.distance_m) == "number"
        and target.distance_m >= GrenadePolicy.DEFAULTS.exit_min_range_m
        and target.distance_m <= GrenadePolicy.DEFAULTS.exit_max_range_m
end

local function rocket_context_current(target)
    return target.target_present == true
        and target.target_verdict == "ALLOW"
        and target.alive == true
        and target.hostile == true
        and target.friendly == false
        and target.neutral == false
        and target.unknown == false
        and target.stable == true
        and target.rocket_self_distance_clear == true
        and target.rocket_projectile_path_clear == true
        and target.rocket_impact_region_clear == true
        and type(target.distance_m) == "number"
        and target.distance_m
            >= RocketLauncherPolicy.DEFAULTS.exit_min_range_m
        and target.distance_m
            <= RocketLauncherPolicy.DEFAULTS.exit_max_range_m
end

function WeaponDirector.new(root, ue, logger, preparation, weapon_action)
    root.weapon_director = {
        action_id = nil,
        action_samples = 0,
        blocked_reason = nil,
        blocked_target_signature = nil,
        cancelled_actions = 0,
        completed_actions = 0,
        last_terminal = "NONE",
        owner = nil,
        owner_count = 0,
        grenade_policy_state = GrenadePolicy.initial_state(),
        rocket_policy_state = RocketLauncherPolicy.initial_state(),
        policy_state = ShotgunPolicy.initial_state(),
        sniper_policy_state = SniperPolicy.initial_state(),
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
        explosive_utility = nil,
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
        close_range_m = ShotgunPolicy.DEFAULTS.close_range_m,
        exit_range_m = ShotgunPolicy.DEFAULTS.exit_range_m,
        sniper_entry_range_m = SniperPolicy.DEFAULTS.entry_range_m,
        sniper_exit_range_m = SniperPolicy.DEFAULTS.exit_range_m,
        grenade_entry_min_range_m =
            GrenadePolicy.DEFAULTS.entry_min_range_m,
        grenade_entry_max_range_m =
            GrenadePolicy.DEFAULTS.entry_max_range_m,
        rocket_entry_min_range_m =
            RocketLauncherPolicy.DEFAULTS.entry_min_range_m,
        rocket_entry_max_range_m =
            RocketLauncherPolicy.DEFAULTS.entry_max_range_m,
        firing_enabled = true,
        maximum_action_samples = MAX_ACTION_SAMPLES,
        owner = OWNER,
        safety_category = ShotgunPolicy.SAFETY_CATEGORY,
        sniper_safety_category = SniperPolicy.SAFETY_CATEGORY,
        grenade_safety_category = GrenadePolicy.SAFETY_CATEGORY,
        rocket_safety_category = RocketLauncherPolicy.SAFETY_CATEGORY,
        shotgun_discharge_enabled = true,
        sniper_discharge_enabled = true,
        grenade_discharge_enabled = true,
        rocket_discharge_enabled = true,
    })
    return Result.ok(true, "weapon_director_started", "director_start")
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

function WeaponDirector:get_explosive_utility()
    if self.explosive_utility ~= nil then
        local current = self.ue:is_valid(self.explosive_utility)
        if current.ok then
            return Result.ok(
                self.explosive_utility,
                "cached_explosive_utility",
                "explosive_safety_utility"
            )
        end
        self.explosive_utility = nil
    end
    local utility_class = self.ue:static_find(PAL_UTILITY_CLASS)
    if not utility_class.ok then
        return utility_class
    end
    local utility = self.ue:method_object(utility_class.value, "GetCDO")
    if not utility.ok then
        return utility
    end
    self.explosive_utility = utility.value
    return Result.ok(
        utility.value,
        "explosive_utility_ready",
        "explosive_safety_utility"
    )
end

function WeaponDirector:explosive_safety_context(
    context,
    target,
    target_address,
    distance_m,
    settings
)
    local config = settings or {}
    local safety = {
        reason = "EXPLOSIVE_SAFETY_NOT_EVALUATED",
        self_distance_clear = nil,
        impact_region_clear = nil,
        projectile_path_clear = nil,
    }
    if type(distance_m) ~= "number"
        or type(config.exit_min_range_m) ~= "number"
        or type(config.exit_max_range_m) ~= "number"
        or distance_m < config.exit_min_range_m
        or distance_m > config.exit_max_range_m
    then
        safety.reason = "OUTSIDE_EXPLOSIVE_SAFETY_RANGE"
        return safety
    end
    safety.self_distance_clear =
        type(config.minimum_self_distance_m) == "number"
        and distance_m >= config.minimum_self_distance_m
    if safety.self_distance_clear ~= true then
        safety.reason = "UNSAFE_SELF_DISTANCE"
        return safety
    end
    if type(context) ~= "table" or context.zoe_actor == nil then
        safety.reason = "SHOOTER_CONTEXT_UNKNOWN"
        return safety
    end

    local utility = self:get_explosive_utility()
    if not utility.ok then
        safety.reason = "EXPLOSIVE_TRACE_UTILITY_UNKNOWN"
        return safety
    end
    local trajectory = self.ue:method(
        utility.value,
        "LineTraceToTarget_ForAIAttack",
        exact_boolean,
        context.zoe_actor,
        target,
        60.0
    )
    if not trajectory.ok then
        safety.reason = "TRAJECTORY_SAFETY_UNKNOWN"
        return safety
    end
    safety.projectile_path_clear = trajectory.value == true
    if safety.projectile_path_clear ~= true then
        safety.reason = "TRAJECTORY_UNSAFE"
        return safety
    end

    local final_target = self.ue:address(target)
    if not final_target.ok
        or tostring(final_target.value) ~= tostring(target_address)
    then
        safety.reason = "TARGET_CHANGED_DURING_EXPLOSIVE_SAFETY"
        return safety
    end
    safety.impact_region_clear = true
    safety.reason = "EXPLOSIVE_SAFETY_CLEAR"
    return safety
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
            grenade_self_distance_clear = nil,
            grenade_trajectory_clear = nil,
            rocket_impact_region_clear = nil,
            rocket_projectile_path_clear = nil,
            rocket_self_distance_clear = nil,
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
    if not distance.ok or distance.value < 0 then
        return Result.err(
            "director_distance_unknown",
            distance.message or distance.code,
            "director_target_context"
        )
    end
    local allowed = combat.target_verdict == "ALLOW"
    local route = tostring(combat.selected_target_route or "none")
    local direct_fire_context_clear = allowed
        and DIRECT_FIRE_ROUTES[route] == true
    local grenade_safety = self:explosive_safety_context(
        context,
        target,
        tostring(first.value),
        distance.value / 100.0,
        {
            exit_max_range_m = GrenadePolicy.DEFAULTS.exit_max_range_m,
            exit_min_range_m = GrenadePolicy.DEFAULTS.exit_min_range_m,
            minimum_self_distance_m =
                GrenadePolicy.DEFAULTS.minimum_self_distance_m,
        }
    )
    local rocket_safety = self:explosive_safety_context(
        context,
        target,
        tostring(first.value),
        distance.value / 100.0,
        {
            exit_max_range_m =
                RocketLauncherPolicy.DEFAULTS.exit_max_range_m,
            exit_min_range_m =
                RocketLauncherPolicy.DEFAULTS.exit_min_range_m,
            minimum_self_distance_m =
                RocketLauncherPolicy.DEFAULTS.minimum_self_distance_m,
        }
    )
    return Result.ok({
        alive = allowed,
        distance_m = distance.value / 100.0,
        direct_fire_context_clear = direct_fire_context_clear,
        friendly = false,
        hostile = allowed,
        neutral = false,
        protected_region_clear = allowed,
        grenade_self_distance_clear = grenade_safety.self_distance_clear,
        grenade_trajectory_clear = grenade_safety.projectile_path_clear,
        grenade_safety_reason = grenade_safety.reason,
        rocket_impact_region_clear = rocket_safety.impact_region_clear,
        rocket_projectile_path_clear =
            rocket_safety.projectile_path_clear,
        rocket_self_distance_clear = rocket_safety.self_distance_clear,
        rocket_safety_reason = rocket_safety.reason,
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
    director.target_bound = weapon == W.SHOTGUN
        or weapon == SNIPER
        or weapon == GRENADE
        or weapon == ROCKET
    self.logger:emit("INFO", "weapon_director_action_started", {
        action_id = director.action_id,
        owner = OWNER,
        owner_count = director.owner_count,
        requested_identity = request.identity,
        requested_weapon = weapon,
        safety_category = policy_family == POLICY_SNIPER
                and SniperPolicy.SAFETY_CATEGORY
            or policy_family == POLICY_GRENADE
                and GrenadePolicy.SAFETY_CATEGORY
            or policy_family == POLICY_ROCKET
                and RocketLauncherPolicy.SAFETY_CATEGORY
            or ShotgunPolicy.SAFETY_CATEGORY,
        target_address = target.target_address or "none",
        target_epoch = target.target_epoch or "none",
    })
    return Result.ok(director.action_id, "director_action_started", "director_action_begin")
end

function WeaponDirector:finish_action(terminal, reason)
    local director = self.root.weapon_director
    local action_id = director.action_id
    local requested_policy = director.requested_policy
    local requested = director.requested_weapon
    director.last_terminal = terminal
    if terminal == "COMPLETED" then
        director.completed_actions = director.completed_actions + 1
        if requested_policy == POLICY_SNIPER then
            director.sniper_policy_state = SniperPolicy.after_completion(
                director.sniper_policy_state,
                requested
            )
        elseif requested_policy == POLICY_GRENADE then
            director.grenade_policy_state = GrenadePolicy.after_completion(
                director.grenade_policy_state,
                requested
            )
        elseif requested_policy == POLICY_ROCKET then
            director.rocket_policy_state =
                RocketLauncherPolicy.after_completion(
                    director.rocket_policy_state,
                    requested
                )
        else
            director.policy_state = ShotgunPolicy.after_completion(
                director.policy_state,
                requested
            )
        end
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

function WeaponDirector:process_action(context, target, weapon_context)
    local director = self.root.weapon_director
    local current = self:validate_action_token(target)
    if not current.ok then
        self:cancel_action(current.code, false)
        return Result.ok(false, "director_action_cancelled", "director_action")
    end
    if director.requested_weapon == SNIPER then
        local sniper_context_current = target.target_present == true
            and target.target_verdict == "ALLOW"
            and target.alive == true
            and target.hostile == true
            and target.friendly == false
            and target.neutral == false
            and target.unknown == false
            and target.stable == true
            and target.direct_fire_context_clear == true
            and target.protected_region_clear == true
            and type(target.distance_m) == "number"
            and target.distance_m > SniperPolicy.DEFAULTS.exit_range_m
        if not sniper_context_current then
            return self:cancel_action("SNIPER_CONTEXT_LOST", false)
        end
    end
    if director.requested_weapon == GRENADE
        and not grenade_context_current(target)
    then
        return self:cancel_action("GRENADE_SAFETY_OR_CONTEXT_LOST", false)
    end
    if director.requested_weapon == ROCKET
        and not rocket_context_current(target)
    then
        return self:cancel_action("ROCKET_SAFETY_OR_CONTEXT_LOST", false)
    end
    if weapon_context.busy == true then
        return Result.ok(false, "director_action_waiting_for_quiet", "director_action")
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
        target_address = target.target_address,
        target_epoch = target.target_epoch,
        weapon = observed.value.current_identity,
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
    if requested == W.SHOTGUN then
        ready = self:transition(S.SHOTGUN_READY, "observable_shotgun_ready", {
            current_weapon = requested,
        })
    elseif requested == SNIPER then
        ready = self:transition(S.SNIPER_READY, "observable_sniper_ready", {
            current_weapon = requested,
        })
    elseif requested == GRENADE then
        ready = self:transition(S.GRENADE_READY, "observable_grenade_ready", {
            current_weapon = requested,
            discharge_enabled = true,
        })
    elseif requested == ROCKET then
        ready = self:transition(
            S.ROCKET_LAUNCHER_READY,
            "observable_rocket_launcher_ready",
            {
                current_weapon = requested,
                discharge_enabled = true,
            }
        )
    else
        return self:transition(S.EVALUATING, "observable_assault_rifle_ready", {
            current_weapon = requested,
        })
    end
    if not ready.ok then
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

    local target_result = self:target_context(context)
    if not target_result.ok then
        if director.action_id ~= nil then
            self:cancel_action(target_result.code, false)
        end
        return self:transition(S.BLOCKED, target_result.code)
    end
    local target = target_result.value
    if self.root.weapon_action.owner_count == 1 then
        return self.weapon_action:observe(context, target)
    end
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
    local common_policy_input = {
        alive = target.alive,
        current_weapon = current_weapon,
        distance_m = target.distance_m,
        direct_fire_context_clear = target.direct_fire_context_clear,
        explosive = false,
        friendly = target.friendly,
        hostile = target.hostile,
        neutral = target.neutral,
        protected_region_clear = target.protected_region_clear,
        stable = target.stable,
        target_present = target.target_present,
        target_signature = target.target_signature,
        target_verdict = target.target_verdict,
        unknown = target.unknown,
    }
    local distance_known = target.target_present == true
        and type(target.distance_m) == "number"
    local rocket_safety_explicit =
        target.rocket_self_distance_clear == false
        or target.rocket_projectile_path_clear == false
        or target.rocket_impact_region_clear == false
        or (target.rocket_self_distance_clear == true
            and target.rocket_projectile_path_clear == true
            and target.rocket_impact_region_clear == true)
    local use_rocket_policy = current_weapon == ROCKET
        or (rocket_safety_explicit
            and distance_known
            and target.distance_m
                >= RocketLauncherPolicy.DEFAULTS.exit_min_range_m
            and target.distance_m
                <= RocketLauncherPolicy.DEFAULTS.exit_max_range_m)
    local grenade_safety_explicit =
        target.grenade_self_distance_clear == false
        or target.grenade_trajectory_clear == false
        or (target.grenade_self_distance_clear == true
            and target.grenade_trajectory_clear == true)
    local use_grenade_policy = current_weapon == GRENADE
        or (grenade_safety_explicit
            and distance_known
            and target.distance_m
                >= GrenadePolicy.DEFAULTS.exit_min_range_m
            and target.distance_m
                <= GrenadePolicy.DEFAULTS.exit_max_range_m)
    local use_sniper_policy = current_weapon == SNIPER
        or (target.target_present == true
            and type(target.distance_m) == "number"
            and target.distance_m > SniperPolicy.DEFAULTS.exit_range_m)
    local policy_family = POLICY_SHOTGUN
    local policy = nil
    if use_rocket_policy then
        common_policy_input.safety_category =
            RocketLauncherPolicy.SAFETY_CATEGORY
        common_policy_input.explosive = true
        common_policy_input.impact_region_clear =
            target.rocket_impact_region_clear
        common_policy_input.projectile_path_clear =
            target.rocket_projectile_path_clear
        common_policy_input.rocket_launcher_identity =
            RocketLauncherPolicy.EXACT_IDENTITY
        common_policy_input.self_distance_clear =
            target.rocket_self_distance_clear
        policy = RocketLauncherPolicy.evaluate(
            common_policy_input,
            director.rocket_policy_state
        )
        director.rocket_policy_state = policy.state
        policy_family = POLICY_ROCKET
    elseif use_grenade_policy then
        common_policy_input.safety_category = GrenadePolicy.SAFETY_CATEGORY
        common_policy_input.explosive = true
        common_policy_input.grenade_identity = GrenadePolicy.EXACT_IDENTITY
        common_policy_input.self_distance_clear =
            target.grenade_self_distance_clear
        common_policy_input.trajectory_clear =
            target.grenade_trajectory_clear
        policy = GrenadePolicy.evaluate(
            common_policy_input,
            director.grenade_policy_state
        )
        director.grenade_policy_state = policy.state
        policy_family = POLICY_GRENADE
    elseif use_sniper_policy then
        common_policy_input.safety_category = SniperPolicy.SAFETY_CATEGORY
        policy = SniperPolicy.evaluate(
            common_policy_input,
            director.sniper_policy_state
        )
        director.sniper_policy_state = policy.state
        policy_family = POLICY_SNIPER
    else
        common_policy_input.safety_category = ShotgunPolicy.SAFETY_CATEGORY
        policy = ShotgunPolicy.evaluate(
            common_policy_input,
            director.policy_state
        )
        director.policy_state = policy.state
    end
    self.logger:emit("DEBUG", "weapon_policy_decision", {
        current_weapon = current_weapon,
        decision = policy.decision,
        desired_weapon = policy.desired_weapon,
        distance_m = target.distance_m or "unknown",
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
        if current_weapon == W.SHOTGUN and target.target_present == true then
            return self:transition(S.SHOTGUN_READY, policy.reason)
        end
        if current_weapon == SNIPER and target.target_present == true then
            return self:transition(S.SNIPER_READY, policy.reason)
        end
        if current_weapon == GRENADE and target.target_present == true then
            return self:transition(S.GRENADE_READY, policy.reason)
        end
        if current_weapon == ROCKET and target.target_present == true then
            return self:transition(S.ROCKET_LAUNCHER_READY, policy.reason)
        end
        return self:transition(S.EVALUATING, policy.reason)
    end
    if policy.decision == D.WAIT_DWELL
        or policy.decision == D.WAIT_COOLDOWN
        or weapon_context.value.busy == true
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

    if policy.desired_weapon == W.SHOTGUN then
        local requesting = self:transition(
            S.REQUESTING_SHOTGUN,
            policy.reason
        )
        if not requesting.ok then
            return requesting
        end
    elseif policy.desired_weapon == SNIPER then
        local requesting = self:transition(
            S.REQUESTING_SNIPER,
            policy.reason
        )
        if not requesting.ok then
            return requesting
        end
    elseif policy.desired_weapon == GRENADE then
        local requesting = self:transition(
            S.REQUESTING_GRENADE,
            policy.reason
        )
        if not requesting.ok then
            return requesting
        end
    elseif policy.desired_weapon == ROCKET then
        local requesting = self:transition(
            S.REQUESTING_ROCKET_LAUNCHER,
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
    if policy.desired_weapon == W.SHOTGUN then
        local waiting = self:transition(
            S.WAITING_FOR_SHOTGUN_READY,
            "shotgun_action_serialized"
        )
        if not waiting.ok then
            return waiting
        end
    elseif policy.desired_weapon == SNIPER then
        local waiting = self:transition(
            S.WAITING_FOR_SNIPER_READY,
            "sniper_action_serialized"
        )
        if not waiting.ok then
            return waiting
        end
    elseif policy.desired_weapon == GRENADE then
        local waiting = self:transition(
            S.WAITING_FOR_GRENADE_READY,
            "grenade_action_serialized"
        )
        if not waiting.ok then
            return waiting
        end
    elseif policy.desired_weapon == ROCKET then
        local waiting = self:transition(
            S.WAITING_FOR_ROCKET_LAUNCHER_READY,
            "rocket_launcher_action_serialized"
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
    self.explosive_utility = nil
    self.root.weapon_director_actor = nil
    director.blocked_reason = nil
    director.blocked_target_signature = nil
    director.policy_state = ShotgunPolicy.initial_state()
    director.sniper_policy_state = SniperPolicy.initial_state()
    director.grenade_policy_state = GrenadePolicy.initial_state()
    director.rocket_policy_state = RocketLauncherPolicy.initial_state()
    if director.state ~= S.DORMANT then
        return self:transition(S.DORMANT, reason or "director_clear")
    end
    return Result.ok(false, "director_already_dormant", "director_clear")
end

function WeaponDirector.allowed_transitions()
    return ALLOWED
end

return WeaponDirector
