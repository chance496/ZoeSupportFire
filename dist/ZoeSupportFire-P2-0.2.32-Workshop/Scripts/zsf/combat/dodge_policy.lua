local DodgePolicy = {}

DodgePolicy.CHANCE = 0.5

function DodgePolicy.evaluate(sample)
    if type(sample) ~= "number" or sample < 0 or sample >= 1 then
        return { dodge = false, reason = "RANDOM_SAMPLE_INVALID" }
    end
    if sample < DodgePolicy.CHANCE then
        return { dodge = true, reason = "DODGE_ROLL_SELECTED" }
    end
    return { dodge = false, reason = "DODGE_ROLL_NOT_SELECTED" }
end

return DodgePolicy
