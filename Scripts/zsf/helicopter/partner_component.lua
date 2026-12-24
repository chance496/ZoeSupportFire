-- Zoe's partner skill component: preparing it before and after she is summoned.
local Result = require("zsf.result")
local Constants = require("zsf.helicopter.constants")
local Support = require("zsf.helicopter.support")
local CONFIG = Constants.CONFIG
local INTERACT_COMPONENT_CLASS = Constants.INTERACT_COMPONENT_CLASS
local STATES = Constants.STATES
local partner_predeployment_actor_key = Support.partner_predeployment_actor_key
local reflected_call = Support.reflected_call
local reflected_value_text = Support.reflected_value_text
local unwrap = Support.unwrap

local PartnerComponent = {}

local PARTNER_PREDEPLOY_ATTEMPT_LIMIT = 3
local ZOE_PARTNER_COMPONENT_PACKAGE =
    "/Game/Mods/ZoeSupportFire/Helicopter/"
        .. "BP_ZoePartnerSkillParameterComponent"
local ZOE_PARTNER_COMPONENT_CLASS =
    "BP_ZoePartnerSkillParameterComponent_C"
local ZOE_PARTNER_COMPONENT_PATH =
    ZOE_PARTNER_COMPONENT_PACKAGE .. "." .. ZOE_PARTNER_COMPONENT_CLASS

local function partner_predeployment_mutation_key(root)
    local zoe = type(root) == "table" and root.zoe or nil
    if type(zoe) ~= "table"
        or root.runtime_generation == nil
        or zoe.actor_address == nil
    then
        return nil
    end
    -- UNKNOWN quarantine advances actor_generation even when the same live Zoe
    -- is later rediscovered, and a very early native deployment can arrive
    -- before the first party-handle scan. Use the conservative process+address
    -- identity for the one-way Add fence. Address reuse can only suppress a new
    -- mutation; it can never authorize a duplicate one.
    return table.concat({
        tostring(root.runtime_generation),
        tostring(zoe.actor_address),
    }, ":")
end

local function reflected_result_value(ok, value)
    if ok then
        return value
    end
    return "<unavailable>"
end

function PartnerComponent:get_zoe_partner_component(actor)
    local component = self:get_component(
        actor,
        ZOE_PARTNER_COMPONENT_PACKAGE .. "." .. ZOE_PARTNER_COMPONENT_CLASS
    )
    return self:is_valid(component) and component or nil
end

function PartnerComponent:get_zoe_partner_components(actor)
    return self:get_components(
        actor,
        ZOE_PARTNER_COMPONENT_PACKAGE .. "." .. ZOE_PARTNER_COMPONENT_CLASS
    )
end

function PartnerComponent:can_mutate_partner_component(actor, context)
    if self.root.party_transition_pending == true then
        return false, "party_preset_settling"
    end
    if not self.active or self.root.map_loading == true then
        return false, "service_not_mutable"
    end
    context = type(context) == "table" and context
        or self.root.observation_context
    if type(context) ~= "table"
        or not self:is_local_authority(context.trainer, context.controller)
    then
        return false, "local_authority_required"
    end
    actor = unwrap(actor)
    if not self:is_valid(actor) then
        return false, "actor_invalid"
    end
    local authority_ok, authority = pcall(function()
        return actor:HasAuthority()
    end)
    if not authority_ok or unwrap(authority) ~= true then
        return false, "actor_authority_required"
    end
    return true, "local_authority_confirmed"
end

function PartnerComponent:ensure_single_zoe_partner_component(actor, context)
    actor = unwrap(actor)
    local mutable, mutation_reason =
        self:can_mutate_partner_component(actor, context)
    if not mutable then
        return nil, mutation_reason
    end
    -- Only this mod's exact Blueprint subclass is reusable. GrassBoss may have
    -- a generic PalPartnerSkillParameterComponent supplied by another mod;
    -- renaming or counting that foreign component would hijack its skill.
    local components = self:get_zoe_partner_components(actor)
    if #components > 1 then
        self.logger:emit("ERROR", "helicopter_partner_component_duplicate", {
            count = #components,
            owner = self:address(actor),
        })
        return nil, "duplicate_detected"
    end
    if #components == 1 then
        local created_by_service = self.partner_component_created == true
            and self:is_same(components[1], self.partner_component)
        self.partner_component = components[1]
        self.partner_component_created = created_by_service
        return components[1], "component_reused"
    end
    local created = self:create_session_partner_component(actor, context)
    if not self:is_valid(created) then
        return nil, "component_create_failed"
    end
    components = self:get_zoe_partner_components(actor)
    if #components ~= 1 then
        self.logger:emit("ERROR", "helicopter_partner_component_duplicate", {
            count = #components,
            owner = self:address(actor),
        })
        return nil, "duplicate_detected"
    end
    return components[1], "component_created"
end

function PartnerComponent:resolve_partner_component_class(force_reload)
    local generation = self.root.actor_generation or 0
    if not force_reload
        and self.partner_component_class_generation == generation
        and self:is_valid(self.partner_component_class)
    then
        return self.partner_component_class
    end
    self.partner_component_class = nil
    self.partner_component_class_generation = nil
    local class = self:load_class(
        ZOE_PARTNER_COMPONENT_PACKAGE,
        ZOE_PARTNER_COMPONENT_CLASS
    )
    if self:is_valid(class) then
        self.partner_component_class = class
        self.partner_component_class_generation = generation
        return class
    end
    return nil
end

function PartnerComponent:release_partner_component_references(reason)
    local released = self.partner_component ~= nil
        or self:is_component_stopped("partner_component")
    self.pending_native_partner_request = nil
    self.partner_hold_armed = false
    self.partner_hold_consumed = false
    self.partner_hold_cycle_active = false
    self.partner_interaction_latched = false
    self.partner_component = nil
    self.partner_component_created = false
    self.partner_component_verified = false
    self.partner_component_deployment_active = nil
    self.partner_component_recovery_key = nil
    self.partner_component_retry_after = 0.0
    self.partner_component_retry_actor_generation = nil
    self.partner_component_retry_deployment_serial = nil
    self.partner_panel_stale = false
    self.stopped_components.partner_component = nil
    self.partner_toggle_ui_active = false
    self.root.helicopter.partner_skill_ready = false
    return released
end

function PartnerComponent:clear_partner_component_retry()
    self.partner_component_retry_after = 0.0
    self.partner_component_retry_actor_generation = nil
    self.partner_component_retry_deployment_serial = nil
end

function PartnerComponent:defer_partner_component_retry(reason)
    local retry_after = self:clock_now() + CONFIG.context_check_seconds
    self.partner_component_retry_after = retry_after
    self.partner_component_retry_actor_generation =
        self.root.actor_generation or 0
    self.partner_component_retry_deployment_serial =
        self.root.deployment_serial or 0
    return retry_after
end

function PartnerComponent:is_partner_component_retry_deferred()
    local actor_generation = self.root.actor_generation or 0
    local deployment_serial = self.root.deployment_serial or 0
    if self.partner_component_retry_actor_generation ~= actor_generation
        or self.partner_component_retry_deployment_serial ~= deployment_serial
    then
        self:clear_partner_component_retry()
        return false
    end
    local retry_after = tonumber(self.partner_component_retry_after) or 0.0
    if self:clock_now() >= retry_after then
        self:clear_partner_component_retry()
        return false
    end
    return true
end

function PartnerComponent:destroy_session_partner_component(reason)
    -- The component is owned by Zoe and dies with that actor. Explicitly
    -- destroying it creates a pending-kill wrapper that Lua can accidentally
    -- probe during recall/resummon. Drop every Lua reference without invoking
    -- IsValid/GetAddress/K2_DestroyComponent; a surviving actor keeps exactly
    -- one component for the rest of its lifetime and a new actor is reacquired.
    return self:release_partner_component_references(
        reason or "partner_component_session_released"
    )
end

function PartnerComponent:create_session_partner_component(actor, context)
    actor = unwrap(actor) or self.zoe
    local mutable, mutation_reason =
        self:can_mutate_partner_component(actor, context)
    if not mutable then
        self.logger:emit("WARN", "helicopter_partner_component_mutation_rejected", {
            reason = mutation_reason,
        })
        return nil
    end
    if self:is_valid(self.partner_component) then
        local owner = nil
        pcall(function() owner = self.partner_component:GetOwner() end)
        if self:is_same(actor, owner) then
            return self.partner_component
        end
    end

    local existing = self:get_zoe_partner_component(actor)
    if self:is_valid(existing) then
        local created_by_service = self.partner_component_created == true
            and self:is_same(existing, self.partner_component)
        self.partner_component = existing
        self.partner_component_created = created_by_service
        return existing
    end

    local component_class = self:resolve_partner_component_class(false)
        or self:resolve_partner_component_class(true)
    if not self:is_valid(component_class) then
        self.logger:emit(
            "ERROR",
            "helicopter_partner_component_class_unavailable",
            { class = ZOE_PARTNER_COMPONENT_CLASS }
        )
        return nil
    end
    local mutation_key = partner_predeployment_mutation_key(self.root)
    local actor_address = self:address(actor)
    local committed_address = type(self.root.zoe) == "table"
        and self.root.zoe.actor_address or nil
    if mutation_key == nil or actor_address == nil
        or committed_address == nil
        or tostring(actor_address) ~= tostring(committed_address)
    then
        self.logger:emit("WARN", "helicopter_partner_component_add_rejected", {
            actor_address = actor_address,
            committed_address = committed_address,
            reason = "actor_identity_unavailable",
        })
        return nil
    end
    local attempted_keys = self.partner_component_add_attempted_keys
    if type(attempted_keys) ~= "table" then
        attempted_keys = {}
        self.partner_component_add_attempted_keys = attempted_keys
    end
    self.partner_component_add_mutation_key = mutation_key
    self.partner_component_add_attempted =
        attempted_keys[mutation_key] == true
    if self.partner_component_add_attempted then
        self.logger:emit("WARN", "helicopter_partner_component_add_rejected", {
            actor_address = actor_address,
            reason = "actor_lifetime_add_already_attempted",
        })
        return nil
    end
    -- Shared one-way mutation boundary for both recalled predeployment and the
    -- active 100 ms fallback. Once native dispatch begins, a missing return or
    -- delayed enumeration can never authorize another Add on the same actor.
    attempted_keys[mutation_key] = true
    self.partner_component_add_attempted = true
    local component, created = self:add_component(actor, component_class)
    if component == nil then
        self.logger:result(
            "ERROR",
            "helicopter_partner_component_create_failed",
            created
        )
        return nil
    end

    self.partner_component = component
    self.partner_component_created = true
    self.logger:emit("INFO", "helicopter_zoe_partner_component_ready", {
        component_class = ZOE_PARTNER_COMPONENT_CLASS,
        owner = "zoe_instance",
        skill_name = "ZoeSupportFire",
    })
    return component
end

function PartnerComponent:ensure_partner_component(context)
    if self.retiring == true then
        -- The session of her last deployment still uses the old references. The tick prepares
        -- the component as soon as that is over.
        self.root.helicopter.partner_skill_ready = false
        return Result.ok(false, "helicopter_retiring", "partner_component")
    end
    if not self.active or self.root.map_loading == true then
        return Result.ok(false, "service_not_mutable", "partner_component")
    end
    if type(context) ~= "table" or not self:is_valid(context.zoe_actor) then
        return Result.ok(false, "zoe_context_unavailable", "partner_component")
    end
    if self:is_partner_component_retry_deferred() then
        return Result.ok(
            false,
            "partner_component_retry_deferred",
            "partner_component"
        )
    end
    local mutable, mutation_reason = self:can_mutate_partner_component(
        context.zoe_actor,
        context
    )
    if not mutable then
        self.root.helicopter.partner_skill_ready = false
        self:defer_partner_component_retry(mutation_reason)
        return Result.ok(false, mutation_reason, "partner_component")
    end
    local next_controller = context.controller
    if not self:is_valid(next_controller) and self:is_valid(context.trainer) then
        pcall(function()
            next_controller = context.trainer:GetController()
        end)
    end
    local zoe_changed = not self:is_same(context.zoe_actor, self.zoe)
    local player_changed = not self:is_same(context.trainer, self.player)
    local controller_changed = not self:is_same(next_controller, self.player_controller)
    if zoe_changed then
        -- A world/deployment transition can replace the cached Zoe before the
        -- next state-machine tick. Release Lua ownership without touching the
        -- old component; it belongs to the old actor for that actor's lifetime.
        self:destroy_session_ride_marker()
        self:destroy_session_partner_component("zoe_context_replaced")
        self.zoe_parameter = nil
        self.static_parameter = nil
    end
    if player_changed then
        self.player_parameter = nil
        self.rider_component = nil
        self.player_interact_component = nil
    end
    -- Repeated observations can wrap the same native actors in new userdata.
    -- Keep the established aliases used by mounted lifetime guards until the
    -- native identity changes; the comparisons above already prove that.
    if zoe_changed then self.zoe = context.zoe_actor end
    if player_changed then self.player = context.trainer end
    self.player_controller = next_controller
    -- BP_PalPlayerController is guaranteed to be loaded once this exact local
    -- controller exists. Register its Blueprint request event here, after world
    -- discovery has settled, instead of guessing a downstream partner-component
    -- lifecycle function during service startup.
    self:ensure_partner_coop_request_hook()
    if not self:is_valid(self.player_interact_component) then
        self.player_interact_component = self:get_component(
            self.player,
            INTERACT_COMPONENT_CLASS
        )
    end
    self.context_actor_generation = context.actor_generation
        or self.root.actor_generation
    self.context_deployment_serial = context.deployment_serial
        or self.root.deployment_serial
    local deployment_active = self:is_zoe_available_for_session()
    -- The helicopter's own class is not loaded here: right after a world was
    -- entered its package may not be ready yet. The first call loads it.
    if not zoe_changed
        and not player_changed
        and not controller_changed
        and self.partner_component_verified
        and self:is_valid(self.partner_component)
    then
        local deployment_changed =
            self.partner_component_deployment_active ~= deployment_active
        self.partner_component_deployment_active = deployment_active
        self.root.helicopter.partner_skill_ready =
            deployment_active
        self:clear_partner_component_retry()
        local current = Result.ok(
            self.partner_component,
            "partner_component_current",
            "partner_component"
        )
        if self.state == STATES.ABSENT
            and deployment_changed
        then
            self:set_partner_toggle_ui_state(
                false,
                "partner_component_current"
            )
        end
        return current
    end
    local component = self:get_zoe_partner_component(self.zoe)
    local ensure_reason = nil
    local recovery_key = nil
    local current_mutation_key = partner_predeployment_mutation_key(self.root)
    local attempted_keys = self.partner_component_add_attempted_keys
    if not self:is_valid(component)
        and current_mutation_key ~= nil
        and type(attempted_keys) == "table"
        and attempted_keys[current_mutation_key] == true
    then
        -- AddComponentByClass may have mutated the recalled actor even when its
        -- return/readback was lost. The active fallback may re-enumerate that
        -- exact component on later settled observations, but it must never
        -- issue a second Add for the same actor lifetime.
        self.root.helicopter.partner_skill_ready = false
        self:defer_partner_component_retry(
            "partner_component_predeployment_creation_unverified"
        )
        return Result.ok(
            false,
            "partner_component_predeployment_creation_unverified",
            "partner_component"
        )
    end
    if not self:is_valid(component) then
        -- This branch is a one-shot recovery for a hot reload or a freshly
        -- deployed Zoe. Native lifecycle hooks only publish scalar intent;
        -- component creation is always performed on this settled path.
        if deployment_active ~= true then
            self:defer_partner_component_retry(
                "partner_component_waiting_for_deployment"
            )
            return Result.ok(
                false,
                "partner_component_waiting_for_deployment",
                "partner_component"
            )
        end
        recovery_key = table.concat({
            tostring(self.root.runtime_generation or 0),
            tostring(self.root.actor_generation or 0),
            tostring(self.root.deployment_serial or 0),
            tostring(self:address(self.zoe) or "unknown"),
        }, ":")
        if self.partner_component_recovery_key == recovery_key then
            local mutation_started = current_mutation_key ~= nil
                and type(attempted_keys) == "table"
                and attempted_keys[current_mutation_key] == true
            if mutation_started then
                self:defer_partner_component_retry(
                    "partner_component_recovery_already_attempted"
                )
                return Result.ok(
                    false,
                    "partner_component_recovery_already_attempted",
                    "partner_component"
                )
            end
            -- Class/authority/identity lookup can fail before the one-way Add
            -- boundary. Such a lookup is not a mutation attempt and must not
            -- permanently consume this deployment's recovery opportunity.
            self.partner_component_recovery_key = nil
        end
        self.partner_component_recovery_key = recovery_key
        component, ensure_reason =
            self:ensure_single_zoe_partner_component(self.zoe, context)
    end
    if not self:is_valid(component) then
        local mutation_started = current_mutation_key ~= nil
            and type(attempted_keys) == "table"
            and attempted_keys[current_mutation_key] == true
        if not mutation_started
            and recovery_key ~= nil
            and self.partner_component_recovery_key == recovery_key
        then
            self.partner_component_recovery_key = nil
        end
        self:defer_partner_component_retry(
            ensure_reason or "partner_component_create_failed"
        )
        self.root.helicopter.partner_skill_ready = false
        return Result.err(
            "partner_component_create_failed",
            "Zoe partner-skill component could not be created: "
                .. tostring(ensure_reason or "unknown"),
            "partner_component"
        )
    end
    self:clear_partner_component_retry()
    local component_changed = not self:is_same(component, self.partner_component)
    self.partner_component = component
    if component_changed then
        self.partner_component_verified = false
        self.partner_toggle_ui_active = false
    elseif self.partner_component_verified then
        self.partner_component_deployment_active = deployment_active
        self.root.helicopter.partner_skill_ready = deployment_active
        return Result.ok(component, "partner_component_current", "partner_component")
    end

    local before_name_ok, before_name_value, before_name_error =
        reflected_call(component, "GetSkillName")
    local before_name = before_name_ok
        and reflected_value_text(before_name_value)
        or "<unavailable>"
    if deployment_active
        and before_name:find("ZoeSupportFire", 1, true) == nil
    then
        self.partner_panel_stale = true
    end
    local name = self.ue:fname("ZoeSupportFire")
    local set_name_ok, _, set_name_error = false, nil, name.code
    if name.ok then
        set_name_ok, _, set_name_error = reflected_call(
            component,
            "SetName",
            name.value
        )
    end

    local name_ok, name_value, name_error =
        reflected_call(component, "GetSkillName")
    local skill_name = name_ok
        and reflected_value_text(name_value)
        or "<unavailable>"
    local active_ok, has_active_skill, active_error =
        reflected_call(component, "IsExistActiveSkill")
    local trigger_ok, is_player_trigger, trigger_error =
        reflected_call(component, "IsPlayerTrigger")
    local toggle_ok, is_toggle, toggle_error =
        reflected_call(component, "IsToggleKey")
    local can_exec_ok, can_exec, can_exec_error =
        reflected_call(component, "CanExec")
    local coop_ok, can_exec_coop, coop_error =
        reflected_call(component, "CanExecCoopSkill")
    local restricted_ok, restricted, restricted_error =
        reflected_call(component, "IsRestrictedByItems", self.player)
    local verified = skill_name:find("ZoeSupportFire", 1, true) ~= nil
        -- IsExistActiveSkill reports the native partner-action envelope after
        -- SetName even when the PalSchema WazaID is None. It does not identify
        -- Zoe's unrelated Weapon_Use slot, so it cannot be a readiness gate.
        and trigger_ok and is_player_trigger == true
        and toggle_ok and is_toggle == true
    self.partner_component_verified = verified
    local root_state = self.root.helicopter
    self.partner_component_deployment_active = deployment_active
    root_state.partner_skill_ready = verified
        and deployment_active

    if component_changed then
        self.logger:emit(
            verified and "INFO" or "WARN",
            "helicopter_partner_component_recovered",
            {
                active_error = active_error,
                before_name = before_name,
                before_name_error = before_name_error,
                can_exec = reflected_result_value(can_exec_ok, can_exec),
                can_exec_coop = reflected_result_value(
                    coop_ok,
                    can_exec_coop
                ),
                can_exec_coop_error = coop_error,
                can_exec_error = can_exec_error,
                has_active_skill = reflected_result_value(
                    active_ok,
                    has_active_skill
                ),
                name_error = name_error,
                player_trigger = reflected_result_value(
                    trigger_ok,
                    is_player_trigger
                ),
                player_trigger_error = trigger_error,
                restricted = reflected_result_value(
                    restricted_ok,
                    restricted
                ),
                restricted_error = restricted_error,
                set_name_error = set_name_error,
                set_name_ok = set_name_ok,
                skill_name = skill_name,
                toggle = reflected_result_value(toggle_ok, is_toggle),
                toggle_error = toggle_error,
                verified = verified,
            }
        )
    end

    if not verified then
        self:defer_partner_component_retry("partner_component_unverified")
        return Result.err(
            "partner_component_unverified",
            "name=" .. skill_name
                .. ", native_active_envelope=" .. tostring(has_active_skill)
                .. ", player_trigger=" .. tostring(is_player_trigger)
                .. ", toggle=" .. tostring(is_toggle),
            "partner_component"
        )
    end
    self:clear_partner_component_retry()
    if self.state == STATES.ABSENT then
        self:set_partner_toggle_ui_state(false, "partner_component_ready")
    end
    if self.partner_panel_stale then
        self.partner_panel_stale = false
        self:refresh_native_partner_panel()
    end
    return Result.ok(component, "partner_component_ready", "partner_component")
end

function PartnerComponent:release_partner_predeployment_references(reason)
    -- Recalled party actors can remain alive for a long time while the party
    -- watchdog is asleep. The component belongs to that actor, but Lua keeps
    -- only scalar identity after preparation so map travel/GC cannot leave a
    -- dormant UObject wrapper in the helicopter service.
    self:release_partner_component_references(
        reason or "partner_predeployment_released"
    )
    self.zoe = nil
    self.player = nil
    self.player_controller = nil
    self.player_interact_component = nil
    self.player_parameter = nil
    self.zoe_parameter = nil
    self.static_parameter = nil
    self.rider_component = nil
    self.context_actor_generation = nil
    self.context_deployment_serial = nil
    self.partner_component_class = nil
    self.partner_component_class_generation = nil
    self.component_class_cache[ZOE_PARTNER_COMPONENT_PATH] = nil
end

function PartnerComponent:prepare_partner_component_before_deploy(context)
    local root_zoe = type(self.root.zoe) == "table" and self.root.zoe or nil
    if not self.active
        or self.root.map_loading == true
        or self.state ~= STATES.ABSENT
        or root_zoe == nil
        or root_zoe.state ~= "PARTY_ZOE_RECALLED"
        or root_zoe.deployment_active ~= false
        or root_zoe.deployment_baseline_committed ~= true
        or root_zoe.context_quarantined == true
        or (tonumber(root_zoe.context_quarantine_id) or 0)
            > (tonumber(root_zoe.context_quarantine_applied_id) or 0)
        or self.recalled ~= true
        or self.retiring == true
        or self.pending_native_partner_request ~= nil
        or self.partner_preparation ~= nil
        or self.resummon_request ~= nil
    then
        return Result.ok(
            false,
            "partner_predeployment_not_safe",
            "partner_predeployment"
        )
    end
    if type(context) ~= "table"
        or context.zoe_actor == nil
        or context.trainer == nil
        or context.controller == nil
        or context.zoe_primary_handle == nil
        or root_zoe.primary_handle == nil
        or tostring(context.zoe_primary_handle)
            ~= tostring(root_zoe.primary_handle)
    then
        return Result.ok(
            false,
            "partner_predeployment_context_unavailable",
            "partner_predeployment"
        )
    end

    local actor_key = partner_predeployment_actor_key(self.root)
    local mutation_key = partner_predeployment_mutation_key(self.root)
    if actor_key == nil or mutation_key == nil then
        return Result.ok(
            false,
            "partner_predeployment_identity_unavailable",
            "partner_predeployment"
        )
    end
    -- A successful actor-owned component survives ordinary recall. The scalar
    -- actor/handle key lets later recalled scans skip without touching any
    -- UObject wrapper at all.
    if self.partner_predeploy_ready == true
        and self.partner_predeploy_success_key == actor_key
        and self.partner_predeploy_component_address ~= nil
    then
        return Result.ok(
            false,
            "partner_predeployment_current",
            "partner_predeployment"
        )
    end

    local runtime_generation = self.root.runtime_generation or 0
    local actor_generation = self.root.actor_generation or 0
    local deployment_serial = self.root.deployment_serial or 0
    local actor_address = tostring(root_zoe.actor_address)
    local primary_handle = tostring(root_zoe.primary_handle)
    local epoch_key = actor_key .. ":" .. tostring(deployment_serial)
    if self.partner_predeploy_epoch_key ~= epoch_key then
        self.partner_predeploy_epoch_key = epoch_key
        self.partner_predeploy_attempts = 0
        -- Retry budgeting is recall-epoch scoped, but the mutation fence is
        -- actor-lifetime scoped. Palworld normally keeps the same Zoe actor and
        -- handle across recall/redeploy, so a new deployment serial must never
        -- authorize a second ambiguous AddComponentByClass.
        self.partner_component_add_mutation_key = mutation_key
        self.partner_component_add_attempted =
            type(self.partner_component_add_attempted_keys) == "table"
            and self.partner_component_add_attempted_keys[mutation_key] == true
        self.partner_predeploy_ready = false
        self.partner_predeploy_success_key = nil
        self.partner_predeploy_component_address = nil
        self.partner_predeploy_runtime_generation = nil
        self.partner_predeploy_actor_generation = nil
        self.partner_predeploy_actor_address = nil
        self.partner_predeploy_primary_handle = nil
    end
    if self.partner_predeploy_attempts >= PARTNER_PREDEPLOY_ATTEMPT_LIMIT then
        return Result.ok(
            false,
            "partner_predeployment_attempts_exhausted",
            "partner_predeployment"
        )
    end

    self.partner_predeploy_attempts = self.partner_predeploy_attempts + 1

    -- This is intentionally smaller than ensure_partner_component(). It does
    -- not install hooks, cache player/controller state, publish toggle events,
    -- or mark the skill ready. Its only job is to let vanilla discover the
    -- exact component during the *next* ActivateOtomo transaction.
    local dispatched, outcome = pcall(function()
        local mutable, mutation_reason = self:can_mutate_partner_component(
            context.zoe_actor,
            context
        )
        if not mutable then
            return { ready = false, reason = mutation_reason }
        end
        local context_actor_address = self:address(context.zoe_actor)
        if context_actor_address == nil
            or tostring(context_actor_address) ~= actor_address
        then
            return {
                ready = false,
                reason = "partner_predeployment_identity_mismatch",
            }
        end

        local components = self:get_zoe_partner_components(context.zoe_actor)
        if #components > 1 then
            return {
                ready = false,
                reason = "partner_predeployment_duplicate_detected",
            }
        end
        local component = components[1]
        local ensure_reason = "component_reused"
        if not self:is_valid(component) then
            if type(self.partner_component_add_attempted_keys) == "table"
                and self.partner_component_add_attempted_keys[mutation_key]
                    == true
            then
                return {
                    ready = false,
                    reason = "partner_predeployment_creation_unverified",
                }
            end
            -- Resolve and validate the class before crossing the mutation
            -- boundary. Once AddComponentByClass may have dispatched, this
            -- actor lifetime is never allowed to issue a second Add.
            local component_class = self:resolve_partner_component_class(false)
                or self:resolve_partner_component_class(true)
            if not self:is_valid(component_class) then
                return {
                    ready = false,
                    reason = "partner_predeployment_class_unavailable",
                }
            end
            component, ensure_reason =
                self:ensure_single_zoe_partner_component(
                    context.zoe_actor,
                    context
                )
        end
        if not self:is_valid(component) then
            return {
                ready = false,
                reason = ensure_reason
                    or "partner_predeployment_component_unavailable",
            }
        end

        local name = self.ue:fname("ZoeSupportFire")
        if not name.ok then
            return {
                ready = false,
                reason = "partner_predeployment_fname_unavailable",
            }
        end
        local set_name_ok, _, set_name_error = reflected_call(
            component,
            "SetName",
            name.value
        )
        if not set_name_ok then
            return {
                ready = false,
                reason = "partner_predeployment_set_name_failed:"
                    .. tostring(set_name_error or "unknown"),
            }
        end
        local name_ok, name_value, name_error =
            reflected_call(component, "GetSkillName")
        local skill_name = name_ok
            and reflected_value_text(name_value) or "<unavailable>"
        if not name_ok
            or skill_name:find("ZoeSupportFire", 1, true) == nil
        then
            return {
                ready = false,
                reason = "partner_predeployment_name_unverified:"
                    .. tostring(name_error or skill_name),
            }
        end
        local component_address = self:address(component)
        if component_address == nil then
            return {
                ready = false,
                reason = "partner_predeployment_address_unavailable",
            }
        end

        local identity_current = partner_predeployment_actor_key(self.root)
            == actor_key
            and (self.root.deployment_serial or 0) == deployment_serial
            and type(self.root.zoe) == "table"
            and self.root.zoe.state == "PARTY_ZOE_RECALLED"
            and self.root.zoe.deployment_active == false
            and self.root.map_loading ~= true
        if not identity_current then
            return {
                ready = false,
                reason = "partner_predeployment_identity_changed",
            }
        end
        return {
            ready = true,
            component_address = tostring(component_address),
        }
    end)

    local ready = dispatched == true
        and type(outcome) == "table" and outcome.ready == true
    local failure_reason = dispatched == true and type(outcome) == "table"
        and outcome.reason or tostring(outcome or "unknown")
    -- This is the finally boundary. No logging, telemetry publication or
    -- return path is allowed to retain an acquired UObject wrapper.
    self:release_partner_predeployment_references(
        ready and "partner_predeployment_complete"
            or "partner_predeployment_retry_pending"
    )
    if ready then
        self.partner_predeploy_ready = true
        self.partner_predeploy_success_key = actor_key
        self.partner_predeploy_component_address = outcome.component_address
        self.partner_predeploy_runtime_generation = runtime_generation
        self.partner_predeploy_actor_generation = actor_generation
        self.partner_predeploy_actor_address = actor_address
        self.partner_predeploy_primary_handle = primary_handle
        self.logger:emit("INFO", "helicopter_partner_component_predeployed", {
            actor_address = actor_address,
            actor_generation = actor_generation,
            attempts = self.partner_predeploy_attempts,
            component_address = outcome.component_address,
            deployment_serial = deployment_serial,
            primary_handle = primary_handle,
            runtime_generation = runtime_generation,
        })
    else
        self.partner_predeploy_ready = false
        self.partner_predeploy_success_key = nil
        self.partner_predeploy_component_address = nil
        self.partner_predeploy_runtime_generation = nil
        self.partner_predeploy_actor_generation = nil
        self.partner_predeploy_actor_address = nil
        self.partner_predeploy_primary_handle = nil
        if self.partner_predeploy_attempts == 1
            or self.partner_predeploy_attempts
                >= PARTNER_PREDEPLOY_ATTEMPT_LIMIT
        then
            self.logger:emit(
                self.partner_predeploy_attempts
                    >= PARTNER_PREDEPLOY_ATTEMPT_LIMIT and "WARN" or "INFO",
                self.partner_predeploy_attempts
                    >= PARTNER_PREDEPLOY_ATTEMPT_LIMIT
                    and "helicopter_partner_predeployment_exhausted"
                    or "helicopter_partner_predeployment_retry_pending",
                {
                    actor_address = actor_address,
                    actor_generation = actor_generation,
                    attempts = self.partner_predeploy_attempts,
                    creation_attempted =
                        type(self.partner_component_add_attempted_keys)
                            == "table"
                        and self.partner_component_add_attempted_keys[
                            mutation_key
                        ] == true,
                    deployment_serial = deployment_serial,
                    reason = failure_reason,
                    runtime_generation = runtime_generation,
                }
            )
        end
    end
    if ready then
        return Result.ok(
            true,
            "partner_component_predeployed",
            "partner_predeployment"
        )
    end
    return Result.ok(
        false,
        self.partner_predeploy_attempts >= PARTNER_PREDEPLOY_ATTEMPT_LIMIT
            and "partner_predeployment_attempts_exhausted"
            or "partner_predeployment_retry_pending",
        "partner_predeployment"
    )
end

return PartnerComponent
