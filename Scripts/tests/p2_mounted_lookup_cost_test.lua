package.path = "./?.lua;./?/init.lua;" .. package.path

local NativeTargetObserver = require("zsf.combat.native_target_observer")
local ZoeObserver = require("zsf.zoe_observer")
local UE = require("zsf.ue")

local function object(address)
    local value = { valid = true, address = address }
    function value:IsValid() return self.valid end
    function value:GetAddress() return self.address end
    return value
end
local assets, lookups, playing_queries, stops = {}, 0, 0, 0
local unavailable = false
local api = { StaticFindObject = function(path)
    lookups = lookups + 1
    if unavailable then return nil end
    assets[path] = assets[path] or object(1000 + lookups)
    return assets[path]
end }
local ue = UE.new(api)
local actor, mesh, anim = object(1), object(2), object(3)
local active_montage = object(4)
local active_name = "AnimMontage /Mock/AM_NPC_Female_Idle"
function actor:GetMainMesh() return mesh end
function mesh:GetAnimInstance() return anim end
function anim:Montage_IsPlaying(_asset)
    playing_queries = playing_queries + 1
    return false
end
function anim:GetCurrentActiveMontage() return active_montage end
function active_montage:GetFullName() return active_name end
function anim:Montage_Stop() stops = stops + 1 end
local root = { actor_generation = 1, runtime_generation = 1,
    deployment_serial = 1, combat = {}, active = true,
    zoe = { deployment_active = true } }
local observer = NativeTargetObserver.new(root, ue, { emit = function() end })
observer.active = true
local function sample() observer:suppress_melee_montage(actor, false) end
for _ = 1, 100 do sample() end
assert(lookups == 2, "unchanged loaded assets were repeatedly looked up")
assert(playing_queries == 200, "asset caching slowed the actual montage checks")
assert(stops == 0, "idle animation was stopped")

-- Invalidated assets are replaced in the same sample, without waiting for a
-- missing-asset timer. The old invalid asset never reaches Montage_IsPlaying.
local replace_path, replaced = next(assets)
replaced.valid = false
assets[replace_path] = object(9000)
sample()
assert(lookups == 3 and playing_queries == 202)
function replaced:IsValid() error("retired asset touched") end
sample()
assert(lookups == 3 and playing_queries == 204)

-- Every lifetime fence discards old wrappers before inspecting them.
for _, field in ipairs({ "actor_generation", "runtime_generation", "deployment_serial" }) do
    for path, asset in pairs(assets) do
        function asset:IsValid() error("previous lifetime asset touched") end
        assets[path] = object(10000 + lookups)
    end
    root[field] = root[field] + 1
    local before = lookups
    sample()
    assert(lookups == before + 2)
end
observer:clear_melee_montage_assets()
assert(observer.melee_montage_assets == nil)

-- Missing assets do not launch 200 repeated searches. Active-montage
-- suppression still works on every sample, and later loading is discovered.
unavailable = true
active_name = "AnimMontage /Mock/AM_NPC_Female_Melee"
local before_lookup, before_stops = lookups, stops
for _ = 1, 100 do sample() end
assert(lookups - before_lookup <= 30, "missing-asset retries were not bounded")
assert(stops - before_stops == 100, "negative cache disabled the active montage layer")
unavailable = false
local before_playing = playing_queries
for _ = 1, 7 do sample() end
assert(playing_queries > before_playing, "late-loaded assets were never discovered")
active_name = "AnimMontage /Mock/AM_NPC_Female_Hit"
before_stops = stops
for _ = 1, 14 do sample() end
assert(stops == before_stops + 1, "stuck-hit recovery policy changed")

-- Quarantine and map teardown must retire without asking old assets anything.
for _, entry in pairs(observer.melee_montage_assets) do
    if entry.object then
        function entry.object:IsValid() error("teardown queried asset") end
    end
end
assert(observer:clear("map_loading").ok)
assert(observer.melee_montage_assets == nil)

observer.active = true
for path in pairs(assets) do assets[path] = object(20000 + lookups) end
sample()
for _, entry in pairs(observer.melee_montage_assets) do
    if entry.object then
        function entry.object:IsValid() error("recall queried asset") end
    end
end
root.deployment_serial = root.deployment_serial + 1
assert(observer:retire_recalled_deployment({ deployment_serial = root.deployment_serial }))
assert(observer.melee_montage_assets == nil, "recall retained asset wrappers")

-- A native null proxy is absence only when its address explicitly equals zero.
-- Nonzero invalid handles remain unknown; native parameter wrappers still work.
local null_gets, null_addresses = 0, 0
local null = object(0)
null.valid = false
function null:GetAddress() null_addresses = null_addresses + 1; return self.address end
function null:get() null_gets = null_gets + 1; error("null member reflection") end
local party = ZoeObserver.new({ zoe = {} }, ue, {})
for _ = 1, 400 do
    local found = party:unwrap_optional_object(null, "empty_slot")
    assert(found.ok and found.value == nil)
end
assert(null_gets == 0 and null_addresses == 400,
    "native empty slots still execute the failing get() lookup")
null.address = 88
local stale = party:unwrap_optional_object(null, "invalid_nonzero")
assert(not stale.ok and null_gets == 1, "nonzero invalid object was treated as absence")
local live = object(99)
local wrapped = { get = function() return live end }
local result = party:unwrap_optional_object(wrapped, "remote_param")
assert(result.ok and result.value == live, "native parameter wrapper stopped unwrapping")
local empty_param = { get = function() return nil end }
assert(party:unwrap_optional_object(empty_param, "empty_remote_param").ok)

print("PASS p2_mounted_lookup_cost_test loaded_searches=2/200 montage_checks=200 missing_searches<=30/200 late_load=true same_tick_replacement=true lifetime_fences=3 stuck_hit=true null_gets=0/400 invalid_nonzero_unknown=true")
