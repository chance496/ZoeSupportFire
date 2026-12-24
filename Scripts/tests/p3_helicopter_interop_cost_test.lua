-- Run from Scripts. Check contracts, not a machine-specific timing threshold.
package.path = './?.lua;./?/init.lua;' .. package.path
local H = require('zsf.helicopter.service')
local UE = require('zsf.ue')
local seen = {}
local function find_upvalue(fn, wanted)
    if seen[fn] then return nil end
    seen[fn] = true
    for i = 1, 200 do
        local name, value = debug.getupvalue(fn, i)
        if name == nil then break end
        if name == wanted then return value end
        if type(value) == 'function' then
            local found = find_upvalue(value, wanted)
            if found then return found end
        end
    end
end
local call
for _, method in pairs(H) do
    if type(method) == 'function' then
        call = find_upvalue(method, 'reflected_call')
        if call then break end
    end
end
assert(type(call) == 'function', 'compact reflection helper not found')
local alive, checks, reads = true, 0, 0
local owner
owner = setmetatable({IsValid = function()
    checks = checks + 1
    return alive
end}, {__index = function(_, name)
    reads = reads + 1
    assert(alive, 'expired owner reached reflection')
    if name == 'Echo' then
        return function(self, ...)
            assert(self == owner)
            return select('#', ...), ...
        end
    end
    error('unknown method')
end})
for _, args in ipairs({{n=0}, {n=3, [2]=false, [3]=7}, {n=64}}) do
    local ok, count, err = call(owner, 'Echo', table.unpack(args, 1, args.n))
    assert(ok and count == args.n and err == nil, 'varargs changed')
end
local ok, value, err = call({False = function() return false, 2 end}, 'False')
assert(ok and value == false and err == nil, 'false result changed')
ok, value, err = call({Nil = function() return nil, 2 end}, 'Nil')
assert(ok and value == nil and err == nil, 'nil first result changed')
local proxy = setmetatable({}, {__call = function(_, _, a, b)
    assert(a == nil and b == false)
    return 42
end})
assert(select(2, call({Proxy=proxy}, 'Proxy', nil, false)) == 42)
local nested = {Nested=function()
    return select(2, call({Inner=function() return 7 end}, 'Inner'))
end}
assert(select(2, call(nested, 'Nested')) == 7, 'reentrant call changed')
local old_reads = reads
alive = false
ok, value, err = call(owner, 'Echo')
assert(not ok and value == nil and type(err) == 'string' and reads == old_reads)
alive = true
ok, value, err = call(owner, 'Missing')
assert(not ok and value == nil and err:find('unknown method', 1, true))
for _, invalid in ipairs({false, 'unknown'}) do
    assert(not call({IsValid=function() return invalid end,
        Echo=function() error('must not call invalid owner') end}, 'Echo'))
end
assert(not call({IsValid=function() error('check failed') end}, 'Echo'))

local packed, original_pack = 0, table.pack
table.pack = function(...) packed=packed+1; return original_pack(...) end
local before_checks = checks
local dispatched, failure = pcall(function()
    for _=1,1000 do assert(call(owner, 'Echo', nil, false)) end
end)
table.pack = original_pack
assert(dispatched, failure)
assert(checks-before_checks == 1000, 'validity must remain fresh per call')
assert(packed == 0, 'compact helper allocated argument/result packs: '..packed)

local asset, loads, finds = nil, 0, 0
local replacement
local api = {
    StaticFindObject=function(path)
        if path:find('AssetRegistry', 1, true) then return nil end
        finds=finds+1; return asset
    end,
    LoadAsset=function() loads=loads+1; asset=replacement; return asset end,
}
local service = H.new({}, UE.new(api), {emit=function() end}, {}, {})
local live = {IsValid=function() return true end}
local expired = {IsValid=function() return false end}
asset = live
assert(service:load_object('/Test.Asset') == live and loads == 0 and finds == 1,
    'already loaded object must bypass LoadAsset')
asset, replacement = nil, live
assert(service:load_object('/Test.Asset') == live and loads == 1)
asset, replacement = expired, live
assert(service:load_object('/Test.Asset') == live and loads == 2)
asset, replacement = expired, expired
assert(service:load_object('/Test.Asset') == nil and loads == 3,
    'invalid post-load object was returned')
asset, replacement = nil, nil
assert(service:load_object('/Test.Asset') == nil and loads == 4)
print('PASS p3_helicopter_interop_cost_test packs=0 fresh_validity=true loaded_asset_fast_path=true fallback=true')
