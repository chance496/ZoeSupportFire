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
        key = "p2_dodge_counter_add_hp_probe",
        path = "/Script/Pal.PalCharacterParameterComponent:AddHP",
        route = "PAL_CHARACTER_PARAMETER_COMPONENT_ADD_HP",
        observe_only = true,
    },
}
local MAX_PROBE_DETAIL_LOGS = 12
local POLL_KEY = "p2_dodge_counter_roll_observer"
local GRENADE_KEY_PREFIX = "p2_dodge_counter_grenade:"
local ROLLING_ACTION = 14
local POLL_INTERVAL_MS = 50
local MAX_ROLL_SAMPLES = 60
local GRENADE_WEAPON_ASSET =
    "/Game/Mods/ZoeSupportFire/Weapons/ZoePinkFragGrenade/Blueprints/"
    .. "BP_ZoePinkFragGrenadeWeapon_NPC"
local GRENADE_WEAPON_CLASS = GRENADE_WEAPON_ASSET
    .. ".BP_ZoePinkFragGrenadeWeapon_NPC_C"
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

local function unwrap_damage_info(ue, value)
    local unwrapped = ue:unwrap_once(value)
    if unwrapped.ok then
        return Result.ok(
            unwrapped.value,
            "wrapped_damage_info",
            "damage_process_probe_unwrap_info"
        )
    end
    local direct = Result.call(
        "damage_process_probe_direct_info",
        function()
            return value.Attacker
        end,
        non_nil
    )
    if direct.ok then
        return Result.ok(
            value,
            "direct_damage_info",
            "damage_process_probe_unwrap_info"
        )
    end
    return Result.err(
        "damage_info_unavailable",
        unwrapped.message or direct.message or direct.code,
        "damage_process_probe_unwrap_info"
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
        grenades_scheduled = 0,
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
        damage_process_probe_callbacks = 0,
        damage_process_probe_after_callbacks = 0,
        damage_process_probe_exact_zoe = 0,
        damage_process_probe_hp_decreases = 0,
        damage_process_probe_positive = 0,
        damage_process_probe_timing_failures = 0,
        damage_process_probe_timing_pairs = 0,
        damage_process_probe_identity_failures = 0,
        damage_process_probe_unwrap_failures = 0,
        damage_boundary_proven = false,
        damage_boundary_proof_events = 0,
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
        pending_grenade_keys = {},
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
            function(context_param, plus_hp_param)
                return self:observe_hp_add_probe(
                    context_param,
                    plus_hp_param,
                    boundary.route
                )
            end,
            function(context_param, plus_hp_param)
                return self:observe_hp_add_probe_after(
                    context_param,
                    plus_hp_param,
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
        chance = DodgePolicy.CHANCE,
        damage_boundaries = table.concat(boundary_paths, ","),
        damage_boundary_count = #DAMAGE_HOOKS,
        damage_boundary_mode = "PROOF_THEN_FUNCTIONAL",
        damage_boundary_phases = "before,after",
        damage_transport = "WRITABLE_FIXED_POINT64_DELTA",
        functional_damage_counter_enabled = true,
        grenade_projectile_resolution = "DEFERRED_AFTER_DAMAGE_ZERO",
        grenade_weapon_class = GRENADE_WEAPON_CLASS,
        rolling_action = ROLLING_ACTION,
    })
    return Result.ok(true, "dodge_counter_started", "dodge_start")
end

function DodgeCounter:reject_damage_process_probe(
    reason,
    failure_kind,
    fields
)
    local state = self.root.dodge_counter
    state.last_reason = reason
    if failure_kind == "UNWRAP" then
        state.damage_process_probe_unwrap_failures =
            state.damage_process_probe_unwrap_failures + 1
    elseif failure_kind == "IDENTITY" then
        state.damage_process_probe_identity_failures =
            state.damage_process_probe_identity_failures + 1
    end
    if self.probe_rejection_logged[reason] == true then
        return nil
    end
    self.probe_rejection_logged[reason] = true
    local details = fields or {}
    details.failure_kind = failure_kind or "OTHER"
    details.observe_only = true
    details.reason = reason
    self.logger:emit("INFO", "damage_process_probe_rejected", details)
    return nil
end

function DodgeCounter:read_probe_hp(component)
    local hp = self.ue:method(component, "GetHP", non_nil)
    if not hp.ok then
        return "unavailable", hp.code
    end
    local value = Result.call(
        "damage_process_probe_hp_value",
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

local function unwrap_fixed_point(ue, value, operation)
    local unwrapped = ue:unwrap_once(value)
    local candidate = unwrapped.ok and unwrapped.value or value
    local read = Result.call(
        operation or "hp_delta_fixed_point",
        function()
            return candidate.Value
        end,
        function(raw)
            return type(raw) == "number",
                "FixedPoint64.Value is unavailable"
        end
    )
    if not read.ok then
        return Result.err(
            "FIXED_POINT64_UNWRAP_FAILED",
            read.message or read.code,
            operation or "hp_delta_fixed_point",
            {
                failure_kind = "UNWRAP",
                unwrap_code = unwrapped.code,
            }
        )
    end
    return Result.ok({
        fixed_point = candidate,
        value = read.value,
    }, unwrapped.ok and "wrapped_fixed_point64" or "direct_fixed_point64",
        operation or "hp_delta_fixed_point")
end

function DodgeCounter:resolve_hp_add_context(
    component_param,
    plus_hp_param,
    operation
)
    local route_operation = operation or "hp_add_context"
    if self.root.zoe.deployment_baseline_committed ~= true
        or self.root.zoe.deployment_active ~= true
        or self.root.zoe.actor_address == nil
    then
        return Result.err(
            "ZOE_NOT_DEPLOYED",
            "the exact deployed Zoe identity is unavailable",
            route_operation,
            { failure_kind = "IDENTITY" }
        )
    end

    local component = unwrap_hook_uobject(
        self.ue,
        component_param,
        route_operation .. "_component"
    )
    if not component.ok then
        return Result.err(
            "PARAMETER_COMPONENT_UNWRAP_FAILED",
            component.message or component.code,
            route_operation,
            { failure_kind = "UNWRAP", result_code = component.code }
        )
    end
    local component_address = self:stable_address(
        component.value,
        route_operation .. "_component_address"
    )
    local owner = self.ue:method_object(component.value, "GetOwner")
    local owner_address = owner.ok
        and self:stable_address(
            owner.value,
            route_operation .. "_owner_address"
        )
        or owner
    local zoe_address = tostring(self.root.zoe.actor_address)
    if not component_address.ok
        or not owner_address.ok
        or owner_address.value ~= zoe_address
    then
        return Result.err(
            "FOREIGN_PARAMETER_COMPONENT",
            "the AddHP receiver is not the exact deployed Zoe component",
            route_operation,
            {
                component_address = component_address.ok
                    and component_address.value or "unavailable",
                component_owner_address = owner_address.ok
                    and owner_address.value or "unavailable",
                failure_kind = "IDENTITY",
                zoe_actor_address = zoe_address,
            }
        )
    end

    local delta = unwrap_fixed_point(
        self.ue,
        plus_hp_param,
        route_operation .. "_plus_hp"
    )
    if not delta.ok then
        return delta
    end
    if delta.value.value >= 0 then
        return Result.err(
            "NON_NEGATIVE_HP_DELTA",
            "healing and zero AddHP calls cannot trigger a dodge",
            route_operation,
            {
                failure_kind = "OTHER",
                plus_hp = delta.value.value,
            }
        )
    end

    return Result.ok({
        actor = owner.value,
        actor_address = owner_address.value,
        component = component.value,
        component_address = component_address.value,
        fixed_point = delta.value.fixed_point,
        hp_delta_transport = delta.code,
        plus_hp = delta.value.value,
        zoe_address = zoe_address,
    }, "exact_zoe_negative_hp_delta", route_operation)
end

function DodgeCounter:resolve_counter_target(operation)
    local combat = self.root.combat
    local route_operation = operation or "dodge_counter_target"
    if type(combat) ~= "table"
        or combat.target_verdict ~= "ALLOW"
        or combat.selected_target_object == nil
        or combat.selected_target_address == nil
        or combat.target_runtime_generation ~= self.root.runtime_generation
        or combat.target_actor_generation ~= self.root.actor_generation
    then
        return Result.err(
            "VALIDATED_ENEMY_TARGET_UNAVAILABLE",
            "the current validated enemy target is unavailable",
            route_operation
        )
    end
    local target = combat.selected_target_object
    local valid = self.ue:is_valid(target)
    local address = self:stable_address(
        target,
        route_operation .. "_address"
    )
    if not valid.ok
        or not address.ok
        or address.value ~= tostring(combat.selected_target_address)
        or address.value == tostring(self.root.zoe.actor_address)
    then
        return Result.err(
            "VALIDATED_ENEMY_TARGET_CHANGED",
            "the current validated enemy target changed or became stale",
            route_operation,
            { address = address }
        )
    end
    return Result.ok({
        actor = target,
        address = address.value,
    }, "validated_enemy_target", route_operation)
end

function DodgeCounter:observe_hp_add_probe(
    component_param,
    plus_hp_param,
    damage_route
)
    local state = self.root.dodge_counter
    state.damage_process_probe_callbacks =
        state.damage_process_probe_callbacks + 1
    if state.active ~= true or self.root.active ~= true then
        return nil
    end

    local probe_depth = #self.probe_stack + 1
    local probe_serial = state.damage_process_probe_callbacks
    self.probe_stack[probe_depth] = {
        accepted = false,
        actor_generation = self.root.actor_generation,
        probe_depth = probe_depth,
        probe_serial = probe_serial,
        runtime_generation = self.root.runtime_generation,
    }

    local resolved = self:resolve_hp_add_context(
        component_param,
        plus_hp_param,
        "hp_add_before"
    )
    if not resolved.ok then
        if resolved.code == "FOREIGN_PARAMETER_COMPONENT" then
            state.defender_mismatches = state.defender_mismatches + 1
        end
        return self:reject_damage_process_probe(
            resolved.code,
            resolved.meta.failure_kind,
            resolved.meta
        )
    end

    local context = resolved.value
    state.damage_process_probe_exact_zoe =
        state.damage_process_probe_exact_zoe + 1
    state.damage_process_probe_positive =
        state.damage_process_probe_positive + 1
    local exact_probe_serial = state.damage_process_probe_exact_zoe
    local mode = state.damage_boundary_proven == true
            and "FUNCTIONAL"
        or "PROOF"
    local hp_at_entry = "not_read_for_functional"
    local hp_at_entry_status = "FUNCTIONAL_ROUTE"
    if mode == "PROOF" then
        hp_at_entry, hp_at_entry_status = self:read_probe_hp(
            context.component
        )
    end

    local record = {
        accepted = true,
        actor_generation = self.root.actor_generation,
        component_address = context.component_address,
        defender_address = context.actor_address,
        exact_probe_serial = exact_probe_serial,
        hp_at_entry = hp_at_entry,
        hp_at_entry_status = hp_at_entry_status,
        mode = mode,
        plus_hp = context.plus_hp,
        positive = true,
        probe_depth = probe_depth,
        probe_serial = probe_serial,
        route = damage_route or "UNKNOWN_DAMAGE_ROUTE",
        runtime_generation = self.root.runtime_generation,
    }
    self.probe_stack[probe_depth] = record

    if mode == "FUNCTIONAL" then
        local functional = self:run_functional_hp_add(
            context,
            plus_hp_param,
            damage_route
        )
        if not functional.ok then
            state.last_reason = functional.code
            self.logger:result(
                "ERROR",
                "dodge_functional_damage_failed",
                functional,
                {
                    defender_address = context.actor_address,
                    route = damage_route or "UNKNOWN_DAMAGE_ROUTE",
                }
            )
        end
        return nil
    end

    state.last_reason = "ADD_HP_ROUTE_PROBE_OBSERVED"
    if exact_probe_serial <= MAX_PROBE_DETAIL_LOGS then
        local component_class = "bounded_not_repeated"
        if self.probe_description_emitted ~= true then
            self.probe_description_emitted = true
            component_class = self.ue:describe_object(
                context.component
            ).class
        end
        self.logger:emit("INFO", "damage_process_probe_observed", {
            component_address = context.component_address,
            component_class = component_class,
            component_owner_address = context.actor_address,
            damage_info_transport = context.hp_delta_transport,
            defender_address = context.actor_address,
            defender_matches_zoe = true,
            exact_probe_serial = exact_probe_serial,
            expected_hp_loss = -context.plus_hp,
            hp_at_entry = hp_at_entry,
            hp_at_entry_status = hp_at_entry_status,
            observe_only = true,
            phase = "before",
            plus_hp = context.plus_hp,
            positive_damage = true,
            probe_depth = probe_depth,
            probe_serial = probe_serial,
            route = damage_route or "UNKNOWN_DAMAGE_ROUTE",
            zoe_actor_address = context.zoe_address,
        })
    end
    return nil
end

function DodgeCounter:observe_hp_add_probe_after(
    component_param,
    plus_hp_param,
    damage_route
)
    local state = self.root.dodge_counter
    state.damage_process_probe_after_callbacks =
        state.damage_process_probe_after_callbacks + 1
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
        state.damage_process_probe_timing_failures =
            state.damage_process_probe_timing_failures + 1
        return nil
    end
    if record.accepted ~= true then
        self.probe_stack[probe_depth] = nil
        return nil
    end

    local component = unwrap_hook_uobject(
        self.ue,
        component_param,
        "hp_add_after_component"
    )
    local component_address = component.ok
        and self:stable_address(
            component.value,
            "hp_add_after_component_address"
        )
        or component
    if not component_address.ok
        or component_address.value ~= record.component_address
    then
        self.probe_stack[probe_depth] = nil
        state.damage_process_probe_timing_failures =
            state.damage_process_probe_timing_failures + 1
        return nil
    end

    if record.mode == "FUNCTIONAL" then
        self.probe_stack[probe_depth] = nil
        return nil
    end

    local delta = unwrap_fixed_point(
        self.ue,
        plus_hp_param,
        "hp_add_after_plus_hp"
    )
    self.probe_stack[probe_depth] = nil
    if not delta.ok then
        state.damage_process_probe_timing_failures =
            state.damage_process_probe_timing_failures + 1
        return nil
    end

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
    local payload_unchanged = delta.value.value == record.plus_hp
    local expected_hp_loss = -record.plus_hp
    local exact_delta_match = type(hp_delta) == "number"
        and hp_delta == expected_hp_loss
    local observed_route = damage_route or record.route
    local route_matches = observed_route == record.route
        and record.route == DAMAGE_HOOKS[1].route
    local verified_hp = type(record.hp_at_entry) == "number"
        and type(hp_at_exit) == "number"
        and record.hp_at_entry_status == "VERIFIED_GET_HP_FIXED_POINT64"
        and hp_at_exit_status == "VERIFIED_GET_HP_FIXED_POINT64"

    state.damage_process_probe_timing_pairs =
        state.damage_process_probe_timing_pairs + 1
    if hp_decreased then
        state.damage_process_probe_hp_decreases =
            state.damage_process_probe_hp_decreases + 1
    end
    if record.exact_probe_serial <= MAX_PROBE_DETAIL_LOGS then
        self.logger:emit("INFO", "damage_process_probe_timing_observed", {
            component_address = record.component_address,
            defender_address = record.defender_address,
            exact_hp_delta_match = exact_delta_match,
            exact_probe_serial = record.exact_probe_serial,
            expected_hp_loss = expected_hp_loss,
            hp_at_entry = record.hp_at_entry,
            hp_at_entry_status = record.hp_at_entry_status,
            hp_at_exit = hp_at_exit,
            hp_at_exit_status = hp_at_exit_status,
            hp_decreased_between_phases = hp_decreased,
            hp_delta = hp_delta,
            observe_only = true,
            payload_unchanged = payload_unchanged,
            phase = "after",
            plus_hp = record.plus_hp,
            pre_hp_boundary_candidate = hp_decreased,
            probe_depth = record.probe_depth,
            probe_serial = record.probe_serial,
            route = observed_route,
            route_matches = route_matches,
            timing_pair_verified = true,
            zoe_actor_address = record.defender_address,
        })
    end

    local proven = state.damage_boundary_proven ~= true
        and record.probe_depth == 1
        and record.positive == true
        and verified_hp
        and hp_decreased
        and exact_delta_match
        and payload_unchanged
        and route_matches
    if proven then
        state.damage_boundary_proven = true
        state.damage_boundary_proof_events =
            state.damage_boundary_proof_events + 1
        state.last_reason = "DAMAGE_BOUNDARY_PROVEN"
        self.logger:emit("INFO", "damage_process_boundary_proven", {
            defender_address = record.defender_address,
            exact_hp_delta_match = true,
            exact_probe_serial = record.exact_probe_serial,
            expected_hp_loss = expected_hp_loss,
            functional_from_next_hit = true,
            hp_at_entry = record.hp_at_entry,
            hp_at_exit = hp_at_exit,
            hp_delta = hp_delta,
            payload_unchanged = true,
            plus_hp = record.plus_hp,
            probe_depth = record.probe_depth,
            proof_hit_read_only = true,
            route = observed_route,
        })
    end
    return nil
end

function DodgeCounter:resolve_damage_context(
    attacker_param,
    defender_param,
    damage_info_param,
    operation
)
    local route_operation = operation or "dodge_damage_context"
    if self.root.zoe.deployment_baseline_committed ~= true
        or self.root.zoe.deployment_active ~= true
        or self.root.zoe.actor_address == nil
    then
        return Result.err(
            "ZOE_NOT_DEPLOYED",
            "the exact deployed Zoe identity is unavailable",
            route_operation,
            { failure_kind = "IDENTITY" }
        )
    end

    local attacker = unwrap_hook_uobject(
        self.ue,
        attacker_param,
        route_operation .. "_attacker"
    )
    local defender = unwrap_hook_uobject(
        self.ue,
        defender_param,
        route_operation .. "_defender"
    )
    if not attacker.ok or not defender.ok then
        return Result.err(
            "EXPLICIT_ACTOR_UNWRAP_FAILED",
            "the explicit attacker or defender could not be unwrapped",
            route_operation,
            {
                attacker_result_code = attacker.code,
                defender_result_code = defender.code,
                failure_kind = "UNWRAP",
            }
        )
    end

    local attacker_address = self:stable_address(
        attacker.value,
        route_operation .. "_attacker_address"
    )
    local defender_address = self:stable_address(
        defender.value,
        route_operation .. "_defender_address"
    )
    if not attacker_address.ok or not defender_address.ok then
        return Result.err(
            "EXPLICIT_ACTOR_ADDRESS_UNAVAILABLE",
            "an explicit actor address is unavailable or unstable",
            route_operation,
            {
                attacker_result_code = attacker_address.code,
                defender_result_code = defender_address.code,
                failure_kind = "IDENTITY",
            }
        )
    end
    local zoe_address = tostring(self.root.zoe.actor_address)
    if defender_address.value ~= zoe_address then
        return Result.err(
            "FOREIGN_DEFENDER",
            "the defender is not the deployed Zoe actor",
            route_operation,
            {
                defender_address = defender_address.value,
                failure_kind = "IDENTITY",
            }
        )
    end
    if attacker_address.value == zoe_address then
        return Result.err(
            "EXPLICIT_ATTACKER_NOT_DISTINCT",
            "self damage cannot trigger the counter",
            route_operation,
            {
                attacker_address = attacker_address.value,
                failure_kind = "IDENTITY",
                zoe_actor_address = zoe_address,
            }
        )
    end

    local damage_info = unwrap_damage_info(self.ue, damage_info_param)
    if not damage_info.ok then
        return Result.err(
            "DAMAGE_INFO_UNWRAP_FAILED",
            damage_info.message or damage_info.code,
            route_operation,
            {
                failure_kind = "UNWRAP",
                result_code = damage_info.code,
            }
        )
    end
    local embedded_attacker = Result.call(
        route_operation .. "_embedded_attacker",
        function()
            return damage_info.value.Attacker
        end,
        non_nil
    )
    local embedded_attacker_address = embedded_attacker.ok
        and self:stable_address(
            embedded_attacker.value,
            route_operation .. "_embedded_attacker_address"
        )
        or embedded_attacker
    if not embedded_attacker_address.ok
        or embedded_attacker_address.value ~= attacker_address.value
    then
        return Result.err(
            "EXPLICIT_EMBEDDED_ATTACKER_MISMATCH",
            "the explicit and embedded attackers do not match",
            route_operation,
            {
                embedded_attacker_address = embedded_attacker_address.ok
                    and embedded_attacker_address.value or "unavailable",
                explicit_attacker_address = attacker_address.value,
                failure_kind = "IDENTITY",
            }
        )
    end

    local component = self.ue:method_object(
        defender.value,
        "GetCharacterParameterComponent"
    )
    if not component.ok or not self.ue:is_valid(component.value).ok then
        return Result.err(
            "DEFENDER_PARAMETER_COMPONENT_UNAVAILABLE",
            component.message or component.code,
            route_operation,
            { failure_kind = "IDENTITY", result_code = component.code }
        )
    end
    local component_address = self:stable_address(
        component.value,
        route_operation .. "_component_address"
    )
    local owner = self.ue:method_object(component.value, "GetOwner")
    local owner_address = owner.ok
        and self:stable_address(
            owner.value,
            route_operation .. "_component_owner_address"
        )
        or owner
    if not component_address.ok
        or not owner_address.ok
        or owner_address.value ~= defender_address.value
        or owner_address.value ~= zoe_address
    then
        return Result.err(
            "COMPONENT_OWNER_DEFENDER_ZOE_MISMATCH",
            "the parameter component owner is not the exact defender Zoe",
            route_operation,
            {
                component_address = component_address.ok
                    and component_address.value or "unavailable",
                component_owner_address = owner_address.ok
                    and owner_address.value or "unavailable",
                defender_address = defender_address.value,
                failure_kind = "IDENTITY",
                zoe_actor_address = zoe_address,
            }
        )
    end

    local snapshot = damage_snapshot(damage_info.value)
    if not snapshot.ok then
        return Result.err(
            "DAMAGE_INFO_SNAPSHOT_UNAVAILABLE",
            snapshot.message or snapshot.code,
            route_operation,
            { failure_kind = "UNWRAP", result_code = snapshot.code }
        )
    end
    if not snapshot_has_positive_damage(snapshot.value) then
        return Result.err(
            "NON_POSITIVE_INCOMING_DAMAGE",
            "the incoming damage payload is not positive",
            route_operation,
            {
                failure_kind = "OTHER",
                snapshot = snapshot.value,
            }
        )
    end

    return Result.ok({
        attacker = attacker.value,
        attacker_address = attacker_address.value,
        component = component.value,
        component_address = component_address.value,
        component_owner_address = owner_address.value,
        damage_info = damage_info.value,
        damage_info_transport = damage_info.code,
        defender = defender.value,
        defender_address = defender_address.value,
        snapshot = snapshot.value,
        zoe_address = zoe_address,
    }, "exact_zoe_positive_damage_context", route_operation)
end

function DodgeCounter:observe_damage_process_probe(
    attacker_param,
    defender_param,
    damage_info_param,
    damage_route
)
    local state = self.root.dodge_counter
    state.damage_process_probe_callbacks =
        state.damage_process_probe_callbacks + 1
    if state.active ~= true or self.root.active ~= true then
        return nil
    end
    if self.root.zoe.deployment_baseline_committed ~= true
        or self.root.zoe.deployment_active ~= true
        or self.root.zoe.actor_address == nil
    then
        return nil
    end

    local probe_depth = #self.probe_stack + 1
    local probe_serial = state.damage_process_probe_callbacks
    self.probe_stack[probe_depth] = {
        accepted = false,
        actor_generation = self.root.actor_generation,
        probe_depth = probe_depth,
        probe_serial = probe_serial,
        runtime_generation = self.root.runtime_generation,
    }

    local resolved = self:resolve_damage_context(
        attacker_param,
        defender_param,
        damage_info_param,
        "damage_process_before"
    )
    if not resolved.ok then
        if resolved.code == "FOREIGN_DEFENDER" then
            state.defender_mismatches = state.defender_mismatches + 1
        end
        return self:reject_damage_process_probe(
            resolved.code,
            resolved.meta.failure_kind,
            resolved.meta
        )
    end

    local context = resolved.value
    state.damage_process_probe_exact_zoe =
        state.damage_process_probe_exact_zoe + 1
    state.damage_process_probe_positive =
        state.damage_process_probe_positive + 1
    local exact_probe_serial = state.damage_process_probe_exact_zoe
    local values = context.snapshot
    local mode = state.damage_boundary_proven == true
            and "FUNCTIONAL"
        or "PROOF"
    local hp_at_entry = "not_read_for_functional"
    local hp_at_entry_status = "FUNCTIONAL_ROUTE"
    if mode == "PROOF" then
        hp_at_entry, hp_at_entry_status = self:read_probe_hp(
            context.component
        )
    end

    local record = {
        accepted = true,
        actor_generation = self.root.actor_generation,
        attacker_address = context.attacker_address,
        base_power = values.base_power,
        component_address = context.component_address,
        defender_address = context.defender_address,
        effect_value_1 = values.effect_value_1,
        effect_value_ex_1 = values.effect_value_ex_1,
        effect_value_2 = values.effect_value_2,
        effect_value_ex_2 = values.effect_value_ex_2,
        exact_probe_serial = exact_probe_serial,
        hp_at_entry = hp_at_entry,
        hp_at_entry_status = hp_at_entry_status,
        is_blow_attack = values.is_blow_attack,
        is_lean_back = values.is_lean_back,
        mode = mode,
        native_damage = values.native_damage,
        no_damage = values.no_damage,
        positive = true,
        probe_depth = probe_depth,
        probe_serial = probe_serial,
        redirect_damage = values.redirect_damage,
        route = damage_route or "UNKNOWN_DAMAGE_ROUTE",
        runtime_generation = self.root.runtime_generation,
    }
    self.probe_stack[probe_depth] = record

    if mode == "FUNCTIONAL" then
        local functional = self:run_functional_damage(
            context,
            damage_info_param,
            damage_route
        )
        if not functional.ok then
            state.last_reason = functional.code
            self.logger:result(
                "ERROR",
                "dodge_functional_damage_failed",
                functional,
                {
                    defender_address = context.defender_address,
                    route = damage_route or "UNKNOWN_DAMAGE_ROUTE",
                }
            )
        end
        return nil
    end

    state.last_reason = "DAMAGE_PROCESS_ROUTE_PROBE_OBSERVED"
    if exact_probe_serial <= MAX_PROBE_DETAIL_LOGS then
        local component_class = "bounded_not_repeated"
        local attacker_class = "bounded_not_repeated"
        if self.probe_description_emitted ~= true then
            self.probe_description_emitted = true
            component_class = self.ue:describe_object(context.component).class
            attacker_class = self.ue:describe_object(context.attacker).class
        end
        self.logger:emit("INFO", "damage_process_probe_observed", {
            attacker_address = context.attacker_address,
            attacker_class = attacker_class,
            attacker_distinct = true,
            base_power = evidence_value(values.base_power),
            component_address = context.component_address,
            component_class = component_class,
            component_owner_address = context.component_owner_address,
            damage_info_transport = context.damage_info_transport,
            defender_address = context.defender_address,
            defender_matches_zoe = true,
            explicit_attacker_matches_embedded = true,
            exact_probe_serial = exact_probe_serial,
            hp_at_entry = hp_at_entry,
            hp_at_entry_status = hp_at_entry_status,
            native_damage = evidence_value(values.native_damage),
            no_damage = evidence_value(values.no_damage),
            observe_only = true,
            phase = "before",
            positive_damage = true,
            probe_depth = probe_depth,
            probe_serial = probe_serial,
            redirect_damage = evidence_value(values.redirect_damage),
            route = damage_route or "UNKNOWN_DAMAGE_ROUTE",
            zoe_actor_address = context.zoe_address,
        })
    end
    return nil
end
function DodgeCounter:observe_damage_process_probe_after(
    attacker_param,
    defender_param,
    damage_info_param,
    damage_route
)
    local state = self.root.dodge_counter
    state.damage_process_probe_after_callbacks =
        state.damage_process_probe_after_callbacks + 1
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
        state.damage_process_probe_timing_failures =
            state.damage_process_probe_timing_failures + 1
        return nil
    end
    if record.accepted ~= true then
        self.probe_stack[probe_depth] = nil
        return nil
    end

    local attacker = unwrap_hook_uobject(
        self.ue,
        attacker_param,
        "damage_process_after_attacker"
    )
    local defender = unwrap_hook_uobject(
        self.ue,
        defender_param,
        "damage_process_after_defender"
    )
    if not attacker.ok or not defender.ok then
        self.probe_stack[probe_depth] = nil
        state.damage_process_probe_timing_failures =
            state.damage_process_probe_timing_failures + 1
        return nil
    end
    local attacker_address = self:stable_address(
        attacker.value,
        "damage_process_after_attacker_address"
    )
    local defender_address = self:stable_address(
        defender.value,
        "damage_process_after_defender_address"
    )
    if not attacker_address.ok
        or not defender_address.ok
        or attacker_address.value ~= record.attacker_address
        or defender_address.value ~= record.defender_address
    then
        self.probe_stack[probe_depth] = nil
        state.damage_process_probe_timing_failures =
            state.damage_process_probe_timing_failures + 1
        return nil
    end

    if record.mode == "FUNCTIONAL" then
        self.probe_stack[probe_depth] = nil
        return nil
    end

    local component = self.ue:method_object(
        defender.value,
        "GetCharacterParameterComponent"
    )
    local component_address = component.ok
        and self:stable_address(
            component.value,
            "damage_process_after_component"
        )
        or component
    if not component_address.ok
        or component_address.value ~= record.component_address
    then
        self.probe_stack[probe_depth] = nil
        state.damage_process_probe_timing_failures =
            state.damage_process_probe_timing_failures + 1
        return nil
    end

    local damage_info = unwrap_damage_info(self.ue, damage_info_param)
    local after_snapshot = damage_info.ok
        and damage_snapshot(damage_info.value)
        or damage_info
    local embedded_attacker = damage_info.ok
        and Result.call(
            "damage_process_after_embedded_attacker",
            function()
                return damage_info.value.Attacker
            end,
            non_nil
        )
        or damage_info
    local embedded_attacker_address = embedded_attacker.ok
        and self:stable_address(
            embedded_attacker.value,
            "damage_process_after_embedded_attacker_address"
        )
        or embedded_attacker
    if not after_snapshot.ok
        or not embedded_attacker_address.ok
        or embedded_attacker_address.value ~= record.attacker_address
    then
        self.probe_stack[probe_depth] = nil
        state.damage_process_probe_timing_failures =
            state.damage_process_probe_timing_failures + 1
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
    local after_values = after_snapshot.value
    local payload_unchanged =
        after_values.base_power == record.base_power
        and after_values.effect_value_1 == record.effect_value_1
        and after_values.effect_value_ex_1 == record.effect_value_ex_1
        and after_values.effect_value_2 == record.effect_value_2
        and after_values.effect_value_ex_2 == record.effect_value_ex_2
        and after_values.is_blow_attack == record.is_blow_attack
        and after_values.is_lean_back == record.is_lean_back
        and after_values.native_damage == record.native_damage
        and after_values.no_damage == record.no_damage
        and after_values.redirect_damage == record.redirect_damage
    local scaled_match = type(hp_delta) == "number"
        and type(record.native_damage) == "number"
        and hp_delta == record.native_damage * 1000
    local observed_route = damage_route or record.route
    local route_matches = observed_route == record.route
        and record.route == DAMAGE_HOOKS[1].route
    local verified_hp = type(record.hp_at_entry) == "number"
        and type(hp_at_exit) == "number"
        and record.hp_at_entry_status == "VERIFIED_GET_HP_FIXED_POINT64"
        and hp_at_exit_status == "VERIFIED_GET_HP_FIXED_POINT64"

    state.damage_process_probe_timing_pairs =
        state.damage_process_probe_timing_pairs + 1
    if hp_decreased then
        state.damage_process_probe_hp_decreases =
            state.damage_process_probe_hp_decreases + 1
    end
    if record.exact_probe_serial <= MAX_PROBE_DETAIL_LOGS then
        self.logger:emit("INFO", "damage_process_probe_timing_observed", {
            base_power = evidence_value(record.base_power),
            component_address = record.component_address,
            defender_address = record.defender_address,
            exact_probe_serial = record.exact_probe_serial,
            hp_at_entry = record.hp_at_entry,
            hp_at_entry_status = record.hp_at_entry_status,
            hp_at_exit = hp_at_exit,
            hp_at_exit_status = hp_at_exit_status,
            hp_decreased_between_phases = hp_decreased,
            hp_delta = hp_delta,
            native_damage = evidence_value(record.native_damage),
            native_damage_scale_1000_match = scaled_match,
            no_damage = evidence_value(record.no_damage),
            observe_only = true,
            payload_unchanged = payload_unchanged,
            phase = "after",
            pre_hp_boundary_candidate = hp_decreased,
            probe_depth = record.probe_depth,
            probe_serial = record.probe_serial,
            redirect_damage = evidence_value(record.redirect_damage),
            route = observed_route,
            route_matches = route_matches,
            timing_pair_verified = true,
            zoe_actor_address = record.defender_address,
        })
    end

    local proven = state.damage_boundary_proven ~= true
        and record.probe_depth == 1
        and record.positive == true
        and verified_hp
        and hp_decreased
        and scaled_match
        and payload_unchanged
        and route_matches
    if proven then
        state.damage_boundary_proven = true
        state.damage_boundary_proof_events =
            state.damage_boundary_proof_events + 1
        state.last_reason = "DAMAGE_BOUNDARY_PROVEN"
        self.logger:emit("INFO", "damage_process_boundary_proven", {
            defender_address = record.defender_address,
            exact_probe_serial = record.exact_probe_serial,
            functional_from_next_hit = true,
            hp_at_entry = record.hp_at_entry,
            hp_at_exit = hp_at_exit,
            hp_delta = hp_delta,
            native_damage = record.native_damage,
            payload_unchanged = true,
            probe_depth = record.probe_depth,
            proof_hit_read_only = true,
            route = observed_route,
            scale_1000_match = true,
        })
    end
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

function DodgeCounter:zero_hp_delta(plus_hp_param, fixed_point)
    local mutated = Result.call(
        "dodge_hp_delta_zero",
        function()
            fixed_point.Value = 0
            return fixed_point.Value
        end,
        function(value)
            return value == 0,
                "FixedPoint64.Value did not become zero"
        end
    )
    if not mutated.ok then
        return mutated
    end
    local dispatched = self.ue:method(
        plus_hp_param,
        "set",
        nil,
        fixed_point
    )
    if not dispatched.ok then
        return dispatched
    end
    local observed = unwrap_fixed_point(
        self.ue,
        plus_hp_param,
        "dodge_hp_delta_zero_readback"
    )
    if not observed.ok or observed.value.value ~= 0 then
        return Result.err(
            "dodge_hp_delta_zero_unverified",
            observed.message or "the AddHP delta was not zero after set",
            "dodge_hp_delta_zero",
            { dispatch = dispatched, observation = observed }
        )
    end
    return Result.ok({
        hp_delta = 0,
        plus_hp = 0,
    }, "dodge_hp_delta_zero_observed", "dodge_hp_delta_zero", {
        dispatch = dispatched,
        observation = observed,
    })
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
        damage_transport = record.damage_transport
            or "PAL_DAMAGE_INFO",
        defender_address = record.actor_address,
        hp_delta_after = evidence_value(snapshot.hp_delta),
        native_damage_after = evidence_value(snapshot.native_damage),
        no_damage_after = evidence_value(snapshot.no_damage),
        plus_hp_after = evidence_value(snapshot.plus_hp),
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

function DodgeCounter:validate_writable_damage_transport(damage_info_param)
    return Result.call(
        "dodge_damage_transport_writable",
        function()
            return damage_info_param.set
        end,
        function(setter)
            return type(setter) == "function",
                "damage parameter has no writable set method"
        end
    )
end

function DodgeCounter:record_grenade_failure(record, attempt, failure)
    local state = self.root.dodge_counter
    state.grenade_failures = state.grenade_failures + 1
    state.last_reason = failure.code
    self.logger:result("WARN", "dodge_grenade_failed", failure, {
        action_id = record.action_id,
        attempt = attempt,
    })
    return Result.ok(
        false,
        "dodge_grenade_not_spawned",
        "dodge_grenade_callback",
        { failure = failure }
    )
end

function DodgeCounter:schedule_counter_grenade(
    record,
    attempt,
    actor,
    attacker,
    attacker_address,
    random_sample,
    retriggered
)
    local key = GRENADE_KEY_PREFIX
        .. tostring(record.action_id)
        .. ":"
        .. tostring(attempt)
    record.pending_grenade_keys = record.pending_grenade_keys or {}
    record.pending_grenade_keys[key] = true
    self.pending_grenade_keys[key] = record
    local scheduled = self.actions:schedule(
        key,
        0,
        record.token,
        function()
            record.pending_grenade_keys[key] = nil
            self.pending_grenade_keys[key] = nil
            if self.record ~= record
                or self.root.dodge_counter.action_id ~= record.action_id
                or record.actor_address ~= tostring(self.root.zoe.actor_address)
            then
                return Result.ok(
                    false,
                    "stale_dodge_grenade_noop",
                    "dodge_grenade_callback"
                )
            end
            local actor_address = self:stable_address(
                actor,
                "dodge_grenade_callback_actor"
            )
            local current_attacker = self:stable_address(
                attacker,
                "dodge_grenade_callback_attacker"
            )
            if not self.ue:is_valid(actor).ok
                or not self.ue:is_valid(attacker).ok
                or not actor_address.ok
                or not current_attacker.ok
                or actor_address.value ~= record.actor_address
                or current_attacker.value ~= attacker_address
            then
                return self:record_grenade_failure(
                    record,
                    attempt,
                    Result.err(
                        "dodge_grenade_callback_identity_changed",
                        "the actor or attacker changed before grenade spawn",
                        "dodge_grenade_callback"
                    )
                )
            end
            local rolling = self:observe_roll_active(
                record,
                "dodge_grenade_callback_roll"
            )
            if not rolling.ok then
                return self:record_grenade_failure(record, attempt, rolling)
            end
            local grenade = self:spawn_grenade(
                actor,
                attacker,
                attacker_address
            )
            if not grenade.ok then
                return self:record_grenade_failure(record, attempt, grenade)
            end
            record.grenade_spawned = true
            local state = self.root.dodge_counter
            state.grenades_spawned = state.grenades_spawned + 1
            state.last_grenade_address = grenade.value.address
            self:emit_grenade_moving(
                record,
                attempt,
                grenade,
                rolling,
                attacker_address
            )
            self.logger:emit(
                "INFO",
                retriggered == true
                        and "dodge_counter_retriggered"
                    or "dodge_counter_triggered",
                {
                    action_id = record.action_id,
                    attacker_address = attacker_address,
                    attempt = attempt,
                    damage_ignored = true,
                    grenade_spawned = true,
                    random_sample = random_sample,
                    rolling_action = ROLLING_ACTION,
                }
            )
            return Result.ok(
                true,
                "dodge_grenade_callback_completed",
                "dodge_grenade_callback"
            )
        end
    )
    if not scheduled.ok then
        record.pending_grenade_keys[key] = nil
        self.pending_grenade_keys[key] = nil
        self:record_grenade_failure(record, attempt, scheduled)
        return scheduled
    end
    self.root.dodge_counter.grenades_scheduled =
        self.root.dodge_counter.grenades_scheduled + 1
    self.logger:emit("INFO", "dodge_grenade_scheduled_after_damage_zero", {
        action_id = record.action_id,
        attacker_address = attacker_address,
        attempt = attempt,
        delay_ms = 0,
        key = key,
        schedule_is_not_completion = true,
    })
    return Result.ok(
        key,
        "dodge_grenade_scheduled",
        "dodge_grenade_schedule",
        { dispatch = scheduled }
    )
end

function DodgeCounter:cancel_pending_grenades(reason)
    local keys = {}
    for key in pairs(self.pending_grenade_keys) do
        keys[#keys + 1] = key
    end
    table.sort(keys)
    local results = {}
    for _, key in ipairs(keys) do
        local record = self.pending_grenade_keys[key]
        self.pending_grenade_keys[key] = nil
        if type(record) == "table"
            and type(record.pending_grenade_keys) == "table"
        then
            record.pending_grenade_keys[key] = nil
        end
        results[#results + 1] = self.actions:cancel(
            key,
            reason or "dodge_grenade_cancel"
        )
    end
    return Result.combine("dodge_grenade_cancel_all", results)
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
    local grenades_cancelled = self:cancel_pending_grenades(
        reason or terminal
    )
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
    return Result.combine(
        "dodge_finish",
        { cancelled, grenades_cancelled }
    )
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

function DodgeCounter:run_functional_hp_add(
    context,
    plus_hp_param,
    damage_route
)
    local state = self.root.dodge_counter
    state.damage_callbacks = state.damage_callbacks + 1
    local writable = self:validate_writable_damage_transport(
        plus_hp_param
    )
    if not writable.ok then
        return Result.err(
            "HP_DELTA_TRANSPORT_NOT_WRITABLE",
            writable.message or writable.code,
            "dodge_functional_hp_add",
            { observation = writable }
        )
    end

    if self.observed_defenders[context.actor_address] ~= true then
        self.observed_defenders[context.actor_address] = true
        local description = self.ue:describe_object(context.actor)
        self.logger:emit("INFO", "dodge_damage_defender_observed", {
            damage_route = damage_route or "UNKNOWN_DAMAGE_ROUTE",
            defender_address = context.actor_address,
            defender_class = description.class,
            defender_full_name = description.full_name,
            deployment_active = self.root.zoe.deployment_active,
            matches_zoe = true,
            transport = "FIXED_POINT64_ADD_HP",
            zoe_address = self.root.zoe.actor_address,
        })
    end

    state.attempts = state.attempts + 1
    local attempt = state.attempts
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
        return sampled
    end
    local decision = DodgePolicy.evaluate(sampled.value)
    state.last_reason = decision.reason
    local target = self:resolve_counter_target(
        "dodge_functional_hp_add_target"
    )
    self.logger:emit("INFO", "dodge_counter_decision", {
        attacker_address = target.ok
            and target.value.address or "unavailable",
        attempt = attempt,
        chance = DodgePolicy.CHANCE,
        defender_address = context.actor_address,
        dodge = decision.dodge == true,
        incoming_hp_loss = -context.plus_hp,
        incoming_plus_hp = context.plus_hp,
        matches_zoe = true,
        random_sample = sampled.value,
        route = damage_route or "UNKNOWN_DAMAGE_ROUTE",
        transport = "FIXED_POINT64_ADD_HP",
        zoe_address = self.root.zoe.actor_address,
    })
    if decision.dodge ~= true then
        return Result.ok(
            false,
            "dodge_not_selected",
            "dodge_functional_hp_add"
        )
    end
    if not target.ok then
        return target
    end

    if state.owner_count ~= 0 then
        local record = self.record
        if type(record) ~= "table"
            or record.runtime_generation ~= self.root.runtime_generation
            or record.actor_generation ~= self.root.actor_generation
            or record.actor_address ~= context.actor_address
            or record.attacker_address ~= target.value.address
            or record.action_id ~= state.action_id
        then
            return Result.err(
                "DODGE_ACTION_BUSY_STALE",
                "the active dodge owner is stale or belongs to another actor",
                "dodge_functional_hp_add"
            )
        end
        local rolling = self:observe_roll_active(
            record,
            "dodge_retrigger_before_zero"
        )
        if not rolling.ok then
            return rolling
        end
        self:emit_roll_before_zero(record, attempt, true, rolling)
        local zeroed = self:zero_hp_delta(
            plus_hp_param,
            context.fixed_point
        )
        if not zeroed.ok then
            return zeroed
        end
        self:emit_damage_zeroed(record, attempt, zeroed)
        state.damage_ignored = state.damage_ignored + 1
        local grenade = self:schedule_counter_grenade(
            record,
            attempt,
            context.actor,
            target.value.actor,
            target.value.address,
            sampled.value,
            true
        )
        return Result.ok(
            true,
            "dodge_retrigger_hp_delta_zeroed",
            "dodge_functional_hp_add",
            { grenade = grenade }
        )
    end

    local preempted = self:cancel_other_owners()
    if not preempted.ok then
        return preempted
    end
    local rolled = self:begin_roll(
        context.actor,
        target.value.actor
    )
    if not rolled.ok then
        return rolled
    end
    local action_id = self.root:next_action_id()
    local record = {
        action_component = rolled.value.component,
        action_id = action_id,
        actor = context.actor,
        actor_address = context.actor_address,
        actor_generation = self.root.actor_generation,
        attacker = target.value.actor,
        attacker_address = target.value.address,
        damage_transport = "FIXED_POINT64_ADD_HP",
        grenade_spawned = false,
        pending_grenade_keys = {},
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
        return rolling
    end
    self:emit_roll_before_zero(record, attempt, false, rolling)
    local zeroed = self:zero_hp_delta(
        plus_hp_param,
        context.fixed_point
    )
    if not zeroed.ok then
        self.ue:method(
            rolled.value.component,
            "CancelActionByType",
            nil,
            ROLLING_ACTION
        )
        self:finish("FAILED", zeroed.code)
        return zeroed
    end
    self:emit_damage_zeroed(record, attempt, zeroed)
    state.damage_ignored = state.damage_ignored + 1

    local scheduled_roll = self:schedule_roll_observer(record)
    if not scheduled_roll.ok then
        self.ue:method(
            rolled.value.component,
            "CancelActionByType",
            nil,
            ROLLING_ACTION
        )
        self:finish("FAILED", scheduled_roll.code)
        return scheduled_roll
    end
    local grenade = self:schedule_counter_grenade(
        record,
        attempt,
        context.actor,
        target.value.actor,
        target.value.address,
        sampled.value,
        false
    )
    return Result.ok(
        true,
        "dodge_hp_delta_zeroed_before_return",
        "dodge_functional_hp_add",
        { grenade = grenade, roll_observer = scheduled_roll }
    )
end

function DodgeCounter:run_functional_damage(
    context,
    damage_info_param,
    damage_route
)
    local state = self.root.dodge_counter
    state.damage_callbacks = state.damage_callbacks + 1
    local writable = self:validate_writable_damage_transport(
        damage_info_param
    )
    if not writable.ok then
        return Result.err(
            "DAMAGE_TRANSPORT_NOT_WRITABLE",
            writable.message or writable.code,
            "dodge_functional_damage",
            { observation = writable }
        )
    end

    if self.observed_defenders[context.defender_address] ~= true then
        self.observed_defenders[context.defender_address] = true
        local description = self.ue:describe_object(context.defender)
        self.logger:emit("INFO", "dodge_damage_defender_observed", {
            damage_route = damage_route or "UNKNOWN_DAMAGE_ROUTE",
            defender_address = context.defender_address,
            defender_class = description.class,
            defender_full_name = description.full_name,
            deployment_active = self.root.zoe.deployment_active,
            matches_zoe = true,
            zoe_address = self.root.zoe.actor_address,
        })
    end

    state.attempts = state.attempts + 1
    local attempt = state.attempts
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
        return sampled
    end
    local decision = DodgePolicy.evaluate(sampled.value)
    state.last_reason = decision.reason
    local incoming = context.snapshot
    self.logger:emit("INFO", "dodge_counter_decision", {
        attacker_address = context.attacker_address,
        attempt = attempt,
        chance = DodgePolicy.CHANCE,
        defender_address = context.defender_address,
        dodge = decision.dodge == true,
        incoming_base_power = evidence_value(incoming.base_power),
        incoming_native_damage = evidence_value(incoming.native_damage),
        incoming_no_damage = evidence_value(incoming.no_damage),
        incoming_redirect_damage = evidence_value(incoming.redirect_damage),
        matches_zoe = true,
        random_sample = sampled.value,
        route = damage_route or "UNKNOWN_DAMAGE_ROUTE",
        zoe_address = self.root.zoe.actor_address,
    })
    if decision.dodge ~= true then
        return Result.ok(
            false,
            "dodge_not_selected",
            "dodge_functional_damage"
        )
    end

    if state.owner_count ~= 0 then
        local record = self.record
        if type(record) ~= "table"
            or record.runtime_generation ~= self.root.runtime_generation
            or record.actor_generation ~= self.root.actor_generation
            or record.actor_address ~= context.defender_address
            or record.action_id ~= state.action_id
        then
            return Result.err(
                "DODGE_ACTION_BUSY_STALE",
                "the active dodge owner is stale or belongs to another actor",
                "dodge_functional_damage"
            )
        end
        local rolling = self:observe_roll_active(
            record,
            "dodge_retrigger_before_zero"
        )
        if not rolling.ok then
            return rolling
        end
        self:emit_roll_before_zero(record, attempt, true, rolling)
        local zeroed = self:zero_damage(
            damage_info_param,
            context.damage_info
        )
        if not zeroed.ok then
            return zeroed
        end
        self:emit_damage_zeroed(record, attempt, zeroed)
        state.damage_ignored = state.damage_ignored + 1
        local grenade = self:schedule_counter_grenade(
            record,
            attempt,
            context.defender,
            context.attacker,
            context.attacker_address,
            sampled.value,
            true
        )
        return Result.ok(
            true,
            "dodge_retrigger_damage_zeroed",
            "dodge_functional_damage",
            { grenade = grenade }
        )
    end

    local preempted = self:cancel_other_owners()
    if not preempted.ok then
        return preempted
    end
    local rolled = self:begin_roll(context.defender, context.attacker)
    if not rolled.ok then
        return rolled
    end
    local action_id = self.root:next_action_id()
    local record = {
        action_component = rolled.value.component,
        action_id = action_id,
        actor = context.defender,
        actor_address = context.defender_address,
        actor_generation = self.root.actor_generation,
        attacker = context.attacker,
        attacker_address = context.attacker_address,
        grenade_spawned = false,
        pending_grenade_keys = {},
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
        return rolling
    end
    self:emit_roll_before_zero(record, attempt, false, rolling)
    local zeroed = self:zero_damage(
        damage_info_param,
        context.damage_info
    )
    if not zeroed.ok then
        self.ue:method(
            rolled.value.component,
            "CancelActionByType",
            nil,
            ROLLING_ACTION
        )
        self:finish("FAILED", zeroed.code)
        return zeroed
    end
    self:emit_damage_zeroed(record, attempt, zeroed)
    state.damage_ignored = state.damage_ignored + 1

    local scheduled_roll = self:schedule_roll_observer(record)
    if not scheduled_roll.ok then
        self.ue:method(
            rolled.value.component,
            "CancelActionByType",
            nil,
            ROLLING_ACTION
        )
        self:finish("FAILED", scheduled_roll.code)
        return scheduled_roll
    end
    local grenade = self:schedule_counter_grenade(
        record,
        attempt,
        context.defender,
        context.attacker,
        context.attacker_address,
        sampled.value,
        false
    )
    return Result.ok(
        true,
        "dodge_damage_zeroed_before_return",
        "dodge_functional_damage",
        { grenade = grenade, roll_observer = scheduled_roll }
    )
end

function DodgeCounter:on_damage(
    damage_info_param,
    defender_param,
    damage_route,
    attacker_param
)
    local state = self.root.dodge_counter
    if state.active ~= true then
        return nil
    end
    local resolved = self:resolve_damage_context(
        attacker_param,
        defender_param,
        damage_info_param,
        "dodge_functional_adapter"
    )
    if not resolved.ok then
        state.last_reason = resolved.code
        if resolved.code == "FOREIGN_DEFENDER" then
            state.defender_mismatches = state.defender_mismatches + 1
        end
        local incoming = resolved.meta.snapshot or {}
        self.logger:emit("INFO", "dodge_damage_rejected", {
            incoming_base_power = evidence_value(incoming.base_power),
            incoming_native_damage = evidence_value(incoming.native_damage),
            incoming_no_damage = evidence_value(incoming.no_damage),
            incoming_redirect_damage = evidence_value(
                incoming.redirect_damage
            ),
            reason = resolved.code,
            route = damage_route or "UNKNOWN_DAMAGE_ROUTE",
        })
        return nil
    end
    local functional = self:run_functional_damage(
        resolved.value,
        damage_info_param,
        damage_route
    )
    if not functional.ok then
        state.last_reason = functional.code
        self.logger:result(
            "ERROR",
            "dodge_functional_damage_failed",
            functional,
            { route = damage_route or "UNKNOWN_DAMAGE_ROUTE" }
        )
    end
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
        results[#results + 1] = self:cancel_pending_grenades(
            reason or "dodge_clear"
        )
    end
    self.bullet_class = nil
    self.bullet_creator = nil
    self.observed_defenders = {}
    self.probe_description_emitted = false
    self.probe_rejection_logged = {}
    self.probe_stack = {}
    self.pending_grenade_keys = {}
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
