package.path = './?.lua;./?/init.lua;' .. package.path
local Recovery = require('zsf.party_recovery')
local Result = require('zsf.result')
local function obj(id, fields)
    fields = fields or {}; fields.address = tostring(id); fields.valid = true
    return fields
end
local function fixture()
    local root = { active=true, runtime_generation=1, map_transition_serial=0 }
    local logs, calls = {}, {}
    local parameter = obj(101, {dead=false, character_id='Eagle'})
    local old_parameter = obj(100)
    local partner = obj(201, {flags={}, restricted=false})
    local actor = obj(301, {partner=partner}); partner.owner=actor
    local handle = obj(401, {parameter=parameter, actor=actor})
    local holder = obj(501, {handle=handle, pending=0})
    local glider = obj(601, {CurrentGliderPalID='Eagle',
        CurrentGliderIndividualParameter=old_parameter,
        CurrentGlider=obj(602,{kind='pal'}), bIsGliding=false, gliding=false})
    local trainer = obj(701, {BP_GliderComponent=glider, authority=true})
    local roster = {
        {slot=0,character_id='Eagle',handle_address='401',parameter_address='101'},
        {slot=1,character_id='GrassBoss',handle_address='402',parameter_address='102'},
    }
    local context={trainer=trainer,holder=holder,glider_probe_roster=roster}
    local ue = {}
    function ue:is_valid(v) return v and v.valid and Result.ok(true) or Result.err('invalid') end
    function ue:address(v) return Result.ok(v.address) end
    function ue:member(v,k)
        if k:find('Pending',1,true) == 1 then
            return Result.ok({GetArrayNum=function() return v.pending end})
        end
        return Result.ok(v[k])
    end
    function ue:text(v) return Result.ok(v) end
    function ue:fname(v) return Result.ok(v) end
    function ue:static_find(path)
        if self.class_missing and path:find('BP_Glider_Item_Base',1,true) then
            return Result.err('class_missing')
        end
        return Result.ok(obj('class'))
    end
    function ue:method(v,k,_,a,b)
        calls[#calls+1]={name=k,a=a,b=b}
        if not v then return Result.err('invalid') end
        if k=='HasAuthority' then return Result.ok(v.authority) end
        if k=='GetOtomoIndividualHandle' then return Result.ok(v.handle) end
        if k=='TryGetIndividualParameter' then return Result.ok(v.parameter) end
        if k=='TryGetIndividualActor' then return Result.ok(v.actor) end
        if k=='GetCharacterID' then return Result.ok(v.character_id) end
        if k=='IsDead' then return Result.ok(v.dead) end
        if k=='GetComponentByClass' then return Result.ok(v.partner) end
        if k=='GetOwner' then return Result.ok(v.owner) end
        if k=='IsA' then return Result.ok(v.kind=='item') end
        if k=='IsGliding' then return Result.ok(v.gliding) end
        if k=='IsDisableGlider' then return Result.ok(next(v.flags)~=nil) end
        if k=='IsRestrictedByItems' then return Result.ok(v.restricted) end
        if k=='SetDisableGlider_ToAll' then
            assert(a=='ZSF_PresetGliderRebind','foreign flag mutation')
            if b then v.flags[a]=true else
                if v.release_fails then return Result.err('release_failed') end
                v.flags[a]=nil
            end
            return Result.ok(nil)
        end
        if k=='RequestCheckAndUpdateCurrentGlider_ToAll' then
            -- Model the verified shipping same-soft-class early return.
            local selected = next(partner.flags)==nil and 'Eagle' or 'None'
            if selected ~= v.CurrentGliderPalID then
                v.CurrentGliderPalID=selected
                v.CurrentGliderIndividualParameter=selected=='Eagle' and parameter or nil
                v.CurrentGlider=selected=='Eagle' and obj(602,{kind=v.keep_item and 'item' or 'pal'}) or nil
            end
            return Result.ok(nil)
        end
        error('unexpected method '..k)
    end
    local service=Recovery.new(root,ue,{emit=function(_,level,event,fields)
        logs[#logs+1]={level=level,event=event,fields=fields}
    end})
    service:reset_epoch()
    service.remaining=8
    return service,context,root,holder,glider,parameter,partner,calls,logs
end

do
    local s,c,root,holder=fixture()
    assert(s:accept_census(c.glider_probe_roster,0))
    holder.pending=1
    assert(s:pending(holder)==2 and root.party_transition_pending)
    assert(not s:accept_census(c.glider_probe_roster,2))
    holder.pending=0
    assert(not s:accept_census(c.glider_probe_roster,0),'preset needs stable second census')
    assert(s:accept_census(c.glider_probe_roster,0))
    assert(not root.party_transition_pending and s.remaining==8)
    c.glider_probe_roster[1].slot=3
    assert(not s:accept_census(c.glider_probe_roster,0))
    assert(s:accept_census(c.glider_probe_roster,0))
end
do
    local s,c,_,_,g,p,partner,_,logs=fixture()
    assert(s:observe(c).value==true,'same class stale parameter was not rebound')
    assert(g.CurrentGliderIndividualParameter==p and next(partner.flags)==nil)
    assert(logs[1].event=='party_glider_recovered' and logs[1].fields.native_rebind)
end
for _,guard in ipairs({'gliding','restricted','dead','foreign_flag','client','other_glider','pending','current'}) do
    local s,c,_,h,g,p,partner,calls=fixture()
    if guard=='gliding' then g.gliding=true
    elseif guard=='restricted' then partner.restricted=true
    elseif guard=='dead' then p.dead=true
    elseif guard=='foreign_flag' then partner.flags.vanilla=true
    elseif guard=='client' then c.trainer.authority=false
    elseif guard=='other_glider' then g.CurrentGliderPalID='Other'
    elseif guard=='pending' then h.pending=1
    elseif guard=='current' then g.CurrentGliderIndividualParameter=p end
    s:observe(c)
    for _,call in ipairs(calls) do
        assert(call.name~='SetDisableGlider_ToAll' and call.name~='RequestCheckAndUpdateCurrentGlider_ToAll',guard)
    end
end

-- Live 2026-09-05: preset kept the exact Eagle handle/parameter, but
-- CurrentGlider was BP_Glider_Good (equipment) while CurrentGliderPalID
-- still said Eagle. Cached identity alone must not authorize healthy status.
do
    local s,c,_,_,g,p,partner,_,logs=fixture()
    g.CurrentGliderIndividualParameter=p
    g.CurrentGlider=obj(603,{kind='item'})
    assert(s:observe(c).value==true,'equipment glider hidden behind current Eagle ID was not repaired')
    assert(g.CurrentGlider.kind=='pal' and next(partner.flags)==nil)
    assert(logs[1].event=='party_glider_recovered')
end
do
    local s,c,_,_,g,p,_,calls=fixture()
    g.CurrentGliderIndividualParameter=p
    s.ue.class_missing=true
    assert(s:observe(c).code=='party_recovery_glider_class_unknown')
    for _,call in ipairs(calls) do
        assert(call.name~='SetDisableGlider_ToAll' and call.name~='RequestCheckAndUpdateCurrentGlider_ToAll')
    end
end
do
    local s,c,_,_,g,p,partner,_,logs=fixture()
    g.CurrentGliderIndividualParameter=p
    g.CurrentGlider=obj(603,{kind='item'}); g.keep_item=true
    assert(not s:observe(c).value,'ID repair alone was incorrectly reported as success')
    assert(logs[1].event=='party_glider_recovery_unverified')
    assert(next(partner.flags)==nil,'unverified repair leaked its temporary flag')
    for _=1,20 do s:observe(c) end
    assert(s.attempts==2,'unverified repair exceeded its bounded mutation budget')
end
do
    local s,c,_,_,g,_,partner=fixture()
    partner.release_fails=true
    assert(not s:observe(c).value and s.cleanup_pending)
    partner.release_fails=false
    assert(s:observe(c).value and not s.cleanup_pending)
    assert(next(partner.flags)==nil and g.CurrentGliderPalID=='Eagle')
end
do
    local s,c,root,_,_,_,_,calls=fixture()
    root.map_transition_serial=1
    s:observe(c)
    assert(#calls==0,'old-map recovery survived map retirement')
    s.remaining=0
    for _=1,100 do s:observe(c) end
    assert(#calls==0,'idle recovery has gameplay cost')
end
print('PASS p2_party_recovery_test')
