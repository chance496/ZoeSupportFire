local Result = require("zsf.result")

local Safety = {}
Safety.__index = Safety

Safety.VERDICTS = {
    ALLOW = "ALLOW",
    DENY = "DENY",
    UNKNOWN = "UNKNOWN",
}

local PAL_UTILITY_CLASS = "/Script/Pal.PalUtility"
local CHARACTER_PARAMETER_COMPONENT_CLASS =
    "/Script/Pal.PalCharacterParameterComponent"

local function verdict(value, reason, evidence, address)
    return {
        evidence = evidence,
        reason = reason,
        target_address = address,
        verdict = value,
    }
end

function Safety.new(ue)
    return setmetatable({
        ue = ue,
        pal_utility = nil,
        parameter_component_class = nil,
    }, Safety)
end

function Safety:finish(target, initial_address, value, reason, evidence)
    local final_address = self.ue:address(target)
    if not final_address.ok then
        return Result.ok(
            verdict(
                Safety.VERDICTS.UNKNOWN,
                "INVALID_OR_UNSTABLE_ADDRESS",
                evidence,
                initial_address
            ),
            "target_verdict_complete",
            "target_safety"
        )
    end
    local final_key = tostring(final_address.value)
    evidence.final_address = final_key
    if final_key ~= initial_address then
        return Result.ok(
            verdict(
                Safety.VERDICTS.UNKNOWN,
                "ACTOR_CHANGED_DURING_EVALUATION",
                evidence,
                initial_address
            ),
            "target_verdict_complete",
            "target_safety"
        )
    end
    return Result.ok(
        verdict(value, reason, evidence, initial_address),
        "target_verdict_complete",
        "target_safety"
    )
end

function Safety:read_boolean(object, method_name, unavailable, nonboolean, ...)
    local observed = self.ue:method(object, method_name, nil, ...)
    if not observed.ok then
        return nil, unavailable, observed
    end
    if type(observed.value) ~= "boolean" then
        return nil, nonboolean, observed
    end
    return observed.value, nil, observed
end

function Safety:get_parameter_component(target)
    local direct = self.ue:method_object(
        target,
        "GetCharacterParameterComponent"
    )
    if direct.ok then
        return direct
    end

    if self.parameter_component_class ~= nil then
        local cached_valid = self.ue:is_valid(self.parameter_component_class)
        if not cached_valid.ok then
            self.parameter_component_class = nil
        end
    end
    if self.parameter_component_class == nil then
        local found = self.ue:static_find(CHARACTER_PARAMETER_COMPONENT_CLASS)
        if not found.ok then
            return Result.err(
                "parameter_component_unavailable",
                found.message or found.code,
                "target_parameter_component",
                { direct = direct, class_lookup = found }
            )
        end
        self.parameter_component_class = found.value
    end

    local component = self.ue:method_object(
        target,
        "GetComponentByClass",
        self.parameter_component_class
    )
    if not component.ok then
        return Result.err(
            "parameter_component_unavailable",
            component.message or component.code,
            "target_parameter_component",
            { direct = direct, component_lookup = component }
        )
    end
    return component
end

-- Knocked out, an actor lies where it fell for a few seconds before the game puts it away.
-- Whatever makes it act during that time stands it up again.
function Safety:is_knocked_out(actor)
    local parameter = self:get_parameter_component(actor)
    return parameter.ok and self.ue:method(parameter.value, "IsDead").value == true
end

function Safety:get_pal_utility()
    if self.pal_utility ~= nil then
        local valid = self.ue:is_valid(self.pal_utility)
        if valid.ok then
            return Result.ok(
                self.pal_utility,
                "cached_pal_utility",
                "target_relation_utility"
            )
        end
        self.pal_utility = nil
    end

    local utility_class = self.ue:static_find(PAL_UTILITY_CLASS)
    if not utility_class.ok then
        return Result.err(
            "pal_utility_unavailable",
            utility_class.message or utility_class.code,
            "target_relation_utility",
            { class_lookup = utility_class }
        )
    end
    local utility = self.ue:method_object(utility_class.value, "GetCDO")
    if not utility.ok then
        return Result.err(
            "pal_utility_unavailable",
            utility.message or utility.code,
            "target_relation_utility",
            { cdo_lookup = utility }
        )
    end
    self.pal_utility = utility.value
    return utility
end

function Safety:evaluate(candidate, context)
    local evidence = {
        active = nil,
        dead = nil,
        enemy = nil,
        friend = nil,
        initial_address = nil,
        utility_available = false,
    }
    if type(candidate) ~= "table" or candidate.target == nil then
        return Result.ok(
            verdict(
                Safety.VERDICTS.UNKNOWN,
                "INVALID_OR_UNSTABLE_ADDRESS",
                evidence,
                nil
            ),
            "target_verdict_complete",
            "target_safety"
        )
    end

    local valid = self.ue:is_valid(candidate.target)
    if not valid.ok then
        return Result.ok(
            verdict(
                Safety.VERDICTS.UNKNOWN,
                "INVALID_OR_UNSTABLE_ADDRESS",
                evidence,
                candidate.target_address
            ),
            "target_verdict_complete",
            "target_safety"
        )
    end
    local initial = self.ue:address(candidate.target)
    if not initial.ok then
        return Result.ok(
            verdict(
                Safety.VERDICTS.UNKNOWN,
                "INVALID_OR_UNSTABLE_ADDRESS",
                evidence,
                candidate.target_address
            ),
            "target_verdict_complete",
            "target_safety"
        )
    end
    local address = tostring(initial.value)
    evidence.initial_address = address
    if candidate.target_address ~= nil
        and tostring(candidate.target_address) ~= address
    then
        return self:finish(
            candidate.target,
            address,
            Safety.VERDICTS.UNKNOWN,
            "ACTOR_CHANGED_DURING_EVALUATION",
            evidence
        )
    end

    if type(context) ~= "table"
        or context.trainer == nil
        or context.trainer_address == nil
        or context.zoe_address == nil
    then
        return self:finish(
            candidate.target,
            address,
            Safety.VERDICTS.UNKNOWN,
            "IDENTITY_EVIDENCE_UNAVAILABLE",
            evidence
        )
    end
    if address == tostring(context.trainer_address) then
        return self:finish(
            candidate.target,
            address,
            Safety.VERDICTS.DENY,
            "TRAINER",
            evidence
        )
    end
    if address == tostring(context.zoe_address) then
        return self:finish(
            candidate.target,
            address,
            Safety.VERDICTS.DENY,
            "SELF",
            evidence
        )
    end
    if context.active_party_pal_address ~= nil
        and address == tostring(context.active_party_pal_address)
    then
        return self:finish(
            candidate.target,
            address,
            Safety.VERDICTS.DENY,
            "PARTY_MEMBER",
            evidence
        )
    end

    local active, active_reason = self:read_boolean(
        candidate.target,
        "GetActiveActorFlag",
        "ACTIVE_EVIDENCE_UNAVAILABLE",
        "ACTIVE_EVIDENCE_NONBOOLEAN"
    )
    evidence.active = active
    if active_reason ~= nil then
        return self:finish(
            candidate.target,
            address,
            Safety.VERDICTS.UNKNOWN,
            active_reason,
            evidence
        )
    end
    if active == false then
        return self:finish(
            candidate.target,
            address,
            Safety.VERDICTS.DENY,
            "INACTIVE",
            evidence
        )
    end

    local parameter = self:get_parameter_component(candidate.target)
    if not parameter.ok then
        return self:finish(
            candidate.target,
            address,
            Safety.VERDICTS.UNKNOWN,
            "DEATH_EVIDENCE_UNAVAILABLE",
            evidence
        )
    end
    local dead, dead_reason = self:read_boolean(
        parameter.value,
        "IsDead",
        "DEATH_EVIDENCE_UNAVAILABLE",
        "DEATH_EVIDENCE_NONBOOLEAN"
    )
    evidence.dead = dead
    if dead_reason ~= nil then
        return self:finish(
            candidate.target,
            address,
            Safety.VERDICTS.UNKNOWN,
            dead_reason,
            evidence
        )
    end
    if dead == true then
        return self:finish(
            candidate.target,
            address,
            Safety.VERDICTS.DENY,
            "DEAD",
            evidence
        )
    end

    local utility = self:get_pal_utility()
    if not utility.ok then
        return self:finish(
            candidate.target,
            address,
            Safety.VERDICTS.UNKNOWN,
            "FRIEND_EVIDENCE_UNAVAILABLE",
            evidence
        )
    end
    evidence.utility_available = true
    local friend, friend_reason = self:read_boolean(
        utility.value,
        "IsFriend",
        "FRIEND_EVIDENCE_UNAVAILABLE",
        "FRIEND_EVIDENCE_NONBOOLEAN",
        context.trainer,
        candidate.target
    )
    evidence.friend = friend
    if friend_reason ~= nil then
        return self:finish(
            candidate.target,
            address,
            Safety.VERDICTS.UNKNOWN,
            friend_reason,
            evidence
        )
    end

    local enemy, enemy_reason = self:read_boolean(
        utility.value,
        "IsEnemy",
        "ENEMY_EVIDENCE_UNAVAILABLE",
        "ENEMY_EVIDENCE_NONBOOLEAN",
        context.trainer,
        candidate.target
    )
    evidence.enemy = enemy
    if enemy_reason ~= nil then
        return self:finish(
            candidate.target,
            address,
            Safety.VERDICTS.UNKNOWN,
            enemy_reason,
            evidence
        )
    end

    if friend == true and enemy == true then
        return self:finish(
            candidate.target,
            address,
            Safety.VERDICTS.UNKNOWN,
            "RELATION_CONFLICT",
            evidence
        )
    end
    if friend == true and enemy == false then
        return self:finish(
            candidate.target,
            address,
            Safety.VERDICTS.DENY,
            "FRIEND",
            evidence
        )
    end
    if friend == false and enemy == false then
        return self:finish(
            candidate.target,
            address,
            Safety.VERDICTS.DENY,
            "NEUTRAL",
            evidence
        )
    end
    if friend == false and enemy == true then
        return self:finish(
            candidate.target,
            address,
            Safety.VERDICTS.ALLOW,
            "VALID_ENEMY",
            evidence
        )
    end
    return self:finish(
        candidate.target,
        address,
        Safety.VERDICTS.UNKNOWN,
        "RELATION_CONFLICT",
        evidence
    )
end

return Safety
