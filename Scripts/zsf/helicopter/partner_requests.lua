-- Partner skill requests: summon, return and summon again.
local Result = require("zsf.result")
local Constants = require("zsf.helicopter.constants")
local Support = require("zsf.helicopter.support")
local CONFIG, STATES = Constants.CONFIG, Constants.STATES
local partner_predeployment_actor_key = Support.partner_predeployment_actor_key
local reflected_call = Support.reflected_call
local reflected_value_text = Support.reflected_value_text
local unwrap = Support.unwrap

local PartnerRequests = {}

function PartnerRequests:is_current_partner_component_fast(component_parameter)
    local component = unwrap(component_parameter)
    local current = unwrap(self.partner_component)
    if component == nil then
        return false
    end
    -- These UI queries run inside another native ProcessEvent. Compare only
    -- UE4SS pointer accessors here; do not invoke IsValid/GetOwner recursively.
    local component_ok, component_address = pcall(function()
        return component:GetAddress()
    end)
    local current_ok = false
    local current_address = nil
    if current ~= nil then
        current_ok, current_address = pcall(function()
            return current:GetAddress()
        end)
    elseif self.partner_predeploy_ready == true
        and self.root.map_loading ~= true
        and self.partner_predeploy_success_key
            == partner_predeployment_actor_key(self.root)
        and self.partner_predeploy_runtime_generation
            == (self.root.runtime_generation or 0)
        and self.partner_predeploy_actor_generation
            == (self.root.actor_generation or 0)
        and tostring(self.partner_predeploy_actor_address)
            == tostring(type(self.root.zoe) == "table"
                and self.root.zoe.actor_address or nil)
        and tostring(self.partner_predeploy_primary_handle)
            == tostring(type(self.root.zoe) == "table"
                and self.root.zoe.primary_handle or nil)
        and self.partner_predeploy_component_address ~= nil
    then
        current_ok = true
        current_address = self.partner_predeploy_component_address
    end
    local same = component_ok and current_ok
        and tostring(component_address) == tostring(current_address)
    return same, component_ok and tostring(component_address) or nil
end

function PartnerRequests:is_current_player_controller_fast(
    controller_parameter
)
    local controller = unwrap(controller_parameter)
    local current = unwrap(self.player_controller)
    if controller == nil or current == nil then
        return false
    end
    -- This is a Blueprint ProcessEvent pre-hook. Compare only UE4SS pointer
    -- accessors here; reflected controller/gameplay calls are deferred to the
    -- stable service tick.
    local controller_ok, controller_address = pcall(function()
        return controller:GetAddress()
    end)
    local current_ok, current_address = pcall(function()
        return current:GetAddress()
    end)
    local same = controller_ok and current_ok
        and tostring(controller_address) == tostring(current_address)
    return same, controller_ok and tostring(controller_address) or nil
end

-- The shipping BP overrides the native controller event and routes every
-- keyboard, gamepad and remapped partner command through this exact request
-- boundary before any PalPartnerSkillParameterComponent lifecycle begins.
-- Its UE4SS script post-hook is unreliable on this build, so capture the pre
-- event, store scalar identity only, and enter the existing toggle queue on the
-- next stable helicopter tick.
function PartnerRequests:on_native_partner_coop_requested(
    controller_parameter
)
    if not self.active
        or self.root.map_loading == true
        or (self.state == STATES.ABSENT
            and self.root.zoe.deployment_active ~= true
            and not self:has_post_dismount_reboard_lease(nil))
        or self.partner_component_verified ~= true
        or self.state == STATES.DISMOUNTING
        or self.state == STATES.DESTROYED
    then
        return nil
    end
    local current_controller, controller_address =
        self:is_current_player_controller_fast(controller_parameter)
    local current_component, component_address =
        self:is_current_partner_component_fast(self.partner_component)
    if not current_controller or controller_address == nil
        or not current_component or component_address == nil
    then
        return nil
    end

    local runtime_generation = self.root.runtime_generation or 0
    local actor_generation = self.root.actor_generation or 0
    local deployment_serial = self.root.deployment_serial or 0
    local pending = self.pending_native_partner_request
    if type(pending) == "table"
        and pending.runtime_generation == runtime_generation
        and pending.actor_generation == actor_generation
        and pending.deployment_serial == deployment_serial
        and pending.controller_address == controller_address
        and pending.component_address == component_address
    then
        return nil
    end
    -- The mapped-input fallback can reach the stable tick a fraction earlier
    -- than this Blueprint request on the same physical hold.  Its cycle latch
    -- is scalar-only, so coalesce the late native echo here instead of queuing
    -- a second toggle that would immediately return the fresh helicopter.
    if self.state == STATES.ABSENT
        and self.partner_hold_cycle_active == true
        and self.partner_hold_consumed == true
    then
        return nil
    end

    self.pending_native_partner_request = {
        runtime_generation = runtime_generation,
        actor_generation = actor_generation,
        deployment_serial = deployment_serial,
        controller_address = controller_address,
        component_address = component_address,
        eligible_tick = (self.tick_serial or 0) + 1,
    }
    -- Suppress the fallback for this exact held-input cycle.  The stable tick
    -- clears both scalars only after it observes the mapped key released.
    if self.state == STATES.ABSENT then
        self.partner_hold_cycle_active = true
        self.partner_hold_consumed = true
    end
    self.logger:emit("INFO", "helicopter_native_partner_request_queued", {
        component_address = component_address,
        controller_address = controller_address,
        eligible_tick = (self.tick_serial or 0) + 1,
        state = self.state,
    })
    self:wake_tick_driver("native_partner_skill_request")
    return nil
end

function PartnerRequests:dispatch_pending_native_partner_request(
    sampled_ride_active
)
    local request = self.pending_native_partner_request
    if type(request) ~= "table" then
        return false
    end
    if (self.tick_serial or 0) < (request.eligible_tick or 0) then
        return false
    end

    self.pending_native_partner_request = nil
    local current_component_address = self:address(self.partner_component)
    local current_controller_address = self:address(self.player_controller)
    local current = request.runtime_generation
            == (self.root.runtime_generation or 0)
        and request.actor_generation == (self.root.actor_generation or 0)
        and request.deployment_serial == (self.root.deployment_serial or 0)
        and current_controller_address ~= nil
        and current_controller_address == request.controller_address
        and current_component_address ~= nil
        and tostring(current_component_address) == request.component_address
    if not current
        or not self:partner_ready_for_contextual_input(sampled_ride_active)
    then
        self.logger:emit("INFO", "helicopter_native_partner_request_rejected", {
            component_current = current,
            reason = current and "partner_not_ready" or "context_changed",
            state = self.state,
        })
        return false
    end

    if self.state == STATES.ABSENT then
        local gliding, glider_reason = self:partner_summon_gliding_state()
        if gliding ~= false then
            self.logger:emit("INFO", "helicopter_partner_summon_glider_blocked", {
                reason = glider_reason or "glider_state_unknown",
                source = "native_partner_skill_request",
            })
            return false
        end
    end

    return self:schedule_partner_toggle({
        desired = self.state == STATES.ABSENT and "start" or "stop",
    }, "native_partner_skill_request")
end

function PartnerRequests:partner_summon_hold_fallback_ready(
    sampled_ride_active
)
    if self.state ~= STATES.ABSENT
        or self.pending_native_partner_request ~= nil
        or self.partner_preparation ~= nil
        or not self:partner_ready_for_contextual_input(sampled_ride_active)
    then
        return false
    end

    -- A controller-wide Coop request cannot identify which party entry owns
    -- the UI.  The fallback is therefore narrower than that native path: it is
    -- armed only for the exact Zoe actor and handle authorized by the current
    -- party census.  This keeps another Pal's partner/passive skill untouched.
    local context = self.root.observation_context
    local root_zoe = type(self.root.zoe) == "table" and self.root.zoe or nil
    if type(context) ~= "table" or root_zoe == nil
        or context.zoe_primary_handle == nil
        or root_zoe.primary_handle == nil
        or tostring(context.zoe_primary_handle)
            ~= tostring(root_zoe.primary_handle)
        or not self:is_valid(context.zoe_actor)
        or not self:is_valid(self.zoe)
        or not self:is_same(context.zoe_actor, self.zoe)
        or self.context_actor_generation ~= self.root.actor_generation
        or self.context_deployment_serial ~= self.root.deployment_serial
    then
        return false
    end
    return true
end

function PartnerRequests:is_partner_summon_interaction_active()
    if self.partner_interaction_latched == true then
        return true, "interaction_started"
    end

    local checks = {
        { self.player_controller, "IsCooping", "controller_coop" },
        { self.player, "IsCooping", "player_coop" },
        { self.player_interact_component, "IsInteracting", "interacting" },
        {
            self.player_interact_component,
            "IsOnePushInteracting",
            "one_push_interacting",
        },
        {
            self.player_interact_component,
            "IsToggleInteracting",
            "toggle_interacting",
        },
    }
    for _, check in ipairs(checks) do
        if self:is_valid(check[1]) then
            local ok, value = reflected_call(check[1], check[2])
            if ok and unwrap(value) == true then
                return true, check[3]
            end
        end
    end

    local construction_open = false
    if self:is_valid(self.player_controller) then
        pcall(function()
            construction_open =
                unwrap(self.player_controller.isOpenConstructionMenu) == true
        end)
    end
    if construction_open then
        return true, "construction_menu"
    end
    return false, nil
end

function PartnerRequests:partner_summon_gliding_state()
    if not self:is_valid(self.player) then
        return nil, "player_unavailable"
    end
    local component = nil
    local member_ok = pcall(function()
        component = unwrap(self.player.BP_GliderComponent)
    end)
    if not member_ok or not self:is_valid(component) then
        return nil, "glider_component_unavailable"
    end
    local called, value = reflected_call(component, "IsGliding")
    value = unwrap(value)
    if not called or type(value) ~= "boolean" then
        return nil, "glider_state_unavailable"
    end
    if value then
        return true, "player_is_gliding"
    end
    return false, "player_not_gliding"
end

-- Some non-leading party slots expose only Zoe's individual handle until she
-- is deployed.  In that ordering the component can be recovered safely on the
-- settled 100 ms path, but vanilla has already missed its first UI/request
-- enumeration.  Keep OnStartCoopRequest primary and repair only that missing
-- summon: mapped Coop/ReloadAndCoop input, exact current Zoe context, one hold
-- per release, and no UObject mutation inside a lifecycle hook.
function PartnerRequests:update_partner_summon_hold_fallback(
    now,
    sampled_ride_active
)
    local ready = self:partner_summon_hold_fallback_ready(sampled_ride_active)
    local should_sample = ready or self.partner_hold_cycle_active == true
    if not should_sample then
        self.partner_hold_armed = false
        return false
    end

    local down, held_seconds = self:primary_interact_input_state(now)
    if not down then
        -- A release after readiness arms the next cycle.  A key that was held
        -- while Zoe/component discovery settled can never summon accidentally.
        self.partner_hold_armed = ready
        self.partner_hold_consumed = false
        self.partner_hold_cycle_active = false
        self.partner_interaction_latched = false
        return false
    end

    self.partner_hold_cycle_active = true
    if not ready or self.partner_hold_armed ~= true
        or self.partner_hold_consumed == true
        or self.pending_native_partner_request ~= nil
    then
        return false
    end

    local interacting, interaction_reason =
        self:is_partner_summon_interaction_active()
    if interacting then
        self.partner_hold_consumed = true
        self.logger:emit(
            "INFO",
            "helicopter_partner_hold_blocked_by_interaction",
            { reason = interaction_reason or "interaction" }
        )
        return false
    end
    if held_seconds < CONFIG.partner_hold_seconds then
        return false
    end

    local gliding, glider_reason = self:partner_summon_gliding_state()
    if gliding ~= false then
        self.partner_hold_consumed = true
        self.logger:emit("INFO", "helicopter_partner_summon_glider_blocked", {
            reason = glider_reason or "glider_state_unknown",
            source = "mapped_partner_summon_hold_fallback",
        })
        return false
    end

    self.partner_hold_consumed = true
    return self:schedule_partner_toggle(
        { desired = "start" },
        "mapped_partner_summon_hold_fallback"
    )
end

function PartnerRequests:on_partner_restriction_query(
    component_parameter,
    return_value_parameter,
    _trainer_parameter
)
    -- ZoeSupportFire has no item requirements. The stock GrassBoss component
    -- otherwise reports locked because human companions are outside the
    -- ordinary ride-Pal item path.
    if not self.active
        or self.root.map_loading == true
        or not self:is_current_partner_component_fast(component_parameter)
    then
        return nil
    end
    local changed, error_message = pcall(function()
        if return_value_parameter == nil then
            error("return value parameter is unavailable")
        end
        return_value_parameter:set(false)
    end)
    if not changed and not self.partner_restriction_override_failure_logged then
        self.partner_restriction_override_failure_logged = true
        self.logger:emit(
            "WARN",
            "helicopter_partner_restriction_override_failed",
            { error = reflected_value_text(error_message) }
        )
    end
    return nil
end

function PartnerRequests:is_current_player_interact_component_fast(
    component_parameter
)
    local component = unwrap(component_parameter)
    local current = unwrap(self.player_interact_component)
    if component == nil or current == nil then
        return false
    end
    -- This predicate runs from inside the component's native ProcessEvent.
    -- Pointer access avoids recursive reflected component or owner queries.
    local component_ok, component_address = pcall(function()
        return component:GetAddress()
    end)
    local current_ok, current_address = pcall(function()
        return current:GetAddress()
    end)
    return component_ok and current_ok
        and tostring(component_address) == tostring(current_address)
end

function PartnerRequests:partner_ready_for_contextual_input(
    sampled_ride_active
)
    if not self.active
        or self.retiring == true
        or self.root.map_loading == true
        or self.partner_component == nil
        or self.partner_component_verified ~= true
        or self.dismount_contained == true
        or self.visual_restore_blocked == true
        or self.state == STATES.DISMOUNTING
        or self.state == STATES.DESTROYED
    then
        return false
    end
    if self:is_zoe_available_for_session(sampled_ride_active) then
        return true
    end
    -- This runs only on the stable service tick, never inside a native input
    -- hook.
    return self.state == STATES.APPROACHING
        or self.state == STATES.BOARDING
        or self.state == STATES.MOUNTED
end

function PartnerRequests:reset_partner_ready(reason)
    self:set_partner_toggle_ui_state(false, reason or "partner_reset")
end

function PartnerRequests:on_skill_start()
    if not self:partner_ready() then
        return Result.ok(false, "skill_start_not_ready", "helicopter_skill")
    end
    self:wake_tick_driver("partner_skill_start")
    if self.state ~= STATES.ABSENT then
        return self:dismiss_helicopter("partner_skill_reactivated")
    end
    local dodge = self.root.dodge_counter_service
    if type(dodge) == "table"
        and type(dodge.cancel_for_helicopter) == "function"
    then
        local cancelled = dodge:cancel_for_helicopter(
            "helicopter_session_started"
        )
        if type(cancelled) == "table" and cancelled.ok ~= true then
            self.logger:result(
                "WARN",
                "helicopter_dodge_cancel_failed",
                cancelled,
                { gameplay_continues = true }
            )
        end
    end
    -- 진행 중이던 미사일 살보는 여기서 끝난다. 소총은 0.1초 뒤 손에 돌아온다.
    local salvo_service = self.root.missile_salvo_service
    if type(salvo_service) == "table"
        and type(salvo_service.quiesce_for_helicopter) == "function"
    then
        salvo_service:quiesce_for_helicopter("helicopter_session_started")
    end
    local summoned = self:spawn_session()
    if not summoned.ok then
        self.logger:result("WARN", "helicopter_summon_rejected", summoned)
        self:reset_partner_ready(summoned.code)
    else
        self:set_partner_toggle_ui_state(true, "partner_skill_start")
    end
    return summoned
end

function PartnerRequests:on_skill_stop()
    return self:dismiss_helicopter("partner_skill_stop")
end

function PartnerRequests:request_resummon(source)
    if type(self.resummon_request) == "table" then
        return Result.ok(
            false,
            "helicopter_resummon_already_queued",
            "helicopter_resummon"
        )
    end
    local now = self:clock_now()
    self.resummon_request = {
        requested_at = now,
        deadline = now + CONFIG.resummon_request_timeout_seconds,
        eligible_tick = (self.tick_serial or 0) + 1,
        source = source or "unknown",
    }
    self:wake_tick_driver("resummon_requested")
    return Result.ok(false, "helicopter_resummon_queued", "helicopter_resummon")
end

function PartnerRequests:expire_resummon_request(code, message)
    local request = self.resummon_request
    self.resummon_request = nil
    return Result.err(
        code or "helicopter_resummon_expired",
        message or "the queued summon did not become safe before its deadline",
        "helicopter_resummon",
        {
            source = type(request) == "table" and request.source or "unknown",
        }
    )
end

function PartnerRequests:try_dispatch_resummon()
    local request = self.resummon_request
    if type(request) ~= "table" then
        return Result.ok(false, "helicopter_resummon_not_queued", "helicopter_resummon")
    end
    local now = self:clock_now()
    if now >= (request.deadline or 0.0) then
        return self:expire_resummon_request()
    end
    if (self.tick_serial or 0) < (request.eligible_tick or 0) then
        return Result.ok(
            false,
            "helicopter_resummon_waiting_for_next_tick",
            "helicopter_resummon"
        )
    end
    if self.dismount_contained == true then
        return self:expire_resummon_request(
            "helicopter_resummon_dismount_blocked",
            "the prior native dismount remains unconfirmed"
        )
    end
    if self.visual_restore_blocked == true then
        return self:expire_resummon_request(
            "helicopter_resummon_visual_restore_blocked",
            "the prior passenger visibility restore did not complete"
        )
    end
    if self.state ~= STATES.ABSENT then
        return self:expire_resummon_request(
            "helicopter_resummon_state_changed",
            "another helicopter session became active"
        )
    end

    if self.proxy_cleanup_pending == true then
        return Result.ok(
            false,
            "helicopter_resummon_waiting_for_proxy_cleanup",
            "helicopter_resummon"
        )
    end

    if self.player_visual_restore_snapshot ~= nil
        or self.zoe_visual_restore_snapshot ~= nil
    then
        return Result.ok(
            false,
            "helicopter_resummon_waiting_for_visual_cleanup",
            "helicopter_resummon"
        )
    end
    if not self:partner_ready() then
        return Result.ok(
            false,
            "helicopter_resummon_waiting_for_partner",
            "helicopter_resummon"
        )
    end

    self.resummon_request = nil
    return self:on_skill_start()
end

function PartnerRequests:schedule_partner_toggle(request, source)
    if type(request) ~= "table"
        or not self:partner_ready_for_contextual_input()
    then
        return Result.ok(
            false,
            "partner_toggle_not_ready",
            "helicopter_skill_adapter"
        )
    end
    self.logger:emit("INFO", "helicopter_partner_toggle_dispatched", {
        desired = request.desired,
        source = source or "unknown",
        state = self.state,
    })
    -- This adapter already runs on the stable service tick. Calling the native
    -- partner OnExec/Start lifecycle would treat the permanent ride as a timed
    -- zero-second skill, immediately emit OnOverheat, and paint the HUD as a
    -- purple 0-second cooldown. The helicopter owns only its summon state and
    -- publishes the separate toggle delegate in set_partner_toggle_ui_state.
    if request.desired == "stop" then
        return self:on_skill_stop()
    end
    local transition_pending = self.proxy_cleanup_pending == true
        or self.player_visual_restore_snapshot ~= nil
        or self.zoe_visual_restore_snapshot ~= nil
    if not transition_pending then
        return self:on_skill_start()
    end
    self:request_resummon(source)
    return self:try_dispatch_resummon()
end

function PartnerRequests:on_player_interaction_started(context)
    if not self.active or self.root.map_loading == true then
        return nil
    end
    if self.mounted_interact_dispatch_active == true then
        -- This is the mod's own mounted dispatch re-entering the hook. The
        -- latch must keep meaning "the native input route delivered this
        -- press", so the mod's replayed trigger is not recorded.
        return nil
    end
    if self:is_current_player_interact_component_fast(context) then
        -- Consume the entire mapped primary-interaction cycle in the stable
        -- service tick. This hook never performs reflected calls from inside
        -- native ProcessEvent.
        self.partner_interaction_latched = true
        if self.state == STATES.MOUNTED then
            -- Evidence flag for the mounted interact adapter: the shipping
            -- input path did deliver a mounted StartTriggerInteract.
            self.mounted_native_interact_seen = true
        end
    end
    return nil
end

return PartnerRequests
