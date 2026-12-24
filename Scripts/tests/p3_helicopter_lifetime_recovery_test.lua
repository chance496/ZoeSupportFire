-- Regression cases from the 2026-09-05 stability audit. Run from Scripts.
package.path = './?.lua;./?/init.lua;' .. package.path
local H = require('zsf.helicopter.service')
local Fixture = require('tests.helicopter_fixture')
local new_fixture, object = Fixture.new_fixture, Fixture.object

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
    local z, c, a, action = object('idle-z'), object('idle-c'),
        object('idle-a'), object('follow-action')
    action.class = 'Class /Script/Pal.PalAIActionOtomoFollow'
    a.GetCurrentAction_BP = function() return action end
    c.ActionsComp = a
    if use_getter then c.GetAIActionComponent = function() return a end end
    z.GetController = function() return c end
    z.GetMovementBaseActor = Fixture.nothing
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
    s:watch_weapon_after_ride()
    local check = latest(actions, 'zsf_zoe_weapon_after_ride')
    actions.entries = {}
    check()
    assert(next(actions.entries) == nil, 'the weapon is quiet, but it is still watched')
    return attempts, route
end

local getter_count, getter_route = idle_probe(true)
local property_count, property_route = idle_probe(false)
assert(getter_count == 1 and property_count == 1)
print(('IDLE_API_FIXED: getter=%d/%s ActionsComp=%d/%s (first check)')
    :format(getter_count, getter_route, property_count, property_route))

print('PASS p3_helicopter_lifetime_recovery_test')
