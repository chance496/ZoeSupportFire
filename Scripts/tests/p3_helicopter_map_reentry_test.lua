package.path = './?.lua;./?/init.lua;' .. package.path
local H = require('zsf.helicopter.service')
local Result = require('zsf.result')
local fixture = require('tests.helicopter_fixture').new_fixture

-- Live 2026-09-05: mounted -> title -> same saved world, new player.
-- GetOff cannot finish in the retiring world. The production map clear must
-- discard scalar passenger ownership as well as its old UObject snapshots.
for _, state in ipairs({H.STATES.BOARDING, H.STATES.MOUNTED, H.STATES.DISMOUNTING}) do
    local s, root = fixture()
    local touched = 0
    local poison = setmetatable({}, {
        __index = function() touched = touched + 1; error('retired UObject read') end,
        __newindex = function() touched = touched + 1; error('retired UObject write') end,
    })
    s.active, s.state = true, state
    s.session_token = 'old-world-session'
    s.player, s.player_controller, s.zoe, s.rider_component = poison, poison, poison, poison
    s.player_visual_snapshot, s.zoe_visual_snapshot = { actor = poison }, { actor = poison }
    s.pending_boarding = { marker = poison }
    s.mounted_session = {
        token = 'old-world-session:mount:1', owner_session_token = s.session_token,
        player_address = 'old-player', runtime_generation = root.runtime_generation,
        actor_generation = root.actor_generation, deployment_serial = root.deployment_serial,
    }
    root.map_loading, root.map_cleanup_complete = true, false
    root.map_transition_serial, root.map_retirement_active, root.map_retirement_epoch = 1, true, 1
    assert(s:clear('load_map_pre').ok)
    assert(touched == 0, 'map clear inspected the retiring world')
    assert(s.player_visual_snapshot == nil and s.zoe_visual_snapshot == nil, 'passenger ownership survived map clear')
    assert(s.pending_boarding == nil and s.mounted_session == nil)

    root.map_loading, root.map_retirement_active, root.map_retirement_epoch = false, false, nil
    root.actor_generation, root.deployment_serial = root.actor_generation + 1, root.deployment_serial + 1
    s.install_hooks = function() return Result.ok(true) end
    s.schedule_tick_driver = function() return Result.ok(true) end
    assert(s:start().ok)
    -- The first party change in the new world looks like a recall. Nothing of the old world may
    -- be ended, restored or waited for because of it.
    s:on_recall()
    s:after_recall()
    assert(s.retiring == false and s.recalled_while_riding == false, 'the old ride is ended in the new world')
    assert(s:needs_tick_driver() == false, 'nothing is left to do after the first party change')
    -- New-world component preparation can settle while Zoe is still away.
    s.partner_component_verified, root.zoe.deployment_active = true, true
    root.helicopter.partner_skill_ready = true
    for _ = 1, 7 do s:tick() end
    assert(root.helicopter.partner_skill_ready == true, 'reentry disabled prepared UI')
    assert(touched == 0)
    assert(s.player_visual_snapshot == nil and s.zoe_visual_snapshot == nil)
end

-- Whatever the old world had not finished goes with it. The next world must not start with a
-- helicopter that is blocked until the game restarts.
do
    local s, root = fixture()
    s.active, s.state = true, H.STATES.DISMOUNTING
    s.recalled, s.retiring, s.recalled_while_riding, s.retirement_ticks = true, true, true, 39
    s.dismount_contained = true
    s.visual_restore_blocked = true
    s.proxy_cleanup_pending, s.proxy_cleanup_actor, s.proxy_cleanup_attempts = true, {}, 12
    root.map_loading, root.map_cleanup_complete = true, false
    root.map_transition_serial, root.map_retirement_active, root.map_retirement_epoch = 1, true, 1
    assert(s:clear('load_map_pre').ok)
    assert(s.state == H.STATES.ABSENT)
    for _, field in ipairs({'recalled', 'retiring', 'recalled_while_riding', 'dismount_contained',
        'visual_restore_blocked', 'proxy_cleanup_pending'}) do
        assert(s[field] == false, field .. ' survived into the next world')
    end
    assert(s.proxy_cleanup_actor == nil and s.proxy_cleanup_attempts == 0 and s.retirement_ticks == 0)
end

-- Merely calling the helper with a map-looking reason does not authorize
-- discarding a live passenger or resetting its genuine terminal fault.
for _, gate in ipairs({'not_loading', 'closed_retirement', 'wrong_epoch'}) do
    local s, root = fixture()
    s.player_visual_snapshot, s.zoe_visual_snapshot = {}, {}
    root.map_loading, root.map_retirement_active = true, true
    root.map_transition_serial, root.map_retirement_epoch = 2, 2
    if gate == 'not_loading' then root.map_loading = false
    elseif gate == 'closed_retirement' then root.map_retirement_active = false
    else root.map_retirement_epoch = 1 end
    assert(not s:retire_map_loading_session_references('load_map_pre'))
    assert(s.player_visual_snapshot and s.zoe_visual_snapshot, gate)
end
print('PASS p3_helicopter_map_reentry_test')
