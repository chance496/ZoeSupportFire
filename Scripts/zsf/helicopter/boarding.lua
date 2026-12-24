-- Calling the helicopter, its approach and getting on.
local Result = require("zsf.result")
local Constants = require("zsf.helicopter.constants")
local Support = require("zsf.helicopter.support")
local CONFIG, FLIGHT_MODE = Constants.CONFIG, Constants.FLIGHT_MODE
local PLAYER_VISUAL_RESTORE_KEY = Constants.PLAYER_VISUAL_RESTORE_KEY
local STATES = Constants.STATES
local ZOE_VISUAL_RESTORE_KEY = Constants.ZOE_VISUAL_RESTORE_KEY
local add, comparable_text = Support.add, Support.comparable_text
local distance, log_enabled = Support.distance, Support.log_enabled
local reflected_value_text = Support.reflected_value_text
local subtract, unwrap = Support.subtract, Support.unwrap

local Boarding = {}

local NATIVE_BRIDGE_READY_LATCH = "ZSF_NativeBridgeReadyLatched"

function Boarding:entry_location()
    local location = self:get_location(self.player)
    if location == nil then
        return nil
    end
    local yaw = math.rad(self:view_yaw())
    return {
        X = location.X - math.cos(yaw) * CONFIG.entry_distance,
        Y = location.Y - math.sin(yaw) * CONFIG.entry_distance,
        Z = location.Z + CONFIG.entry_height,
    }
end

function Boarding:boarding_location()
    local location = self:get_location(self.player)
    if location == nil then
        return nil
    end
    location.Z = location.Z + CONFIG.boarding_height
    return location
end

function Boarding:proxy_rotation()
    return { Pitch = 0.0, Yaw = self:view_yaw(), Roll = 0.0 }
end

function Boarding:clearance_available(location)
    if location == nil then
        return false
    end
    local system = self:kismet_system_default()
    if not self:is_valid(system) then
        self.logger:emit("WARN", "helicopter_clearance_query_unavailable", {
            reason = "kismet_system_unavailable",
            fallback = "fail_open",
        })
        return true
    end

    local radius = CONFIG.clearance_radius
    local half_height = CONFIG.clearance_half_height
    local capsule = self:capsule_component(self.zoe)
    if self:is_valid(capsule) then
        pcall(function()
            radius = math.max(radius, capsule:GetScaledCapsuleRadius())
            half_height = math.max(
                half_height,
                capsule:GetScaledCapsuleHalfHeight()
            )
        end)
    end

    local ignored = {}
    for _, actor in ipairs({ self.player, self.zoe, self.controller_actor }) do
        if self:is_valid(actor) then
            table.insert(ignored, actor)
        end
    end
    local out_hit = {}
    local queried, blocked = pcall(function()
        return system:CapsuleTraceSingle(
            self.player,
            location,
            add(location, { X = 0.0, Y = 0.0, Z = 1.0 }),
            radius,
            half_height,
            0,
            false,
            ignored,
            0,
            out_hit,
            true,
            { R = 0, G = 255, B = 0, A = 255 },
            { R = 255, G = 0, B = 0, A = 255 },
            0.0
        )
    end)
    if not queried or type(blocked) ~= "boolean" then
        self.logger:emit("WARN", "helicopter_clearance_query_unavailable", {
            reason = "capsule_trace_dispatch_failed",
            fallback = "fail_open",
        })
        return true
    end
    return blocked ~= true
end

function Boarding:boarding_candidates(base)
    if base == nil then
        return {}
    end
    local yaw = math.rad(self:view_yaw())
    local forward = { X = math.cos(yaw), Y = math.sin(yaw), Z = 0.0 }
    local right = { X = -math.sin(yaw), Y = math.cos(yaw), Z = 0.0 }
    local offset = CONFIG.boarding_search_offset
    local height = CONFIG.boarding_search_height_step
    local function at(forward_scale, right_scale, height_scale)
        return {
            X = base.X + forward.X * offset * forward_scale
                + right.X * offset * right_scale,
            Y = base.Y + forward.Y * offset * forward_scale
                + right.Y * offset * right_scale,
            Z = base.Z + height * height_scale,
        }
    end
    -- Prefer a vertical correction so the helicopter still boards over the
    -- player. If a cliff or overhang blocks that volume, try nearby airspace
    -- in view-relative directions instead of rejecting the skill outright.
    return {
        at(0.0, 0.0, 0.0),
        at(0.0, 0.0, 1.0),
        at(-1.0, 0.0, 0.5),
        at(0.0, 1.0, 0.5),
        at(0.0, -1.0, 0.5),
        at(1.0, 0.0, 0.5),
        at(-1.0, 1.0, 1.0),
        at(-1.0, -1.0, 1.0),
        at(1.0, 1.0, 1.0),
        at(1.0, -1.0, 1.0),
        at(0.0, 0.0, 2.0),
    }
end

function Boarding:resolve_boarding_location(base)
    for index, candidate in ipairs(self:boarding_candidates(base)) do
        if self:clearance_available(candidate) then
            self.logger:emit("INFO", "helicopter_boarding_clearance_selected", {
                candidate_index = index,
                offset_distance = math.floor(distance(base, candidate) + 0.5),
            })
            return candidate
        end
    end
    return nil
end

function Boarding:spawn_session()
    local root_state = self.root.helicopter
    root_state.summon_attempts = root_state.summon_attempts + 1
    if self.recalled == true
        or self.retiring == true
        or self.proxy_cleanup_pending == true
        or self.dismount_contained == true
        or self.visual_restore_blocked == true
        or self.player_visual_restore_snapshot ~= nil
        or self.zoe_visual_restore_snapshot ~= nil
        or self.mounted_machinegun_component ~= nil
        or self.mounted_machinegun_aim_mesh ~= nil
    then
        return Result.err(
            "previous_dismount_cleanup_pending",
            "a prior helicopter session has not completed visual cleanup",
            "helicopter_summon"
        )
    end
    if not self:is_local_authority() then
        return Result.err(
            "remote_client_unsupported",
            "helicopter mounting is local-host only",
            "helicopter_summon"
        )
    end
    self.proxy_class = self:ensure_proxy_class()
    if not self:is_valid(self.proxy_class) then
        return Result.err(
            "class_load_failed",
            "visual proxy Blueprint class is unavailable",
            "helicopter_summon"
        )
    end
    local entry = self:entry_location()
    local requested_boarding = self:boarding_location()
    if entry == nil or requested_boarding == nil then
        return Result.err(
            "helicopter_location_unavailable",
            "entry=" .. tostring(entry ~= nil)
                .. ", boarding=" .. tostring(requested_boarding ~= nil),
            "helicopter_summon"
        )
    end
    -- The approach actor is intentionally collisionless, so an overlap probe
    -- must not veto the summon before it can reach the player. Keep the exact
    -- player-overhead point as the destination and perform the real clearance
    -- check only when collision is about to be restored.
    local boarding = requested_boarding
    self.boarding_destination = boarding
    self.boarding_weapon_wait_signature = nil

    self.session_token = self:make_session_token()
    self.session_deployment_serial = self.root.deployment_serial
    self.clearance_repositioned = false
    local spawned = self:spawn_actor(
        self.proxy_class,
        entry,
        self:proxy_rotation(),
        self.session_token
    )
    if not spawned.ok then
        self.logger:result("ERROR", "helicopter_proxy_spawn_failed", spawned)
        self.session_token = nil
        self.session_deployment_serial = nil
        return spawned
    end
    self.controller_actor = spawned.value
    self.helicopter_actor = self.controller_actor
    if not self:configure_proxy_actor(self.controller_actor) then
        self:finish_session("proxy_visual_setup_failed")
        return Result.err(
            "post_spawn_invalid",
            "visual proxy stock mesh or animation setup failed",
            "helicopter_summon"
        )
    end
    local propeller = self:start_propeller_sound(self.controller_actor)
    if not propeller.ok then
        -- Audio is presentation-only. Keep the summon usable while retaining
        -- an explicit diagnostic for a missing Wwise object or binding.
        self.logger:result(
            "WARN",
            "helicopter_propeller_start_failed",
            propeller,
            { gameplay_continues = true }
        )
    end
    local bound = pcall(function()
        self.controller_actor.SessionToken = self.session_token
        self.controller_actor.TargetActor = self.player
        self.controller_actor.MotionSourceActor = nil
        self.controller_actor.FlightMode = FLIGHT_MODE.APPROACH
        self.controller_actor.TargetHeight = CONFIG.boarding_height
        self.controller_actor.MoveSpeed = CONFIG.entry_speed
        self.controller_actor.ArrivalRadius = CONFIG.arrival_distance
        self.controller_actor.bArrived = false
        self.controller_actor.bFailed = false
        self.controller_actor.ApproachOffset = {
            X = 0.0,
            Y = 0.0,
            Z = 0.0,
        }
    end)
    if not bound then
        self:finish_session("proxy_session_bind_failed")
        return Result.err(
            "post_spawn_invalid",
            "visual proxy session binding failed",
            "helicopter_summon"
        )
    end
    -- Advance only after visual binding is verified, immediately before the
    -- session is published. Failed post-spawn setup must not retire callbacks
    -- from the still-current owner.
    self:hand_over_landing_assist()
    self.helicopter_session_serial =
        (self.helicopter_session_serial or 0) + 1
    root_state.summon_successes = root_state.summon_successes + 1
    local now = self:clock_now()
    self.approach_started_at = now
    self.last_tick_clock = now
    self.last_progress_at = now
    self.last_distance = nil
    self:set_bp_state(
        STATES.APPROACHING,
        "partner_skill_start"
    )
    self:bind_post_dismount_reboard_lease(self.session_token)
    return Result.ok(true, "helicopter_summoned", "helicopter_summon")
end

-- The ride never started. Always false, the result of boarding.
function Boarding:give_up_boarding(reason)
    self:put_passengers_back("rejected", reason)
    return false
end

-- The ride has started, but something it needs failed: the player gets off again.
function Boarding:break_off_ride(reason)
    self.dismount_next_state = STATES.ABSENT
    self:restore_passengers(reason)
    return false
end

function Boarding:seat_passengers()
    if not self:is_valid(self.player)
        or not self:is_valid(self.zoe)
        or not self:is_valid(self.controller_actor)
    then
        return self:give_up_boarding("somebody_is_missing")
    end
    if self:is_zoe_knocked_out() then
        return self:give_up_boarding("zoe_is_knocked_out")
    end
    local rider, marker, static_parameter = self:ride_components()
    local zoe_movement = self:movement_component(self.zoe)
    if not self:is_valid(rider)
        or not self:is_valid(marker)
        or not self:is_valid(static_parameter)
        or not self:is_valid(zoe_movement)
    then
        return self:give_up_boarding("no_seat")
    end
    local mount_location = self:get_location(self.controller_actor)
    local mount_rotation = self:get_rotation(self.controller_actor)
        or { Pitch = 0.0, Yaw = self:view_yaw(), Roll = 0.0 }
    local pending_player_visual = self.player_visual_restore_snapshot
    local pending_zoe_visual = self.zoe_visual_restore_snapshot
    if type(pending_player_visual) == "table" then
        self:restore_expected_character_visual(pending_player_visual)
        if not self:character_visual_matches(pending_player_visual) then
            self.visual_restore_blocked = true
            return self:give_up_boarding("player_still_unseen")
        end
    end
    if type(pending_zoe_visual) == "table" then
        self:restore_expected_character_visual(pending_zoe_visual)
        if not self:character_visual_matches(pending_zoe_visual) then
            self.visual_restore_blocked = true
            return self:give_up_boarding("zoe_still_unseen")
        end
    end
    self.actions:cancel(PLAYER_VISUAL_RESTORE_KEY, "new_boarding_started")
    self.actions:cancel(ZOE_VISUAL_RESTORE_KEY, "new_boarding_started")
    self:retire_character_visual_restore_context(PLAYER_VISUAL_RESTORE_KEY)
    self:retire_character_visual_restore_context(ZOE_VISUAL_RESTORE_KEY)
    self.player_visual_restore_snapshot = nil
    self.zoe_visual_restore_snapshot = nil
    self.visual_restore_blocked = false
    self:snapshot_zoe_state()
    -- A trigger that her AI holds now would go on firing in the air.
    self:block_weapon("zoe", "boarding")
    if not self:preempt_zoe_character_action("pre_ride") then
        return self:give_up_boarding("zoe_is_busy")
    end
    -- Capture both actors before teleport or native Ride can alter render
    -- flags. The stock Pal return effect is deliberately not used for the
    -- human rider because it accepts Pal characters, not player characters.
    self.zoe_visual_snapshot = self:snapshot_character_visual(self.zoe)
    self.player_visual_snapshot = self:snapshot_character_visual(self.player)
    if mount_location == nil
        or not self:teleport(self.zoe, mount_location, mount_rotation)
        or not self:configure_zoe_as_flying_mount(zoe_movement, static_parameter)
    then
        return self:give_up_boarding("zoe_cannot_fly")
    end
    self:ignore_zoe_camera_collision()
    pcall(function()
        self.zoe:SetActorEnableCollision(true)
        self.zoe:SetActiveCollisionMovement(true)
        self.zoe:SetOtomoCollisionProfile(true)
        self.controller_actor:SetActorEnableCollision(false)
    end)
    if not self:attach_to_component(
        self.controller_actor,
        self:root_component(self.zoe)
    ) then
        return self:give_up_boarding("helicopter_not_attached")
    end
    -- Follow Zoe's location, but never inherit the Pal root's instantaneous
    -- native yaw. The proxy Blueprint is the only owner of helicopter yaw.
    pcall(function()
        local proxy_root = self:root_component(self.controller_actor)
        if self:is_valid(proxy_root) then
            proxy_root:SetAbsolute(false, true, false)
        end
    end)
    self:teleport(self.controller_actor, mount_location, mount_rotation)
    local ride_ok, mounted =
        self:call_with_native_ride_lifecycle_transition(function()
            return rider:Ride(marker, true)
        end)
    mounted = unwrap(mounted)
    local rider_check_ok, rider_riding = pcall(function()
        return unwrap(rider:IsRiding())
    end)
    local controller_check_ok, controller_riding = pcall(function()
        return unwrap(self.player_controller:IsRiding())
    end)
    local rider_observed = rider_check_ok and rider_riding == true
    local controller_observed = controller_check_ok and controller_riding == true
    -- Rider and controller can settle on different ticks, so confirm_boarding() waits for them.
    -- The ride is off only when the call failed or said no, and nobody sits there either.
    if (not ride_ok or mounted == false)
        and not rider_observed and not controller_observed
    then
        self.logger:emit("ERROR", "helicopter_native_ride_rejected", {
            ride_call_ok = ride_ok,
            ride_return = reflected_value_text(mounted),
        })
        return self:give_up_boarding("ride_rejected")
    end
    local damage_reaction_suppressed =
        self:acquire_mounted_damage_reaction_lease(zoe_movement)
    if not damage_reaction_suppressed then
        self.logger:emit("WARN", "helicopter_mounted_reaction_guard_partial", {
            gameplay_continues = true,
        })
    end
    -- Now, because her AI controller can only be found at this moment: from the next frame on
    -- she is under the player's controller.
    self:stop_component("ai_actions", "ride")
    if not self:apply_zoe_flight_tuning(zoe_movement) then
        self.logger:emit("ERROR", "helicopter_flight_tuning_failed", {})
        return self:break_off_ride("flight_tuning_failed")
    end
    local proxy_mounted = pcall(function()
        self.controller_actor.TargetActor = nil
        self.controller_actor.MotionSourceActor = self.zoe
        self.controller_actor.FlightMode = FLIGHT_MODE.MOUNTED
        self.controller_actor.bArrived = false
        self.controller_actor.bFailed = false
        self.controller_actor:SetActorEnableCollision(false)
        -- The live Actor Tick and SkeletalMesh Tick A/Bs both left the hitch
        -- unchanged. Keep the whole proxy visual path stock from this point.
        self.controller_actor:SetActorTickEnabled(true)
        self.helicopter_visual:SetComponentTickEnabled(true)
    end)
    if not proxy_mounted then
        return self:break_off_ride("visual_proxy_mount_failed")
    end
    -- Keep the native player/rider actor for input and camera ownership, but
    -- render none of its body, equipment or hand attachments while mounted.
    self:character_hidden(self.player, true, true)
    self:character_hidden(self.zoe, true, false)
    -- The game stops a body that nobody sees. Hers has to go on: when she is knocked out, the
    -- game puts her where her body falls to, and with a stopped one she shot up into the sky.
    pcall(function()
        self:get_property(self.zoe, "Mesh"):SetComponentTickEnabled(true)
    end)
    local camera_framing_applied = self:apply_mounted_camera_framing()
    local parameter = self:cached_parameter(self.zoe, "zoe_parameter")
    local bridge_ready = rawget(_G, NATIVE_BRIDGE_READY_LATCH) == true
    self.mounted_damage_mode = bridge_ready
        and "native_bridge" or "reflected_fallback"
    local mounted_receive_damage_rate = "<unchanged>"
    if self:is_valid(parameter) then
        pcall(function()
            self.zoe_receive_damage_rate_snapshot =
                parameter.AdditionalEnemyReceiveDamageRate
            if not bridge_ready then
                -- Fallback only. The native callback returns false for this
                -- session, so the two 50% paths can never stack.
                local values = self.root.user_config and self.root.user_config.values or {}
                parameter.AdditionalEnemyReceiveDamageRate =
                    1 - (tonumber(values.helicopter_zoe_damage_reduction) or 0.5)
            end
            mounted_receive_damage_rate =
                parameter.AdditionalEnemyReceiveDamageRate
        end)
    elseif not bridge_ready then
        self.mounted_damage_mode = "stock_unscaled"
        self.logger:emit("WARN", "helicopter_damage_fallback_unavailable", {})
    end
    local pending_serial = self.root.helicopter.mount_count + 1
    local session = {
        token = tostring(self.session_token) .. ":mount:" .. pending_serial,
        owner_session_token = tostring(self.session_token),
        phase = STATES.BOARDING,
        runtime_generation = self.root.runtime_generation,
        actor_generation = self.root.actor_generation,
        deployment_serial = self:session_deployment(),
        player_address = self:address(self.player),
        zoe_address = self:address(self.zoe),
        rider_address = self:address(rider),
        marker_address = self:address(marker),
        serial = pending_serial,
    }
    self.mounted_session = session
    local confirmation_started_at = self:clock_now()
    self.pending_boarding = {
        marker = marker,
        static_parameter = static_parameter,
        controller_observed = controller_observed,
        rider_observed = rider_observed,
        camera_framing_applied = camera_framing_applied,
        mounted_receive_damage_rate = mounted_receive_damage_rate,
        damage_reaction_suppressed = damage_reaction_suppressed,
        confirmation_attempts = 0,
        confirmation_started_at = confirmation_started_at,
        confirmation_deadline = confirmation_started_at
            + CONFIG.boarding_confirmation_timeout_seconds,
    }
    self:set_bp_state(
        STATES.BOARDING,
        "native_ride_pending_confirmation"
    )
    self:clear_post_dismount_reboard_lease("native_ride_confirmed")
    return true
end

function Boarding:confirm_boarding(now)
    now = tonumber(now) or self:clock_now()
    local pending = self.pending_boarding
    local session = self.mounted_session
    if type(pending) == "table" then
        pending.confirmation_attempts =
            (pending.confirmation_attempts or 0) + 1
    end
    local rider_ready = self:mounted_rider_state() == true
    local exact_objects = type(session) == "table"
        and type(pending) == "table"
        and session.phase == STATES.BOARDING
        and session.runtime_generation == self.root.runtime_generation
        and session.actor_generation == self.root.actor_generation
        and session.deployment_serial == self:session_deployment()
        and session.player_address == self:address(self.player)
        and session.zoe_address == self:address(self.zoe)
        and session.rider_address == self:address(self.rider_component)
        and session.marker_address == self:address(pending.marker)
    if not exact_objects or not rider_ready then
        local attempts = type(pending) == "table"
            and (pending.confirmation_attempts or 0) or 0
        local deadline = type(pending) == "table"
            and (pending.confirmation_deadline or now) or now
        local retry_allowed = exact_objects
            and attempts < CONFIG.boarding_confirmation_attempt_limit
            and now < deadline
        if retry_allowed then
            return false
        end
        self.root.helicopter.blocked_rejections =
            self.root.helicopter.blocked_rejections + 1
        self.dismount_next_state = STATES.ABSENT
        if self:restore_passengers("boarding_confirmation_failed") then
            self:finish_session("boarding_confirmation_failed")
        end
        return false
    end

    self.root.helicopter.mount_count = session.serial
    session.phase = STATES.MOUNTED
    session.combat_context_ready = false
    session.sp_ready = false
    session.sp_exhausted = false
    session.sp_attempts = 0
    session.sp_deadline = now
        + CONFIG.mounted_combat_context_timeout_seconds
    self.pending_boarding = nil
    self.native_ride_lost_since = nil
    -- A confirmed new Ride is a new ownership epoch. No GetOff transaction
    -- from a rejected/retired boarding attempt may cross into it.
    self.native_getoff_transaction = nil
    self:set_bp_state(STATES.MOUNTED, "native_pal_ride")
    -- 첫 위젯 표본이 이미 참 방향을 읽도록 탑승 확정 즉시 1회 동기화.
    self:sync_mounted_pawn_heading(self:clock_now())
    self:stop_component("ai_actions", "ride")
    self:stop_component("partner_component", "ride")
    -- Native Ride ownership is the sole boarding authority. Shooter, weapon,
    -- player-input isolation and SP can settle later during combat; acquire
    -- those leases separately without ever converting readiness failure into
    -- a GetOff request.
    local combat_ready = self:try_prepare_mounted_combat_context(now)
    local aim_speed_unrestricted = self:apply_mounted_aim_speed_override()
    if not aim_speed_unrestricted then
        self.logger:emit("WARN", "helicopter_mounted_aim_speed_unavailable", {
            gameplay_continues = true,
        })
    end
    -- Keep the stock toggle running for the full ride. This is what makes the
    -- partner icon and F guide behave like every other riding Pal; the toggle
    -- is released only at the end of the ride.
    local machinegun_text = self:refresh_mounted_machinegun_text()
    if not machinegun_text.ok then
        self.logger:result(
            "WARN",
            "helicopter_machinegun_text_update_failed",
            machinegun_text,
            { gameplay_continues = true }
        )
    end
    self:request_boarding_voice(session.serial)
    -- A fresh mount owns a fresh interact-adapter cycle; a stale release edge
    -- from a previous session must never replay into this one.
    self.mounted_interact_cycle = nil
    self.mounted_native_interact_seen = false
    self.mounted_interact_cleared_flags = nil
    -- 지도 아이콘 신원 판별용 로컬 플레이어 이름. 읽기 실패는 단일
    -- 플레이어로 간주되어 모든 아이콘을 로컬로 취급한다.
    self.mounted_player_name = nil
    pcall(function()
        local read = self.ue:member(self.player_controller, "PlayerState")
        local state = read.ok and unwrap(read.value) or nil
        if self:is_valid(state) then
            -- 비교측과 같은 형태 관용 판독으로 정규화한다(래퍼 문자열
            -- 이 잡히면 nil - 비교가 판별 불가로 처리).
            self.mounted_player_name = comparable_text(state:GetPlayerName())
        end
    end)
    self:clear_mounted_interact_disable_flags("boarding_confirmed")
    if log_enabled(self.logger, "INFO") then
        local interact_probe = self:mounted_interact_probe(
            self.player_interact_component
        )
        self.logger:emit("INFO", "helicopter_mounted_interact_baseline", {
            candidates = interact_probe.candidates,
            interact_enabled = interact_probe.interact_enabled,
            disable_flags = interact_probe.disable_flags,
            interact_component_valid =
                self:is_valid(self.player_interact_component),
            player_capsule_profile = interact_probe.player_capsule_profile,
            zoe_capsule_profile = interact_probe.zoe_capsule_profile,
            rider_resolution = self:rider_resolution_probe(),
            mount_serial = session.serial,
        })
    end
    local movement_type_value = "<unavailable>"
    pcall(function()
        movement_type_value = reflected_value_text(
            pending.static_parameter.MovementType
        )
    end)
    self.logger:emit("INFO", "helicopter_native_ride_confirmed", {
        movement_type = movement_type_value,
        controller_observed = pending.controller_observed,
        camera_framing_applied = pending.camera_framing_applied,
        aim_speed_unrestricted = aim_speed_unrestricted,
        proxy_tick_enabled = true,
        damage_mode = self.mounted_damage_mode,
        damage_reaction_suppressed =
            pending.damage_reaction_suppressed == true,
        receive_damage_rate = pending.mounted_receive_damage_rate,
        rider_observed = pending.rider_observed,
        combat_ready = combat_ready,
        native_ride_preserved = true,
    })
    return true
end

function Boarding:restore_passengers(reason)
    self:release_mounted_sp_lease(self.mounted_session)
    if self:is_native_getoff_retry_fenced() then
        -- This guard intentionally precedes every retained UObject lease. A
        -- synchronous second return/lifecycle request in the native dispatch
        -- tick must not repeat damage, AI, mesh or target cleanup.
        return false
    end
    if self:is_passenger_restore_retry_fenced() then
        -- native_get_off may already have consumed its transaction after an
        -- authoritative OFF while a retryable flight/damage lease remains.
        -- The whole passenger restore transaction is still one-way for this
        -- tick; never revisit any retained wrapper synchronously.
        return false
    end
    local restore_tick = self.tick_serial or 0
    self.passenger_restore_eligible_tick = restore_tick + 1
    if self.state ~= STATES.DISMOUNTING then
        self:set_bp_state(
            STATES.DISMOUNTING,
            reason or "passengers_restoring"
        )
        self.dismount_reason = reason or "passengers_restoring"
        self:restart_dismount_attempts()
        self:stop_mounted_machinegun_fire("dismount_started")
        self:block_weapon("zoe", "dismount_started")
        self.native_ride_lost_since = nil
    end
    -- Remove only the unique mounted reaction keys before stock GetOff needs
    -- the ordinary character movement/down behavior again.
    self:restore_mounted_damage_reaction_lease(
        reason or "passengers_restored"
    )
    -- The stock get-off expects a Zoe who moves.
    self:start_ride_components()
    self.dismount_attempts = self.dismount_attempts + 1
    if not self:native_get_off(reason or "passengers_restored") then
        self:retry_dismount_later()
        return false
    end
    local mounted_session = self.mounted_session
    if not self:put_passengers_back("off", reason or "passengers_restored") then
        return false
    end
    if self:has_ride_residuals() then
        self:retry_dismount_later()
        self.logger:emit("WARN", "helicopter_passenger_restore_pending", {
            damage_reaction_lease =
                self.mounted_damage_reaction_lease ~= nil,
            flight_snapshot = type(self.zoe_movement_snapshot) == "table",
            reason = reason or "passengers_restored",
        })
        return false
    end
    self.native_getoff_transaction = nil
    self:grant_post_dismount_reboard_lease(mounted_session)
    self.mounted_session = nil
    self.root.helicopter.dismount_count =
        self.root.helicopter.dismount_count + 1
    return true
end

function Boarding:update_approach(now)
    if not self:is_valid(self.controller_actor) then
        self:force_teardown("approach_context_lost")
        self:reset_partner_ready("approach_context_lost")
        return
    end
    if now - (self.approach_started_at or now) >= CONFIG.approach_timeout then
        self:force_teardown("approach_timeout")
        self:reset_partner_ready("approach_timeout")
        return
    end

    local flags_ok, arrived, failed = pcall(function()
        return unwrap(self.controller_actor.bArrived),
            unwrap(self.controller_actor.bFailed)
    end)
    if not flags_ok then
        self:force_teardown("approach_state_unreadable")
        self:reset_partner_ready("approach_state_unreadable")
        return
    end
    if failed == true then
        self:force_teardown("proxy_approach_failed")
        self:reset_partner_ready("proxy_approach_failed")
        return
    end
    if arrived ~= true then
        return
    end

    local base = self:boarding_location()
    local current = self:get_location(self.controller_actor)
    if base == nil or current == nil then
        self:force_teardown("approach_context_lost")
        self:reset_partner_ready("approach_context_lost")
        return
    end
    local destination
    if self.clearance_repositioned then
        -- Once the selected candidate has been reached, validate that exact
        -- moving-player-relative location. Re-running the candidate search
        -- from its first entry here could send the same proxy back to the
        -- formerly blocked overhead point.
        if self:clearance_available(current) then
            destination = current
        else
            destination = self:resolve_boarding_location(base)
        end
    else
        destination = self:resolve_boarding_location(base)
    end
    if destination == nil then
        self.root.helicopter.clearance_rejections =
            self.root.helicopter.clearance_rejections + 1
        self:finish_session("boarding_clearance_unavailable")
        self:reset_partner_ready("boarding_clearance_unavailable")
        return
    end

    if distance(current, destination) > CONFIG.arrival_distance then
        local rebound = pcall(function()
            self.controller_actor.ApproachOffset = subtract(destination, base)
            self.controller_actor.bArrived = false
            self.controller_actor.bFailed = false
            self.controller_actor.FlightMode = FLIGHT_MODE.APPROACH
            self.controller_actor:SetActorEnableCollision(false)
            self.controller_actor:SetActorTickEnabled(true)
        end)
        if not rebound then
            self:finish_session("clearance_reapproach_bind_failed")
            self:reset_partner_ready("clearance_reapproach_bind_failed")
            return
        end
        self.boarding_destination = destination
        self.clearance_repositioned = true
        self.logger:emit("INFO", "helicopter_clearance_reapproach_started", {
            distance = math.floor(distance(current, destination) + 0.5),
        })
        return
    end

    local machinegun_ready, machinegun_reason =
        self:ensure_mounted_machinegun_component()
    if not machinegun_ready then
        self.root.helicopter.boarding_weapon_waits =
            self.root.helicopter.boarding_weapon_waits + 1
        local signature = tostring(machinegun_reason or "unknown")
        if signature ~= self.boarding_weapon_wait_signature then
            self.boarding_weapon_wait_signature = signature
            self.logger:emit("INFO",
                "helicopter_boarding_waiting_for_machinegun_component", {
                    reason = machinegun_reason or "unknown",
                    ground_weapon_untouched = true,
                })
        end
        return
    end
    if self.boarding_weapon_wait_signature ~= nil then
        self.logger:emit("INFO", "helicopter_boarding_machinegun_component_ready", {
            previous_wait = self.boarding_weapon_wait_signature,
        })
        self.boarding_weapon_wait_signature = nil
    end

    pcall(function()
        self.controller_actor:SetActorEnableCollision(false)
    end)
    self:set_bp_state(
        STATES.BOARDING,
        self.clearance_repositioned
            and "clearance_reapproach_complete" or "arrival_threshold"
    )
    if not self:seat_passengers() then
        self.root.helicopter.blocked_rejections =
            self.root.helicopter.blocked_rejections + 1
        self:finish_session("automatic_boarding_failed")
        self:reset_partner_ready("automatic_boarding_failed")
    end
end

return Boarding
