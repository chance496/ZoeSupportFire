local Result = require("zsf.result")

local WeaponState = {}
WeaponState.__index = WeaponState

WeaponState.STATES = {
    DORMANT = "DORMANT",
    WAITING_FOR_COMPONENTS = "WAITING_FOR_COMPONENTS",
    WAITING_FOR_QUIET_WINDOW = "WAITING_FOR_QUIET_WINDOW",
    INSPECTING_EXISTING = "INSPECTING_EXISTING",
    REQUESTING_GENERATION = "REQUESTING_GENERATION",
    WAITING_FOR_WEAPON_ACTOR = "WAITING_FOR_WEAPON_ACTOR",
    REQUESTING_EQUIP = "REQUESTING_EQUIP",
    VERIFYING_READY = "VERIFYING_READY",
    READY = "READY",
    FAILED = "FAILED",
}

local S = WeaponState.STATES
local ALLOWED = {
    [S.DORMANT] = {
        [S.WAITING_FOR_COMPONENTS] = true,
    },
    [S.WAITING_FOR_COMPONENTS] = {
        [S.DORMANT] = true,
        [S.WAITING_FOR_QUIET_WINDOW] = true,
        [S.INSPECTING_EXISTING] = true,
        [S.FAILED] = true,
    },
    [S.WAITING_FOR_QUIET_WINDOW] = {
        [S.DORMANT] = true,
        [S.WAITING_FOR_COMPONENTS] = true,
        [S.INSPECTING_EXISTING] = true,
        [S.WAITING_FOR_WEAPON_ACTOR] = true,
        [S.REQUESTING_EQUIP] = true,
        [S.VERIFYING_READY] = true,
        [S.FAILED] = true,
    },
    [S.INSPECTING_EXISTING] = {
        [S.DORMANT] = true,
        [S.WAITING_FOR_COMPONENTS] = true,
        [S.WAITING_FOR_QUIET_WINDOW] = true,
        [S.REQUESTING_GENERATION] = true,
        [S.REQUESTING_EQUIP] = true,
        [S.VERIFYING_READY] = true,
        [S.FAILED] = true,
    },
    [S.REQUESTING_GENERATION] = {
        [S.DORMANT] = true,
        [S.WAITING_FOR_WEAPON_ACTOR] = true,
        [S.FAILED] = true,
    },
    [S.WAITING_FOR_WEAPON_ACTOR] = {
        [S.DORMANT] = true,
        [S.WAITING_FOR_COMPONENTS] = true,
        [S.WAITING_FOR_QUIET_WINDOW] = true,
        [S.REQUESTING_EQUIP] = true,
        [S.VERIFYING_READY] = true,
        [S.FAILED] = true,
    },
    [S.REQUESTING_EQUIP] = {
        [S.DORMANT] = true,
        [S.VERIFYING_READY] = true,
        [S.FAILED] = true,
    },
    [S.VERIFYING_READY] = {
        [S.DORMANT] = true,
        [S.WAITING_FOR_COMPONENTS] = true,
        [S.WAITING_FOR_QUIET_WINDOW] = true,
        [S.READY] = true,
        [S.FAILED] = true,
    },
    [S.READY] = {
        [S.DORMANT] = true,
        [S.FAILED] = true,
    },
    [S.FAILED] = {
        [S.DORMANT] = true,
    },
}

local function clear_action_fields(weapon)
    weapon.actor_generation = nil
    weapon.actor_address = nil
    weapon.expected_generator_address = nil
    weapon.expected_class_fragment = nil
    weapon.expected_weapon_address = nil
    weapon.generator_address = nil
    weapon.shooter_address = nil
    weapon.weapon_address = nil
    weapon.weapon_action_id = nil
    weapon.readiness_path = nil
    weapon.preexisting_weapon_address = nil
    weapon.quiet_resume_state = nil
    weapon.ready_signature = nil
    weapon.requested_identity = nil
    weapon.requested_status = nil
    weapon.requested_weapon_type = nil
    weapon.failure_reason = nil
    weapon.generation_requests = 0
    weapon.change_requests = 0
    weapon.equip_requests = 0
    weapon.verification_consecutive = 0
    weapon.verification_signature = nil
    weapon.wait_samples = 0
end

function WeaponState.new(root, logger)
    root.weapon = root.weapon or {
        action_sequence = 0,
        approved_weapon_mutation_count = 0,
        cancelled_weapon_actions = 0,
        readiness_epoch = 0,
        stale_callback_noops = 0,
        state = S.DORMANT,
        unexpected_gameplay_mutation_count = 0,
    }
    return setmetatable({
        root = root,
        logger = logger,
    }, WeaponState)
end

function WeaponState:transition(next_state, reason, fields)
    local weapon = self.root.weapon
    local current = weapon.state
    if current == next_state then
        return Result.ok(false, "state_unchanged", "weapon_state_transition")
    end
    if ALLOWED[current] == nil or ALLOWED[current][next_state] ~= true then
        return Result.err(
            "illegal_weapon_transition",
            tostring(current) .. " -> " .. tostring(next_state),
            "weapon_state_transition"
        )
    end

    weapon.state = next_state
    local details = fields or {}
    details.from = current
    details.reason = reason or "unspecified"
    details.to = next_state
    details.weapon_action_id = weapon.weapon_action_id or "none"
    details.actor_generation = weapon.actor_generation or "none"
    self.logger:emit("INFO", "weapon_state_transition", details)
    return Result.ok(true, "weapon_state_changed", "weapon_state_transition")
end

function WeaponState:begin(actor_generation, actor_address, request)
    local weapon = self.root.weapon
    if weapon.state ~= S.DORMANT then
        return Result.err(
            "weapon_action_already_active",
            weapon.state,
            "weapon_action_begin"
        )
    end
    clear_action_fields(weapon)
    weapon.action_sequence = weapon.action_sequence + 1
    weapon.weapon_action_id = weapon.action_sequence
    weapon.actor_generation = actor_generation
    weapon.actor_address = actor_address
    local requested = request or {}
    weapon.requested_identity = requested.identity
        or "EPalWeaponType::AssaultRifle(3)"
    weapon.requested_status = requested.status or "ASSAULT_RIFLE"
    weapon.requested_weapon_type = requested.weapon_type or 3
    weapon.expected_class_fragment = requested.expected_class_fragment
    local transitioned = self:transition(
        S.WAITING_FOR_COMPONENTS,
        "weapon_request_started",
        {
            requested_identity = weapon.requested_identity,
            requested_weapon_type = weapon.requested_weapon_type,
        }
    )
    if not transitioned.ok then
        clear_action_fields(weapon)
        return transitioned
    end
    return Result.ok(
        weapon.weapon_action_id,
        "weapon_action_started",
        "weapon_action_begin"
    )
end

function WeaponState:fail(reason, fields)
    local weapon = self.root.weapon
    weapon.failure_reason = reason
    local transitioned = self:transition(S.FAILED, reason, fields)
    if not transitioned.ok and transitioned.code ~= "state_unchanged" then
        return transitioned
    end
    self.logger:emit("ERROR", "weapon_preparation_failed", {
        actor_generation = weapon.actor_generation or "none",
        generation_requests = weapon.generation_requests,
        change_requests = weapon.change_requests,
        equip_requests = weapon.equip_requests,
        reason = reason,
        requested_identity = weapon.requested_identity or "none",
        requested_weapon_type = weapon.requested_weapon_type or "none",
        weapon_action_id = weapon.weapon_action_id or "none",
    })
    return Result.ok(
        false,
        "weapon_preparation_failed",
        "weapon_preparation",
        { reason = reason }
    )
end

function WeaponState:dormant(reason)
    local weapon = self.root.weapon
    if weapon.state ~= S.DORMANT then
        local transitioned = self:transition(
            S.DORMANT,
            reason or "lifecycle_boundary"
        )
        if not transitioned.ok then
            return transitioned
        end
    end
    clear_action_fields(weapon)
    return Result.ok(true, "weapon_dormant", "weapon_state_dormant")
end

return WeaponState
