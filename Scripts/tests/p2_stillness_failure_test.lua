package.path = './?.lua;./?/init.lua;' .. package.path
local Stillness = require('zsf.combat.salvo_stillness')
local UE = require('zsf.ue')
local ue = UE.new({})

for _, mode in ipairs({ 'setter_throws_after_write', 'readback_throws', 'rollback_rejected' }) do
    local tick, written, recovering = true, false, false
    local component = {
        IsValid = function() return true end,
        IsComponentTickEnabled = function()
            if written and not recovering and mode ~= 'setter_throws_after_write' then
                error('readback failed')
            end
            return tick
        end,
        SetComponentTickEnabled = function(_, enabled)
            written = true
            if enabled then
                if mode == 'rollback_rejected' and not recovering then return end
                tick = true
            else
                tick = false
                if mode == 'setter_throws_after_write' then error('partial write') end
            end
        end,
    }
    local controller = { IsValid = function() return true end, ActionsComp = component }
    local zoe = { IsValid = function() return true end, GetController = function() return controller end }
    local lease = Stillness.acquire(ue, zoe)
    assert(tick == true or (lease and lease.actions_comp == component),
        'failed stillness acquisition stranded disabled AI without an owner: ' .. mode)
    recovering = true
    if lease then assert(Stillness.release(ue, lease)) end
    assert(tick == true, 'AI did not resume after recovery')
end

do
    local reads = 0
    local invalid = setmetatable({ IsValid = function() return false end }, {
        __index = function() reads = reads + 1; error('expired owner') end,
    })
    assert(Stillness.acquire(ue, invalid, invalid) == nil)
    assert(reads == 0, 'expired Zoe/movement was dereferenced')
end

print('PASS p2_stillness_failure_test partial_setter=true readback_failure=true retained_cleanup=true invalid_owner=true')
