package.path = './?.lua;./?/init.lua;' .. package.path
local H = require('zsf.helicopter.service')
local Result = require('zsf.result')
local f=assert(io.open('tests/p3_helicopter_service_test.lua','rb'))
local source=f:read('*a'); f:close()
local boundary=assert(source:find('local function bind_proxy_cleanup_identity',1,true))
local fixture,obj=assert(load(source:sub(1,boundary-1)..'\nreturn new_fixture, object'))()
local function setup()
    local s,root=fixture()
    s.active=true; s.state=H.STATES.MOUNTED; s.session_token='teleport-mount'
    s.context_actor_generation=root.actor_generation
    s.context_deployment_serial=root.deployment_serial
    local controller,state,teleport=obj('controller'),obj('state'),obj('teleport')
    controller.PlayerState=state; state.SyncTeleportComp=teleport
    teleport.SyncTeleportState=0; s.player_controller=controller
    local calls={teardown=0,dismount=0,mounted=0}
    s.force_teardown=function(self,reason)
        assert(reason=='native_sync_teleport' or reason=='native_homeward_action')
        calls.reason=reason
        calls.teardown=calls.teardown+1; self.state=H.STATES.DISMOUNTING
        return false
    end
    s.update_dismount=function(self) calls.dismount=calls.dismount+1; self.state=H.STATES.ABSENT end
    return s,root,teleport,calls
end
do
    local s,_,t,calls=setup()
    assert(not s:update_teleport_guard(0) and calls.teardown==0)
    t.SyncTeleportState=3
    assert(s:update_teleport_guard(.2) and calls.teardown==1)
    assert(s.teleport_teardown_pending)
    assert(s:update_teleport_guard(.3) and calls.dismount==1)
    assert(not s.teleport_teardown_pending)
    assert(not s:update_teleport_guard(.4) and calls.teardown==1)
end
for _,guard in ipairs({'map','generation','deployment','absent','unknown'}) do
    local s,root,t,calls=setup(); t.SyncTeleportState=3
    if guard=='map' then root.map_loading=true
    elseif guard=='generation' then root.actor_generation=root.actor_generation+1
    elseif guard=='deployment' then root.deployment_serial=root.deployment_serial+1
    elseif guard=='absent' then s.state=H.STATES.ABSENT
    elseif guard=='unknown' then t.SyncTeleportState=99 end
    assert(not s:update_teleport_guard(0) and calls.teardown==0,guard)
end
do
    local s,root,t,calls=setup(); t.SyncTeleportState=1
    s.pending_native_partner_request={}; s.resummon_request={}
    s.clock_now=function() return 1 end
    s.retain_stale_native_getoff_lifetime=function() end
    s.retire_stale_partner_preparation=function() end
    s.needs_tick_driver=function() return true end
    s.is_native_ride_active=function() error('mounted renewal ran during teleport') end
    s.tick_driver='test-loop'
    assert(s:tick().ok and calls.teardown==1)
    assert(s.pending_native_partner_request==nil and s.resummon_request==nil)
    assert(s:tick().ok and calls.dismount==1)
end

local function homeward(s)
    local player,component,action,class=obj('original-player'),obj('actions'),obj('homeward'),obj('homeward-class')
    s.player=player
    player.GetActionComponent=function() return component end
    component.GetOwner=function() return player end
    component.GetCurrentAction=function() return action end
    action.IsA=function(_,candidate) return candidate==class end
    action.GetActionCharacter=function() return player end
    action.bIsEndAction=false
    s.ue.static_find=function(_,path)
        assert(path=='/Game/Pal/Blueprint/Action/Common/BP_ActionReturnToBaseCamp.BP_ActionReturnToBaseCamp_C')
        return Result.ok(class)
    end
    return player,component,action
end

-- Live failure: the original player's Homeward action is active, but
-- SyncTeleportState is still None. This must stop mounted renewal now.
do
    local s,_,t,calls=setup()
    homeward(s)
    assert(t.SyncTeleportState==0 and s:update_teleport_guard(0))
    assert(calls.teardown==1 and calls.reason=='native_homeward_action')
    assert(s:update_teleport_guard(.1) and calls.dismount==1)
    assert(not s:update_teleport_guard(.2),'completed action guard ran while absent')
end
for _,guard in ipairs({'ended','other_action','foreign_action','foreign_component','missing_class','invalid','no_current'}) do
    local s,_,_,calls=setup()
    local _,component,action=homeward(s)
    if guard=='ended' then action.bIsEndAction=true
    elseif guard=='other_action' then action.IsA=function() return false end
    elseif guard=='foreign_action' then action.GetActionCharacter=function() return obj('other-player') end
    elseif guard=='foreign_component' then component.GetOwner=function() return obj('other-player') end
    elseif guard=='missing_class' then s.ue.static_find=function() return Result.err('missing') end
    elseif guard=='invalid' then action.valid=false
    elseif guard=='no_current' then component.GetCurrentAction=function() return nil end end
    assert(not s:update_teleport_guard(0) and calls.teardown==0,guard)
end

-- Exercise the real one-way native GetOff transaction, including fallback.
-- Homeward alone preserves its original action's animation; ordinary exits
-- keep stock flags and no case dispatches two ownership mutations.
for _,mode in ipairs({'homeward','ordinary','ended','fallback','fallback_ended'}) do
    local s,root=fixture()
    local player,_,action=homeward(s)
    local controller,rider,marker,utility=obj('controller'),obj('rider'),obj('marker'),obj('utility')
    local riding,calls=true,0
    local reason=mode=='ordinary' and 'ordinary_dismount' or 'native_homeward_action'
    s.active=true; s.state=H.STATES.DISMOUNTING; s.session_token='homeward-getoff'
    s.player_controller=controller; s.rider_component=rider; s.ride_marker=marker; s.pal_utility=utility
    controller.GetRiderCharacter=function() return player end
    controller.IsRiding=function() return riding end
    rider.GetRideMarker=function() return riding and marker or nil end
    rider.IsRiding=function() return riding end
    local function off(skip,preserve)
        assert(skip==true)
        assert(preserve==(mode=='homeward' or mode=='fallback'),'wrong animation policy for '..mode)
        calls=calls+1; riding=false; return true
    end
    utility.GetOffFromPal=function(_,who,skip,preserve)
        assert(who==player); return off(skip,preserve)
    end
    rider.GetOff=function(_,skip,preserve) return off(skip,preserve) end
    if mode=='ended' then action.bIsEndAction=true end
    if mode=='fallback' or mode=='fallback_ended' then
        s.pal_utility_default=function() return nil end
        assert(not s:native_get_off(reason) and calls==0)
        s.tick_serial=s.tick_serial+1
        if mode=='fallback_ended' then action.bIsEndAction=true end
    end
    assert(not s:native_get_off(reason) and calls==1)
    assert(not s:native_get_off(reason) and calls==1,'same-tick duplicate GetOff')
    s.tick_serial=s.tick_serial+1
    assert(s:native_get_off(reason) and calls==1,'GetOff did not confirm on later tick')
end
print('PASS p3_helicopter_teleport_test')
