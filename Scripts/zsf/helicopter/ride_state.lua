-- Whether the native ride is active, and the current mounted session.
local Constants = require("zsf.helicopter.constants")
local Support = require("zsf.helicopter.support")
local CONFIG = Constants.CONFIG
local DISMOUNT_RIDER_OBSERVATION = Constants.DISMOUNT_RIDER_OBSERVATION
local STATES = Constants.STATES
local reflected_call, unwrap = Support.reflected_call, Support.unwrap

local RideState = {}

function RideState:partner_ready()
    return self.retiring ~= true
        and self:is_valid(self.partner_component)
        and self.partner_component_verified == true
        and self.visual_restore_blocked ~= true
        and self.player_visual_restore_snapshot == nil
        and self.zoe_visual_restore_snapshot == nil
        and self.proxy_cleanup_pending ~= true
        and self.dismount_contained ~= true
        and self:is_zoe_available_for_session()
        and not self:is_zoe_knocked_out()
end

function RideState:is_native_ride_active()
    if (self.state ~= STATES.BOARDING
            and self.state ~= STATES.MOUNTED)
        or not self:is_valid(self.controller_actor)
        or not self:is_valid(self.rider_component)
    then
        return false
    end
    local marker_state = self:rider_marker_state()
    if marker_state ~= nil then
        return marker_state
    end
    local rider_ok, rider_riding = reflected_call(
        self.rider_component,
        "IsRiding"
    )
    rider_riding = unwrap(rider_riding)
    if rider_ok and type(rider_riding) == "boolean" then
        return rider_riding
    end
    if self:is_valid(self.player_controller) then
        local controller_ok, controller_riding = reflected_call(
            self.player_controller,
            "IsRiding"
        )
        controller_riding = unwrap(controller_riding)
        if controller_ok and type(controller_riding) == "boolean" then
            return controller_riding
        end
    end
    return false
end

-- The game says in the middle of a ride that nobody rides. It takes the marker of the seat away in
-- the moment the player gets off, so a missing marker settles it. Only the plain answers it gives
-- when the marker cannot be read may be wrong for a moment, and have to last.
function RideState:is_ride_over(now)
    if self:rider_marker_state() == false then
        return true
    end
    self.native_ride_lost_since = self.native_ride_lost_since or now
    return now - self.native_ride_lost_since >= CONFIG.mounted_ride_loss_timeout_seconds
end

function RideState:clear_post_dismount_reboard_lease(_reason)
    local cleared = type(self.post_dismount_reboard_lease) == "table"
    self.post_dismount_reboard_lease = nil
    return cleared
end

function RideState:grant_post_dismount_reboard_lease(session)
    if type(session) ~= "table"
        or session.phase ~= STATES.MOUNTED
        or session.runtime_generation ~= self.root.runtime_generation
        or session.actor_generation ~= self.root.actor_generation
        or session.deployment_serial ~= self.root.deployment_serial
        or session.zoe_address == nil
    then
        self:clear_post_dismount_reboard_lease("invalid_dismount_session")
        return false
    end
    self.post_dismount_reboard_lease = {
        runtime_generation = session.runtime_generation,
        actor_generation = session.actor_generation,
        deployment_serial = session.deployment_serial,
        zoe_address = tostring(session.zoe_address),
        source_session_token = self.session_token ~= nil
            and tostring(self.session_token) or nil,
        -- The first successful spawn binds this one-use lease to that exact
        -- proxy session. It remains valid during approach, then native Ride
        -- consumes it before boarding confirmation begins.
        session_token = nil,
    }
    return true
end

function RideState:validated_post_dismount_reboard_lease()
    local lease = self.post_dismount_reboard_lease
    local actor_address = type(self.root.zoe) == "table"
        and self.root.zoe.actor_address or nil
    if type(lease) ~= "table"
        or lease.runtime_generation ~= self.root.runtime_generation
        or lease.actor_generation ~= self.root.actor_generation
        or lease.deployment_serial ~= self.root.deployment_serial
        or actor_address == nil
        or tostring(actor_address) ~= tostring(lease.zoe_address)
    then
        self:clear_post_dismount_reboard_lease("identity_changed")
        return nil
    end
    return lease
end

function RideState:bind_post_dismount_reboard_lease(session_token)
    local lease = self:validated_post_dismount_reboard_lease()
    if type(lease) ~= "table"
        or lease.session_token ~= nil
        or session_token == nil
    then
        return false
    end
    lease.session_token = tostring(session_token)
    return true
end

function RideState:has_post_dismount_reboard_lease(session_token)
    local lease = self:validated_post_dismount_reboard_lease()
    if type(lease) ~= "table" then
        return false
    end
    if session_token == nil then
        return lease.session_token == nil
    end
    return lease.session_token == tostring(session_token)
end

function RideState:is_zoe_available_for_session(sampled_ride_active)
    -- Native Ride temporarily removes Zoe from the holder's deployed slot.
    -- During that interval the holder flag is not a recall signal: both ends
    -- of the stock riding relationship are the authoritative session state.
    -- GetOff can leave the observer's lifecycle cache false even though the
    -- same actor remains deployed. Never call a cached UObject here to repair
    -- that cache: the post-dismount lease contains only immutable generation
    -- and address strings captured while the mounted session was confirmed.
    if self.root.zoe.deployment_active == true then
        return true
    end
    if self.state == STATES.BOARDING
        or self.state == STATES.MOUNTED
    then
        if type(sampled_ride_active) == "boolean" then
            return sampled_ride_active
        end
        return self:is_native_ride_active()
    end
    if self.state == STATES.APPROACHING then
        return self:has_post_dismount_reboard_lease(self.session_token)
    end
    return self:has_post_dismount_reboard_lease(nil)
end

-- Ride/GetOff synchronously changes the holder's active-partner bookkeeping
-- while the same live Zoe actor and its components remain owned by this
-- session. The dispatcher reads only this scalar latch from its native
-- lifecycle pre-hook; it must never infer the transition from BOARDING or
-- MOUNTED state because a real recall can occur in either state.
function RideState:is_native_ride_lifecycle_transition()
    return type(self.native_ride_lifecycle_transition_depth) == "number"
        and self.native_ride_lifecycle_transition_depth > 0
end

-- A party observation already queued before Ride can run during the short
-- BOARDING confirmation window. Expose only the scalar identity of an accepted
-- native Ride session so runtime can defer that one destructive holder scan.
-- A real recall advances deployment_serial first and therefore fails closed.
function RideState:is_native_ride_party_observation_current()
    if self.active ~= true
        or self.root.map_loading == true
        or self.recalled == true
        or self.retiring == true
    then
        return false
    end
    local root_zoe = self.root.zoe
    local actor_address = type(root_zoe) == "table"
        and root_zoe.actor_address or nil
    if type(actor_address) ~= "string" then
        return false
    end

    local state = self.state
    if state == STATES.BOARDING
        or state == STATES.MOUNTED
    then
        local session = self.mounted_session
        if type(session) ~= "table" or session.phase ~= state then
            return false
        end
        local token_type = type(session.token)
        local owner_token_type = type(session.owner_session_token)
        local current_token_type = type(self.session_token)
        local zoe_address_type = type(session.zoe_address)
        local mount_count = self.root.helicopter.mount_count
        if token_type ~= "string"
            or owner_token_type ~= "string"
            or current_token_type ~= "string"
            or zoe_address_type ~= "string"
            or type(mount_count) ~= "number"
            or type(session.serial) ~= "number"
        then
            return false
        end
        local expected_serial = state == STATES.BOARDING
            and (mount_count + 1) or mount_count
        local expected_token = session.owner_session_token
            .. ":mount:" .. expected_serial
        local phase_shape_current =
            (state == STATES.BOARDING
                and type(self.pending_boarding) == "table")
            or (state == STATES.MOUNTED
                and self.pending_boarding == nil)
        return type(session.runtime_generation) == "number"
            and session.runtime_generation == self.root.runtime_generation
            and type(session.actor_generation) == "number"
            and session.actor_generation == self.root.actor_generation
            and type(session.deployment_serial) == "number"
            and session.deployment_serial == self.root.deployment_serial
            and self.context_actor_generation == self.root.actor_generation
            and self.context_deployment_serial
                == self.root.deployment_serial
            and token_type == "string"
            and session.serial == expected_serial
            and session.token == expected_token
            and phase_shape_current
            and owner_token_type == "string"
            and current_token_type == "string"
            and session.owner_session_token == self.session_token
            and zoe_address_type == "string"
            and session.zoe_address == actor_address
    end

    local lease = self.post_dismount_reboard_lease
    if state ~= STATES.APPROACHING or type(lease) ~= "table" then
        return false
    end
    local lease_address_type = type(lease.zoe_address)
    local current_token_type = type(self.session_token)
    local source_token_type = type(lease.source_session_token)
    local common_current = type(lease.runtime_generation) == "number"
        and lease.runtime_generation == self.root.runtime_generation
        and type(lease.actor_generation) == "number"
        and lease.actor_generation == self.root.actor_generation
        and type(lease.deployment_serial) == "number"
        and lease.deployment_serial == self.root.deployment_serial
        and self.context_actor_generation == self.root.actor_generation
        and self.context_deployment_serial == self.root.deployment_serial
        and lease_address_type == "string"
        and lease.zoe_address == actor_address
        and source_token_type == "string"
        and current_token_type == "string"
    if not common_current then
        return false
    end
    local bound_token_type = type(lease.session_token)
    return bound_token_type == "string"
        and lease.session_token == self.session_token
end

function RideState:rider_marker_state()
    local rider = self.rider_component
    if not self:is_valid(rider) then
        return nil, "rider_invalid"
    end
    -- RidingMarker is the replicated ownership field on PalRiderComponent.
    -- Prefer it over BP_PalPlayerController.IsRiding(), whose cached value can
    -- remain true for a later game-thread tick after GetOffFromPal succeeds.
    local called, marker = reflected_call(rider, "GetRideMarker")
    marker = unwrap(marker)
    if not called then
        return nil, "marker_dispatch_failed"
    end
    -- Any live marker proves native Ride ownership. Treating a foreign marker
    -- as OFF would let a stale helicopter session destroy components still
    -- owned by another Ride transaction.
    if self:is_valid(marker) then
        return true, "marker_present"
    end
    if self:is_nothing(marker) then
        return false, "marker_native_null"
    end
    return nil, "marker_invalid"
end

function RideState:mounted_rider_state()
    local marker_state = self:rider_marker_state()
    if marker_state == true then
        return true
    end
    local observed = false
    local has_observation = false
    for _, value in ipairs({
        self.rider_component,
        self.player_controller,
    }) do
        if self:is_valid(value) then
            local called, riding = reflected_call(value, "IsRiding")
            riding = unwrap(riding)
            if called and type(riding) == "boolean" then
                has_observation = true
                if riding then
                    return true
                end
                observed = false
            end
        end
    end
    if has_observation then
        return observed
    end
    return marker_state
end

function RideState:dismount_rider_observation()
    local rider = self.rider_component
    if not self:is_valid(rider) then
        -- A cached rider can become invalid before native ownership has fully
        -- unwound during death, recall or pawn replacement. Controller false is
        -- not sufficient proof that the old marker has been released, while a
        -- cached controller true is not authority to mutate an unknown rider.
        return DISMOUNT_RIDER_OBSERVATION.UNKNOWN, "rider_invalid"
    end

    local marker_state, marker_reason = self:rider_marker_state()
    if marker_state == true then
        return DISMOUNT_RIDER_OBSERVATION.ACTIVE, marker_reason
    end

    local rider_called, rider_riding = reflected_call(rider, "IsRiding")
    rider_riding = unwrap(rider_riding)
    if rider_called and rider_riding == true then
        return DISMOUNT_RIDER_OBSERVATION.ACTIVE, "rider_active"
    end
    if marker_state == false then
        return DISMOUNT_RIDER_OBSERVATION.OFF, marker_reason
    end
    if rider_called and rider_riding == false then
        if self:is_valid(self.player_controller) then
            local controller_called, controller_riding = reflected_call(
                self.player_controller,
                "IsRiding"
            )
            controller_riding = unwrap(controller_riding)
            if controller_called and controller_riding == true then
                return DISMOUNT_RIDER_OBSERVATION.ACTIVE,
                    "controller_active"
            end
        end
        -- Compatibility only: when GetRideMarker is unavailable, require this
        -- explicit false on two different service ticks before accepting OFF.
        return DISMOUNT_RIDER_OBSERVATION.OFF_COMPAT,
            "rider_false_marker_unknown"
    end
    return DISMOUNT_RIDER_OBSERVATION.UNKNOWN,
        marker_reason or "ride_state_unavailable"
end

return RideState
