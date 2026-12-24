package.path = './?.lua;./?/init.lua;' .. package.path
local H = require('zsf.helicopter.service')
local Result = require('zsf.result')
local f = assert(io.open('tests/p3_helicopter_service_test.lua', 'rb'))
local source = f:read('*a'); f:close()
local boundary = assert(source:find('local function bind_proxy_cleanup_identity', 1, true))
local fixture, obj = assert(load(source:sub(1, boundary - 1)
    .. '\nreturn new_fixture, object'))()
local FAULTS = '__ZSFHelicopterRecallWorldFaults'

-- Live 2026-09-05: mounted -> title -> same saved world, new player.
-- GetOff cannot finish in the retiring world. The production map clear must
-- discard scalar passenger ownership as well as its old UObject snapshots.
for _, state in ipairs({H.STATES.BOARDING, H.STATES.MOUNTED, H.STATES.DISMOUNTING}) do
    rawset(_G, FAULTS, nil)
    local s, root = fixture()
    local touched, lookups = 0, 0
    local poison = setmetatable({}, {
        __index = function() touched = touched + 1; error('retired UObject read') end,
        __newindex = function() touched = touched + 1; error('retired UObject write') end,
    })
    s.active, s.user_enabled, s.state = true, true, state
    s.session_token = 'old-world-session'
    s.player, s.player_controller, s.zoe, s.rider_component = poison, poison, poison, poison
    s.player_attached, s.zoe_attached = true, true
    s.player_visual_owned, s.zoe_visual_owned = true, true
    s.passengers_hidden_at = 100
    s.mounted_session = {
        token = 'old-world-session:mount:1', owner_session_token = s.session_token,
        player_address = 'old-player', runtime_generation = root.runtime_generation,
        actor_generation = root.actor_generation, deployment_serial = root.deployment_serial,
    }
    root.map_loading, root.map_cleanup_complete = true, false
    root.map_transition_serial, root.map_retirement_active, root.map_retirement_epoch = 1, true, 1
    assert(s:clear('load_map_pre').ok)
    assert(touched == 0, 'map clear inspected the retiring world')
    assert(s.player_attached == false and s.zoe_attached == false, 'passenger ownership survived map clear')
    assert(s.player_visual_owned == false and s.zoe_visual_owned == false)
    assert(s.passengers_hidden_at == nil)

    root.map_loading, root.map_retirement_active, root.map_retirement_epoch = false, false, nil
    root.actor_generation, root.deployment_serial = root.actor_generation + 1, root.deployment_serial + 1
    s.install_hooks = function() return Result.ok(true) end
    s.schedule_tick_driver = function() return Result.ok(true) end
    assert(s:start().ok)
    assert(s:retire_recalled_deployment('new_world_initial_party_transition'))
    local new_player, new_controller = obj('new-player'), obj('new-controller')
    s.fresh_local_player_for_recall_recovery = function()
        lookups = lookups + 1
        return new_player, new_controller, {world_address='new-world', player_address='new-player'}
    end
    -- New-world component preparation can settle while the recovery worker
    -- retries. No stale passenger flag may subsequently revoke its readiness.
    s.partner_component_verified, root.zoe.deployment_active = true, true
    root.helicopter.partner_skill_ready = true
    for _ = 1, 7 do s:recover_recalled_survivors() end
    assert(s.recall_recovery_fault_latched ~= true,
        'reentry falsely latched ' .. tostring(s.recall_recovery_fault_reason) .. ' after ' .. state)
    assert(root.helicopter.partner_skill_ready == true, 'reentry disabled prepared UI')
    assert(s.recall_survivor_cleanup == nil and next(rawget(_G, FAULTS) or {}) == nil)
    assert(lookups == 0, 'old passenger ownership scheduled new-world restoration')
    assert(touched == 0)
    assert(s.player_attached == false and s.zoe_attached == false)
    assert(s.player_visual_owned == false and s.zoe_visual_owned == false)
    assert(s.passengers_hidden_at == nil)
end

-- Merely calling the helper with a map-looking reason does not authorize
-- discarding a live passenger or resetting its genuine terminal fault.
for _, gate in ipairs({'not_loading', 'closed_retirement', 'wrong_epoch'}) do
    local s, root = fixture()
    s.player_attached, s.zoe_attached = true, true
    s.player_visual_owned, s.zoe_visual_owned = true, true
    s.passengers_hidden_at = 100
    root.map_loading, root.map_retirement_active = true, true
    root.map_transition_serial, root.map_retirement_epoch = 2, 2
    if gate == 'not_loading' then root.map_loading = false
    elseif gate == 'closed_retirement' then root.map_retirement_active = false
    else root.map_retirement_epoch = 1 end
    assert(not s:retire_map_loading_session_references('load_map_pre'))
    assert(s.player_attached and s.zoe_attached and s.player_visual_owned and s.zoe_visual_owned, gate)
    assert(s.passengers_hidden_at == 100)
end
rawset(_G, FAULTS, nil)
print('PASS p3_helicopter_map_reentry_test')
