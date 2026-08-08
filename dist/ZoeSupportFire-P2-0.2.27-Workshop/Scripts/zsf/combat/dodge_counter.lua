local DodgePolicy = require("zsf.combat.dodge_policy")
local Result = require("zsf.result")

local DodgeCounter = {}
DodgeCounter.__index = DodgeCounter

DodgeCounter.STATES = {
    DORMANT = "DORMANT",
    ROLLING = "ROLLING",
}

local DAMAGE_HOOKS = {
    {
        key = "p2_dodge_counter_on_damage_probe",
        path = "/Script/Pal.PalCharacterParameterComponent:OnDamage",
        route = "PAL_CHARACTER_PARAMETER_COMPONENT_ON_DAMAGE",
        observe_only = true,
    },
}
local MAX_PROBE_DETAIL_LOGS = 12
local POLL_KEY = "p2_dodge_counter_roll_observer"
local ROLLING_ACTION = 14
local POLL_INTERVAL_MS = 50
local MAX_ROLL_SAMPLES = 60
local GRENADE_WEAPON_ASSET =
    "/Game/Pal/Blueprint/Weapon/NPCWeapon/"
    .. "BP_ThrowWeapon_FragGrenade_NPC"
local GRENADE_WEAPON_CLASS = GRENADE_WEAPON_ASSET
    .. ".BP_ThrowWeapon_FragGrenade_NPC_C"
local BULLET_CREATOR_CLASS = "/Script/Pal.PalBulletCreator"
local GRENADE_SPEED = 2200.0
local GRENADE_DAMAGE = 120
local SPAWN_FORWARD_OFFSET = 80.0
local SPAWN_HEIGHT_OFFSET = 110.0

local function exact_boolean(value)
    return type(value) == "boolean", "expected an exact boolean"
end

local function non_nil(value)
    return value ~= nil, "expected a non-nil value"
end

local function unwrap_hook_uobject(ue, value, operation)
    local unwrapped = ue:unwrap_once(value)
    if unwrapped.ok and ue:is_valid(unwrapped.value).ok then
        return Result.ok(
            unwrapped.value,
            "wrapped_uobject",
            operation
        )
    end
    if ue:is_valid(value).ok then
        return Result.ok(value, "direct_uobject", operation)
    end
    return Result.err(
        "hook_uobject_unavailable",
        unwrapped.message or unwrapped.code,
        operation
    )
end

local function unwrap_damage_result(ue, value)
    local unwrapped = ue:unwrap_once(value)
    if unwrapped.ok then
        return Result.ok(
            unwrapped.value,
            "wrapped_damage_result",
            "on_damage_probe_unwrap_result"
        )
    end
    local direct = Result.call(
        "on_damage_probe_direct_result",
        function()
            return value.Defender
        end,
        non_nil
    )
    if direct.ok then
        return Result.ok(
            value,
            "direct_damage_result",
            "on_damage_probe_unwrap_result"
        )
    end
    return Result.err(
        "damage_result_unavailable",
        unwrapped.message or direct.message or direct.code,
        "on_damage_probe_unwrap_result"
    )
end

local function vector_components(value)
    return Result.call(
        "dodge_counter_vector_components",
        function()
            return value.X, value.Y, value.Z
        end,
        function(x, y, z)
            return type(x) == "number"
                    and type(y) == "number"
                    and type(z) == "number",
                "vector components are unavailable"
        end
    )
end

local function damage_snapshot(info)
    return Result.call(
        "dodge_damage_snapshot",
        function()
            return {
                base_power = info.BasePower,
                effect_value_1 = info.EffectValue1,
                effect_value_ex_1 = info.EffectValueEx1,
                effect_value_2 = info.EffectValue2,
                effect_value_ex_2 = info.EffectValueEx2,
                is_blow_attack = info.IsBlowAttack,
                is_lean_back = info.IsLeanBack,
                native_damage = info.NativeDamageValue,
                no_damage = info.NoDamage,
                redirect_damage = info.RedirectDamageValue,
            }
        end,
        function(value)
            return type(value) == "table", "damage snapshot is unavailable"
        end
    )
end

local function damage_result_snapshot(result)
    return Result.call(
        "on_damage_probe_snapshot",
        function()
            return {
                actual_damage = result.ActualDamage,
                base_power = result.BasePower,
                blow_velocity = result.BlowVelocity,
                body_parts_type = result.BodyPartsType,
                damage = result.Damage,
                damage_reaction_animation_type =
                    result.DamageReactionAnimationType,
                hit_location = result.HitLocation,
                ignore_shield = result.IgnoreShield,
                is_played_lean_back = result.IsPlayedLeanBack,
                weapon_type = result.WeaponType,
            }
        end,
        function(value)
            return type(value) == "table",
                "PalDamageResult snapshot is unavailable"
        end
    )
end

local function evidence_value(value)
    if value == nil then
        return "unavailable"
    end
    return value
end

local function snapshot_is_zeroed(snapshot)
    return type(snapshot) == "table"
        and snapshot.no_damage == true
        and snapshot.native_damage == 0
        and snapshot.base_power == 0
        and snapshot.redirect_damage == 0
        and snapshot.effect_value_1 == 0
        and snapshot.effect_value_ex_1 == 0
        and snapshot.effect_value_2 == 0
        and snapshot.effect_value_ex_2 == 0
        and snapshot.is_blow_attack == false
        and snapshot.is_lean_back == false
end

local function positive_damage_value(value)
    return type(value) == "number" and value > 0
end

local function snapshot_has_positive_damage(snapshot)
    return type(snapshot) == "table"
        and snapshot.no_damage == false
        and (positive_damage_value(snapshot.native_damage)
            or positive_damage_value(snapshot.base_power)
            or positive_damage_value(snapshot.redirect_damage))
end

local function damage_result_has_positive_damage(snapshot)
    return type(snapshot) == "table"
        and (positive_damage_value(snapshot.damage)
            or positive_damage_value(snapshot.actual_damage))
end

local function vector_evidence(value)
    local components = vector_components(value)
    if not components.ok then
        return "unavailable:" .. tostring(components.code)
    end
    return string.format(
        "%.6f,%.6f,%.6f",
        components.values[1],
        components.values[2],
        components.values[3]
    )
end

function DodgeCounter.new(root, ue, logger, hooks, actions, options)
    local settings = options or {}
    root.dodge_counter = {
        action_id = nil,
        active = false,
        attempts = 0,
        damage_ignored = 0,
        grenade_failures = 0,
        grenades_spawned = 0,
        damage_callbacks = 0,
        defender_mismatches = 0,
        last_grenade_address = nil,
        last_reason = "NONE",
        last_terminal = "NONE",
        owner = nil,
        owner_count = 0,
        rolls_started = 0,
        state = DodgeCounter.STATES.DORMANT,
        on_damage_probe_callbacks = 0,
        on_damage_probe_after_callbacks = 0,
        on_damage_probe_exact_zoe = 0,
        on_damage_probe_hp_decreases = 0,
        on_damage_probe_positive = 0,
        on_damage_probe_timing_failures = 0,
        on_damage_probe_timing_pairs = 0,
        on_damage_probe_identity_failures = 0,
        on_damage_probe_unwrap_failures = 0,
    }
    return setmetatable({
        actions = actions,
        bullet_class = nil,
        bullet_creator = nil,
        director = nil,
        hooks = hooks,
        logger = logger,
        preparation = nil,
        probe_description_emitted = false,
        probe_rejection_logged = {},
        probe_stack = {},
        observed_defenders = {},
        random = settings.random or math.random,
        record = nil,
        root = root,
        ue = ue,
        weapon_action = nil,
    }, DodgeCounter)
end

function DodgeCounter:bind_combat_owners(
    director,
    weapon_action,
    preparation
)
    self.director = director
    self.weapon_action = weapon_action
    self.preparation = preparation
end

function DodgeCounter:stable_address(object, operation)
    local first = self.ue:address(object)
    local second = self.ue:address(object)
    if not first.ok or not second.ok then
        return Result.err("dodge_actor_address_unavailable", operation, operation)
    end
    local first_text = tostring(first.value)
    if first_text ~= tostring(second.value) then
        return Result.err("dodge_actor_address_unstable", operation, operation)
    end
    return Result.ok(first_text, "dodge_actor_address_stable", operation)
end

function DodgeCounter:start()
    local state = self.root.dodge_counter
    if state.active == true then
        return Result.ok(false, "dodge_counter_already_started", "dodge_start")
    end
    local boundary_paths = {}
    for index, boundary in ipairs(DAMAGE_HOOKS) do
        boundary_paths[#boundary_paths + 1] = boundary.path
        local registered = self.hooks:register_hook(
            boundary.key,
            boundary.path,
            function(component_param, damage_result_param)
                return self:observe_on_damage_probe(
                    component_param,
                    damage_result_param,
                    boundary.route
                )
            end,
            function(component_param, damage_result_param)
                return self:observe_on_damage_probe_after(
                    component_param,
                    damage_result_param,
                    boundary.route
                )
            end
        )
        if not registered.ok then
            for rollback = 1, index - 1 do
                self.hooks:unregister(
                    DAMAGE_HOOKS[rollback].key,
                    "dodge_start_rollback"
                )
            end
            return registered
        end
    end
    state.active = true
    self.logger:emit("INFO", "dodge_counter_started", {
        chance = "DISABLED_DURING_ROUTE_PROBE",
        damage_boundaries = table.concat(boundary_paths, ","),
        damage_boundary_count = #DAMAGE_HOOKS,
        damage_boundary_mode = "OBSERVATION_ONLY",
        damage_boundary_phases = "before,after",
        functional_damage_counter_enabled = false,
        grenade_projectile_resolution = "DISABLED_DURING_ROUTE_PROBE",
        grenade_weapon_class = GRENADE_WEAPON_CLASS,
        rolling_action = ROLLING_ACTION,
    })
    return Result.ok(true, "dodge_counter_started", "dodge_start")
end

function DodgeCounter:reject_on_damage_probe(
    reason,
    failure_kind,
    fields
)
    local state = self.root.dodge_counter
    state.last_reason = reason
    if failure_kind == "UNWRAP" then
        state.on_damage_probe_unwrap_failures =
            state.on_damage_probe_unwrap_failures + 1
    elseif failure_kind == "IDENTITY" then
        state.on_damage_probe_identity_failures =
            state.on_damage_probe_identity_failures + 1
    end
    if self.probe_rejection_logged[reason] == true then
        return nil
    end
    self.probe_rejection_logged[reason] = true
    local details = fields or {}
    details.failure_kind = failure_kind or "OTHER"
    details.observe_only = true
    details.reason = reason
    self.logger:emit("INFO", "damage_route_probe_rejected", details)
    return nil
end

function DodgeCounter:read_probe_hp(component)
    local hp = self.ue:method(component, "GetHP", non_nil)
    if not hp.ok then
        return "unavailable", hp.code
    end
    local value = Result.call(
        "on_damage_probe_hp_value",
        function()
            return hp.value.Value
        end,
        function(candidate)
            return type(candidate) == "number",
                "FixedPoint64.Value is unavailable"
        end
    )
    if not value.ok then
        return "unavailable", value.code
    end
    return value.value, "VERIFIED_GET_HP_FIXED_POINT64"
end

function DodgeCounter:observe_on_damage_probe(
    component_param,
    damage_result_param,
    damage_route
)
    local state = self.root.dodge_counter
    state.on_damage_probe_callbacks = state.on_damage_probe_callbacks + 1
    if state.active ~= true or self.root.active ~= true then
        return nil
    end
    if self.root.zoe.deployment_baseline_committed ~= true
        or self.root.zoe.deployment_active ~= true
        or self.root.zoe.actor_address == nil
    then
        return nil
    end

    local damage_result = unwrap_damage_result(
        self.ue,
        damage_result_param
    )
    if not damage_result.ok then
        return self:reject_on_damage_probe(
            "DAMAGE_RESULT_UNWRAP_FAILED",
            "UNWRAP",
            { result_code = damage_result.code }
        )
    end
    local defender = Result.call(
        "on_damage_probe_defender",
        function()
            return damage_result.value.Defender
        end,
        non_nil
    )
    if not defender.ok or not self.ue:is_valid(defender.value).ok then
        return self:reject_on_damage_probe(
            "DAMAGE_RESULT_DEFENDER_UNAVAILABLE",
            "IDENTITY",
            { result_code = defender.code }
        )
    end
    local defender_address = self:stable_address(
        defender.value,
        "on_damage_probe_defender"
    )
    local zoe_address = tostring(self.root.zoe.actor_address)
    if not defender_address.ok then
        return self:reject_on_damage_probe(
            "DAMAGE_RESULT_DEFENDER_ADDRESS_UNAVAILABLE",
            "IDENTITY",
            { result_code = defender_address.code }
        )
    end
    if defender_address.value ~= zoe_address then
        state.defender_mismatches = state.defender_mismatches + 1
        return self:reject_on_damage_probe(
            "FOREIGN_DEFENDER",
            "IDENTITY",
            { defender_address = defender_address.value }
        )
    end

    local component = unwrap_hook_uobject(
        self.ue,
        component_param,
        "on_damage_probe_unwrap_component"
    )
    if not component.ok then
        return self:reject_on_damage_probe(
            "COMPONENT_RECEIVER_UNWRAP_FAILED",
            "UNWRAP",
            { result_code = component.code }
        )
    end
    if not self.ue:is_valid(component.value).ok then
        return self:reject_on_damage_probe(
            "COMPONENT_RECEIVER_INVALID",
            "IDENTITY"
        )
    end
    local component_address = self:stable_address(
        component.value,
        "on_damage_probe_component"
    )
    local owner = self.ue:method_object(component.value, "GetOwner")
    if not component_address.ok or not owner.ok then
        return self:reject_on_damage_probe(
            "COMPONENT_OWNER_UNAVAILABLE",
            "IDENTITY",
            {
                component_result_code = component_address.code,
                owner_result_code = owner.code,
            }
        )
    end
    local owner_address = self:stable_address(
        owner.value,
        "on_damage_probe_component_owner"
    )
    if not owner_address.ok
        or owner_address.value ~= zoe_address
        or owner_address.value ~= defender_address.value
    then
        return self:reject_on_damage_probe(
            "COMPONENT_OWNER_DEFENDER_ZOE_MISMATCH",
            "IDENTITY",
            {
                component_owner_address = owner_address.ok
                    and owner_address.value or "unavailable",
                defender_address = defender_address.value,
                zoe_actor_address = zoe_address,
            }
        )
    end

    local attacker = Result.call(
        "on_damage_probe_attacker",
        function()
            return damage_result.value.Attacker
        end,
        non_nil
    )
    if not attacker.ok or not self.ue:is_valid(attacker.value).ok then
        return self:reject_on_damage_probe(
            "DAMAGE_RESULT_ATTACKER_UNAVAILABLE",
            "IDENTITY",
            { result_code = attacker.code }
        )
    end
    local attacker_address = self:stable_address(
        attacker.value,
        "on_damage_probe_attacker"
    )
    if not attacker_address.ok or attacker_address.value == zoe_address then
        return self:reject_on_damage_probe(
            "DAMAGE_RESULT_ATTACKER_NOT_DISTINCT",
            "IDENTITY",
            {
                attacker_address = attacker_address.ok
                    and attacker_address.value or "unavailable",
                zoe_actor_address = zoe_address,
            }
        )
    end

    local snapshot = damage_result_snapshot(damage_result.value)
    if not snapshot.ok then
        return self:reject_on_damage_probe(
            "DAMAGE_RESULT_SNAPSHOT_UNAVAILABLE",
            "UNWRAP",
            { result_code = snapshot.code }
        )
    end
    local positive = damage_result_has_positive_damage(snapshot.value)
    state.on_damage_probe_exact_zoe = state.on_damage_probe_exact_zoe + 1
    if positive then
        state.on_damage_probe_positive = state.on_damage_probe_positive + 1
    end
    state.last_reason = "ON_DAMAGE_ROUTE_PROBE_OBSERVED"

    if state.on_damage_probe_exact_zoe > MAX_PROBE_DETAIL_LOGS then
        return nil
    end
    local component_class = "bounded_not_repeated"
    local attacker_class = "bounded_not_repeated"
    if self.probe_description_emitted ~= true then
        self.probe_description_emitted = true
        component_class = self.ue:describe_object(component.value).class
        attacker_class = self.ue:describe_object(attacker.value).class
    end
    local hp_at_entry, hp_at_entry_status = self:read_probe_hp(
        component.value
    )
    local values = snapshot.value
    local probe_depth = #self.probe_stack + 1
    self.probe_stack[probe_depth] = {
        actor_generation = self.root.actor_generation,
        actual_damage = values.actual_damage,
        base_power = values.base_power,
        component_address = component_address.value,
        damage = values.damage,
        defender_address = defender_address.value,
        hp_at_entry = hp_at_entry,
        hp_at_entry_status = hp_at_entry_status,
        probe_depth = probe_depth,
        probe_serial = state.on_damage_probe_callbacks,
        runtime_generation = self.root.runtime_generation,
        route = damage_route or "UNKNOWN_DAMAGE_ROUTE",
    }
    self.logger:emit("INFO", "damage_route_probe_observed", {
        actual_damage = evidence_value(values.actual_damage),
        attacker_address = attacker_address.value,
        attacker_class = attacker_class,
        attacker_distinct = true,
        base_power = evidence_value(values.base_power),
        blow_velocity = vector_evidence(values.blow_velocity),
        body_parts_type = evidence_value(values.body_parts_type),
        component_address = component_address.value,
        component_class = component_class,
        component_owner_address = owner_address.value,
        component_transport = component.code,
        damage = evidence_value(values.damage),
        damage_reaction_animation_type = evidence_value(
            values.damage_reaction_animation_type
        ),
        damage_result_transport = damage_result.code,
        defender_address = defender_address.value,
        defender_matches_zoe = true,
        hit_location = vector_evidence(values.hit_location),
        hp_at_entry = hp_at_entry,
        hp_at_entry_status = hp_at_entry_status,
        ignore_shield = evidence_value(values.ignore_shield),
        is_played_lean_back = evidence_value(values.is_played_lean_back),
        observe_only = true,
        phase = "before",
        positive_damage = positive,
        probe_depth = probe_depth,
        probe_serial = state.on_damage_probe_callbacks,
        receiver_owner_matches_zoe = true,
        route = damage_route or "UNKNOWN_DAMAGE_ROUTE",
        weapon_type = evidence_value(values.weapon_type),
        zoe_actor_address = zoe_address,
    })
    return nil
end

function DodgeCounter:observe_on_damage_probe_after(
    component_param,
    damage_result_param,
    damage_route
)
    local state = self.root.dodge_counter
    state.on_damage_probe_after_callbacks =
        state.on_damage_probe_after_callbacks + 1
    local probe_depth = #self.probe_stack
    if probe_depth == 0 then
        return nil
    end
    local record = self.probe_stack[probe_depth]
    if state.active ~= true
        or self.root.active ~= true
        or type(record) ~= "table"
        or record.runtime_generation ~= self.root.runtime_generation
        or record.actor_generation ~= self.root.actor_generation
    then
        self.probe_stack = {}
        state.on_damage_probe_timing_failures =
            state.on_damage_probe_timing_failures + 1
        return nil
    end

    local component = unwrap_hook_uobject(
        self.ue,
        component_param,
        "on_damage_probe_after_component"
    )
    if not component.ok then
        self.probe_stack = {}
        state.on_damage_probe_timing_failures =
            state.on_damage_probe_timing_failures + 1
        return nil
    end
    local component_address = self:stable_address(
        component.value,
        "on_damage_probe_after_component"
    )
    if not component_address.ok then
        self.probe_stack = {}
        state.on_damage_probe_timing_failures =
            state.on_damage_probe_timing_failures + 1
        return nil
    end
    if component_address.value ~= record.component_address then
        return nil
    end

    local damage_result = unwrap_damage_result(
        self.ue,
        damage_result_param
    )
    if not damage_result.ok then
        self.probe_stack[probe_depth] = nil
        state.on_damage_probe_timing_failures =
            state.on_damage_probe_timing_failures + 1
        return nil
    end
    local defender = Result.call(
        "on_damage_probe_after_defender",
        function()
            return damage_result.value.Defender
        end,
        non_nil
    )
    local defender_address = defender.ok
        and self:stable_address(
            defender.value,
            "on_damage_probe_after_defender"
        )
        or defender
    if not defender_address.ok
        or defender_address.value ~= record.defender_address
    then
        self.probe_stack[probe_depth] = nil
        state.on_damage_probe_timing_failures =
            state.on_damage_probe_timing_failures + 1
        return nil
    end

    self.probe_stack[probe_depth] = nil
    local hp_at_exit, hp_at_exit_status = self:read_probe_hp(
        component.value
    )
    local hp_delta = "unavailable"
    local hp_decreased = false
    if type(record.hp_at_entry) == "number"
        and type(hp_at_exit) == "number"
    then
        hp_delta = record.hp_at_entry - hp_at_exit
        hp_decreased = hp_delta > 0
    end
    local after_snapshot = damage_result_snapshot(damage_result.value)
    local after_values = after_snapshot.ok and after_snapshot.value or {}
    local payload_unchanged = after_snapshot.ok
        and after_values.damage == record.damage
        and after_values.actual_damage == record.actual_damage
        and after_values.base_power == record.base_power
    local scaled_match = type(hp_delta) == "number"
        and type(record.actual_damage) == "number"
        and hp_delta == record.actual_damage * 1000

    state.on_damage_probe_timing_pairs =
        state.on_damage_probe_timing_pairs + 1
    if hp_decreased then
        state.on_damage_probe_hp_decreases =
            state.on_damage_probe_hp_decreases + 1
    end
    self.logger:emit("INFO", "damage_route_probe_timing_observed", {
        actual_damage = evidence_value(record.actual_damage),
        actual_damage_scale_1000_match = scaled_match,
        base_power = evidence_value(record.base_power),
        component_address = record.component_address,
        damage = evidence_value(record.damage),
        defender_address = record.defender_address,
        hp_at_entry = record.hp_at_entry,
        hp_at_entry_status = record.hp_at_entry_status,
        hp_at_exit = hp_at_exit,
        hp_at_exit_status = hp_at_exit_status,
        hp_decreased_between_phases = hp_decreased,
        hp_delta = hp_delta,
        observe_only = true,
        payload_unchanged = payload_unchanged,
        phase = "after",
        probe_depth = record.probe_depth,
        probe_serial = record.probe_serial,
        route = damage_route or record.route,
        timing_pair_verified = true,
        zoe_actor_address = record.defender_address,
    })
    return nil
end

function DodgeCounter:cancel_other_owners()
    local results = {}
    if self.weapon_action ~= nil then
        results[#results + 1] = self.weapon_action:cancel("DODGE_COUNTER_PREEMPT")
    end
    if self.director ~= nil then
        results[#results + 1] = self.director:cancel_action(
            "DODGE_COUNTER_PREEMPT",
            false
        )
    end
    if self.preparation ~= nil then
        results[#results + 1] = self.preparation:cancel(
            "DODGE_COUNTER_PREEMPT"
        )
    end
    return Result.combine("dodge_counter_preempt", results)
end

function DodgeCounter:begin_roll(actor, attacker)
    local component = self.ue:method_object(actor, "GetActionComponent")
    if not component.ok then
        return component
    end
    local active = self.ue:method(
        component.value,
        "IsActiveActionType",
        exact_boolean,
        ROLLING_ACTION,
        false
    )
    if not active.ok then
        return active
    end
    local action = nil
    if active.value ~= true then
        local available = self.ue:method(
            component.value,
            "HasAction",
            exact_boolean,
            ROLLING_ACTION
        )
        if not available.ok or available.value ~= true then
            return Result.err(
                "rolling_action_unavailable",
                available.message or available.code,
                "dodge_begin_roll"
            )
        end
        action = self.ue:method_object(
            component.value,
            "PlayActionByType",
            attacker,
            ROLLING_ACTION
        )
        if not action.ok then
            return action
        end
        active = self.ue:method(
            component.value,
            "IsActiveActionType",
            exact_boolean,
            ROLLING_ACTION,
            false
        )
        if not active.ok or active.value ~= true then
            return Result.err(
                "rolling_action_not_observed",
                "rolling action did not become active",
                "dodge_begin_roll"
            )
        end
    end
    return Result.ok({
        action = action and action.value or nil,
        component = component.value,
    }, "rolling_action_observed", "dodge_begin_roll")
end

function DodgeCounter:observe_roll_active(record, operation)
    local token = self.root:validate_token(record and record.token)
    if not token.ok then
        return token
    end
    if self.record ~= record
        or self.root.dodge_counter.action_id ~= record.action_id
    then
        return Result.err(
            "stale_dodge_roll_observation",
            "the dodge action is no longer current",
            operation or "dodge_roll_active"
        )
    end
    local actor_valid = self.ue:is_valid(record.actor)
    local component_valid = self.ue:is_valid(record.action_component)
    local actor_address = self:stable_address(
        record.actor,
        operation or "dodge_roll_active_actor"
    )
    if not actor_valid.ok or not component_valid.ok or not actor_address.ok
        or actor_address.value ~= record.actor_address
    then
        return Result.err(
            "dodge_roll_object_stale",
            "the rolling actor or action component is stale",
            operation or "dodge_roll_active",
            {
                actor_address = actor_address,
                actor_valid = actor_valid,
                component_valid = component_valid,
            }
        )
    end
    local active = self.ue:method(
        record.action_component,
        "IsActiveActionType",
        exact_boolean,
        ROLLING_ACTION,
        false
    )
    if not active.ok then
        return active
    end
    if active.value ~= true then
        return Result.err(
            "dodge_roll_not_active",
            "the rolling action is not active",
            operation or "dodge_roll_active",
            { observation = active }
        )
    end
    return Result.ok(
        true,
        "dodge_roll_active_observed",
        operation or "dodge_roll_active"
    )
end

function DodgeCounter:zero_damage(damage_info_param, info)
    local mutated = Result.call(
        "dodge_damage_zero",
        function()
            info.NoDamage = true
            info.NativeDamageValue = 0
            info.BasePower = 0
            info.RedirectDamageValue = 0
            info.EffectValue1 = 0
            info.EffectValueEx1 = 0
            info.EffectValue2 = 0
            info.EffectValueEx2 = 0
            info.IsBlowAttack = false
            info.IsLeanBack = false
            return true
        end,
        function(value)
            return value == true, "damage structure mutation failed"
        end
    )
    if not mutated.ok then
        return mutated
    end
    local dispatched = self.ue:method(damage_info_param, "set", nil, info)
    if not dispatched.ok then
        return dispatched
    end
    local observed = self.ue:unwrap_once(damage_info_param)
    if not observed.ok then
        return Result.err(
            "dodge_damage_zero_unobserved",
            observed.message or observed.code,
            "dodge_damage_zero",
            { dispatch = dispatched, observation = observed }
        )
    end
    local snapshot = damage_snapshot(observed.value)
    if not snapshot.ok or not snapshot_is_zeroed(snapshot.value) then
        return Result.err(
            "dodge_damage_zero_unverified",
            snapshot.message or "damage fields were not zero after set",
            "dodge_damage_zero",
            { dispatch = dispatched, observation = snapshot }
        )
    end
    return Result.ok(
        snapshot.value,
        "dodge_damage_zero_observed",
        "dodge_damage_zero",
        { dispatch = dispatched, observation = snapshot }
    )
end

function DodgeCounter:emit_roll_before_zero(
    record,
    attempt,
    retriggered,
    observation
)
    self.logger:emit("INFO", "dodge_roll_active_before_damage_zero", {
        action_id = record.action_id,
        attempt = attempt,
        defender_address = record.actor_address,
        retriggered = retriggered == true,
        roll_active = observation.ok == true
            and observation.value == true,
        roll_observation_code = observation.code,
        rolling_action = ROLLING_ACTION,
    })
end

function DodgeCounter:emit_damage_zeroed(record, attempt, zeroed)
    local snapshot = zeroed.value or {}
    self.logger:emit("INFO", "dodge_damage_zeroed_before_return", {
        action_id = record.action_id,
        attempt = attempt,
        base_power_after = evidence_value(snapshot.base_power),
        defender_address = record.actor_address,
        native_damage_after = evidence_value(snapshot.native_damage),
        no_damage_after = evidence_value(snapshot.no_damage),
        redirect_damage_after = evidence_value(snapshot.redirect_damage),
        set_readback_verified = zeroed.ok == true
            and zeroed.verified == true,
    })
end

function DodgeCounter:emit_grenade_moving(
    record,
    attempt,
    grenade,
    roll_observation,
    attacker_address
)
    self.logger:emit("INFO", "dodge_grenade_spawned_and_moving", {
        action_id = record.action_id,
        attempt = attempt,
        attacker_address = attacker_address or record.attacker_address,
        defender_address = record.actor_address,
        grenade_address = grenade.value.address,
        grenade_speed = grenade.value.speed,
        roll_active_before_spawn = roll_observation.ok == true
            and roll_observation.value == true,
        roll_observation_code = roll_observation.code,
        rolling_action = ROLLING_ACTION,
    })
end

function DodgeCounter:load_grenade_class()
    if self.bullet_class ~= nil and self.ue:is_valid(self.bullet_class).ok then
        return Result.ok(self.bullet_class, "cached_grenade_class", "dodge_grenade_class")
    end
    local weapon_class = self.ue:static_find(GRENADE_WEAPON_CLASS)
    if not weapon_class.ok then
        local loaded = self.ue:load_asset(GRENADE_WEAPON_ASSET)
        if not loaded.ok then
            return loaded
        end
        weapon_class = self.ue:static_find(GRENADE_WEAPON_CLASS)
    end
    if not weapon_class.ok then
        return weapon_class
    end
    local weapon_cdo = self.ue:method_object(weapon_class.value, "GetCDO")
    if not weapon_cdo.ok then
        return weapon_cdo
    end
    local projectile = self.ue:method_object(
        weapon_cdo.value,
        "GetThrowObjectClass"
    )
    if not projectile.ok then
        return projectile
    end
    self.bullet_class = projectile.value
    local description = self.ue:describe_object(projectile.value)
    self.logger:emit("INFO", "dodge_grenade_projectile_resolved", {
        projectile_address = description.address,
        projectile_class = description.class,
        projectile_full_name = description.full_name,
        weapon_class = GRENADE_WEAPON_CLASS,
    })
    return Result.ok(
        projectile.value,
        "grenade_projectile_from_weapon_cdo",
        "dodge_grenade_class"
    )
end

function DodgeCounter:get_bullet_creator()
    if self.bullet_creator ~= nil
        and self.ue:is_valid(self.bullet_creator).ok
    then
        return Result.ok(self.bullet_creator, "cached_bullet_creator", "dodge_bullet_creator")
    end
    local class = self.ue:static_find(BULLET_CREATOR_CLASS)
    if not class.ok then
        return class
    end
    local creator = self.ue:method_object(class.value, "GetCDO")
    if creator.ok then
        self.bullet_creator = creator.value
    end
    return creator
end

function DodgeCounter:spawn_grenade(actor, attacker, attacker_address)
    local actor_location = self.ue:method(
        actor,
        "K2_GetActorLocation",
        non_nil
    )
    local target_location = self.ue:method(
        attacker,
        "K2_GetActorLocation",
        non_nil
    )
    local transform = self.ue:method(
        actor,
        "GetTransform",
        non_nil
    )
    if not actor_location.ok or not target_location.ok or not transform.ok then
        return Result.err(
            "dodge_grenade_transform_unavailable",
            "actor or target transform is unavailable",
            "dodge_spawn_grenade"
        )
    end
    local origin = vector_components(actor_location.value)
    local target = vector_components(target_location.value)
    if not origin.ok or not target.ok then
        return not origin.ok and origin or target
    end
    local dx = target.values[1] - origin.values[1]
    local dy = target.values[2] - origin.values[2]
    local dz = target.values[3] - origin.values[3]
    local length = math.sqrt(dx * dx + dy * dy + dz * dz)
    if length <= 0.001 then
        return Result.err(
            "dodge_grenade_target_overlap",
            "attacker location overlaps Zoe",
            "dodge_spawn_grenade"
        )
    end
    local direction = { X = dx / length, Y = dy / length, Z = dz / length }
    local spawn_location = {
        X = origin.values[1] + direction.X * SPAWN_FORWARD_OFFSET,
        Y = origin.values[2] + direction.Y * SPAWN_FORWARD_OFFSET,
        Z = origin.values[3] + SPAWN_HEIGHT_OFFSET,
    }
    local horizontal = math.sqrt(dx * dx + dy * dy)
    local rotation = {
        Pitch = math.deg(math.atan(dz, horizontal)),
        Roll = 0.0,
        Yaw = math.deg(math.atan(dy, dx)),
    }
    local adjusted_transform = Result.call(
        "dodge_grenade_spawn_transform",
        function()
            transform.value.Translation = spawn_location
            return transform.value
        end,
        non_nil
    )
    if not adjusted_transform.ok then
        return adjusted_transform
    end
    local grenade_class = self:load_grenade_class()
    local creator = self:get_bullet_creator()
    if not grenade_class.ok or not creator.ok then
        return not grenade_class.ok and grenade_class or creator
    end
    local bullet = self.ue:method_object(
        creator.value,
        "SpawnBullet",
        actor,
        grenade_class.value,
        adjusted_transform.value,
        1,
        actor,
        actor
    )
    if not bullet.ok then
        return bullet
    end
    local ignored = self.ue:method(bullet.value, "RegisterIgnoreActor", nil, actor)
    local damage = self.ue:method(
        bullet.value,
        "SetWeaponDamage",
        nil,
        GRENADE_DAMAGE
    )
    local rotated = self.ue:method(
        bullet.value,
        "K2_SetActorRotation",
        exact_boolean,
        rotation,
        false
    )
    local movement = self.ue:member(
        bullet.value,
        "ProjectileMovement",
        non_nil
    )
    if not ignored.ok or not damage.ok or not rotated.ok or not movement.ok
        or not self.ue:is_valid(movement.value).ok
    then
        self.ue:method(bullet.value, "K2_DestroyActor", nil)
        return Result.err(
            "dodge_grenade_initialization_failed",
            "spawned grenade initialization failed",
            "dodge_spawn_grenade"
        )
    end
    local velocity = self.ue:method(
        movement.value,
        "SetVelocityInLocalSpace",
        nil,
        { X = GRENADE_SPEED, Y = 0.0, Z = 0.0 }
    )
    local activated = self.ue:method(
        movement.value,
        "Activate",
        nil,
        true
    )
    local observed = self.ue:member(movement.value, "Velocity", non_nil)
    if not velocity.ok or not activated.ok or not observed.ok then
        self.ue:method(bullet.value, "K2_DestroyActor", nil)
        return Result.err(
            "dodge_grenade_velocity_unobserved",
            "grenade velocity was not observable",
            "dodge_spawn_grenade"
        )
    end
    local moving = vector_components(observed.value)
    if not moving.ok then
        self.ue:method(bullet.value, "K2_DestroyActor", nil)
        return moving
    end
    local speed = math.sqrt(
        moving.values[1] * moving.values[1]
            + moving.values[2] * moving.values[2]
            + moving.values[3] * moving.values[3]
    )
    if speed <= 1.0 then
        self.ue:method(bullet.value, "K2_DestroyActor", nil)
        return Result.err(
            "dodge_grenade_not_moving",
            "spawned grenade velocity is zero",
            "dodge_spawn_grenade"
        )
    end
    local final_target = self:stable_address(
        attacker,
        "dodge_grenade_final_target"
    )
    if not final_target.ok or final_target.value ~= attacker_address then
        self.ue:method(bullet.value, "K2_DestroyActor", nil)
        return Result.err(
            "dodge_grenade_target_changed",
            "attacker changed during grenade spawn",
            "dodge_spawn_grenade"
        )
    end
    local bullet_address = self:stable_address(
        bullet.value,
        "dodge_grenade_address"
    )
    if not bullet_address.ok then
        self.ue:method(bullet.value, "K2_DestroyActor", nil)
        return bullet_address
    end
    return Result.ok({
        address = bullet_address.value,
        speed = speed,
    }, "dodge_grenade_spawned_and_moving", "dodge_spawn_grenade")
end

function DodgeCounter:schedule_roll_observer(record)
    return self.actions:schedule(
        POLL_KEY,
        POLL_INTERVAL_MS,
        record.token,
        function()
            return self:observe_roll(record)
        end
    )
end

function DodgeCounter:finish(terminal, reason)
    local state = self.root.dodge_counter
    local record = self.record
    if record == nil then
        return Result.ok(false, "dodge_counter_not_active", "dodge_finish")
    end
    local cancelled = self.actions:cancel(POLL_KEY, reason or terminal)
    state.last_terminal = terminal
    state.last_reason = reason or "unspecified"
    state.action_id = nil
    state.owner = nil
    state.owner_count = 0
    state.state = DodgeCounter.STATES.DORMANT
    self.record = nil
    self.logger:emit("INFO", "dodge_counter_terminal", {
        action_id = record.action_id,
        grenade_spawned = record.grenade_spawned == true,
        reason = state.last_reason,
        roll_samples = record.roll_samples,
        terminal = terminal,
    })
    return cancelled
end

function DodgeCounter:observe_roll(record)
    if self.record ~= record
        or self.root.dodge_counter.action_id ~= record.action_id
    then
        return Result.ok(false, "stale_dodge_roll_noop", "dodge_observe")
    end
    local actor_valid = self.ue:is_valid(record.actor)
    local component_valid = self.ue:is_valid(record.action_component)
    local actor_address = self:stable_address(record.actor, "dodge_roll_actor")
    if not actor_valid.ok or not component_valid.ok or not actor_address.ok
        or actor_address.value ~= record.actor_address
    then
        return self:finish("CANCELLED", "DODGE_ROLL_OBJECT_STALE")
    end
    local active = self.ue:method(
        record.action_component,
        "IsActiveActionType",
        exact_boolean,
        ROLLING_ACTION,
        false
    )
    if not active.ok then
        return self:finish("CANCELLED", active.code)
    end
    if active.value ~= true then
        return self:finish("COMPLETED", "ROLLING_ACTION_FINISHED")
    end
    record.roll_samples = record.roll_samples + 1
    if record.roll_samples >= MAX_ROLL_SAMPLES then
        self.ue:method(
            record.action_component,
            "CancelActionByType",
            nil,
            ROLLING_ACTION
        )
        return self:finish("TIMED_OUT", "ROLLING_ACTION_TIMEOUT")
    end
    return self:schedule_roll_observer(record)
end

function DodgeCounter:on_damage(
    damage_info_param,
    defender_param,
    damage_route,
    attacker_param
)
    local state = self.root.dodge_counter
    state.damage_callbacks = state.damage_callbacks + 1
    if state.active ~= true then
        return nil
    end
    local damage_info = self.ue:unwrap_once(damage_info_param)
    local defender = self.ue:unwrap_once(defender_param)
    if not defender.ok or not damage_info.ok then
        state.last_reason = "DAMAGE_BOUNDARY_PARAMETER_UNAVAILABLE"
        return nil
    end
    local embedded_attacker = Result.call(
        "dodge_damage_embedded_attacker",
        function()
            return damage_info.value.Attacker
        end,
        non_nil
    )
    if not embedded_attacker.ok
        or not self.ue:is_valid(embedded_attacker.value).ok
    then
        state.last_reason = "DAMAGE_ATTACKER_UNAVAILABLE"
        return nil
    end
    local attacker = embedded_attacker.value
    local attacker_address = self:stable_address(
        embedded_attacker.value,
        "dodge_attacker"
    )
    local explicit_attacker_address = nil
    if attacker_param ~= nil then
        local explicit_attacker = self.ue:unwrap_once(attacker_param)
        if not explicit_attacker.ok
            or not self.ue:is_valid(explicit_attacker.value).ok
        then
            state.last_reason = "DAMAGE_EXPLICIT_ATTACKER_UNAVAILABLE"
            return nil
        end
        explicit_attacker_address = self:stable_address(
            explicit_attacker.value,
            "dodge_explicit_attacker"
        )
    end
    local defender_address = self:stable_address(defender.value, "dodge_defender")
    if self.root.zoe.deployment_baseline_committed ~= true
        or self.root.zoe.deployment_active ~= true
    then
        return nil
    end
    if not attacker_address.ok
        or not defender_address.ok
        or (explicit_attacker_address ~= nil
            and (not explicit_attacker_address.ok
                or explicit_attacker_address.value ~= attacker_address.value))
        or defender_address.value ~= tostring(self.root.zoe.actor_address)
        or attacker_address.value == defender_address.value
    then
        if defender_address.ok
            and defender_address.value ~= tostring(self.root.zoe.actor_address)
        then
            state.defender_mismatches = state.defender_mismatches + 1
        end
        return nil
    end
    local incoming = damage_snapshot(damage_info.value)
    if not incoming.ok or not snapshot_has_positive_damage(incoming.value) then
        local incoming_values = incoming.ok and incoming.value or {}
        state.last_reason = incoming.ok
                and "NON_POSITIVE_INCOMING_DAMAGE"
            or incoming.code
        self.logger:emit("INFO", "dodge_damage_rejected", {
            attacker_address = attacker_address.value,
            defender_address = defender_address.value,
            incoming_base_power = evidence_value(incoming_values.base_power),
            incoming_native_damage = evidence_value(
                incoming_values.native_damage
            ),
            incoming_no_damage = evidence_value(incoming_values.no_damage),
            incoming_redirect_damage = evidence_value(
                incoming_values.redirect_damage
            ),
            reason = state.last_reason,
            route = damage_route or "UNKNOWN_DAMAGE_RPC",
        })
        return nil
    end
    if self.observed_defenders[defender_address.value] ~= true then
        self.observed_defenders[defender_address.value] = true
        local description = self.ue:describe_object(defender.value)
        self.logger:emit("INFO", "dodge_damage_defender_observed", {
            defender_address = defender_address.value,
            defender_class = description.class,
            defender_full_name = description.full_name,
            deployment_active = self.root.zoe.deployment_active,
            damage_route = damage_route or "UNKNOWN_DAMAGE_RPC",
            matches_zoe = true,
            zoe_address = self.root.zoe.actor_address,
        })
    end
    state.attempts = state.attempts + 1
    local incoming_values = incoming.value
    local sampled = Result.call(
        "dodge_random_sample",
        self.random,
        function(value)
            return type(value) == "number" and value >= 0 and value < 1,
                "random sample must be in [0, 1)"
        end
    )
    if not sampled.ok then
        state.last_reason = sampled.code
        return nil
    end
    local decision = DodgePolicy.evaluate(sampled.value)
    state.last_reason = decision.reason
    self.logger:emit("INFO", "dodge_counter_decision", {
        attacker_address = attacker_address.value,
        attempt = state.attempts,
        chance = DodgePolicy.CHANCE,
        defender_address = defender_address.value,
        dodge = decision.dodge == true,
        incoming_base_power = evidence_value(incoming_values.base_power),
        incoming_native_damage = evidence_value(incoming_values.native_damage),
        incoming_no_damage = evidence_value(incoming_values.no_damage),
        incoming_redirect_damage = evidence_value(
            incoming_values.redirect_damage
        ),
        matches_zoe = true,
        random_sample = sampled.value,
        route = damage_route or "UNKNOWN_DAMAGE_RPC",
        zoe_address = self.root.zoe.actor_address,
    })
    if decision.dodge ~= true then
        return nil
    end
    if state.owner_count ~= 0 then
        local record = self.record
        if type(record) ~= "table"
            or record.runtime_generation ~= self.root.runtime_generation
            or record.actor_generation ~= self.root.actor_generation
            or record.actor_address ~= defender_address.value
            or record.action_id ~= state.action_id
        then
            state.last_reason = "DODGE_ACTION_BUSY_STALE"
            return nil
        end
        local rolling = self:observe_roll_active(
            record,
            "dodge_retrigger_before_zero"
        )
        if not rolling.ok then
            state.last_reason = rolling.code
            return nil
        end
        self:emit_roll_before_zero(
            record,
            state.attempts,
            true,
            rolling
        )
        local zeroed = self:zero_damage(
            damage_info_param,
            damage_info.value
        )
        if not zeroed.ok then
            state.last_reason = zeroed.code
            return nil
        end
        self:emit_damage_zeroed(record, state.attempts, zeroed)
        state.damage_ignored = state.damage_ignored + 1
        local roll_before_grenade = self:observe_roll_active(
            record,
            "dodge_retrigger_before_grenade"
        )
        local grenade = roll_before_grenade.ok
                and self:spawn_grenade(
                    defender.value,
                    attacker,
                    attacker_address.value
                )
            or Result.err(
                "dodge_grenade_roll_not_active",
                roll_before_grenade.message or roll_before_grenade.code,
                "dodge_retrigger_before_grenade",
                { observation = roll_before_grenade }
            )
        if grenade.ok then
            record.grenade_spawned = true
            state.grenades_spawned = state.grenades_spawned + 1
            state.last_grenade_address = grenade.value.address
            self:emit_grenade_moving(
                record,
                state.attempts,
                grenade,
                roll_before_grenade,
                attacker_address.value
            )
        else
            state.grenade_failures = state.grenade_failures + 1
            state.last_reason = grenade.code
            self.logger:result("ERROR", "dodge_grenade_failed", grenade, {
                action_id = record.action_id,
            })
        end
        self.logger:emit("INFO", "dodge_counter_retriggered", {
            action_id = record.action_id,
            attacker_address = attacker_address.value,
            attempt = state.attempts,
            damage_ignored = true,
            grenade_spawned = grenade.ok,
            random_sample = sampled.value,
            rolling_action = ROLLING_ACTION,
        })
        return nil
    end
    local preempted = self:cancel_other_owners()
    if not preempted.ok then
        state.last_reason = preempted.code
        return nil
    end
    local rolled = self:begin_roll(defender.value, attacker)
    if not rolled.ok then
        state.last_reason = rolled.code
        return nil
    end
    local action_id = self.root:next_action_id()
    local record = {
        action_component = rolled.value.component,
        action_id = action_id,
        actor = defender.value,
        actor_address = defender_address.value,
        actor_generation = self.root.actor_generation,
        attacker = attacker,
        attacker_address = attacker_address.value,
        grenade_spawned = false,
        roll_samples = 0,
        runtime_generation = self.root.runtime_generation,
        token = {
            action_id = action_id,
            actor_generation = self.root.actor_generation,
            runtime_generation = self.root.runtime_generation,
        },
    }
    self.record = record
    state.action_id = action_id
    state.owner = "DODGE_COUNTER"
    state.owner_count = 1
    state.rolls_started = state.rolls_started + 1
    state.state = DodgeCounter.STATES.ROLLING
    local rolling = self:observe_roll_active(
        record,
        "dodge_initial_before_zero"
    )
    if not rolling.ok then
        self.ue:method(
            rolled.value.component,
            "CancelActionByType",
            nil,
            ROLLING_ACTION
        )
        self:finish("FAILED", rolling.code)
        return nil
    end
    self:emit_roll_before_zero(
        record,
        state.attempts,
        false,
        rolling
    )
    local zeroed = self:zero_damage(
        damage_info_param,
        damage_info.value
    )
    if not zeroed.ok then
        self.ue:method(
            rolled.value.component,
            "CancelActionByType",
            nil,
            ROLLING_ACTION
        )
        self:finish("FAILED", zeroed.code)
        return nil
    end
    self:emit_damage_zeroed(record, state.attempts, zeroed)
    state.damage_ignored = state.damage_ignored + 1
    local scheduled = self:schedule_roll_observer(record)
    if not scheduled.ok then
        self.ue:method(
            rolled.value.component,
            "CancelActionByType",
            nil,
            ROLLING_ACTION
        )
        self:finish("FAILED", scheduled.code)
        return nil
    end
    local roll_before_grenade = self:observe_roll_active(
        record,
        "dodge_initial_before_grenade"
    )
    local grenade = roll_before_grenade.ok
            and self:spawn_grenade(
                defender.value,
                attacker,
                attacker_address.value
            )
        or Result.err(
            "dodge_grenade_roll_not_active",
            roll_before_grenade.message or roll_before_grenade.code,
            "dodge_initial_before_grenade",
            { observation = roll_before_grenade }
        )
    if grenade.ok then
        record.grenade_spawned = true
        state.grenades_spawned = state.grenades_spawned + 1
        state.last_grenade_address = grenade.value.address
        self:emit_grenade_moving(
            record,
            state.attempts,
            grenade,
            roll_before_grenade,
            attacker_address.value
        )
    else
        state.grenade_failures = state.grenade_failures + 1
        state.last_reason = grenade.code
        self.logger:result("ERROR", "dodge_grenade_failed", grenade, {
            action_id = action_id,
        })
    end
    self.logger:emit("INFO", "dodge_counter_triggered", {
        action_id = action_id,
        attacker_address = attacker_address.value,
        attempt = state.attempts,
        damage_ignored = true,
        grenade_spawned = grenade.ok,
        random_sample = sampled.value,
        rolling_action = ROLLING_ACTION,
    })
    return nil
end

function DodgeCounter:clear(reason)
    local results = {}
    if self.record ~= nil then
        results[#results + 1] = self.ue:method(
            self.record.action_component,
            "CancelActionByType",
            nil,
            ROLLING_ACTION
        )
        results[#results + 1] = self:finish(
            "CANCELLED",
            reason or "dodge_clear"
        )
    else
        results[#results + 1] = self.actions:cancel(
            POLL_KEY,
            reason or "dodge_clear"
        )
    end
    self.bullet_class = nil
    self.bullet_creator = nil
    self.observed_defenders = {}
    self.probe_description_emitted = false
    self.probe_rejection_logged = {}
    self.probe_stack = {}
    self.root.dodge_counter.active = false
    for _, boundary in ipairs(DAMAGE_HOOKS) do
        results[#results + 1] = self.hooks:unregister(
            boundary.key,
            reason or "dodge_clear"
        )
    end
    return Result.combine("dodge_counter_clear", results)
end

DodgeCounter.GRENADE_WEAPON_CLASS = GRENADE_WEAPON_CLASS
DodgeCounter.HOOK_PATH = DAMAGE_HOOKS[1].path
DodgeCounter.HOOK_PATHS = {
    DAMAGE_HOOKS[1].path,
}
DodgeCounter.MAX_ROLL_SAMPLES = MAX_ROLL_SAMPLES
DodgeCounter.POLL_KEY = POLL_KEY
DodgeCounter.ROLLING_ACTION = ROLLING_ACTION

return DodgeCounter
