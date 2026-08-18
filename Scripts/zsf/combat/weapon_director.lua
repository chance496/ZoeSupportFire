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
local MISSILE_NEXT_TRIGGER_KEY =
    "weapon_director:missile_next_trigger"
local MISSILE_SALVO_TIMEOUT_KEY =
    "weapon_director:missile_salvo_timeout"
local MISSILE_COOLDOWN_WAKE_KEY =
    "weapon_director:missile_cooldown_wake"
-- 자동 미사일의 최대 교전 거리(미터). 라이드 사격이 남긴 원거리 어그로
-- (예: 멀리 두고 온 적 캠프)에 살보가 고착되는 것을 막는다. 지원사격
-- 컨셉을 위해 넉넉히 두되, 화면 밖 킬로미터급 표적은 거부한다.
local MISSILE_MAX_TARGET_DISTANCE_M = 300
-- 원거리 어그로 절단에 쓰는 스톡 배틀 종료 유형 (EPalPlayerBattleFinishType).
local BATTLE_FINISH_ESCAPE = 1
local PAL_UTILITY_CDO = "/Script/Pal.Default__PalUtility"
local MISSILE_SALVO_TIMEOUT_MS = 5000
local MISSILE_DODGE_POLL_MS = 100
local MISSILE_SHOTS_REQUIRED = 4
local MISSILE_FAILURE_RETRY_SECONDS =
    TacticalWeaponPolicy.DEFAULTS.missile_cooldown_seconds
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
        -- 관찰된 현재 무기가 미사일 런처인지의 캐시. 헬기 접근 중 무기
        -- 서비스 유예 여부를 런타임이 리플렉션 없이 판단하는 데 쓴다.
        launcher_equipped = false,
        -- 런처 단계 동안 컨트롤러 PalAIActionComponent 틱을 정지해 네이티브
        -- 전투(근접 자식 액션 포함)를 통째로 쉬게 하는 소유권 플래그.
        native_combat_suspended = false,
        suspended_ai_action_component = nil,
        missile_completed_target_address = nil,
        missile_completed_target_presence_epoch = nil,
        missile_distance_blocked_address = nil,
        missile_cooldown_remaining_seconds = 0,
        missile_cooldown_wake_count = 0,
        missile_cooldown_wake_reschedules = 0,
        missile_failed_target_address = nil,
        missile_failed_target_epoch = nil,
        missile_failed_target_presence_epoch = nil,
        missile_ready_at = 0,
        missile_retry_backoff_remaining_seconds = 0,
        missile_retry_ready_at = 0,
        native_missile_initial_bullets = nil,
        native_missile_last_bullets = nil,
        native_missile_shots_fired = nil,
        native_missile_salvo_failed = false,
        native_missile_failure_reason = nil,
        native_missile_dodge_pauses = 0,
        native_missile_dodge_resumes = 0,
        native_missile_retry_count = 0,
        native_missile_salvo_serial = 0,
        native_missile_watchdog_reads = 0,
        native_missile_target_address = nil,
        native_missile_target_presence_epoch = nil,
        native_missile_terminal_address = nil,
        native_missile_terminal_status = nil,
        native_missile_weapon_address = nil,
        native_quiet_completions = 0,
        native_quiet_observed = false,
        native_quiet_release_requested = false,
        native_quiet_release_requests = 0,
        native_quiet_samples = 0,
        native_missile_child_terminated = false,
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
    local instance = setmetatable({
        active = false,
        clock = clock or os.time,
        logger = logger,
        native_salvo = nil,
        preparation = preparation,
        root = root,
        ue = ue,
        weapon_action = weapon_action,
    }, WeaponDirector)
    if weapon_action ~= nil
        and type(weapon_action.add_shot_observer) == "function"
    then
        local bound = weapon_action:add_shot_observer(
            "weapon_director",
            function(shooter)
                return instance:on_actual_missile_shot(shooter)
            end,
            function()
                return instance.native_salvo ~= nil
            end
        )
        if not bound.ok then
            logger:result(
                "ERROR",
                "weapon_director_shot_observer_bind_failed",
                bound,
                {}
            )
        end
    end
    return instance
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
        missile_completion_rule =
            "WEAPON_OWNED_FOUR_SHOT_SALVO_THEN_RESTORE",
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

function WeaponDirector:is_dodge_rolling()
    local service = self.root.dodge_counter_service
    if service == nil or type(service.is_rolling) ~= "function" then
        return false
    end
    local ok, rolling = pcall(service.is_rolling, service)
    return ok == true and rolling == true
end

function WeaponDirector:has_active_native_missile_salvo()
    local record = self.native_salvo
    return self:native_salvo_current(record)
        and record.trigger_held == true
        and record.awaiting_shot == true
        and record.shots_fired < MISSILE_SHOTS_REQUIRED
end

function WeaponDirector:flush_deferred_missile_dodge(reason)
    local service = self.root.dodge_counter_service
    if service == nil or type(service.flush_deferred_dodge) ~= "function" then
        return Result.ok(
            false,
            "dodge_counter_unavailable",
            "native_salvo_dodge_flush"
        )
    end
    local flushed = service:flush_deferred_dodge(reason)
    if not flushed.ok then
        self.logger:result(
            "WARN",
            "native_missile_deferred_dodge_flush_failed",
            flushed,
            { reason = reason or "MISSILE_SALVO_TERMINAL" }
        )
    end
    return flushed
end

function WeaponDirector:has_deferred_missile_dodge()
    local service = self.root.dodge_counter_service
    if service == nil or type(service.has_deferred_dodge) ~= "function" then
        return false
    end
    local observed = Result.call(
        "native_salvo_deferred_dodge_pending",
        function()
            return service:has_deferred_dodge()
        end,
        exact_boolean
    )
    return observed.ok == true and observed.value == true
end

-- Releasing the launcher trigger and starting an NPC side-step in the same
-- game-thread frame can leave the action component between owners. Wake the
-- cached weapon transition immediately. DodgeCounter replays any selected
-- dodge from the native reload-complete or next-damage event boundary.
function WeaponDirector:wake_after_native_salvo_terminal(record, reason)
    if type(self.root.schedule_service_observation) ~= "function" then
        return Result.ok(
            false,
            "weapon_transition_wake_unavailable",
            "native_salvo_terminal_wake"
        )
    end
    return self.root:schedule_service_observation(0)
end

function WeaponDirector:cancel_native_salvo_timers(reason)
    if self.root.actions == nil then
        return Result.ok(false, "salvo_actions_unavailable", "native_salvo_cancel")
    end
    return Result.combine("native_salvo_cancel", {
        self.root.actions:cancel(
            MISSILE_NEXT_TRIGGER_KEY,
            reason or "native_salvo_cancel"
        ),
        self.root.actions:cancel(
            MISSILE_SALVO_TIMEOUT_KEY,
            reason or "native_salvo_cancel"
        ),
    })
end

function WeaponDirector:native_salvo_timer_registered(key)
    return self.root.actions ~= nil
        and type(self.root.actions.entries) == "table"
        and self.root.actions.entries[key] ~= nil
end

function WeaponDirector:native_salvo_current(record)
    return type(record) == "table"
        and self.native_salvo == record
        and self.root.active == true
        and self.active == true
        and record.runtime_generation == self.root.runtime_generation
        and record.actor_generation == self.root.actor_generation
        and record.serial == self.root.weapon_director.native_missile_salvo_serial
        and record.completed ~= true
        and record.failed ~= true
end

-- The salvo Blueprint owns all four parent OnPullTrigger calls. Lua releases
-- the one external trigger edge only after the fourth observed shot (or on a
-- terminal failure); fall back through the owning Shooter component for
-- parent classes that do not expose OnReleaseTrigger to Lua.
function WeaponDirector:release_native_missile_trigger(record, reason)
    if type(record) ~= "table" or record.trigger_held ~= true then
        return Result.ok(
            false,
            "native_missile_trigger_already_released",
            "native_salvo_release"
        )
    end
    local released = self.ue:method(
        record.weapon,
        "OnReleaseTrigger",
        nil
    )
    local route = "WEAPON_ON_RELEASE_TRIGGER"
    if not released.ok then
        released = self.ue:method(record.shooter, "ReleaseTrigger", nil)
        route = "SHOOTER_RELEASE_TRIGGER"
    end
    if not released.ok then
        released = self.ue:method(
            record.shooter,
            "ChangeIsShooting",
            nil,
            false,
            false
        )
        route = "SHOOTER_CHANGE_IS_SHOOTING"
    end
    if released.ok then
        record.trigger_held = false
    end
    self.logger:result(
        released.ok and "INFO" or "ERROR",
        "native_missile_trigger_released",
        released,
        {
            reason = reason or "unspecified",
            route = route,
            shots_fired = record.shots_fired,
            weapon_address = record.weapon_address,
        }
    )
    return released
end

function WeaponDirector:set_native_salvo_blueprint_state(record, state)
    if type(record) ~= "table" or record.weapon == nil then
        return Result.err(
            "native_salvo_weapon_missing",
            "salvo weapon is unavailable",
            "native_salvo_state"
        )
    end
    local fields = {
        { "bSalvoActive_Zoe", state.active == true },
        { "SalvoRemaining_Zoe", state.remaining or 0 },
        { "SalvoShotsFired_Zoe", state.shots_fired or 0 },
        { "bSalvoAwaitingShot_Zoe", state.awaiting_shot == true },
        { "bSalvoFailed_Zoe", state.failed == true },
    }
    local results = {}
    for _, field in ipairs(fields) do
        local expected = field[2]
        results[#results + 1] = self.ue:set_member(
            record.weapon,
            field[1],
            expected,
            function(observed)
                return observed == expected,
                    field[1] .. " readback mismatch"
            end
        )
    end
    return Result.combine("native_salvo_state", results)
end

function WeaponDirector:fail_native_missile_salvo(record, reason)
    if type(record) ~= "table" or self.native_salvo ~= record then
        return Result.ok(false, "stale_salvo_failure_noop", "native_salvo_fail")
    end
    if record.completed == true or record.failed == true then
        return Result.ok(false, "salvo_already_terminal", "native_salvo_fail")
    end
    record.failed = true
    record.awaiting_shot = false
    record.deadline_started_at = nil
    record.paused_for_dodge = false
    record.failure_reason = reason or "UNKNOWN"
    local director = self.root.weapon_director
    director.native_missile_salvo_failed = true
    director.native_missile_failure_reason = record.failure_reason
    director.native_missile_shots_fired = record.shots_fired
    director.native_missile_last_bullets = math.max(
        0,
        MISSILE_SHOTS_REQUIRED - record.shots_fired
    )
    self:cancel_native_salvo_timers(record.failure_reason)
    self:release_native_missile_trigger(record, record.failure_reason)
    local reloading = self.ue:method(
        record.shooter,
        "IsReloading",
        exact_boolean
    )
    if reloading.ok and reloading.value == true then
        local stopped = self.ue:method(record.shooter, "StopReload", nil)
        self.logger:result(
            stopped.ok and "INFO" or "WARN",
            "native_missile_reload_stopped_on_failure",
            stopped,
            {
                reason = record.failure_reason,
                weapon_address = record.weapon_address,
            }
        )
    end
    local written = self:set_native_salvo_blueprint_state(record, {
        active = false,
        remaining = director.native_missile_last_bullets,
        shots_fired = record.shots_fired,
        awaiting_shot = false,
        failed = true,
    })
    self.logger:emit("ERROR", "native_missile_salvo_failed", {
        actual_shots = record.shots_fired,
        false_success_prevented = true,
        reason = record.failure_reason,
        retries_for_shot = record.retries_for_shot,
        weapon_address = record.weapon_address,
    })
    if not written.ok then
        return written
    end
    self:wake_after_native_salvo_terminal(record, record.failure_reason)
    return Result.ok(false, "native_missile_salvo_failed", "native_salvo_fail")
end

function WeaponDirector:arm_native_salvo_deadline(record, delay_ms)
    if not self:native_salvo_current(record) then
        return Result.ok(false, "stale_salvo_deadline_noop", "native_salvo")
    end
    local remaining_ms = math.max(1, math.floor(
        tonumber(delay_ms) or MISSILE_SALVO_TIMEOUT_MS
    ))
    local now = self:current_time()
    if not now.ok then
        return now
    end
    record.deadline_remaining_ms = remaining_ms
    record.deadline_started_at = now.value
    return self.root.actions:schedule(
        MISSILE_SALVO_TIMEOUT_KEY,
        remaining_ms,
        record.token,
        function()
            if not self:native_salvo_current(record) then
                return Result.ok(
                    false,
                    "stale_salvo_deadline_noop",
                    "native_salvo"
                )
            end
            record.deadline_remaining_ms = 0
            record.deadline_started_at = nil
            local director = self.root.weapon_director
            director.native_missile_watchdog_reads =
                director.native_missile_watchdog_reads + 1
            local snapshot = self:observe_native_missile_magazine(
                record.context
            )
            if snapshot.ok and snapshot.value == 0 then
                record.shots_fired =
                    director.native_missile_shots_fired
                        or record.shots_fired
                record.awaiting_shot = false
                record.completed = true
                if type(self.root.schedule_service_observation) == "function" then
                    self.root:schedule_service_observation(0)
                end
                return Result.ok(
                    true,
                    "native_missile_watchdog_confirmed_completion",
                    "native_salvo"
                )
            end
            return self:fail_native_missile_salvo(
                record,
                "SALVO_TIMEOUT_5S"
            )
        end
    )
end

function WeaponDirector:pause_native_missile_salvo(record, reason)
    if not self:native_salvo_current(record) then
        return Result.ok(false, "stale_salvo_pause_noop", "native_salvo_pause")
    end
    local first_pause = record.paused_for_dodge ~= true
    if first_pause then
        local now = self:current_time()
        if not now.ok then
            return self:fail_native_missile_salvo(
                record,
                "DODGE_PAUSE_CLOCK_UNAVAILABLE"
            )
        end
        if type(record.deadline_started_at) == "number" then
            local elapsed_ms = math.max(
                0,
                (now.value - record.deadline_started_at) * 1000
            )
            record.deadline_remaining_ms = math.max(
                1,
                (record.deadline_remaining_ms
                    or MISSILE_SALVO_TIMEOUT_MS) - elapsed_ms
            )
        end
        record.deadline_started_at = nil
        record.pause_started_at = now.value
        record.paused_for_dodge = true
        local director = self.root.weapon_director
        director.native_missile_dodge_pauses =
            director.native_missile_dodge_pauses + 1
        local cancelled = self:cancel_native_salvo_timers(
            reason or "native_salvo_dodge_pause"
        )
        if not cancelled.ok then
            return self:fail_native_missile_salvo(
                record,
                "DODGE_PAUSE_TIMER_CANCEL_FAILED"
            )
        end
        self.logger:emit("INFO", "native_missile_salvo_paused_for_dodge", {
            awaiting_shot = record.awaiting_shot,
            deadline_remaining_ms = math.floor(
                record.deadline_remaining_ms
                    or MISSILE_SALVO_TIMEOUT_MS
            ),
            reason = reason or "unspecified",
            shots_fired = record.shots_fired,
            weapon_address = record.weapon_address,
        })
    end

    if not self:native_salvo_timer_registered(MISSILE_NEXT_TRIGGER_KEY) then
        local poll = self.root.actions:schedule(
            MISSILE_NEXT_TRIGGER_KEY,
            MISSILE_DODGE_POLL_MS,
            record.token,
            function()
                if not self:native_salvo_current(record) then
                    return Result.ok(
                        false,
                        "stale_salvo_dodge_poll_noop",
                        "native_salvo_pause"
                    )
                end
                if self:is_dodge_rolling() then
                    return self:pause_native_missile_salvo(
                        record,
                        "DODGE_STILL_ROLLING"
                    )
                end
                return self:resume_native_missile_salvo(
                    record,
                    "DODGE_POLL_COMPLETED"
                )
            end
        )
        if not poll.ok then
            return self:fail_native_missile_salvo(
                record,
                "DODGE_POLL_TIMER_FAILED"
            )
        end
    end
    return Result.ok(true, "native_salvo_paused_for_dodge", "native_salvo_pause")
end

function WeaponDirector:leave_native_salvo_dodge_pause(record, reason)
    if not self:native_salvo_current(record) then
        return Result.ok(false, "stale_salvo_resume_noop", "native_salvo_resume")
    end
    if self:is_dodge_rolling() then
        return self:pause_native_missile_salvo(
            record,
            reason or "DODGE_RESUME_REVALIDATION"
        )
    end
    if record.paused_for_dodge ~= true then
        return Result.ok(false, "native_salvo_not_paused", "native_salvo_resume")
    end
    local now = self:current_time()
    if not now.ok then
        return self:fail_native_missile_salvo(
            record,
            "DODGE_RESUME_CLOCK_UNAVAILABLE"
        )
    end
    local paused_ms = type(record.pause_started_at) == "number"
        and math.max(0, (now.value - record.pause_started_at) * 1000)
        or 0
    record.pause_started_at = nil
    record.paused_for_dodge = false
    local armed = self:arm_native_salvo_deadline(
        record,
        record.deadline_remaining_ms or MISSILE_SALVO_TIMEOUT_MS
    )
    if not armed.ok then
        return self:fail_native_missile_salvo(
            record,
            "DODGE_RESUME_DEADLINE_FAILED"
        )
    end
    local director = self.root.weapon_director
    director.native_missile_dodge_resumes =
        director.native_missile_dodge_resumes + 1
    self.logger:emit("INFO", "native_missile_salvo_resumed_after_dodge", {
        awaiting_shot = record.awaiting_shot,
        deadline_remaining_ms = math.floor(
            record.deadline_remaining_ms or 0
        ),
        paused_ms = math.floor(paused_ms),
        reason = reason or "unspecified",
        shots_fired = record.shots_fired,
        weapon_address = record.weapon_address,
    })
    return Result.ok(true, "native_salvo_dodge_pause_left", "native_salvo_resume")
end

function WeaponDirector:resume_native_missile_salvo(record, reason)
    local resumed = self:leave_native_salvo_dodge_pause(record, reason)
    if not resumed.ok then
        return resumed
    end
    if resumed.value ~= true then
        return resumed
    end
    if record.paused_for_dodge == true then
        return resumed
    end
    if record.awaiting_shot == true then
        return Result.ok(
            true,
            "native_salvo_waiting_for_actual_shot",
            "native_salvo_resume"
        )
    end
    return self:request_native_missile_trigger(
        record,
        reason or "DODGE_RESUME"
    )
end

function WeaponDirector:request_native_missile_trigger(record, reason)
    if not self:native_salvo_current(record) then
        return Result.ok(false, "stale_salvo_trigger_noop", "native_salvo_trigger")
    end
    if self:is_dodge_rolling() then
        return self:pause_native_missile_salvo(
            record,
            reason or "MISSILE_TRIGGER_DODGE_PAUSE"
        )
    end
    if record.paused_for_dodge == true then
        return self:resume_native_missile_salvo(
            record,
            reason or "MISSILE_TRIGGER_DODGE_RESUME"
        )
    end
    local shooter_valid = self.ue:is_valid(record.shooter)
    local weapon_valid = self.ue:is_valid(record.weapon)
    if not shooter_valid.ok or not weapon_valid.ok then
        return self:fail_native_missile_salvo(record, "SALVO_OBJECT_INVALID")
    end
    local equipped = self.ue:method_object(record.shooter, "GetHasWeapon")
    local equipped_address = equipped.ok
        and self.ue:address(equipped.value) or equipped
    if not equipped.ok or not equipped_address.ok
        or tostring(equipped_address.value) ~= record.weapon_address
    then
        return self:fail_native_missile_salvo(
            record,
            "SALVO_WEAPON_REVALIDATION_FAILED"
        )
    end

    record.attempts_for_shot = record.attempts_for_shot + 1
    record.retries_for_shot = math.max(0, record.attempts_for_shot - 1)
    record.awaiting_shot = true
    local director = self.root.weapon_director
    director.native_missile_retry_count = record.retries_for_shot
    local remaining = MISSILE_SHOTS_REQUIRED - record.shots_fired
    local written = self:set_native_salvo_blueprint_state(record, {
        active = true,
        remaining = remaining,
        shots_fired = record.shots_fired,
        awaiting_shot = true,
        failed = false,
    })
    if not written.ok then
        return self:fail_native_missile_salvo(record, written.code)
    end

    local expected_shots = record.shots_fired
    local requested_shot = expected_shots + 1
    local requested_attempt = record.attempts_for_shot
    -- Set this before dispatch because test doubles and some native weapon
    -- implementations can emit OnShootBullet synchronously from OnPullTrigger.
    record.trigger_held = true
    local triggered = self.ue:method(record.weapon, "OnPullTrigger", nil)
    if not triggered.ok then
        record.trigger_held = false
        self.logger:result("WARN", "native_missile_trigger_dispatch_failed", triggered, {
            attempt = requested_attempt,
            reason = reason or "unspecified",
            shot = requested_shot,
            weapon_address = record.weapon_address,
        })
        return Result.ok(
            false,
            "native_missile_trigger_waiting_for_retry",
            "native_salvo_trigger"
        )
    end
    self.logger:emit("INFO", "native_missile_trigger_requested", {
        attempt = requested_attempt,
        reason = reason or "unspecified",
        shot = requested_shot,
        weapon_address = record.weapon_address,
    })
    return Result.ok(true, "native_missile_trigger_requested", "native_salvo_trigger")
end

function WeaponDirector:on_actual_missile_shot(shooter)
    local record = self.native_salvo
    if not self:native_salvo_current(record) then
        return Result.ok(false, "no_active_native_salvo", "native_salvo_shot")
    end
    local shooter_address = self.ue:address(shooter)
    if not shooter_address.ok
        or tostring(shooter_address.value) ~= record.shooter_address
    then
        return Result.ok(false, "unrelated_shooter_noop", "native_salvo_shot")
    end
    local equipped = self.ue:method_object(shooter, "GetHasWeapon")
    local weapon_address = equipped.ok and self.ue:address(equipped.value) or equipped
    if not equipped.ok or not weapon_address.ok
        or tostring(weapon_address.value) ~= record.weapon_address
    then
        return self:fail_native_missile_salvo(
            record,
            "ACTUAL_SHOT_WEAPON_CHANGED"
        )
    end
    if record.awaiting_shot ~= true then
        return Result.ok(false, "unrequested_shot_noop", "native_salvo_shot")
    end

    self.root.actions:cancel(MISSILE_NEXT_TRIGGER_KEY, "actual_shot_observed")
    record.shots_fired = record.shots_fired + 1
    record.attempts_for_shot = 0
    record.retries_for_shot = 0
    local director = self.root.weapon_director
    director.native_missile_shots_fired = record.shots_fired
    director.native_missile_retry_count = 0
    director.native_missile_last_bullets = math.max(
        0,
        MISSILE_SHOTS_REQUIRED - record.shots_fired
    )
    -- The initial pull can be preempted by a dodge before the weapon emits its
    -- first OnShootBullet event. Keep one watchdog active, but anchor its
    -- five-second completion window to that first observable shot so a long
    -- pre-shot animation interruption cannot expire between shots three and
    -- four. A completely silent first pull still uses the original watchdog.
    if record.shots_fired == 1 then
        local rearmed = self:arm_native_salvo_deadline(
            record,
            MISSILE_SALVO_TIMEOUT_MS
        )
        if not rearmed.ok then
            return self:fail_native_missile_salvo(
                record,
                "FIRST_SHOT_WATCHDOG_REARM_FAILED"
            )
        end
    end

    local complete = record.shots_fired == MISSILE_SHOTS_REQUIRED
    record.awaiting_shot = not complete
    local written = self:set_native_salvo_blueprint_state(record, {
        active = not complete,
        remaining = director.native_missile_last_bullets,
        shots_fired = record.shots_fired,
        awaiting_shot = not complete,
        failed = false,
    })
    if not written.ok then
        return self:fail_native_missile_salvo(record, written.code)
    end
    self.logger:emit("INFO", "native_missile_actual_shot_observed", {
        remaining = director.native_missile_last_bullets,
        shot = record.shots_fired,
        weapon_address = record.weapon_address,
    })

    if complete then
        local released = self:release_native_missile_trigger(
            record,
            "FOUR_ACTUAL_SHOTS_CONFIRMED"
        )
        if not released.ok then
            return self:fail_native_missile_salvo(
                record,
                "MISSILE_TRIGGER_RELEASE_FAILED"
            )
        end
        record.completed = true
        director.native_missile_salvo_failed = false
        director.native_missile_failure_reason = nil
        self:cancel_native_salvo_timers("four_actual_shots_completed")
        self:wake_after_native_salvo_terminal(
            record,
            "FOUR_ACTUAL_SHOTS_CONFIRMED"
        )
        return Result.ok(
            true,
            "four_actual_missile_shots_completed",
            "native_salvo_shot"
        )
    end
    return Result.ok(true, "actual_missile_shot_counted", "native_salvo_shot")
end

function WeaponDirector:start_native_missile_salvo(
    shooter_ref,
    shooter_component,
    context
)
    local director = self.root.weapon_director
    self:cancel_native_salvo_timers("replace_native_salvo")
    director.native_missile_salvo_serial =
        director.native_missile_salvo_serial + 1
    if type(self.root.queue_voice_event) == "function" then
        local voice = self.root:queue_voice_event(
            "missile_salvo",
            { serial = director.native_missile_salvo_serial },
            "native_missile_salvo_started"
        )
        if not voice.ok then
            self.logger:result(
                "WARN",
                "voice_missile_event_failed",
                voice
            )
        end
    end
    local record = {
        actor_generation = self.root.actor_generation,
        attempts_for_shot = 0,
        awaiting_shot = false,
        completed = false,
        context = context,
        deadline_remaining_ms = MISSILE_SALVO_TIMEOUT_MS,
        deadline_started_at = nil,
        failed = false,
        paused_for_dodge = false,
        pause_started_at = nil,
        retries_for_shot = 0,
        runtime_generation = self.root.runtime_generation,
        serial = director.native_missile_salvo_serial,
        shooter = shooter_component,
        shooter_address = "none",
        shots_fired = 0,
        token = self.root:make_actor_token(self.root:next_action_id()),
        trigger_held = false,
        weapon = shooter_ref.object,
        weapon_address = tostring(shooter_ref.address or "none"),
    }
    local shooter_address = self.ue:address(shooter_component)
    if not shooter_address.ok then
        return shooter_address
    end
    record.shooter_address = tostring(shooter_address.value)
    self.native_salvo = record
    director.native_missile_initial_bullets = MISSILE_SHOTS_REQUIRED
    director.native_missile_last_bullets = MISSILE_SHOTS_REQUIRED
    director.native_missile_shots_fired = 0
    director.native_missile_salvo_failed = false
    director.native_missile_failure_reason = nil
    director.native_missile_retry_count = 0

    local initialized = self:set_native_salvo_blueprint_state(record, {
        active = true,
        remaining = MISSILE_SHOTS_REQUIRED,
        shots_fired = 0,
        awaiting_shot = false,
        failed = false,
    })
    if not initialized.ok then
        return self:fail_native_missile_salvo(record, initialized.code)
    end
    local deadline = self:arm_native_salvo_deadline(
        record,
        MISSILE_SALVO_TIMEOUT_MS
    )
    if not deadline.ok then
        return self:fail_native_missile_salvo(record, "SALVO_TIMER_FAILED")
    end
    return self:request_native_missile_trigger(record, "SALVO_START")
end

function WeaponDirector:retire_native_missile_salvo(reason)
    self:cancel_native_salvo_timers(reason or "native_salvo_retired")
    self.native_salvo = nil
end

-- 헬기 세션 시작 시의 무기 정리. 회피(cancel_for_helicopter)와 대칭이다.
-- 접근 중 살보 완주를 기다리는 원래 설계는 탑승 무기 복구가 살보 무기를
-- 강제로 갈아치우는 경합을 막지 못한다 (2026-08-17 16:56,
-- NATIVE_MISSILE_WEAPON_REFERENCE_CHANGED 로 살보 붕괴 후 근접 폴백).
-- 세션 시작 시 미사일 사이클을 즉시 정리하고, 소총 복원은 탑승 게이트와
-- 무기 인계(launcher_equipped)가 굴린다.
function WeaponDirector:quiesce_for_helicopter(reason)
    local operation = reason or "helicopter_session_started"
    local director = self.root.weapon_director
    -- 헬기 세션이 살보 창을 끊으면 AI 전투 정지도 함께 푼다. 탑승 리스가
    -- 곧 자체 틱 유예를 걸므로 순차 소유권 이전이다.
    self:resume_native_combat_after_salvo(operation)
    -- 세션 시작 시점의 상태를 취소 전에 붙잡는다. cancel_action 이 상태와
    -- requested_weapon 을 지우고 나면, 아래 인계 무장 판정이 "런처 사이클
    -- 도중이었다"는 사실을 알 수 없다.
    local entry_state = director.state
    local entry_requested = director.requested_weapon
    local record = self.native_salvo
    if record ~= nil then
        if record.trigger_held == true then
            self:release_native_missile_trigger(record, operation)
        end
        self:retire_native_missile_salvo(operation)
    end
    if director.action_id ~= nil then
        self:cancel_action(operation, false)
    end
    if self.root.weapon_action ~= nil
        and self.root.weapon_action.owner_count == 1
        and self.weapon_action ~= nil
    then
        self.weapon_action:cancel(operation)
    end
    -- 살보 기록만 버리고 MISSILE_LAUNCHER_READY 를 남기면 observe 는 종단
    -- 근거(완주·실패 기록)가 없는 그 상태를 계속 "살보 진행 중"으로 읽고
    -- 매번 조기 복귀한다. 소총 복원이 시작되지 않으니 탑승 게이트는 런처를
    -- 무한정 기다리다 접근 타임아웃으로 끝나고, 상태가 남아 다음 세션도
    -- 같은 자리에서 막힌다 (2026-08-17 로그: 같은 weapon_address 로
    -- helicopter_boarding_waiting_for_machinegun 반복).
    -- 런처가 장착돼 있다는 사실만 남기고 상태를 내려, 다음 관찰이
    -- "런처 장착 + 액션 없음 + 살보 없음" 복원 경로를 타게 한다.
    local restore_armed = false
    if entry_state == S.MISSILE_LAUNCHER_READY then
        director.launcher_equipped = true
        restore_armed = director.state == S.EVALUATING
            or self:transition(S.EVALUATING, operation).ok
    elseif (entry_state == S.BLOCKED
            or entry_state == S.RECOVERING)
        and director.launcher_equipped == true
    then
        -- 미사일 준비 실패 백오프 중 세션이 시작되면, 런처가 장착된 채
        -- BLOCKED 로 남아 복원이 시작될 수 없다. 상태만 내려 인계가
        -- 소총 복원을 굴릴 수 있게 한다 (2026-08-17 21:26 로그).
        restore_armed = director.state == S.EVALUATING
            or self:transition(S.EVALUATING, operation).ok
    elseif entry_state == S.REQUESTING_MISSILE_LAUNCHER
        or entry_state == S.WAITING_FOR_MISSILE_LAUNCHER_READY
        or entry_state == S.ACTION_ACTIVE
        or entry_requested == "MISSILE_LAUNCHER"
        or entry_requested == "ASSAULT_RIFLE"
    then
        -- 세션이 무기 사이클 도중(런처 장착 진행·살보 대기·소총 반환
        -- 트랜잭션) 시작됐다. 방금 디스패치된 장착은 quiesce 직후에
        -- 착탄할 수 있는데, 그것을 관찰해 launcher_equipped 를 갱신할
        -- 관찰자는 인계가 열려 있어야 돌고, 인계는 launcher_equipped 가
        -- 참이어야 열린다 — 순환 대기로 탑승 게이트가 굶어 접근
        -- 타임아웃이 났다 (2026-08-18 로그: quiesce 3회 연속
        -- assault_restore_armed=false 뒤 clearance 반복·approach_timeout).
        -- 장착 사실을 선제 기록해 인계를 연다. 실제로는 소총이 남아
        -- 있었다면 다음 관찰이 플래그를 끄고 인계는 스스로 닫힌다.
        -- WAITING/REQUESTING 에서 EVALUATING 직접 전이는 불법이므로
        -- 합법 경유지 RECOVERING 을 거친다 (BLOCKED 복원과 같은 규칙).
        director.launcher_equipped = true
        if director.state ~= S.EVALUATING then
            local lowered = self:transition(S.EVALUATING, operation)
            if not lowered.ok then
                self:transition(S.RECOVERING, operation)
                self:transition(S.EVALUATING, operation)
            end
        end
        restore_armed = director.state == S.EVALUATING
    end
    self.logger:emit("INFO", "weapon_quiesced_for_helicopter", {
        assault_restore_armed = restore_armed,
        reason = operation,
        salvo_retired = record ~= nil,
    })
    return Result.ok(true, "weapon_quiesced_for_helicopter",
        "director_quiesce")
end

-- 런처 단계의 근접 억제는 네이티브 액션 게이트가 큐 수준에서 수행한다
-- (helicopter_service:action_gate_context — 브리지가 차단 클래스로 큐된
-- 액션을 시작 전에 제거). 과거의 Lua 3중 방어는 전부 죽은 코드였음이
-- 2026-08-19 run11 계측으로 확정되어 제거했다: GetIsMeleeAttackWithGun
-- 질의 훅은 조이의 네이티브 전투 액션이 C++ 직호출로 우회했고(다른 총기
-- NPC 질의마다 Lua 왕복 비용만 지불), OnBeginAction 선점 훅 2종은 BP
-- 스크립트 훅의 post 콜백이 이 UE4SS 빌드에서 발화하지 않아 등록만 된
-- 채였다 (before_bridge N회·after 0회).

-- 억제 창. 런처를 꺼내는 순간부터 소총이 돌아올 때까지만 사수로 고정한다.
-- 이 창 밖(소총을 들고 대기·교전 중)에서는 원래 AI 그대로 두어야 한다.
-- 항상 억제하면 근접 거리에서 AI 가 접근-금지-후퇴(BP_AIAction_Leave_BackStep)를
-- 반복해 전진·후진 진동이 생긴다 (2026-08-17 프로브).
function WeaponDirector:launcher_phase_active()
    local director = self.root.weapon_director
    return self.native_salvo ~= nil
        or director.action_id ~= nil
        or director.state == S.MISSILE_LAUNCHER_READY
        or director.launcher_equipped == true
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

function WeaponDirector:schedule_missile_cooldown_wake(ready_at)
    if self.root.actions == nil
        or type(self.root.actions.schedule_unique) ~= "function"
    then
        return Result.ok(
            false,
            "missile_cooldown_wake_unavailable",
            "missile_cooldown_wake"
        )
    end
    local clock = self:current_time()
    if not clock.ok then
        return clock
    end
    local delay_ms = math.max(
        1,
        math.ceil(math.max(0, ready_at - clock.value) * 1000)
    )
    -- 이 wake 는 항상 최신 missile_ready_at 을 따라가야 한다. 이전 쿨다운
    -- (예: 소환 직후의 초기 쿨다운)의 wake 가 아직 대기 중이면
    -- schedule_unique 의 중복 제거가 새 예약을 거부하고 낡은 ready 시각의
    -- wake 를 남기므로, 교체 의미론으로 기존 wake 를 먼저 해제한다.
    if type(self.root.actions.cancel) == "function" then
        self.root.actions:cancel(
            MISSILE_COOLDOWN_WAKE_KEY,
            "missile_cooldown_rearmed"
        )
    end
    local token = self.root:make_actor_token(self.root:next_action_id())
    return self.root.actions:schedule_unique(
        MISSILE_COOLDOWN_WAKE_KEY,
        delay_ms,
        token,
        function()
            if self.active ~= true or self.root.active ~= true then
                return Result.ok(
                    false,
                    "missile_cooldown_wake_inactive",
                    "missile_cooldown_wake"
                )
            end
            local current = self:current_time()
            if not current.ok then
                return current
            end
            self:update_cooldowns(current.value)
            if current.value < ready_at then
                self.root.weapon_director.missile_cooldown_wake_reschedules =
                    self.root.weapon_director.missile_cooldown_wake_reschedules
                        + 1
                return self:schedule_missile_cooldown_wake(ready_at)
            end
            self.root.weapon_director.missile_cooldown_wake_count =
                self.root.weapon_director.missile_cooldown_wake_count + 1
            if type(self.root.schedule_service_observation) ~= "function" then
                return Result.ok(
                    false,
                    "weapon_transition_wake_unavailable",
                    "missile_cooldown_wake"
                )
            end
            return self.root:schedule_service_observation(0)
        end
    )
end

function WeaponDirector:start_cooldown(weapon, now, reason, seconds_override)
    local director = self.root.weapon_director
    local seconds = nil
    if weapon == MISSILE then
        seconds = tonumber(seconds_override)
            or TacticalWeaponPolicy.DEFAULTS.missile_cooldown_seconds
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
    local wake = self:schedule_missile_cooldown_wake(
        self.root.weapon_director.missile_ready_at
    )
    if not wake.ok then
        return wake
    end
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
    -- 소환 플랩이 상태 기계를 EVALUATING 으로 되돌려도, 블루프린트 연발이
    -- 아직 발사 중이면 새 살보를 겹쳐 예약하지 않는다 (4발 초과 방지).
    if self.native_salvo ~= nil then
        return Result.ok(
            false,
            "native_salvo_in_flight",
            "director_reserve_missile"
        )
    end
    -- 헬기 세션(접근~복귀) 동안에는 새 무기 교체를 시작하지 않는다.
    -- 하차 직전에 시작된 예약이 세션 유예와 겹치면 교체가 수십 초 정지해
    -- 그동안 AI 가 맨손 근접으로 폴백한다 (2026-08-17 16:28 로그).
    -- is_helicopter_weapon_handoff_active 의 주석대로, 세션 중 인계는
    -- 진행 중 거래의 완료용이지 신규 예약용이 아니다.
    if type(self.root.is_helicopter_session_active) == "function"
        and self.root:is_helicopter_session_active()
    then
        return Result.ok(
            false,
            "helicopter_session_active",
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

    local target_result = self:target_context(context)
    if not target_result.ok then
        return target_result
    end
    local target = target_result.value
    local clock = self:current_time()
    if not clock.ok then
        return clock
    end
    self:update_cooldowns(clock.value)

    -- A preparation failure used to leave the director in BLOCKED forever.
    -- Keep the fail-closed interval, but let a new target recover immediately
    -- and let the same target recover after one normal missile cooldown. This
    -- makes a transient animation/UObject boundary failure local to one
    -- attempt instead of disabling missiles for the rest of the deployment.
    if director.blocked_target_signature ~= nil then
        local same_target = target.target_signature ==
            director.blocked_target_signature
        if same_target
            and director.missile_retry_backoff_remaining_seconds > 0
        then
            return Result.ok(
                false,
                "weapon_target_blocked",
                "director_reserve_missile"
            )
        end
        self.logger:emit("WARN", "weapon_target_block_recovered", {
            previous_reason = director.blocked_reason or "unknown",
            previous_target_signature = director.blocked_target_signature,
            reason = same_target
                    and "MISSILE_FAILURE_BACKOFF_ELAPSED"
                or "TARGET_PRESENCE_CHANGED",
            target_signature = target.target_signature,
        })
        director.blocked_reason = nil
        director.blocked_target_signature = nil
        director.missile_retry_ready_at = 0
        self:update_cooldowns(clock.value)
    end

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
        local same_failed_presence = target.target_address ==
                director.missile_failed_target_address
            and target.target_presence_epoch ==
                director.missile_failed_target_presence_epoch
        self.logger:emit("INFO", "weapon_failed_target_latch_cleared", {
            reason = same_failed_presence
                    and "MISSILE_FAILURE_COOLDOWN_ELAPSED"
                or "TARGET_PRESENCE_CHANGED",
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
    -- 거리 게이트. 헬기 기관총 사격이 남긴 원거리 어그로(예: 멀리 있는 적
    -- 캠프)가 하차 후에도 AttackForEnemy 로 관찰되면, 조이가 킬로미터
    -- 밖 표적에 살보를 반복하며 그 방향에 고착된다 (2026-08-17 21:11
    -- 보고: 전투 후에도 같은 위치로 사격·질주-후퇴 반복). 실측 거리가
    -- 교전 반경을 넘거나 읽히지 않으면 예약하지 않는다. 표적당 한 번만
    -- 로그를 남긴다.
    if target.distance_m == nil
        or target.distance_m > MISSILE_MAX_TARGET_DISTANCE_M
    then
        if director.missile_distance_blocked_address
            ~= target.target_address
        then
            director.missile_distance_blocked_address = target.target_address
            self.logger:emit("INFO", "automatic_missile_target_too_far", {
                distance_m = target.distance_m == nil and "unreadable"
                    or math.floor(target.distance_m + 0.5),
                limit_m = MISSILE_MAX_TARGET_DISTANCE_M,
                target_address = target.target_address,
            })
        end
        -- 거리 게이트는 모드발 갱신만 멈춘다. 네이티브 AI 는 hate 가 남은
        -- 원거리 표적과 계속 교전해 질주-후퇴 진동을 만든다. 실측 거리가
        -- 있는 원거리 표적은 여기서 교전 자체를 끊는다 (근본판 ②).
        if target.distance_m ~= nil then
            self:cut_far_target_aggro(target, "distance_gate")
        end
        return Result.ok(
            false,
            "director_target_too_far",
            "director_reserve_missile"
        )
    end
    director.missile_distance_blocked_address = nil

    director.native_missile_initial_bullets = nil
    director.native_missile_last_bullets = nil
    director.native_missile_target_address = nil
    director.native_missile_target_presence_epoch = nil
    director.native_missile_terminal_address = nil
    director.native_missile_terminal_status = nil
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
        target_distance_m = target.distance_m == nil and "unreadable"
            or math.floor(target.distance_m + 0.5),
        target_epoch = target.target_epoch,
        target_presence_epoch = target.target_presence_epoch,
        target = target.target,
        weapon_mutation_in_pre_hook = false,
    })
    -- 표적을 붙잡은 직후, 살보 창의 네이티브 전투 소유권을 모드로 넘긴다.
    self:suspend_native_combat_for_salvo(context)
    return Result.ok(
        director.action_id,
        "automatic_missile_reserved",
        "director_reserve_missile"
    )
end

-- 런처 단계의 근접(주먹질) 근본 차단. 근접은 캐릭터 ActionComponent 가
-- 아니라 **컨트롤러 PalAIActionComponent 트리의 자식 액션**으로 실행된다
-- (2026-08-19 run12/13: 캐릭터 쪽 PlayAction·큐 승격 RVA 3곳의 게이트
-- 카운터 전원 0 — 그 경로를 지나지 않음이 수치로 확정). 그래서 살보
-- 동안 그 트리 자체를 쉬게 한다: 현재 자식 액션을 종료해 이동 요청을
-- 청소한 뒤(동결 전 취소 규칙 — 2026-08-18 06:45 교훈) 컴포넌트 틱을
-- 정지한다. 세 프리미티브(TerminateCurrentActionByClass·틱 정지·전투
-- 재개)는 전부 기존 경로에서 실게임 검증됐다. 복원은 소총 복원 진입부가
-- 무조건 풀고, observe 워치독이 창 밖 잔존을 회수한다. 살보 발사는
-- 모드 소유(무기 BP + 트리거)라 AI 정지와 무관하다(탑승 기관총 선례).
function WeaponDirector:suspend_native_combat_for_salvo(context)
    local director = self.root.weapon_director
    if director.native_combat_suspended == true then
        return
    end
    if context == nil or context.zoe_actor == nil then
        return
    end
    local controller = self.ue:method_object(
        context.zoe_actor,
        "GetController"
    )
    if not controller.ok then
        return
    end
    local component = self.ue:method_object(
        controller.value,
        "GetAIActionComponent"
    )
    if not component.ok then
        return
    end
    local terminated_child = "none"
    local top_action = self.ue:method_object(
        component.value,
        "GetCurrentTopParentAction_BP"
    )
    local current_action = self.ue:method_object(
        component.value,
        "GetCurrentAction_BP"
    )
    if top_action.ok and current_action.ok then
        local top_description = self.ue:describe_object(top_action.value)
        local current_description =
            self.ue:describe_object(current_action.value)
        if top_description ~= nil
            and current_description ~= nil
            and current_description.address ~= top_description.address
        then
            local current_class = self.ue:method_object(
                current_action.value,
                "GetClass"
            )
            if current_class.ok then
                local ended = self.ue:method(
                    component.value,
                    "TerminateCurrentActionByClass",
                    nil,
                    current_class.value
                )
                if ended.ok then
                    terminated_child = current_description.full_name
                end
            end
        end
    end
    local frozen = self.ue:method(
        component.value,
        "SetComponentTickEnabled",
        nil,
        false
    )
    if not frozen.ok then
        self.logger:result(
            "WARN",
            "native_combat_suspend_failed",
            frozen,
            { gameplay_continues = true }
        )
        return
    end
    director.native_combat_suspended = true
    director.suspended_ai_action_component = component.value
    self.logger:emit("INFO", "native_combat_suspended_for_salvo", {
        terminated_child = terminated_child,
    })
end

-- 정지 해제. 어느 경로로 창이 닫히든(정상 복원·살보 실패·헬기 유예·
-- 워치독) 한 번만 풀리고, 컴포넌트가 이미 죽었으면(소환 플랩) 조용히
-- 넘어간다 — 새 액터의 컴포넌트는 처음부터 틱이 살아 있다.
function WeaponDirector:resume_native_combat_after_salvo(reason)
    local director = self.root.weapon_director
    if director.native_combat_suspended ~= true then
        return
    end
    director.native_combat_suspended = false
    local component = director.suspended_ai_action_component
    director.suspended_ai_action_component = nil
    if component == nil or not self.ue:is_valid(component).ok then
        self.logger:emit("INFO", "native_combat_resume_component_missing", {
            reason = reason or "unspecified",
        })
        return
    end
    local resumed = self.ue:method(
        component,
        "SetComponentTickEnabled",
        nil,
        true
    )
    self.logger:emit(
        resumed.ok and "INFO" or "WARN",
        "native_combat_resumed_after_salvo",
        {
            reason = reason or "unspecified",
            tick_restored = resumed.ok == true,
        }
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

-- 원거리 어그로 절단 (근본판 ②). 라이드 기관총이 어그로시킨 원거리 적
-- 캠프는 하차 후에도 hate 와 배틀 매니저 충돌 목록에 남아, 네이티브 AI 가
-- 그쪽으로 질주하고 오토모 리시가 되당기는 진동을 만든다 (2026-08-17
-- 21:11 실측). 스톡 종료 API 두 개로 교전을 실제로 닫는다:
-- (1) PalBattleManager:RemoveEnemyActor_AllPlayer — 플레이어 측 충돌
--     목록에서 그 적을 제거해 SetHateEnemiesToOtomo 재동기화 고리를 끊고,
-- (2) 조이 컨트롤러 HateSystem 의 ChangeHate 음수 상쇄 — FindMostHateTarget
--     이 그 표적을 다시 고르지 않게 한다.
-- 표적당 세대별 1회만 시도한다. 실패해도 게임플레이는 계속된다.
function WeaponDirector:cut_far_target_aggro(target, trigger)
    local enemy = target and target.target
    if enemy == nil or target.target_address == nil then
        return false
    end
    if self.aggro_cut_generation ~= self.root.actor_generation then
        self.aggro_cut_generation = self.root.actor_generation
        self.aggro_cut_addresses = {}
    end
    if self.aggro_cut_addresses[target.target_address] == true then
        return false
    end
    self.aggro_cut_addresses[target.target_address] = true

    local actor = self.root.weapon_director_actor
    local battle_removed = false
    if actor ~= nil then
        local utility = self.ue:static_find(PAL_UTILITY_CDO)
        if utility.ok then
            local manager = self.ue:method_object(
                utility.value,
                "GetBattleManager",
                actor
            )
            if manager.ok then
                local removed = self.ue:method(
                    manager.value,
                    "RemoveEnemyActor_AllPlayer",
                    nil,
                    enemy,
                    BATTLE_FINISH_ESCAPE
                )
                battle_removed = removed.ok == true
            end
        end
    end

    local hate_cut = false
    if actor ~= nil then
        local controller = self.ue:method_object(actor, "GetController")
        if controller.ok then
            local hate = self.ue:method_object(
                controller.value,
                "GetHateSystem"
            )
            if hate.ok then
                local changed = self.ue:method(
                    hate.value,
                    "ChangeHate",
                    nil,
                    enemy,
                    -1000000.0
                )
                hate_cut = changed.ok == true
            end
        end
    end

    self.logger:emit("INFO", "ranged_aggro_cut", {
        battle_removed = battle_removed,
        distance_m = target.distance_m == nil and "unreadable"
            or math.floor(target.distance_m + 0.5),
        hate_cut = hate_cut,
        target_address = target.target_address,
        trigger = trigger or "unspecified",
    })
    return battle_removed or hate_cut
end

-- 하차 시점 진입점. 헬기 서비스가 하차 정규화에서 호출한다. 현재 선택된
-- 표적이 교전 반경 밖이면 즉시 끊는다. 캠프의 나머지 원거리 구성원은 AI 가
-- 재표적할 때마다 거리 게이트 경로가 이어서 끊는다.
function WeaponDirector:cut_far_target_aggro_after_dismount(trigger)
    local context = self:target_context({})
    if not context.ok or context.value == nil then
        return false
    end
    local target = context.value
    if target.target_present ~= true
        or target.distance_m == nil
        or target.distance_m <= MISSILE_MAX_TARGET_DISTANCE_M
    then
        return false
    end
    return self:cut_far_target_aggro(target, trigger or "dismount")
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
    director.native_missile_child_terminated = false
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
    director.native_missile_child_terminated = false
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
    local requested_weapon = director.requested_weapon
    local preparation = self.preparation:cancel(reason)
    local recovering = self:transition(S.RECOVERING, reason)
    self:finish_action(terminal or "CANCELLED", reason)
    if block_target == true then
        director.blocked_reason = reason
        director.blocked_target_signature = target_signature(self.root)
        local clock = self:current_time()
        if clock.ok then
            director.missile_retry_ready_at =
                clock.value + MISSILE_FAILURE_RETRY_SECONDS
            self:update_cooldowns(clock.value)
        else
            -- A broken clock must not create another permanent latch. The
            -- next valid watchdog observation may recover immediately.
            director.missile_retry_ready_at = 0
            director.missile_retry_backoff_remaining_seconds = 0
        end
        self.logger:emit("WARN", "weapon_target_blocked_with_backoff", {
            backoff_seconds = MISSILE_FAILURE_RETRY_SECONDS,
            reason = reason,
            requested_weapon = requested_weapon or "none",
            target_signature = director.blocked_target_signature,
        })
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
        local shots_fired = self.ue:member(
            shooter_ref.object,
            "SalvoShotsFired_Zoe",
            valid_bullet_count
        )
        local awaiting_shot = self.ue:member(
            shooter_ref.object,
            "bSalvoAwaitingShot_Zoe",
            exact_boolean
        )
        local salvo_failed = self.ue:member(
            shooter_ref.object,
            "bSalvoFailed_Zoe",
            exact_boolean
        )
        if not salvo_active.ok or not salvo_remaining.ok
            or not shots_fired.ok or not awaiting_shot.ok
            or not salvo_failed.ok
        then
            return Result.err(
                "generated_weapon_salvo_blueprint_unavailable",
                tostring(salvo_active.message or salvo_active.code)
                    .. "|" .. tostring(salvo_remaining.message
                        or salvo_remaining.code)
                    .. "|" .. tostring(shots_fired.message
                        or shots_fired.code)
                    .. "|" .. tostring(awaiting_shot.message
                        or awaiting_shot.code)
                    .. "|" .. tostring(salvo_failed.message
                        or salvo_failed.code),
                "generated_weapon_salvo"
            )
        end
        self.logger:emit("INFO", "generated_weapon_salvo_blueprint_ready", {
            interval_seconds = 0.65,
            requested_weapon = requested_weapon,
            salvo_rounds = 4,
            weapon_address = shooter_ref.address or "none",
        })
        return Result.ok({
            magazine_size = 4,
            remaining_bullets = salvo_remaining.value,
            shots_fired = shots_fired.value,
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

function WeaponDirector:terminate_native_weapon_use_child(context, target)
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
    if not current_action.ok then
        return Result.ok(false, "native_weapon_child_unavailable",
            "terminate_native_weapon_child")
    end
    local current_description = self.ue:describe_object(current_action.value)
    local top_description = top_action.ok
        and self.ue:describe_object(top_action.value) or nil
    if top_description ~= nil
        and current_description.address == top_description.address
    then
        return Result.ok(false, "native_combat_parent_preserved",
            "terminate_native_weapon_child")
    end
    local description_text = string.lower(
        tostring(current_description.class) .. "|"
            .. tostring(current_description.full_name)
    )
    if description_text:find("npcaction_weaponuse", 1, true) == nil
        and description_text:find("npcaction_weapon_use", 1, true) == nil
    then
        return Result.ok(false, "non_weapon_child_preserved",
            "terminate_native_weapon_child")
    end
    local current_class = self.ue:method_object(
        current_action.value,
        "GetClass"
    )
    if not current_class.ok then
        return current_class
    end
    local terminated = self.ue:method(
        action_component.value,
        "TerminateCurrentActionByClass",
        nil,
        current_class.value
    )
    if not terminated.ok then
        return terminated
    end
    self.logger:emit("INFO", "missile_native_weapon_child_terminated", {
        action = current_description.full_name,
        preserved_top_action = top_description
            and top_description.full_name or "unavailable",
        target_address = target.target_address or "none",
    })
    return Result.ok(true, "native_weapon_child_terminated",
        "terminate_native_weapon_child")
end

function WeaponDirector:restart_native_assault_combat(
    context,
    target,
    shooter_ref,
    shooter_component,
    options
)
    -- 살보 창이 어떤 이유로 끝났든(정상 소진·실패) 소총 복원은 반드시
    -- 이 경로를 지나므로, AI 전투 정지를 여기서 무조건 푼다.
    self:resume_native_combat_after_salvo("assault_combat_restart")
    local settings = options or {}
    local event_prefix = settings.event_prefix or "assault_rifle"
    local reload_empty_weapon = settings.reload_empty_weapon ~= false
    local restart_key = settings.restart_key
        or ASSAULT_COMBAT_RESTART_KEY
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
            event_prefix .. "_stale_child_action_terminated",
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
            event_prefix .. "_shooter_component_missing",
            "captured Shooter component is unavailable",
            "assault_combat_restart"
        )
    end

    if not top_action.ok then
        self.logger:result(
            "WARN",
            event_prefix .. "_top_combat_action_unavailable",
            top_action,
            { weapon_address = shooter_ref.address or "none" }
        )
    end

    if target.target == nil then
        self.logger:emit("INFO", event_prefix .. "_restored_without_target", {
            native_weapon_action_requested = false,
            weapon_address = shooter_ref.address or "none",
        })
        return Result.ok(
            true,
            event_prefix .. "_restored_without_target",
            "assault_combat_restart"
        )
    end

    local restart_token = self.root:make_token(
        self.root:next_action_id()
    )
    local scheduled = self.root.actions:schedule(
        restart_key,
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
                    event_prefix .. "_combat_resume_failed_native_fallback",
                    resumed,
                    { weapon_address = shooter_ref.address or "none" }
                )
                return resumed
            end

            -- PalShooterComponent.OnStartOwnerAction expects PalActionBase,
            -- not the PalAIActionCombat_Standard parent.  Let that living
            -- combat parent select and start its normal owner action instead;
            -- BP_NPCAction_WeaponUse then owns aiming, reload and firing.
            local native_weapon_action_requested = false
            if top_action.ok then
                local target_set = self.ue:method(
                    top_action.value,
                    "SetTargetAndNextAction",
                    nil,
                    target.target
                )
                local actor_action_component = self.ue:method_object(
                    top_action.value,
                    "GetActorActionComponentRef"
                )
                if target_set.ok and actor_action_component.ok then
                    local action_started = self.ue:method(
                        top_action.value,
                        "StartNextAction_Event",
                        nil,
                        actor_action_component.value
                    )
                    if action_started.ok then
                        native_weapon_action_requested = true
                        self.logger:emit(
                            "INFO",
                            event_prefix .. "_native_weapon_action_requested",
                            {
                                action = top_description.full_name,
                                route = "PalAIActionCombatBase."
                                    .. "SetTargetAndNextAction+"
                                    .. "StartNextAction_Event",
                                target_address = target.target_address,
                                weapon_address = shooter_ref.address or "none",
                            }
                        )
                    else
                        self.logger:result(
                            "WARN",
                            event_prefix .. "_native_weapon_action_start_failed",
                            action_started,
                            { weapon_address = shooter_ref.address or "none" }
                        )
                    end
                else
                    if not target_set.ok then
                        self.logger:result(
                            "WARN",
                            event_prefix .. "_native_next_action_selection_failed",
                            target_set,
                            { weapon_address = shooter_ref.address or "none" }
                        )
                    end
                    if not actor_action_component.ok then
                        self.logger:result(
                            "WARN",
                            event_prefix .. "_actor_action_component_unavailable",
                            actor_action_component,
                            { weapon_address = shooter_ref.address or "none" }
                        )
                    end
                end
            end

            -- A generated NPC rifle starts empty.  Ask for reload only after
            -- the native owner action exists, and at most once per restore.
            local reload_requested = false
            if reload_empty_weapon then
                local remaining = self.ue:method(
                    shooter_ref.object,
                    "GetRemainBulletCount",
                    valid_bullet_count
                )
                if remaining.ok and remaining.value == 0 then
                    local reloading = self.ue:method(
                        shooter_component,
                        "IsReloading",
                        exact_boolean
                    )
                    if reloading.ok and reloading.value == false then
                        -- 빈 소총 + 재장전 애니메이션(수 초) 동안 NPC AI 는
                        -- 근접(주먹질)으로 폴백하고, 전투 압박으로 재장전이
                        -- 끊기면 그 상태가 지속된다 (2026-08-17 17:07 로그:
                        -- after_bullets=0 → 주먹질 보고). NPC 무기는 소비할
                        -- 인벤토리 탄이 없으므로 즉시 장전 경로로 채운다.
                        -- 실패 시에만 종전 애니메이션 장전으로 폴백한다.
                        -- dynamicData 는 무기의 실제 ownWeaponDynamicData 를
                        -- 넘긴다. nil 이면 네이티브가 채울 대상이 없어
                        -- 사실상 no-op 였다 (2026-08-17 19:42 조사).
                        local dynamic_data = nil
                        pcall(function()
                            dynamic_data =
                                shooter_ref.object.ownWeaponDynamicData
                        end)
                        local reload = self.ue:method(
                            shooter_component,
                            "ReloadWeaponImmediate_ToServer",
                            nil,
                            0,
                            dynamic_data
                        )
                        local reload_route =
                            "PalShooterComponent.ReloadWeaponImmediate_ToServer"
                        if not reload.ok then
                            reload = self.ue:method(
                                shooter_component,
                                "ReloadWeapon",
                                nil
                            )
                            reload_route = "PalShooterComponent.ReloadWeapon"
                        end
                        if reload.ok then
                            reload_requested = true
                            self.logger:emit(
                                "INFO",
                                event_prefix
                                    .. "_native_reload_requested_after_action_start",
                                {
                                    remaining_bullets = remaining.value,
                                    route = reload_route,
                                    weapon_address = shooter_ref.address or "none",
                                }
                            )
                        else
                            self.logger:result(
                                "WARN",
                                event_prefix .. "_native_reload_request_failed",
                                reload,
                                { weapon_address = shooter_ref.address or "none" }
                            )
                        end
                    end
                end
            end
            self.logger:emit("INFO", event_prefix .. "_combat_resumed", {
                action = top_description ~= nil
                    and top_description.full_name or "unavailable",
                native_weapon_action_requested =
                    native_weapon_action_requested,
                reload_requested = reload_requested,
                route = "BP_MonsterAIController_Otomo.AttackForEnemy+"
                    .. "PalAIActionCombatBase.StartNextAction_Event",
                target_address = target.target_address,
                weapon_address = shooter_ref.address or "none",
            })
            return Result.ok(
                true,
                event_prefix .. "_combat_resumed",
                "assault_combat_restart"
            )
        end
    )
    if scheduled.ok then
        self.logger:emit("INFO", event_prefix .. "_combat_restart_scheduled", {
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
    if director.requested_weapon == MISSILE
        and self.root.dodge_counter_service ~= nil
        and self.root.dodge_counter_service:is_rolling()
    then
        return Result.ok(
            false,
            "missile_transition_paused_for_dodge",
            "director_action"
        )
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
        if director.native_missile_child_terminated ~= true then
            local terminated = self:terminate_native_weapon_use_child(
                context,
                target
            )
            if not terminated.ok then
                self:cancel_action(
                    "NATIVE_WEAPON_CHILD_TERMINATION_FAILED",
                    true,
                    "FAILED"
                )
                return Result.ok(false,
                    "native_weapon_child_termination_failed",
                    "director_action")
            end
            director.native_missile_child_terminated = true
        end
    elseif weapon_context.busy == true
        and not (
            director.requested_weapon == W.ASSAULT_RIFLE
            and weapon_context.current_identity == ID.MISSILE_LAUNCHER
            and weapon_context.shooting ~= true
            and weapon_context.reloading == true
        )
    then
        return Result.ok(
            false,
            "director_action_waiting_for_quiet",
            "director_action"
        )
    elseif director.requested_weapon == W.ASSAULT_RIFLE
        and weapon_context.current_identity == ID.MISSILE_LAUNCHER
        and weapon_context.shooting ~= true
        and weapon_context.reloading == true
    then
        self.logger:emit("INFO", "missile_reload_interrupted_for_restore", {
            requested_weapon = director.requested_weapon,
            target_address = target.target_address,
        })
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
        director.native_missile_initial_bullets = MISSILE_SHOTS_REQUIRED
        director.native_missile_last_bullets = nil
        director.native_missile_shots_fired = 0
        director.native_missile_salvo_failed = false
        director.native_missile_target_address = target.target_address
        director.native_missile_target_presence_epoch =
            target.target_presence_epoch
        director.native_missile_weapon_address = missile_weapon_address
        ready = self:transition(
            S.MISSILE_LAUNCHER_READY,
            "weapon_blueprint_salvo_ready",
            {
                current_weapon = requested,
                initial_bullets = initial_missile_bullets,
                expected_bullets = 4,
                firing_owner = "WEAPON_BLUEPRINT",
                magazine_size = loaded.value.magazine_size,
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
        local started = self:start_native_missile_salvo(
            shooter_ref,
            equipped_shooter_component,
            context
        )
        if not started.ok then
            director.native_missile_last_bullets =
                MISSILE_SHOTS_REQUIRED
            director.native_missile_salvo_failed = true
            director.native_missile_failure_reason = started.code
            self.logger:result(
                "ERROR",
                "native_missile_salvo_start_failed",
                started,
                { weapon_address = missile_weapon_address }
            )
            return ready
        end
        self.logger:emit("INFO", "native_missile_salvo_started_after_equip", {
            completion_boundary = "PalShooterComponent.OnShootBullet",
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
    if director.native_missile_salvo_failed == true then
        return Result.err(
            "weapon_blueprint_salvo_failed",
            "native actual-shot controller failed after "
                .. tostring(director.native_missile_shots_fired or 0)
                .. " actual shot(s): "
                .. tostring(director.native_missile_failure_reason or "UNKNOWN"),
            "weapon_blueprint_salvo"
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
    local shots_fired = self.ue:member(
        shooter_ref.value.object,
        "SalvoShotsFired_Zoe",
        valid_bullet_count
    )
    local awaiting_shot = self.ue:member(
        shooter_ref.value.object,
        "bSalvoAwaitingShot_Zoe",
        exact_boolean
    )
    local failed = self.ue:member(
        shooter_ref.value.object,
        "bSalvoFailed_Zoe",
        exact_boolean
    )
    if not active.ok or not remaining.ok or not shots_fired.ok
        or not awaiting_shot.ok or not failed.ok
    then
        return Result.err(
            "weapon_blueprint_salvo_state_unavailable",
            tostring(active.message or active.code)
                .. "|" .. tostring(remaining.message or remaining.code)
                .. "|" .. tostring(shots_fired.message
                    or shots_fired.code)
                .. "|" .. tostring(awaiting_shot.message
                    or awaiting_shot.code)
                .. "|" .. tostring(failed.message or failed.code),
            "weapon_blueprint_salvo"
        )
    end
    local previous_shots_fired = director.native_missile_shots_fired
    director.native_missile_shots_fired = shots_fired.value
    director.native_missile_salvo_failed = failed.value
    if failed.value == true then
        return Result.err(
            "weapon_blueprint_salvo_failed",
            "Blueprint reported a bounded salvo failure after "
                .. tostring(shots_fired.value) .. " actual shot(s)",
            "weapon_blueprint_salvo",
            {
                active = active.value,
                awaiting_shot = awaiting_shot.value,
                remaining = remaining.value,
                shots_fired = shots_fired.value,
                weapon_address = address,
            }
        )
    end
    local complete = shots_fired.value == 4
        and remaining.value == 0
        and active.value == false
        and awaiting_shot.value == false
    if complete then
        director.native_missile_last_bullets = 0
        return Result.ok(
            0,
            "weapon_blueprint_salvo_completed",
            "weapon_blueprint_salvo",
            { shots_fired = shots_fired.value }
        )
    end
    if active.value == true or remaining.value > 0
        or awaiting_shot.value == true
        or director.native_missile_last_bullets ~= nil
    then
        if director.native_missile_last_bullets ~= remaining.value
            or previous_shots_fired ~= shots_fired.value
        then
            self.logger:emit("INFO", "weapon_blueprint_salvo_changed", {
                active = active.value,
                awaiting_shot = awaiting_shot.value,
                remaining_bullets = remaining.value,
                shots_fired = shots_fired.value,
                weapon_address = address,
            })
        end
        director.native_missile_last_bullets = remaining.value
        return Result.ok(
            math.max(1, remaining.value),
            "weapon_blueprint_salvo_active",
            "weapon_blueprint_salvo"
        )
    end
    if director.native_missile_last_bullets == nil then
        return Result.ok(
            1,
            "weapon_blueprint_salvo_waiting_for_trigger",
            "weapon_blueprint_salvo"
        )
    end
    return Result.ok(1, "weapon_blueprint_salvo_not_started",
        "weapon_blueprint_salvo")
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
        -- 발사 중인 블루프린트 연발은 Lua 가 물리적으로 멈출 수 없다.
        -- 여기서 살보 기록을 지우면 (1) 남은 탄이 추적 없이 계속 나가
        -- 소총 복원 후에도 미사일이 날아가고 (2) 소환 플랩 직후 고아
        -- 복원·신규 예약이 겹쳐 4발 초과가 된다 (2026-08-17 보고).
        -- 기록과 타이머를 유지해 플랩을 넘겨 완주를 추적하고, 실제
        -- 회수로 무기가 사라지면 기존 살보 실패 경로가 정리한다.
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
        -- 소환 플랩(1초 주기 재소환)마다 초기 쿨다운을 다시 걸면 미사일이
        -- 계속 굶는다. 아직 만료되지 않은 쿨다운은 플랩을 넘어 유지하고,
        -- 만료되었거나 최초 소환일 때만 초기 쿨다운을 건다.
        local ready_at = tonumber(director.missile_ready_at) or 0
        if ready_at > now then
            self:update_cooldowns(now)
        else
            local initial_cooldown = self:start_cooldown(
                MISSILE,
                now,
                "ZOE_DEPLOYED_DEFAULT_ASSAULT_RIFLE",
                TacticalWeaponPolicy.DEFAULTS.missile_initial_cooldown_seconds
            )
            if not initial_cooldown.ok then
                return initial_cooldown
            end
        end
    else
        self:update_cooldowns(now)
    end

    -- 워치독: 살보 창이 닫혔는데 AI 전투 정지가 남아 있으면 회수한다.
    -- 정상 경로(소총 복원·헬기 유예)가 이미 풀었으면 무비용 no-op.
    if director.native_combat_suspended == true
        and not self:launcher_phase_active()
    then
        self:resume_native_combat_after_salvo("phase_closed_watchdog")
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
        -- 표적이 방금 죽거나 교체되는 순간의 일시적 무효(invalid·주소
        -- 불안정·세대 불일치)는 관찰자가 다음 틱에 새 표적을 고르면 바로
        -- 회복된다. 진행 중 액션이 없다면 15초 BLOCKED 백오프 대신 이번
        -- 관찰만 건너뛴다 (2026-08-18 23:19 로그: 장기 전투 중
        -- director_target_invalid → BLOCKED 로 미사일 공백 발생).
        if director.action_id == nil
            and (target_result.code == "director_target_invalid"
                or target_result.code == "director_target_changed"
                or target_result.code == "stale_target_generation")
        then
            return Result.ok(
                false,
                target_result.code,
                "director_observe_target_churn"
            )
        end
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

    local weapon_context = self.preparation:inspect_context(context.zoe_actor)
    if not weapon_context.ok then
        local record = self.native_salvo
        if director.action_id == nil
            and director.state == S.MISSILE_LAUNCHER_READY
            and self:native_salvo_current(record)
        then
            return self:fail_native_missile_salvo(
                record,
                "NATIVE_MISSILE_WEAPON_REFERENCE_CHANGED"
            )
        end
        if director.action_id ~= nil then
            self:cancel_action(weapon_context.code, true)
        end
        return self:transition(S.BLOCKED, weapon_context.code)
    end

    if director.action_id == nil
        and director.state == S.MISSILE_LAUNCHER_READY
    then
        local record = self.native_salvo
        local forced_failure_reason = nil
        if self:native_salvo_current(record)
            and weapon_context.value.current_identity
                ~= ID.MISSILE_LAUNCHER
        then
            forced_failure_reason =
                "NATIVE_MISSILE_WEAPON_REFERENCE_CHANGED"
            self:fail_native_missile_salvo(record, forced_failure_reason)
        elseif self:native_salvo_current(record)
            and weapon_context.value.reloading == true
        then
            forced_failure_reason = "UNEXPECTED_NATIVE_RELOAD_DURING_SALVO"
            self:fail_native_missile_salvo(record, forced_failure_reason)
        end
        local magazine = nil
        if forced_failure_reason ~= nil then
            magazine = Result.err(
                "weapon_blueprint_salvo_failed",
                forced_failure_reason,
                "weapon_blueprint_salvo"
            )
        elseif type(record) == "table" and record.failed == true then
            magazine = Result.err(
                "weapon_blueprint_salvo_failed",
                record.failure_reason or "NATIVE_SALVO_FAILED",
                "weapon_blueprint_salvo"
            )
        elseif director.native_missile_salvo_failed == true then
            magazine = Result.err(
                "weapon_blueprint_salvo_failed",
                director.native_missile_failure_reason
                    or "NATIVE_SALVO_FAILED",
                "weapon_blueprint_salvo"
            )
        elseif type(record) == "table" and record.completed == true then
            magazine = Result.ok(
                0,
                "four_actual_missile_shots_completed",
                "weapon_blueprint_salvo"
            )
        elseif type(record) ~= "table"
            and director.native_missile_terminal_status == "COMPLETED"
            and director.native_missile_terminal_address ~= nil
            and director.native_missile_terminal_address ==
                director.native_missile_weapon_address
        then
            -- A completed record is retired on its first terminal observe.
            -- If assault restoration was held by a dodge, later event wakes
            -- must continue from that recorded edge instead of treating the
            -- absent record as an active burst forever.
            magazine = Result.ok(
                0,
                "four_actual_missile_shots_already_reported",
                "weapon_blueprint_salvo"
            )
        else
            return Result.ok(
                false,
                "weapon_event_driven_missile_salvo_active",
                "director_observe"
            )
        end
        local weapon_salvo_failed = not magazine.ok
            and magazine.code == "weapon_blueprint_salvo_failed"
        if not magazine.ok and not weapon_salvo_failed then
            return magazine
        end
        local weapon_salvo_complete = magazine.ok and magazine.value == 0
        -- The launcher owns one atomic four-shot sequence.  Once its trigger
        -- has been accepted, transient target/action loss must not destroy the
        -- launcher actor and cancel the remaining delayed shots.
        if not weapon_salvo_complete and not weapon_salvo_failed then
            return Result.ok(
                false,
                "weapon_blueprint_running_missile_salvo",
                "director_observe"
            )
        end
        local terminal_address = director.native_missile_weapon_address
        local terminal_status = weapon_salvo_failed and "FAILED" or "COMPLETED"
        local terminal_already_reported = terminal_address ~= nil
            and director.native_missile_terminal_address == terminal_address
            and director.native_missile_terminal_status == terminal_status
        if not terminal_already_reported then
            -- Record the terminal edge before cooldown/logging.  Completion can
            -- be observed again while assault restore is deferred by a roll;
            -- this makes that re-entrant window idempotent without touching the
            -- live launcher or cancelling the roll.
            director.native_missile_terminal_address = terminal_address
            director.native_missile_terminal_status = terminal_status
        end
        if weapon_salvo_failed and not terminal_already_reported then
            director.missile_failed_target_address =
                director.native_missile_target_address
            director.missile_failed_target_presence_epoch =
                director.native_missile_target_presence_epoch
            director.missile_failed_target_epoch =
                self.root.combat and self.root.combat.target_epoch or nil
            local cooldown = self:start_cooldown(
                MISSILE,
                now,
                "WEAPON_SALVO_FAILED_RECOVERY"
            )
            if not cooldown.ok then
                return cooldown
            end
            self.logger:result("ERROR", "weapon_blueprint_salvo_failed", {
                ok = false,
                code = magazine.code,
                message = magazine.message,
                operation = magazine.operation,
            }, {
                actual_shots = director.native_missile_shots_fired or 0,
                false_success_prevented = true,
                restore_weapon = W.ASSAULT_RIFLE,
                weapon_address = director.native_missile_weapon_address,
            })
        elseif not weapon_salvo_failed and not terminal_already_reported then
            director.missile_completed_target_address =
                director.native_missile_target_address
            director.missile_completed_target_presence_epoch =
                director.native_missile_target_presence_epoch
            local cooldown = self:start_cooldown(
                MISSILE,
                now,
                "WEAPON_SALVO_COMPLETED"
            )
            if not cooldown.ok then
                return cooldown
            end
            self.logger:emit("INFO", "weapon_blueprint_salvo_completed", {
                completion_reason = "FOUR_ACTUAL_SHOTS_COMPLETED",
                cooldown_seconds = cooldown.value,
                initial_bullets = director.native_missile_initial_bullets,
                remaining_bullets = magazine.value,
                shots_fired = director.native_missile_shots_fired,
                restore_weapon = W.ASSAULT_RIFLE,
                weapon_address = director.native_missile_weapon_address,
            })
        end
        self:retire_native_missile_salvo(
            weapon_salvo_failed and "salvo_failed_observed"
                or "salvo_completed_observed"
        )
    end
    if director.action_id ~= nil then
        return self:process_action(context, target, weapon_context.value)
    end
    local current_weapon = weapon_name(
        weapon_context.value.current_identity,
        weapon_context.value.shooter.status
    )
    director.launcher_equipped = current_weapon == W.MISSILE_LAUNCHER
    -- 소환 플랩(네이티브 OnChangeOtomoActive 가 1초 주기로 뒤집히는
    -- 상황)이 살보 복원 타이밍을 끊으면 MISSILE_LAUNCHER_READY 상태는
    -- 사라지고 런처만 장착된 채 남는다. 활성 액션도 살보도 없이 런처가
    -- 관찰되면 상태와 무관하게 소총 복원으로 회수한다. 이게 없으면
    -- 헬기 탑승이 소총을 영원히 기다리다 접근 타임아웃으로 소멸한다
    -- (2026-08-17 INFO 진단, docs/02 참조).
    local restore_assault = director.state == S.MISSILE_LAUNCHER_READY
        or (current_weapon == W.MISSILE_LAUNCHER
            and director.action_id == nil
            and self.native_salvo == nil)
    if not restore_assault then
        local automatic_target_ready =
            (director.state == S.EVALUATING
                or director.state == S.WAITING_FOR_STABLE_CONTEXT
                or director.state == S.BLOCKED)
            and target.target_present == true
            and target.target_verdict == "ALLOW"
            and target.hostile == true
            and target.friendly == false
            and target.neutral == false
            and target.unknown == false
            and target.alive == true
            and target.stable == true
        if automatic_target_ready then
            return self:reserve_automatic_missile(context)
        end
        return Result.ok(
            false,
            "director_waiting_for_valid_automatic_missile_target",
            "director_observe"
        )
    end
    if current_weapon == W.ASSAULT_RIFLE then
        return self:transition(
            S.EVALUATING,
            "native_assault_rifle_already_restored"
        )
    end
    if self.root.dodge_counter_service ~= nil
        and self.root.dodge_counter_service:is_rolling()
    then
        return Result.ok(
            false,
            "assault_restore_deferred_until_dodge_end",
            "director_observe"
        )
    end
    -- 미사일 준비가 실패(BLOCKED/RECOVERING 백오프)한 채 런처만 남으면
    -- 그 상태에서 ACTION_ACTIVE 로 바로 갈 수 없어(불법 전이) 소총 복원이
    -- 조용히 매번 실패한다. 세션 중에는 신규 예약이 금지라 BLOCKED 를
    -- 풀 계기도 없어 탑승 게이트가 런처를 무한 대기한다 (2026-08-17
    -- 21:26 로그: EQUIP_VERIFICATION_BOUNDARY → BLOCKED → 탑승 정지 +
    -- 발사 불능 런처의 맨손 근접 폴백). 합법 경유지로 먼저 내린다.
    if director.state == S.BLOCKED or director.state == S.RECOVERING then
        local recovered = self:transition(
            S.EVALUATING,
            "launcher_restore_from_" .. string.lower(director.state)
        )
        if not recovered.ok then
            return recovered
        end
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
    self:retire_native_missile_salvo(reason or "director_clear")
    if self.root.actions ~= nil then
        self.root.actions:cancel(
            MISSILE_COOLDOWN_WAKE_KEY,
            reason or "director_clear"
        )
    end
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
    director.native_missile_shots_fired = nil
    director.native_missile_salvo_failed = false
    director.native_missile_failure_reason = nil
    director.native_missile_dodge_pauses = 0
    director.native_missile_dodge_resumes = 0
    director.native_missile_retry_count = 0
    director.native_missile_target_address = nil
    director.native_missile_target_presence_epoch = nil
    director.native_missile_terminal_address = nil
    director.native_missile_terminal_status = nil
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
