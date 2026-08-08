local DodgePolicy = require("zsf.combat.dodge_policy")
local Result = require("zsf.result")

local DodgeCounter = {}
DodgeCounter.__index = DodgeCounter

DodgeCounter.STATES = {
    DORMANT = "DORMANT",
    ROLLING = "ROLLING",
}

local HOOK_KEY = "p2_dodge_counter_damage_boundary"
local HOOK_PATH = "/Script/Pal.PalUtility:ProcessDamageAndPlayEffectsByDamageInfo"
local POLL_KEY = "p2_dodge_counter_roll_observer"
local ROLLING_ACTION = 14
local POLL_INTERVAL_MS = 50
local MAX_ROLL_SAMPLES = 60
local GRENADE_ASSET =
    "/Game/Pal/Blueprint/Weapon/Bullet/BP_ThrowObject_FragGrenade_NPC"
local GRENADE_CLASS = GRENADE_ASSET
    .. ".BP_ThrowObject_FragGrenade_NPC_C"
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

function DodgeCounter.new(root, ue, logger, hooks, actions, options)
    local settings = options or {}
    root.dodge_counter = {
        action_id = nil,
        active = false,
        attempts = 0,
        damage_ignored = 0,
        grenade_failures = 0,
        grenades_spawned = 0,
        last_grenade_address = nil,
        last_reason = "NONE",
        last_terminal = "NONE",
        owner = nil,
        owner_count = 0,
        rolls_started = 0,
        state = DodgeCounter.STATES.DORMANT,
    }
    return setmetatable({
        actions = actions,
        bullet_class = nil,
        bullet_creator = nil,
        director = nil,
        hooks = hooks,
        logger = logger,
        preparation = nil,
        random = settings.random or math.random,
        record = nil,
        root = root,
        ue = ue,
        weapon_action = nil,
    }, DodgeCounter)
end

function DodgeCounter:bind_combat_owners(director, weapon_action, preparation)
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
    local registered = self.hooks:register_hook(
        HOOK_KEY,
        HOOK_PATH,
        function(_, attacker, defender, damage_info)
            return self:on_damage(attacker, defender, damage_info)
        end,
        nil
    )
    if not registered.ok then
        return registered
    end
    state.active = true
    self.logger:emit("INFO", "dodge_counter_started", {
        chance = DodgePolicy.CHANCE,
        grenade_class = GRENADE_CLASS,
        rolling_action = ROLLING_ACTION,
    })
    return Result.ok(true, "dodge_counter_started", "dodge_start")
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

function DodgeCounter:zero_damage(damage_info_param, info)
    local mutated = Result.call(
        "dodge_damage_zero",
        function()
            info.NoDamage = true
            info.NativeDamageValue = 0
            info.BasePower = 0
            info.RedirectDamageValue = 0
            return true
        end,
        function(value)
            return value == true, "damage structure mutation failed"
        end
    )
    if not mutated.ok then
        return mutated
    end
    return self.ue:method(damage_info_param, "set", nil, info)
end

function DodgeCounter:load_grenade_class()
    if self.bullet_class ~= nil and self.ue:is_valid(self.bullet_class).ok then
        return Result.ok(self.bullet_class, "cached_grenade_class", "dodge_grenade_class")
    end
    local found = self.ue:static_find(GRENADE_CLASS)
    if not found.ok then
        local loaded = self.ue:load_asset(GRENADE_ASSET)
        if not loaded.ok then
            return loaded
        end
        found = self.ue:static_find(GRENADE_CLASS)
    end
    if found.ok then
        self.bullet_class = found.value
    end
    return found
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

function DodgeCounter:on_damage(attacker_param, defender_param, damage_info_param)
    local state = self.root.dodge_counter
    if state.active ~= true
        or self.root.zoe.deployment_baseline_committed ~= true
        or self.root.zoe.deployment_active ~= true
    then
        return nil
    end
    local attacker = self.ue:unwrap_once(attacker_param)
    local defender = self.ue:unwrap_once(defender_param)
    local damage_info = self.ue:unwrap_once(damage_info_param)
    if not attacker.ok or not defender.ok or not damage_info.ok then
        return nil
    end
    local attacker_address = self:stable_address(attacker.value, "dodge_attacker")
    local defender_address = self:stable_address(defender.value, "dodge_defender")
    if not attacker_address.ok or not defender_address.ok
        or defender_address.value ~= tostring(self.root.zoe.actor_address)
        or attacker_address.value == defender_address.value
    then
        return nil
    end
    state.attempts = state.attempts + 1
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
        local rolling = self.ue:method(
            record.action_component,
            "IsActiveActionType",
            exact_boolean,
            ROLLING_ACTION,
            false
        )
        if not rolling.ok or rolling.value ~= true then
            state.last_reason = "DODGE_ROLL_NOT_ACTIVE"
            return nil
        end
        local zeroed = self:zero_damage(damage_info_param, damage_info.value)
        if not zeroed.ok then
            state.last_reason = zeroed.code
            return nil
        end
        state.damage_ignored = state.damage_ignored + 1
        local grenade = self:spawn_grenade(
            defender.value,
            attacker.value,
            attacker_address.value
        )
        if grenade.ok then
            record.grenade_spawned = true
            state.grenades_spawned = state.grenades_spawned + 1
            state.last_grenade_address = grenade.value.address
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
    local rolled = self:begin_roll(defender.value, attacker.value)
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
        attacker = attacker.value,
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
    local zeroed = self:zero_damage(damage_info_param, damage_info.value)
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
    state.damage_ignored = state.damage_ignored + 1
    local grenade = self:spawn_grenade(
        defender.value,
        attacker.value,
        attacker_address.value
    )
    if grenade.ok then
        record.grenade_spawned = true
        state.grenades_spawned = state.grenades_spawned + 1
        state.last_grenade_address = grenade.value.address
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
    self.root.dodge_counter.active = false
    results[#results + 1] = self.hooks:unregister(
        HOOK_KEY,
        reason or "dodge_clear"
    )
    return Result.combine("dodge_counter_clear", results)
end

DodgeCounter.GRENADE_CLASS = GRENADE_CLASS
DodgeCounter.HOOK_PATH = HOOK_PATH
DodgeCounter.MAX_ROLL_SAMPLES = MAX_ROLL_SAMPLES
DodgeCounter.POLL_KEY = POLL_KEY
DodgeCounter.ROLLING_ACTION = ROLLING_ACTION

return DodgeCounter
