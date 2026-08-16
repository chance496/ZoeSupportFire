local Result = require("zsf.result")
local ShooterStateLease = require("zsf.combat.shooter_state_lease")
local WeaponIdentity = require("zsf.combat.weapon_identity")

local WeaponAction = {}
WeaponAction.__index = WeaponAction

WeaponAction.STATES = {
    DORMANT = "DORMANT",
    WAITING_FOR_AIM = "WAITING_FOR_AIM",
    WAITING_FOR_WEAPON_CHANGE = "WAITING_FOR_WEAPON_CHANGE",
    WAITING_FOR_INITIAL_CAN_SHOOT = "WAITING_FOR_INITIAL_CAN_SHOOT",
    WAITING_FOR_FIRE_ANIMATION = "WAITING_FOR_FIRE_ANIMATION",
    WAITING_FOR_RELOAD_SETTLED = "WAITING_FOR_RELOAD_SETTLED",
    WAITING_FOR_RELEASE = "WAITING_FOR_RELEASE",
    WAITING_FOR_SHOT = "WAITING_FOR_SHOT",
}

local OWNER = "WEAPON_ACTION"
local HOOK_KEY = "p2_weapon_shot_boundary"
local HOOK_PATH = "/Script/Pal.PalShooterComponent:OnShootBullet"
local SHOT_BRIDGE_KEY = "ZoeSupportFireWeaponShotBridgeV1"
local LEGACY_SHOT_OBSERVER_KEY = "legacy"
local RELEASE_KEY = "p2_rocket_trigger_release"
local MAX_AIM_SAMPLES = 3
local MAX_WEAPON_CHANGE_SAMPLES = 30
local MAX_INITIAL_CAN_SHOOT_SAMPLES = 20
local MAX_SHOT_SAMPLES = 20
local MAX_FIRE_ANIMATION_SAMPLES = 30
local MAX_RELOAD_SETTLE_SAMPLES = 60
local RELOAD_FALSE_STABLE_SAMPLES = 2
local RELOAD_START_RETRY_SAMPLE = 3
local MAX_RELOAD_DISPATCH_ATTEMPTS = 2
local AIM_DIRECTION_DOT_MINIMUM = 0.995
local WEAPON_CHANGE_WEIGHT_EPSILON = 0.01
local ID = WeaponIdentity.STATUS

local SUPPORTED = {
    [ID.MISSILE_LAUNCHER] = true,
}

local function exact_boolean(value)
    return type(value) == "boolean", "expected an exact boolean"
end

local function finite_number(value)
    return type(value) == "number"
            and value == value
            and value > -math.huge
            and value < math.huge,
        "expected a finite number"
end

local function valid_bullet_count(value)
    return finite_number(value) and value >= 0 and value % 1 == 0,
        "expected a non-negative bullet count"
end

local function non_nil(value)
    return value ~= nil, "expected a non-nil value"
end

local function vector_components(value)
    return Result.call(
        "weapon_action_vector_components",
        function()
            return value.X, value.Y, value.Z
        end,
        function(x, y, z)
            local x_ok = finite_number(x)
            local y_ok = finite_number(y)
            local z_ok = finite_number(z)
            return x_ok == true and y_ok == true and z_ok == true,
                "vector components are unavailable"
        end
    )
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

function WeaponAction:observe_same_weapon(record, operation)
    local current = self:core_current(record)
    if not current.ok then
        return current
    end
    local weapon = self.ue:method_object(record.shooter, "GetHasWeapon")
    if not weapon.ok then
        return weapon
    end
    local valid = self.ue:is_valid(weapon.value)
    local address = self:stable_address(weapon.value, operation .. "_address")
    local identity = self.identity:observe(weapon.value)
    if not valid.ok or not address.ok or not identity.ok
        or address.value ~= record.current_weapon_address
        or identity.value.status ~= ID.MISSILE_LAUNCHER
    then
        return Result.err(
            "same_rocket_weapon_not_observed",
            "the equipped rocket launcher changed during the burst",
            operation,
            {
                observed_address = address.ok and address.value or "unavailable",
                expected_address = record.current_weapon_address,
            }
        )
    end
    return Result.ok({
        address = address.value,
        identity = identity.value,
        object = weapon.value,
    }, "same_rocket_weapon_observed", operation)
end

function WeaponAction.new(root, ue, logger, hooks, actions, options)
    local settings = options or {}
    root.weapon_action = {
        action_id = nil,
        aim_last_dot = nil,
        aim_ready_count = 0,
        can_shoot_ready_observations = 0,
        can_shoot_wait_samples = 0,
        completed_actions = 0,
        fire_animation_completions = 0,
        last_terminal_action_id = nil,
        last_terminal_shot_observed = false,
        last_terminal_magazine_empty = false,
        last_terminal_shots_observed = 0,
        last_terminal_shots_required = 0,
        last_terminal_target_address = nil,
        last_terminal_target_epoch = nil,
        last_terminal_target_presence_epoch = nil,
        last_terminal = "NONE",
        last_terminal_weapon = nil,
        owner = nil,
        owner_count = 0,
        pulse_requests = 0,
        pull_requests = 0,
        release_completions = 0,
        release_requests = 0,
        same_weapon_reload_completions = 0,
        same_weapon_reload_dispatch_attempts = 0,
        same_weapon_reload_requests = 0,
        same_weapon_reload_retry_requests = 0,
        shot_events = 0,
        shot_hook_entries = 0,
        shot_hot_path_skips = 0,
        shot_observer_count = 0,
        shot_observer_dispatches = 0,
        shot_observer_failures = 0,
        shots_observed = 0,
        shots_required = 0,
        state = WeaponAction.STATES.DORMANT,
        terminal_serial = 0,
        weapon = nil,
        weapon_change_last_elapsed = nil,
        weapon_change_last_interp = nil,
        weapon_change_last_weight = nil,
        weapon_change_ready_count = 0,
    }
    return setmetatable({
        actions = actions,
        bridge_handler = nil,
        bridge_scope = settings.bridge_scope or _G,
        hooks = hooks,
        identity = WeaponIdentity.new(ue),
        logger = logger,
        record = nil,
        root = root,
        shot_observer_order = {},
        shot_observers = {},
        ue = ue,
    }, WeaponAction)
end

function WeaponAction:rebuild_shot_observer_order()
    local keys = {}
    for key in pairs(self.shot_observers) do
        keys[#keys + 1] = key
    end
    table.sort(keys)
    self.shot_observer_order = {}
    for _, key in ipairs(keys) do
        self.shot_observer_order[#self.shot_observer_order + 1] =
            self.shot_observers[key]
    end
    self.root.weapon_action.shot_observer_count = #self.shot_observer_order
end

function WeaponAction:add_shot_observer(
    key,
    observer,
    active_when,
    needs_shooter_address
)
    if type(key) ~= "string" or key == "" then
        return Result.err(
            "invalid_shot_observer_key",
            tostring(key),
            "weapon_action_shot_observer"
        )
    end
    if type(observer) ~= "function" then
        return Result.err(
            "invalid_shot_observer",
            type(observer),
            "weapon_action_shot_observer"
        )
    end
    if active_when ~= nil and type(active_when) ~= "function" then
        return Result.err(
            "invalid_shot_observer_predicate",
            type(active_when),
            "weapon_action_shot_observer"
        )
    end
    local replaced = self.shot_observers[key] ~= nil
    self.shot_observers[key] = {
        active_when = active_when,
        key = key,
        needs_shooter_address = needs_shooter_address == true,
        observer = observer,
    }
    self:rebuild_shot_observer_order()
    local count = self.root.weapon_action.shot_observer_count
    return Result.ok(
        true,
        replaced and "shot_observer_replaced" or "shot_observer_bound",
        "weapon_action_shot_observer",
        { key = key, observer_count = count }
    )
end

function WeaponAction:remove_shot_observer(key)
    if type(key) ~= "string" or key == "" then
        return Result.err(
            "invalid_shot_observer_key",
            tostring(key),
            "weapon_action_shot_observer"
        )
    end
    local removed = self.shot_observers[key] ~= nil
    self.shot_observers[key] = nil
    self:rebuild_shot_observer_order()
    local count = self.root.weapon_action.shot_observer_count
    return Result.ok(
        removed,
        removed and "shot_observer_removed" or "shot_observer_absent",
        "weapon_action_shot_observer",
        { key = key, observer_count = count }
    )
end

-- Keep the old single-observer API for callers outside this repository. It is
-- now just one keyed entry and can coexist with the helicopter observer.
function WeaponAction:set_shot_observer(observer)
    if observer == nil then
        return self:remove_shot_observer(LEGACY_SHOT_OBSERVER_KEY)
    end
    return self:add_shot_observer(
        LEGACY_SHOT_OBSERVER_KEY,
        observer,
        nil,
        true
    )
end

function WeaponAction:shot_observer_active(entry)
    if type(entry) ~= "table" or type(entry.observer) ~= "function" then
        return false
    end
    if type(entry.active_when) ~= "function" then
        return true
    end
    local ok, active = pcall(entry.active_when)
    if not ok then
        self.root.weapon_action.shot_observer_failures =
            self.root.weapon_action.shot_observer_failures + 1
        self.logger:emit("WARN", "weapon_action_shot_predicate_failed", {
            error = tostring(active),
            key = entry.key,
        })
        return false
    end
    return active == true
end

function WeaponAction:has_active_shot_route()
    if self.record ~= nil then
        return true
    end
    for _, entry in ipairs(self.shot_observer_order) do
        if self:shot_observer_active(entry) then
            return true
        end
    end
    return false
end

function WeaponAction:notify_shot_observers(shooter)
    local shooter_address = nil
    local shooter_address_resolved = false
    for _, entry in ipairs(self.shot_observer_order) do
        if self:shot_observer_active(entry) then
            if entry.needs_shooter_address and not shooter_address_resolved then
                local address = self.ue:address(shooter)
                shooter_address = address.ok and tostring(address.value) or nil
                shooter_address_resolved = true
            end
            local dispatched, observed = pcall(
                entry.observer,
                shooter,
                shooter_address
            )
            if self.root.performance_metrics_enabled == true then
                self.root.weapon_action.shot_observer_dispatches =
                    self.root.weapon_action.shot_observer_dispatches + 1
            end
            if not dispatched
                or (type(observed) == "table" and observed.ok == false)
            then
                self.root.weapon_action.shot_observer_failures =
                    self.root.weapon_action.shot_observer_failures + 1
                local failure = dispatched and observed or Result.err(
                    "shot_observer_dispatch_failed",
                    tostring(observed),
                    "weapon_action_shot_observer"
                )
                self.logger:result(
                    "WARN",
                    "weapon_action_shot_observer_failed",
                    failure,
                    { key = entry.key }
                )
            end
        end
    end
end

function WeaponAction:install_shot_boundary()
    local scope = self.bridge_scope
    local bridge = rawget(scope, SHOT_BRIDGE_KEY)
    if type(bridge) ~= "table" or bridge.path ~= HOOK_PATH then
        bridge = {
            callback_failures = 0,
            installed = false,
            path = HOOK_PATH,
        }
        rawset(scope, SHOT_BRIDGE_KEY, bridge)
    end

    local handler = function(shooter)
        return self:on_shot(shooter)
    end
    self.bridge_handler = handler
    bridge.handler = handler

    local registered = self.hooks:register_resource(
        HOOK_KEY,
        "hook",
        function()
            if bridge.installed ~= true then
                local before_id, after_id = self.ue.api.RegisterHook(
                    HOOK_PATH,
                    function()
                        return nil
                    end,
                    function(shooter)
                        local current = rawget(scope, SHOT_BRIDGE_KEY)
                        local current_handler = type(current) == "table"
                            and current.handler or nil
                        if type(current_handler) ~= "function" then
                            return nil
                        end
                        local returned = table.pack(
                            pcall(current_handler, shooter)
                        )
                        if returned[1] ~= true then
                            current.callback_failures =
                                (current.callback_failures or 0) + 1
                            return nil
                        end
                        return table.unpack(returned, 2, returned.n)
                    end
                )
                bridge.before_id = before_id
                bridge.after_id = after_id
                bridge.installed = true
            end
            return {
                before_id = bridge.before_id,
                after_id = bridge.after_id,
            }
        end,
        function()
            -- Native UFunction hook removal is deferred until the next call.
            -- Leave this one inert process-lifetime bridge installed and only
            -- release the current runtime handler.
            if bridge.handler == handler then
                bridge.handler = nil
            end
            self.bridge_handler = nil
            return true
        end,
        function(value)
            return type(value) == "table"
                    and (value.before_id ~= nil or value.after_id ~= nil),
                "shot bridge returned no handles"
        end,
        function(value)
            return value ~= false, "shot bridge release was rejected"
        end
    )
    if not registered.ok and bridge.handler == handler then
        bridge.handler = nil
        self.bridge_handler = nil
    end
    return registered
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
    local registered = self:install_shot_boundary()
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

-- UE4SS defers native UFunction hook removal until that UFunction executes
-- again.  Unregistering OnShootBullet at LoadMap-pre and installing a new hook
-- at LoadMap-post therefore leaves two post callbacks alive until the first
-- shot in the new world.  Keep the one process-lifetime boundary installed and
-- suspend only its world-scoped consumers while travel is in progress.
function WeaponAction:suspend(reason)
    local finished = self:cancel(reason or "weapon_action_suspend")
    return Result.ok(
        finished.ok == true,
        "weapon_action_suspended",
        "weapon_action_suspend",
        { cancel = finished }
    )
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

function WeaponAction:request_release(record, reason)
    if record == nil or record.released == true then
        return Result.ok(false, "weapon_action_already_released",
            "weapon_action_release_request")
    end
    if record.release_requested == true then
        return Result.ok(false, "weapon_action_release_already_requested",
            "weapon_action_release_request")
    end
    if record.runtime_generation ~= self.root.runtime_generation
        or record.actor_generation ~= self.root.actor_generation
    then
        record.released = true
        return Result.ok(
            false,
            "stale_weapon_release_skipped",
            "weapon_action_release_request"
        )
    end
    local valid = self.ue:is_valid(record.shooter)
    if not valid.ok then
        record.released = true
        return Result.ok(
            false,
            "invalid_weapon_release_skipped",
            "weapon_action_release_request"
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
        record.release_requested = true
        self.root.weapon_action.release_requests =
            self.root.weapon_action.release_requests + 1
    end
    self.logger:result(
        released.ok and "INFO" or "ERROR",
        "weapon_action_release_requested",
        released,
        {
            action_id = record.action_id,
            reason = reason or "unspecified",
            shot_number = record.shots_observed,
            weapon_address = record.current_weapon_address,
        }
    )
    return released
end

function WeaponAction:remaining_bullets(record, operation)
    local weapon = self:observe_same_weapon(record, operation .. "_weapon")
    if not weapon.ok then
        return weapon
    end
    local salvo = self.ue:member(
        weapon.value.object,
        "SalvoRemaining_Zoe",
        valid_bullet_count
    )
    if salvo.ok then
        return salvo
    end
    salvo = self.ue:member(
        weapon.value.object,
        "SalvoRemaining",
        valid_bullet_count
    )
    if salvo.ok and salvo.value > 0 then
        return salvo
    end
    return self.ue:method(
        weapon.value.object,
        "GetRemainBulletCount",
        valid_bullet_count
    )
end

function WeaponAction:observe_release(record)
    local request_pull = self.ue:member(
        record.shooter,
        "bIsRequestPullTrigger",
        exact_boolean
    )
    local hold_trigger = self.ue:member(
        record.shooter,
        "bIsHoldTrigger",
        exact_boolean
    )
    local shooting_hold = self.ue:member(
        record.shooter,
        "bIsShootingHold",
        exact_boolean
    )
    local shooting = self.ue:method(
        record.shooter,
        "IsShooting",
        exact_boolean
    )
    if not request_pull.ok or not hold_trigger.ok
        or not shooting_hold.ok or not shooting.ok
    then
        return Result.err(
            "rocket_release_evidence_unavailable",
            "trigger and shooting release state is not observable",
            "weapon_action_release_observe",
            {
                hold_trigger = hold_trigger,
                request_pull = request_pull,
                shooting = shooting,
                shooting_hold = shooting_hold,
            }
        )
    end
    if request_pull.value == false
        and hold_trigger.value == false
        and shooting_hold.value == false
        and shooting.value == false
    then
        record.released = true
        record.release_requested = false
        record.awaiting_shot = false
        self.root.weapon_action.release_completions =
            self.root.weapon_action.release_completions + 1
        self.logger:emit("INFO", "weapon_action_release_completed", {
            action_id = record.action_id,
            shot_number = record.shots_observed,
            shooting = false,
            weapon_address = record.current_weapon_address,
        })
        return Result.ok(true, "rocket_release_observed",
            "weapon_action_release_observe")
    end
    return Result.ok(false, "rocket_release_pending",
        "weapon_action_release_observe")
end

function WeaponAction:aim_at_target(record)
    local current = self:target_current(record)
    if not current.ok then
        return current
    end
    local target_valid = self.ue:is_valid(record.target)
    local target_address = self:stable_address(
        record.target,
        "weapon_action_target_address"
    )
    if not target_valid.ok or not target_address.ok
        or target_address.value ~= record.target_address
    then
        return Result.err(
            "weapon_action_target_invalid",
            "target evidence failed immediately before aim",
            "weapon_action_aim"
        )
    end
    local actor_location = self.ue:method(
        record.attacker,
        "K2_GetActorLocation",
        non_nil
    )
    local target_location = self.ue:method(
        record.target,
        "K2_GetActorLocation",
        non_nil
    )
    if not actor_location.ok or not target_location.ok then
        return Result.err(
            "weapon_action_aim_location_unavailable",
            "actor or target location is unavailable",
            "weapon_action_aim"
        )
    end
    local origin = vector_components(actor_location.value)
    local target = vector_components(target_location.value)
    if not origin.ok or not target.ok then
        return not origin.ok and origin or target
    end
    local dx = target.values[1] - origin.values[1]
    local dy = target.values[2] - origin.values[2]
    local dz = target.values[3] + 90.0 - origin.values[3]
    local length = math.sqrt(dx * dx + dy * dy + dz * dz)
    if length <= 0.001 then
        return Result.err(
            "weapon_action_target_overlap",
            "target overlaps firing actor",
            "weapon_action_aim"
        )
    end
    local direction = { X = dx / length, Y = dy / length, Z = dz / length }
    local horizontal = math.sqrt(direction.X * direction.X
        + direction.Y * direction.Y)
    local yaw = math.deg(math.atan(direction.Y, direction.X))
    local pitch = math.deg(math.atan(direction.Z, horizontal))
    local results = {}
    local lease = record.shooter_state_lease
    if type(lease) ~= "table" then
        return Result.err(
            "shooter_state_lease_missing",
            "missile aiming requires an owned shooter-state lease",
            "weapon_action_aim"
        )
    end
    -- The shooter owns aim direction. Actor and controller rotations remain
    -- entirely native so a missile action cannot leak body/camera heading into
    -- later combat or overwrite a concurrent game-system rotation.
    results[#results + 1] = lease:set_target_direction(direction)
    results[#results + 1] = lease:set_request_aiming(0, true)
    results[#results + 1] = lease:set_aiming(0, true)
    results[#results + 1] = lease:set_override_rotation_flags(true, false)
    local aim_started = lease:start_aim()
    results[#results + 1] = aim_started
    local aimed = Result.combine("weapon_action_aim", results)
    if aimed.ok then
        record.aim_direction = direction
    end
    self.logger:result(aimed.ok and "INFO" or "ERROR", "weapon_action_aim", aimed, {
        action_id = record.action_id,
        pitch = pitch,
        target_address = record.target_address,
        yaw = yaw,
    })
    return aimed
end

function WeaponAction:pull(record, reason, observed_readiness)
    local current = self:core_current(record)
    if not current.ok then
        return current
    end
    local weapon = self:observe_same_weapon(record, "weapon_action_pull_weapon")
    if not weapon.ok then
        return weapon
    end
    if record.aim_applied ~= true or record.aim_verified ~= true then
        return Result.err(
            "rocket_aim_not_verified",
            "the rocket launcher cannot fire before the short aim is observed",
            "weapon_action_pull"
        )
    end
    local readiness_source = "INITIAL"
    local readiness_sample = record.initial_can_shoot_samples
    local can_shoot = nil
    if type(observed_readiness) == "table"
        and observed_readiness.can_shoot == true
    then
        can_shoot = Result.ok(
            true,
            "preobserved_native_can_shoot",
            "weapon_action_pull"
        )
        readiness_source = observed_readiness.source
            or "PREOBSERVED"
        readiness_sample = observed_readiness.sample
            or readiness_sample
    else
        can_shoot = self.ue:method(
            record.shooter,
            "CanShoot",
            exact_boolean
        )
    end
    if not can_shoot.ok then
        return can_shoot
    end
    if can_shoot.value ~= true then
        self.root.weapon_action.can_shoot_wait_samples =
            self.root.weapon_action.can_shoot_wait_samples + 1
        return Result.ok(
            false,
            "weapon_action_waiting_for_can_shoot",
            "weapon_action_pull"
        )
    end
    local requested_shot_number = record.shots_observed + 1
    self.root.weapon_action.can_shoot_ready_observations =
        self.root.weapon_action.can_shoot_ready_observations + 1
    self.logger:emit("INFO", "same_weapon_can_shoot_observed", {
        action_id = record.action_id,
        can_shoot = true,
        readiness_source = readiness_source,
        sample = readiness_sample,
        shot_number = requested_shot_number,
        weapon_address = record.current_weapon_address,
    })
    record.awaiting_shot = true
    record.full_trigger_active = true
    record.shot_confirmed_for_pull = false
    record.released = false
    record.release_requested = false
    record.release_samples = 0
    self.root.weapon_action.state = WeaponAction.STATES.WAITING_FOR_SHOT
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
            same_weapon_address = record.current_weapon_address,
            reason = reason or "unspecified",
            shot_number = requested_shot_number,
            initial_bullets = record.initial_bullets,
            trigger_mode = "FULL_TRIGGER_UNTIL_EMPTY",
            weapon = record.weapon,
        }
    )
    if pulled.ok then
        self.logger:emit("INFO", "same_weapon_rocket_trigger_dispatched", {
            action_id = record.action_id,
            shot_number = requested_shot_number,
            trigger_mode = "FULL_TRIGGER_UNTIL_EMPTY",
            weapon_address = record.current_weapon_address,
        })
    end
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

function WeaponAction:finish(terminal, reason)
    local state = self.root.weapon_action
    local record = self.record
    if record == nil then
        return Result.ok(false, "weapon_action_not_active", "weapon_action_finish")
    end
    if terminal == "COMPLETED"
        and (record.aim_verified ~= true
            or record.released ~= true
            or record.magazine_empty_observed ~= true
            or record.shots_observed < 1
            or record.fire_animation_completions < 1)
    then
        terminal = "FAILED"
        reason = "ROCKET_COMPLETION_EVIDENCE_INCOMPLETE"
    end
    self.actions:cancel(RELEASE_KEY, reason or terminal)
    local reload_stopped = Result.ok(
        false,
        "same_weapon_reload_not_active",
        "weapon_action_finish"
    )
    if record.reload_requested == true then
        reload_stopped = self.ue:method(record.shooter, "StopReload", nil)
        self.logger:result(
            reload_stopped.ok and "INFO" or "ERROR",
            "same_weapon_reload_stopped_on_finish",
            reload_stopped,
            {
                action_id = record.action_id,
                reason = reason or terminal,
                weapon_address = record.current_weapon_address,
            }
        )
        record.reload_requested = false
    end
    local released = Result.ok(
        false,
        record.released == true and "rocket_release_already_observed"
            or "rocket_release_already_requested",
        "weapon_action_finish"
    )
    if record.released ~= true and record.release_requested ~= true then
        released = self:request_release(record, reason)
    end
    local shooter_state_restored = Result.ok(
        false,
        "shooter_state_lease_absent",
        "weapon_action_finish"
    )
    if type(record.shooter_state_lease) == "table" then
        shooter_state_restored = record.shooter_state_lease:restore(
            reason or terminal
        )
        self.logger:result(
            shooter_state_restored.ok and "INFO" or "ERROR",
            "weapon_action_shooter_state_restored",
            shooter_state_restored,
            { action_id = record.action_id, terminal = terminal }
        )
    end
    if terminal == "COMPLETED" then
        state.completed_actions = state.completed_actions + 1
    end
    state.terminal_serial = state.terminal_serial + 1
    state.last_terminal = terminal
    state.last_terminal_action_id = record.action_id
    state.last_terminal_shot_observed = record.shots_observed > 0
    state.last_terminal_magazine_empty =
        record.magazine_empty_observed == true
    state.last_terminal_shots_observed = record.shots_observed
    state.last_terminal_shots_required = record.shots_required
    state.last_terminal_target_address = record.target_address
    state.last_terminal_target_epoch = record.target_epoch
    state.last_terminal_target_presence_epoch =
        record.target_presence_epoch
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
    return Result.combine(
        "weapon_action_finish",
        { released, reload_stopped, shooter_state_restored }
    )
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
        or context.target == nil
        or type(context.target_address) ~= "string"
        or type(context.target_epoch) ~= "number"
        or type(context.target_presence_epoch) ~= "number"
    then
        return Result.err("weapon_action_context_invalid", "context is incomplete", "weapon_action_begin")
    end
    local actor_valid = self.ue:is_valid(context.actor)
    local shooter_valid = self.ue:is_valid(context.shooter)
    local target_valid = self.ue:is_valid(context.target)
    local actor_address = self:stable_address(
        context.actor,
        "weapon_action_actor_address"
    )
    local shooter_address = self:stable_address(
        context.shooter,
        "weapon_action_shooter_address"
    )
    local target_address = self:stable_address(
        context.target,
        "weapon_action_target_address"
    )
    local current_weapon = self.ue:method_object(
        context.shooter,
        "GetHasWeapon"
    )
    local current_identity = current_weapon.ok
        and self.identity:observe(current_weapon.value)
        or current_weapon
    local initial_bullets = current_weapon.ok
        and self.ue:method(
            current_weapon.value,
            "GetRemainBulletCount",
            valid_bullet_count
        )
        or current_weapon
    if not actor_valid.ok or not shooter_valid.ok
        or not target_valid.ok
        or not actor_address.ok or not shooter_address.ok
        or not target_address.ok or not current_identity.ok
        or not initial_bullets.ok or initial_bullets.value < 1
        or current_identity.value.status ~= ID.MISSILE_LAUNCHER
        or actor_address.value ~= tostring(context.actor_address)
        or shooter_address.value ~= context.shooter_address
        or target_address.value ~= context.target_address
    then
        return Result.err(
            "weapon_action_capability_blocked",
            "actor or shooter evidence failed",
            "weapon_action_begin"
        )
    end
    local shooter_state_lease = ShooterStateLease.capture(
        self.ue,
        context.actor,
        context.shooter
    )
    if not shooter_state_lease.ok then
        return shooter_state_lease
    end
    local action_id = self.root:next_action_id()
    local record = {
        action_id = action_id,
        actor_generation = self.root.actor_generation,
        attacker = context.actor,
        attacker_address = actor_address.value,
        aim_applied = false,
        aim_direction = nil,
        aim_samples = 0,
        aim_verified = false,
        awaiting_fire_animation = false,
        awaiting_shot = false,
        initial_can_shoot_samples = 0,
        current_weapon_address = current_identity.value.address,
        fire_animation_completions = 0,
        fire_animation_complete = false,
        fire_animation_samples = 0,
        full_trigger_active = false,
        initial_bullets = initial_bullets.value,
        magazine_empty_observed = false,
        reload_active_observed = false,
        reload_active_samples = 0,
        reload_can_shoot_samples = 0,
        reload_cycle = 0,
        reload_dispatch_attempts = 0,
        reload_false_edges = 0,
        reload_false_streak = 0,
        reload_last_can_shoot = nil,
        reload_last_is_reloading = nil,
        reload_rebounds = 0,
        reload_requested = false,
        reload_settle_samples = 0,
        released = true,
        release_requested = false,
        release_samples = 0,
        runtime_generation = self.root.runtime_generation,
        saw_fire_animation = false,
        shooter = context.shooter,
        shooter_address = shooter_address.value,
        shooter_state_lease = shooter_state_lease.value,
        shot_samples = 0,
        shot_confirmed_for_pull = false,
        shots_observed = 0,
        shots_required = initial_bullets.value,
        target_address = context.target_address,
        target = context.target,
        target_epoch = context.target_epoch,
        target_presence_epoch = context.target_presence_epoch,
        token = self.root:make_token(action_id),
        weapon = context.weapon,
        weapon_identity = current_identity.value.identity,
        weapon_change_logged = false,
        weapon_change_samples = 0,
    }
    record.token.target_epoch = nil
    record.token.target_address = nil
    self.record = record
    state.action_id = action_id
    state.owner = OWNER
    state.owner_count = 1
    state.state = WeaponAction.STATES.WAITING_FOR_WEAPON_CHANGE
    state.weapon = context.weapon
    state.shots_observed = 0
    state.shots_required = initial_bullets.value
    self.logger:emit("INFO", "weapon_action_direct_fire_started", {
        action_id = action_id,
        fire_owner = OWNER,
        same_weapon_address = record.current_weapon_address,
        initial_bullets = record.initial_bullets,
        completion_rule = "REMAINING_BULLETS_ZERO",
        weapon = record.weapon_identity,
    })
    return Result.ok(
        action_id,
        "weapon_action_direct_fire_started",
        "weapon_action_begin"
    )
end

function WeaponAction:observe_weapon_change(record)
    record.weapon_change_samples = record.weapon_change_samples + 1
    local same_weapon = self:observe_same_weapon(
        record,
        "rocket_weapon_change_weapon"
    )
    if not same_weapon.ok then
        return self:finish("FAILED", same_weapon.code)
    end
    local elapsed = self.ue:member(
        record.shooter,
        "ElapsedTimeSinceWeaponChange",
        finite_number
    )
    local interp = self.ue:member(
        record.shooter,
        "ChangeWeaponInterpTime",
        finite_number
    )
    local weight = self.ue:method(
        record.shooter,
        "GetChangeWeaponAnimationWeight",
        finite_number
    )
    if not elapsed.ok or not interp.ok or not weight.ok then
        return self:finish("FAILED", "WEAPON_CHANGE_EVIDENCE_UNAVAILABLE")
    end
    local state = self.root.weapon_action
    state.weapon_change_last_elapsed = elapsed.value
    state.weapon_change_last_interp = interp.value
    state.weapon_change_last_weight = weight.value
    if record.weapon_change_logged ~= true then
        record.weapon_change_logged = true
        self.logger:emit("INFO", "rocket_weapon_change_observed", {
            action_id = record.action_id,
            elapsed = elapsed.value,
            interp = interp.value,
            weight = weight.value,
            weapon_address = record.current_weapon_address,
        })
    end
    local endpoint = weight.value <= WEAPON_CHANGE_WEIGHT_EPSILON
        or weight.value >= 1.0 - WEAPON_CHANGE_WEIGHT_EPSILON
    local animation_complete = elapsed.value >= math.max(0.0, interp.value)
        and endpoint
    if not animation_complete then
        if record.weapon_change_samples >= MAX_WEAPON_CHANGE_SAMPLES then
            return self:finish("TIMED_OUT", "WEAPON_CHANGE_ANIMATION_NOT_COMPLETED")
        end
        return Result.ok(
            false,
            "rocket_weapon_change_animation_pending",
            "rocket_weapon_change_observe"
        )
    end
    local aimed = self:aim_at_target(record)
    if not aimed.ok then
        return self:finish("FAILED", aimed.code)
    end
    record.aim_applied = true
    record.aim_samples = 0
    state.state = WeaponAction.STATES.WAITING_FOR_AIM
    state.weapon_change_ready_count = state.weapon_change_ready_count + 1
    self.logger:emit("INFO", "rocket_weapon_change_animation_completed", {
        action_id = record.action_id,
        aim_applied = true,
        elapsed = elapsed.value,
        interp = interp.value,
        weight = weight.value,
        weapon_address = record.current_weapon_address,
    })
    return Result.ok(
        false,
        "rocket_aim_observation_pending",
        "rocket_weapon_change_observe"
    )
end

function WeaponAction:observe_aim(record)
    record.aim_samples = record.aim_samples + 1
    local same_weapon = self:observe_same_weapon(record, "rocket_aim_weapon")
    if not same_weapon.ok then
        return self:finish("FAILED", same_weapon.code)
    end
    local aiming = self.ue:method(record.shooter, "IsAiming", exact_boolean)
    local observed_direction = self.ue:method(
        record.shooter,
        "GetTargetDirection",
        non_nil
    )
    if not aiming.ok or not observed_direction.ok then
        return self:finish("FAILED", "ROCKET_AIM_EVIDENCE_UNAVAILABLE")
    end
    local observed = vector_components(observed_direction.value)
    local expected = vector_components(record.aim_direction)
    if not observed.ok or not expected.ok then
        return self:finish("FAILED", "ROCKET_AIM_DIRECTION_UNAVAILABLE")
    end
    local raw_dot = observed.values[1] * expected.values[1]
        + observed.values[2] * expected.values[2]
        + observed.values[3] * expected.values[3]
    local observed_length = math.sqrt(
        observed.values[1] * observed.values[1]
            + observed.values[2] * observed.values[2]
            + observed.values[3] * observed.values[3]
    )
    local expected_length = math.sqrt(
        expected.values[1] * expected.values[1]
            + expected.values[2] * expected.values[2]
            + expected.values[3] * expected.values[3]
    )
    if observed_length <= 0.001 or expected_length <= 0.001 then
        return self:finish("FAILED", "ROCKET_AIM_DIRECTION_ZERO")
    end
    local dot = raw_dot / (observed_length * expected_length)
    self.root.weapon_action.aim_last_dot = dot
    if aiming.value == true and dot >= AIM_DIRECTION_DOT_MINIMUM then
        record.aim_verified = true
        record.initial_can_shoot_samples = 0
        self.root.weapon_action.aim_ready_count =
            self.root.weapon_action.aim_ready_count + 1
        self.root.weapon_action.state =
            WeaponAction.STATES.WAITING_FOR_INITIAL_CAN_SHOOT
        self.logger:emit("INFO", "rocket_aim_completed", {
            action_id = record.action_id,
            aim_samples = record.aim_samples,
            direction_dot = dot,
            weapon_address = record.current_weapon_address,
        })
        return self:dispatch_initial_same_weapon(record)
    end
    if record.aim_samples >= MAX_AIM_SAMPLES then
        return self:finish("TIMED_OUT", "ROCKET_AIM_NOT_COMPLETED_QUICKLY")
    end
    return Result.ok(false, "rocket_aim_pending", "rocket_aim_observe")
end

function WeaponAction:dispatch_initial_same_weapon(record)
    local current = self:core_current(record)
    if not current.ok then
        return current
    end
    record.initial_can_shoot_samples =
        record.initial_can_shoot_samples + 1
    local pulled = self:pull(record, "initial_same_weapon_rocket")
    if not pulled.ok then
        return self:finish("FAILED", pulled.code)
    end
    if self.record ~= record then
        return pulled
    end
    if pulled.value ~= true then
        self.root.weapon_action.state =
            WeaponAction.STATES.WAITING_FOR_INITIAL_CAN_SHOOT
        if record.initial_can_shoot_samples
            >= MAX_INITIAL_CAN_SHOOT_SAMPLES
        then
            return self:finish("TIMED_OUT", "INITIAL_ROCKET_CANNOT_SHOOT")
        end
        return pulled
    end
    return pulled
end

function WeaponAction:start_same_weapon_reload(record)
    local current = self:core_current(record)
    if not current.ok then
        return current
    end
    local same_weapon = self:observe_same_weapon(
        record,
        "same_weapon_reload_start"
    )
    if not same_weapon.ok then
        return self:finish("FAILED", same_weapon.code)
    end
    local can_reload = self.ue:method(
        record.shooter,
        "CanReload",
        exact_boolean
    )
    if not can_reload.ok then
        return self:finish("FAILED", "SAME_WEAPON_RELOAD_EVIDENCE_UNAVAILABLE")
    end
    if can_reload.value ~= true then
        return self:finish("FAILED", "SAME_WEAPON_ROCKET_CANNOT_RELOAD")
    end

    record.reload_cycle = record.reload_cycle + 1
    record.reload_active_observed = false
    record.reload_active_samples = 0
    record.reload_can_shoot_samples = 0
    record.reload_dispatch_attempts = 1
    record.reload_false_edges = 0
    record.reload_false_streak = 0
    record.reload_last_can_shoot = nil
    record.reload_last_is_reloading = nil
    record.reload_rebounds = 0
    record.reload_requested = true
    record.reload_settle_samples = 0
    self.root.weapon_action.state =
        WeaponAction.STATES.WAITING_FOR_RELOAD_SETTLED
    local requested = self.ue:method(record.shooter, "ReloadWeapon", nil)
    if not requested.ok then
        record.reload_requested = false
        return self:finish("FAILED", requested.code)
    end
    self.root.weapon_action.same_weapon_reload_requests =
        self.root.weapon_action.same_weapon_reload_requests + 1
    self.root.weapon_action.same_weapon_reload_dispatch_attempts =
        self.root.weapon_action.same_weapon_reload_dispatch_attempts + 1

    local reloading = self.ue:method(
        record.shooter,
        "IsReloading",
        exact_boolean
    )
    if not reloading.ok then
        return self:finish("FAILED", "SAME_WEAPON_RELOAD_EVIDENCE_UNAVAILABLE")
    end
    if reloading.value == true then
        record.reload_active_observed = true
        record.reload_active_samples = 1
    end
    record.reload_last_is_reloading = reloading.value
    self.logger:emit("INFO", "same_weapon_reload_requested", {
        action_id = record.action_id,
        dispatch_attempt = record.reload_dispatch_attempts,
        next_shot = record.shots_observed + 1,
        reload_active = reloading.value,
        reload_cycle = record.reload_cycle,
        weapon_address = record.current_weapon_address,
    })
    return Result.ok(
        false,
        "same_weapon_reload_observation_pending",
        "same_weapon_reload_start"
    )
end

function WeaponAction:observe_same_weapon_reload_settled(record)
    local current = self:core_current(record)
    if not current.ok then
        return current
    end
    local same_weapon = self:observe_same_weapon(
        record,
        "same_weapon_reload_settle"
    )
    if not same_weapon.ok then
        return self:finish("FAILED", same_weapon.code)
    end
    if record.reload_requested ~= true then
        return self:finish("FAILED", "SAME_WEAPON_RELOAD_NOT_REQUESTED")
    end

    record.reload_settle_samples = record.reload_settle_samples + 1
    local reloading = self.ue:method(
        record.shooter,
        "IsReloading",
        exact_boolean
    )
    if not reloading.ok then
        return self:finish("FAILED", "SAME_WEAPON_RELOAD_EVIDENCE_UNAVAILABLE")
    end
    record.reload_last_is_reloading = reloading.value
    if reloading.value == true then
        record.reload_active_samples = record.reload_active_samples + 1
        record.reload_active_observed = true
        if record.reload_false_streak > 0 then
            record.reload_rebounds = record.reload_rebounds + 1
            self.logger:emit("INFO", "same_weapon_reload_rebounded", {
                action_id = record.action_id,
                false_streak = record.reload_false_streak,
                reload_cycle = record.reload_cycle,
                sample = record.reload_settle_samples,
                weapon_address = record.current_weapon_address,
            })
        end
        record.reload_false_streak = 0
    elseif record.reload_active_observed == true then
        record.reload_false_streak = record.reload_false_streak + 1
        if record.reload_false_streak == 1 then
            record.reload_false_edges = record.reload_false_edges + 1
            self.logger:emit("INFO", "same_weapon_reload_false_edge", {
                action_id = record.action_id,
                reload_cycle = record.reload_cycle,
                sample = record.reload_settle_samples,
                weapon_address = record.current_weapon_address,
            })
        end
    end

    if record.reload_active_observed ~= true
        and record.reload_settle_samples >= RELOAD_START_RETRY_SAMPLE
        and record.reload_dispatch_attempts < MAX_RELOAD_DISPATCH_ATTEMPTS
    then
        local can_reload = self.ue:method(
            record.shooter,
            "CanReload",
            exact_boolean
        )
        if not can_reload.ok then
            return self:finish(
                "FAILED",
                "SAME_WEAPON_RELOAD_RETRY_EVIDENCE_UNAVAILABLE"
            )
        end
        if can_reload.value == true then
            local retried = self.ue:method(
                record.shooter,
                "ReloadWeapon",
                nil
            )
            if not retried.ok then
                return self:finish("FAILED", retried.code)
            end
            record.reload_dispatch_attempts =
                record.reload_dispatch_attempts + 1
            self.root.weapon_action.same_weapon_reload_dispatch_attempts =
                self.root.weapon_action.same_weapon_reload_dispatch_attempts + 1
            self.root.weapon_action.same_weapon_reload_retry_requests =
                self.root.weapon_action.same_weapon_reload_retry_requests + 1
            local retry_reloading = self.ue:method(
                record.shooter,
                "IsReloading",
                exact_boolean
            )
            if not retry_reloading.ok then
                return self:finish(
                    "FAILED",
                    "SAME_WEAPON_RELOAD_RETRY_EVIDENCE_UNAVAILABLE"
                )
            end
            reloading = retry_reloading
            record.reload_last_is_reloading = reloading.value
            if reloading.value == true then
                record.reload_active_observed = true
                record.reload_active_samples =
                    record.reload_active_samples + 1
                record.reload_false_streak = 0
            end
            self.logger:emit("INFO", "same_weapon_reload_retry_requested", {
                action_id = record.action_id,
                can_reload = true,
                dispatch_attempt = record.reload_dispatch_attempts,
                next_shot = record.shots_observed + 1,
                reload_active = reloading.value,
                reload_cycle = record.reload_cycle,
                sample = record.reload_settle_samples,
                weapon_address = record.current_weapon_address,
            })
        end
    end

    if record.reload_active_observed == true
        and reloading.value == false
        and record.reload_false_streak >= RELOAD_FALSE_STABLE_SAMPLES
    then
        record.reload_can_shoot_samples =
            record.reload_can_shoot_samples + 1
        local can_shoot = self.ue:method(
            record.shooter,
            "CanShoot",
            exact_boolean
        )
        if not can_shoot.ok then
            return self:finish(
                "FAILED",
                "SAME_WEAPON_RELOAD_SETTLE_EVIDENCE_UNAVAILABLE"
            )
        end
        record.reload_last_can_shoot = can_shoot.value
        if can_shoot.value ~= true then
            self.root.weapon_action.can_shoot_wait_samples =
                self.root.weapon_action.can_shoot_wait_samples + 1
        else
            record.reload_requested = false
            self.root.weapon_action.same_weapon_reload_completions =
                self.root.weapon_action.same_weapon_reload_completions + 1
            self.logger:emit("INFO", "same_weapon_reload_completed", {
                action_id = record.action_id,
                can_shoot = true,
                combined_state = "STABLE_FALSE_AND_CAN_SHOOT",
                next_shot = record.shots_observed + 1,
                reload_active_observed = true,
                reload_active_samples = record.reload_active_samples,
                reload_cycle = record.reload_cycle,
                reload_rebounds = record.reload_rebounds,
                reload_samples = record.reload_settle_samples,
                stable_false_samples = record.reload_false_streak,
                weapon_address = record.current_weapon_address,
            })
            local pulled = self:pull(
                record,
                "same_weapon_reload_settled",
                {
                    can_shoot = true,
                    sample = record.reload_settle_samples,
                    source = "RELOAD_STABLE_FALSE",
                }
            )
            if not pulled.ok then
                return self:finish("FAILED", pulled.code)
            end
            if self.record == record and pulled.value ~= true then
                return self:finish(
                    "FAILED",
                    "RELOAD_SETTLED_PULL_NOT_DISPATCHED"
                )
            end
            return pulled
        end
    end

    if record.reload_settle_samples >= MAX_RELOAD_SETTLE_SAMPLES then
        local reason = "SAME_WEAPON_RELOAD_SETTLED_BUT_NOT_SHOOTABLE"
        if record.reload_active_observed ~= true then
            reason = "SAME_WEAPON_RELOAD_NOT_OBSERVED"
        elseif reloading.value == true then
            reason = "SAME_WEAPON_RELOAD_STUCK_ACTIVE"
        elseif record.reload_false_streak < RELOAD_FALSE_STABLE_SAMPLES then
            reason = "SAME_WEAPON_RELOAD_NOT_STABLY_SETTLED"
        end
        self.logger:emit("WARN", "same_weapon_reload_settle_timeout", {
            action_id = record.action_id,
            can_shoot = record.reload_last_can_shoot,
            false_streak = record.reload_false_streak,
            is_reloading = reloading.value,
            reason = reason,
            reload_cycle = record.reload_cycle,
            reload_rebounds = record.reload_rebounds,
            samples = record.reload_settle_samples,
            weapon_address = record.current_weapon_address,
        })
        return self:finish("TIMED_OUT", reason)
    end

    if reloading.value == true then
        return Result.ok(
            false,
            "same_weapon_reload_active",
            "same_weapon_reload_settle"
        )
    end
    if record.reload_active_observed ~= true then
        return Result.ok(
            false,
            "same_weapon_reload_not_started",
            "same_weapon_reload_settle"
        )
    end
    return Result.ok(
        false,
        "same_weapon_reload_settle_pending",
        "same_weapon_reload_settle"
    )
end

function WeaponAction:observe_fire_animation(record)
    record.fire_animation_samples = record.fire_animation_samples + 1
    local playing = self.ue:method(
        record.shooter,
        "IsPlayShootingAnimation",
        exact_boolean
    )
    if not playing.ok then
        return self:finish("FAILED", "FIRE_ANIMATION_EVIDENCE_UNAVAILABLE")
    end
    if playing.value == true then
        record.saw_fire_animation = true
        return Result.ok(false, "rocket_fire_animation_playing",
            "rocket_fire_animation_observe")
    end
    if record.saw_fire_animation ~= true then
        if record.fire_animation_samples >= MAX_FIRE_ANIMATION_SAMPLES then
            return self:finish("TIMED_OUT", "FIRE_ANIMATION_NOT_OBSERVED")
        end
        return Result.ok(false, "rocket_fire_animation_not_started",
            "rocket_fire_animation_observe")
    end
    record.awaiting_fire_animation = false
    record.fire_animation_complete = true
    self.root.weapon_action.fire_animation_completions =
        self.root.weapon_action.fire_animation_completions + 1
    record.fire_animation_completions =
        record.fire_animation_completions + 1
    self.root.weapon_action.state = WeaponAction.STATES.WAITING_FOR_RELEASE
    self.logger:emit("INFO", "rocket_fire_animation_completed", {
        action_id = record.action_id,
        shot_number = record.shots_observed,
        weapon_address = record.current_weapon_address,
    })
    if record.released ~= true and record.release_requested ~= true then
        local released = self:request_release(
            record,
            "native_rocket_fire_animation_completed"
        )
        if not released.ok then
            return self:finish("FAILED", released.code)
        end
    end
    return Result.ok(false, "rocket_fire_animation_waiting_for_release",
        "rocket_fire_animation_observe")
end

function WeaponAction:on_shot(shooter_param)
    if self.root.active ~= true
        or self.root.map_loading == true
        or self.root.weapon_action.active ~= true
    then
        return nil
    end
    local state = self.root.weapon_action
    local metrics_enabled = self.root.performance_metrics_enabled == true
    if metrics_enabled then
        state.shot_hook_entries = state.shot_hook_entries + 1
    end
    if not self:has_active_shot_route() then
        if metrics_enabled then
            state.shot_hot_path_skips = state.shot_hot_path_skips + 1
        end
        return nil
    end
    local shooter = self.ue:unwrap_once(shooter_param)
    if not shooter.ok then
        return nil
    end
    self:notify_shot_observers(shooter.value)
    local record = self.record
    if record == nil then
        return nil
    end
    local current = self:core_current(record)
    if not current.ok then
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
    if record.full_trigger_active ~= true
        or record.magazine_empty_observed == true
    then
        self.logger:emit("DEBUG", "weapon_action_duplicate_shot_noop", {
            action_id = record.action_id,
        })
        return nil
    end
    record.shots_observed = record.shots_observed + 1
    record.shot_samples = 0
    local remaining = self:remaining_bullets(
        record,
        "weapon_action_shot_remaining"
    )
    if not remaining.ok then
        return nil
    end
    state.shot_events = state.shot_events + 1
    state.shots_observed = record.shots_observed
    self.logger:emit("INFO", "weapon_action_shot_observed", {
        action_id = record.action_id,
        shots_observed = record.shots_observed,
        remaining_bullets = remaining.value,
        weapon_address = record.current_weapon_address,
        weapon = record.weapon,
    })
    record.shot_confirmed_for_pull = true
    record.awaiting_shot = remaining.value > 0
    record.awaiting_fire_animation = remaining.value == 0
    record.magazine_empty_observed = remaining.value == 0
    record.fire_animation_complete = false
    record.fire_animation_samples = 0
    record.saw_fire_animation = false
    record.released = false
    record.release_requested = false
    local animation_now = self.ue:method(
        record.shooter,
        "IsPlayShootingAnimation",
        exact_boolean
    )
    if animation_now.ok and animation_now.value == true then
        record.fire_animation_samples = 1
        record.saw_fire_animation = true
    end
    self.root.weapon_action.state = remaining.value == 0
            and WeaponAction.STATES.WAITING_FOR_FIRE_ANIMATION
        or WeaponAction.STATES.WAITING_FOR_SHOT
    if record.shots_observed == 1 then
        record.target = nil
    end
    self.logger:emit("INFO", "rocket_fire_animation_wait_started", {
        action_id = record.action_id,
        animation_observed_at_shot = record.saw_fire_animation,
        magazine_empty = record.magazine_empty_observed,
        remaining_bullets = remaining.value,
        shot_number = record.shots_observed,
        weapon_address = record.current_weapon_address,
    })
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
    if record.shots_observed == 0 then
        local target = self:target_current(record)
        if not target.ok then
            return self:finish("CANCELLED", target.code)
        end
    end
    if self.root.weapon_action.state ==
        WeaponAction.STATES.WAITING_FOR_WEAPON_CHANGE
    then
        return self:observe_weapon_change(record)
    end
    if self.root.weapon_action.state == WeaponAction.STATES.WAITING_FOR_AIM then
        return self:observe_aim(record)
    end
    if self.root.weapon_action.state ==
        WeaponAction.STATES.WAITING_FOR_RELOAD_SETTLED
    then
        return self:observe_same_weapon_reload_settled(record)
    end
    if record.awaiting_shot == true then
        local remaining = self:remaining_bullets(
            record,
            "weapon_action_full_trigger_remaining"
        )
        if not remaining.ok then
            return self:finish("FAILED", remaining.code)
        end
        if remaining.value == 0 then
            record.awaiting_shot = false
            record.awaiting_fire_animation = true
            record.magazine_empty_observed = true
            record.fire_animation_complete = false
            record.fire_animation_samples = 0
            record.saw_fire_animation = false
            self.root.weapon_action.state =
                WeaponAction.STATES.WAITING_FOR_FIRE_ANIMATION
            return Result.ok(
                false,
                "weapon_action_magazine_empty_observed",
                "weapon_action_observe"
            )
        end
        record.shot_samples = record.shot_samples + 1
        if record.shot_samples >= MAX_SHOT_SAMPLES then
            return self:finish("TIMED_OUT", "SHOT_NOT_OBSERVED")
        end
        return Result.ok(false, "weapon_action_waiting_for_shot",
            "weapon_action_observe")
    end
    if record.awaiting_fire_animation == true then
        return self:observe_fire_animation(record)
    end
    if record.released ~= true and record.fire_animation_complete == true then
        record.release_samples = record.release_samples + 1
        if record.release_requested ~= true then
            local requested = self:request_release(record, "release_recovery")
            if not requested.ok then
                self.root.weapon_action.state =
                    WeaponAction.STATES.WAITING_FOR_RELEASE
                if record.release_samples >= MAX_SHOT_SAMPLES then
                    return self:finish("FAILED", "RELEASE_REQUEST_FAILED")
                end
                return requested
            end
        end
        local released = self:observe_release(record)
        if not released.ok then
            return self:finish("FAILED", released.code)
        end
        if released.value ~= true then
            self.root.weapon_action.state =
                WeaponAction.STATES.WAITING_FOR_RELEASE
            if record.release_samples >= MAX_SHOT_SAMPLES then
                return self:finish("FAILED", "RELEASE_NOT_VERIFIED")
            end
            return released
        end
    end
    if record.fire_animation_complete == true and record.released == true then
        if record.magazine_empty_observed == true then
            return self:finish(
                "COMPLETED",
                "MAGAZINE_EMPTY_AND_TRIGGER_RELEASE_COMPLETED"
            )
        end
        return self:finish("FAILED", "MAGAZINE_NOT_EMPTY_AFTER_RELEASE")
    end
    if self.root.weapon_action.state ==
        WeaponAction.STATES.WAITING_FOR_INITIAL_CAN_SHOOT
    then
        return self:dispatch_initial_same_weapon(record)
    end
    return Result.ok(false, "weapon_action_waiting_for_native_fire",
        "weapon_action_observe")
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
    self.shot_observers = {}
    self.shot_observer_order = {}
    self.root.weapon_action.shot_observer_count = 0
    return Result.combine("weapon_action_clear", { finished, unregistered })
end

WeaponAction.HOOK_PATH = HOOK_PATH
WeaponAction.RELEASE_DELAY_MS = RELEASE_DELAY_MS
WeaponAction.MAX_AIM_SAMPLES = MAX_AIM_SAMPLES
WeaponAction.MAX_INITIAL_CAN_SHOOT_SAMPLES =
    MAX_INITIAL_CAN_SHOOT_SAMPLES
WeaponAction.MAX_FIRE_ANIMATION_SAMPLES = MAX_FIRE_ANIMATION_SAMPLES
WeaponAction.MAX_RELOAD_SETTLE_SAMPLES = MAX_RELOAD_SETTLE_SAMPLES
WeaponAction.RELOAD_FALSE_STABLE_SAMPLES = RELOAD_FALSE_STABLE_SAMPLES
WeaponAction.MAX_SHOT_SAMPLES = MAX_SHOT_SAMPLES
WeaponAction.MAX_WEAPON_CHANGE_SAMPLES = MAX_WEAPON_CHANGE_SAMPLES
WeaponAction.OWNER = OWNER

return WeaponAction
