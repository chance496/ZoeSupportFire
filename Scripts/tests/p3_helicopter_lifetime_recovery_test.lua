-- Regression cases from the 2026-09-05 stability audit. Run from Scripts.
package.path = './?.lua;./?/init.lua;' .. package.path
local H = require('zsf.helicopter.service')
local Result = require('zsf.result')
local AsyncRegistry = require('zsf.async_registry')
local f = assert(io.open('tests/p3_helicopter_service_test.lua', 'rb'))
local existing = f:read('*a'); f:close()
local boundary = assert(existing:find('local function bind_proxy_cleanup_identity', 1, true))
local new_fixture, object = assert(load(existing:sub(1, boundary-1)
    .. '\nreturn new_fixture, object', '@existing-fixture-header'))()

local function latest(actions, prefix)
    local selected, id = nil, -1
    for key, entry in pairs(actions.entries) do
        if key:sub(1, #prefix) == prefix and entry.token.action_id > id then
            selected, id = entry.callback, entry.token.action_id
        end
    end
    return assert(selected, 'missing callback ' .. prefix)
end

local function idle_probe(use_getter)
    local s, root, actions = new_fixture()
    root.actions = actions
    local z, c, a, action, cls = object('idle-z'), object('idle-c'),
        object('idle-a'), object('follow-action'), object('follow-class')
    cls.GetFullName = function() return '/Script/Pal.PalAIActionOtomoFollow' end
    action.GetClass = function() return cls end
    a.GetCurrentAction_BP = function() return action end
    c.ActionsComp = a
    if use_getter then c.GetAIActionComponent = function() return a end end
    z.GetController = function() return c end
    z.GetMovementBaseActor = function() return nil end
    z.K2_GetActorLocation = function() return {X=0,Y=0,Z=0} end
    local shooter = object('idle-shooter')
    shooter.IsShooting = function() return true end
    shooter.bIsDisableShootingTemporarily = false
    local char = object('idle-char')
    char.GetCurrentAction = function() return nil end
    s.zoe, s.state = z, H.STATES.ABSENT
    s.movement_component = function() return nil end
    s.zoe_action_component = function() return char end
    s.get_component = function(_, _, path)
        if path == '/Script/Pal.PalShooterComponent' then return shooter end
    end
    s.cached_parameter = function() return nil end
    local attempts = 0
    s.quiesce_all_zoe_shooter_triggers = function()
        attempts = attempts + 1; return true, 1
    end
    local resolved, route = s:zoe_ai_action_component(c)
    assert(resolved == a, 'production helper cannot resolve fixture')
    s:schedule_post_dismount_probe_chain('audit-idle')
    for _=1,5 do latest(actions, 'zsf_post_dismount_probe:')() end
    return attempts, route
end

local getter_count, getter_route = idle_probe(true)
local property_count, property_route = idle_probe(false)
assert(getter_count == 1 and property_count == 1)
print(('IDLE_API_FIXED: getter=%d/%s ActionsComp=%d/%s (five probes each)')
    :format(getter_count, getter_route, property_count, property_route))

local function airborne_fixture()
    local s, root, actions = new_fixture()
    root.actions = actions
    local z, c, a, m = object('air-z'), object('air-c'),
        object('air-actions'), object('air-movement')
    a.tick_enabled = true
    a.IsComponentTickEnabled = function(self) return self.tick_enabled end
    a.SetComponentTickEnabled = function(self, v) self.tick_enabled = v end
    c.ActionsComp = a
    z.GetController = function() return c end
    z.GetMovementBaseActor = function() return nil end
    z.K2_GetActorLocation = function() return {X=0,Y=0,Z=1000} end
    m.MovementMode = 3
    s.zoe, s.state = z, H.STATES.ABSENT
    root.zoe.actor_address = z.address
    s.movement_component = function(_, actor) if actor == z then return m end end
    s.get_component = function() return nil end
    s.get_components = function() return {} end
    s.preempt_zoe_character_action = function() return true end
    s.dispatch_zoe_ai_all_cancel = function() return true, 'audit-cancel' end
    s.quiesce_all_zoe_shooter_triggers = function() return true, 0 end
    return s, root, actions, a, m
end

do
    local s, _, actions, a, m = airborne_fixture()
    assert(s:begin_post_dismount_landing_assist('audit-reboard'))
    assert(a.tick_enabled == false)
    local pending = latest(actions, 'zsf_landing_assist:')
    -- Engine spawning/render/audio/cleanup are simulated. The production
    -- spawn/stop/return/finish and landing-AI ownership methods run unchanged.
    local world, player, proxy, cls = object('reboard-world'),
        object('reboard-player'), object('reboard-proxy'), object('proxy-class')
    player.GetWorld = function() return world end
    proxy.GetWorld = function() return world end
    proxy.SetActorEnableCollision = function() end
    proxy.SetActorTickEnabled = function() end
    s.player = player
    s.world = function() return world end
    s.sync_recall_recovery_world_fault = function() return false end
    s.is_local_authority = function() return true end
    s.ensure_proxy_class = function() return cls end
    s.entry_location = function() return {X=0,Y=0,Z=2000} end
    s.boarding_location = function() return {X=0,Y=0,Z=1500} end
    s.proxy_rotation = function() return {Pitch=0,Yaw=0,Roll=0} end
    s.spawn_actor = function() return Result.ok(proxy, 'mock-spawn', 'audit') end
    s.configure_proxy_actor = function() return true end
    s.start_propeller_sound = function() return Result.ok(true, 'mock-audio', 'audit') end
    s.detach = function() return true end
    s.begin_proxy_cleanup = function() return true end
    s.clock_now = function() return 100 end
    assert(s:spawn_session().ok)
    assert(s.state == H.STATES.APPROACHING)
    assert(type(s.landing_ai_restore_pending) == 'table')
    assert(pending().code == 'assist_superseded')
    assert(s.landing_assist_active == nil and a.tick_enabled == false)
    assert(s.mounted_ai_action_component_tick_snapshot == nil)
    -- The character physically lands while the proxy is still approaching.
    m.MovementMode = 1
    assert(s:on_skill_stop().ok)
    assert(s.state == H.STATES.RETURNING)
    s:update_return(103)
    for _=1,5 do latest(actions, 'zsf_post_dismount_probe:')() end
    assert(s.state == H.STATES.ABSENT)
    assert(a.tick_enabled == true and s.landing_assist_active == nil)
    assert(s.landing_ai_restore_pending == nil)
    assert(s.mounted_ai_action_component_tick_snapshot == nil)
    print('LANDING_HANDOFF_FIXED: canceled approach on ground => ABSENT, AI Tick=true, restore intent consumed')
end

do
    local s, root, _, a = airborne_fixture()
    local native_calls = 0
    root.actions = AsyncRegistry.new(root, {
        CancelDelayedAction = function() end,
        ExecuteInGameThreadWithDelay = function()
            native_calls = native_calls + 1
            error('audit injected delayed-action allocation failure')
        end,
    }, s.logger)
    assert(s:begin_post_dismount_landing_assist('audit-delay-failure') == false)
    assert(native_calls == 1 and next(root.actions.entries) == nil)
    assert(a.tick_enabled == true and s.landing_assist_active == nil)
    print('LANDING_SCHEDULE_FIXED: real AsyncRegistry schedule fails => AI Tick=true, no stranded lease')
end

do
    local s, root, _, a = airborne_fixture()
    assert(s:begin_post_dismount_landing_assist('mounted-handoff'))
    s:handoff_landing_ai_restore()
    s.state = H.STATES.MOUNTED
    assert(s:suppress_mounted_ai_action_component_tick('mounted-handoff'))
    assert(a.tick_enabled == false)
    assert(s.mounted_ai_action_component_tick_snapshot.enabled == true)
    assert(s.landing_ai_restore_pending == nil)
    assert(s:restore_mounted_ai_action_component_tick('test'))
    assert(a.tick_enabled == true)

    s.landing_ai_restore_pending = {
        runtime_generation = root.runtime_generation,
        actor_generation = root.actor_generation,
        deployment_serial = root.deployment_serial,
        zoe_address = root.zoe.actor_address,
    }
    root.map_loading = true
    s.zoe = setmetatable({}, { __index = function() error('stale UObject touched') end })
    assert(s:restore_pending_landing_ai('retired-map'))
    assert(s.landing_ai_restore_pending == nil)
end
print('PASS p3_helicopter_lifetime_recovery_test')
