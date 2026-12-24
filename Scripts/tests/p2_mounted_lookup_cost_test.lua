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
-- The watch over Zoe's hit animation, played with the real timer tokens: two seconds of the same hit are
-- ended, everything else is left alone, and in a helicopter session it does not touch the game at all.
local AsyncRegistry = require("zsf.async_registry")
local Runtime = require("zsf.runtime")
local reads, stops, animation = 0, 0, "AM_NPC_Female_Idle"
local logger = { emit = function() end, result = function() end, is_enabled = function() return false end }
local timers = {}
local api = {
    ExecuteInGameThreadWithDelay = function(_delay, callback)
        timers[#timers + 1] = callback
        return #timers
    end,
    CancelDelayedAction = function(handle) timers[handle] = nil; return true end,
}
local ue = UE.new(api)
local zoe, mesh, anim, montage = object(1), object(2), object(3), object(4)
function zoe:IsValid() reads = reads + 1; return true end
function zoe:GetMainMesh() return mesh end
function mesh:GetAnimInstance() return anim end
function anim:GetCurrentActiveMontage() return animation and montage or nil end
function anim:Montage_Stop(blend, what)
    assert(blend == 0.1 and what == montage, "only the stuck animation is ended")
    stops = stops + 1
end
function montage:GetFullName() return "AnimMontage /Mock/" .. animation end
local root = Runtime.acquire({}, logger)
root:bind({ actions = AsyncRegistry.new(root, api, logger) })
root.active = true
root.zoe = { deployment_active = true }
root.missile_salvo_actor = zoe
local menu_questions = 0
root.mod_options_bridge = { sync = function() menu_questions = menu_questions + 1 end }
root.helicopter_service = { state = "ABSENT" }
local observer = NativeTargetObserver.new(root, ue, logger)
observer.active = true
local function sample(count)
    for _ = 1, count do
        local callback = table.remove(timers)
        assert(callback ~= nil and #timers == 0, "the watch goes on with one timer")
        callback()
    end
end
observer:start_hit_watch(root.deployment_serial)
sample(100)
assert(stops == 0, "an ordinary animation is left alone")
animation = "AM_NPC_Female_Hit"
sample(13)
assert(stops == 0, "an ordinary hit is left alone")
animation = nil
sample(1)
animation = "AM_NPC_Female_Hit"
sample(13)
assert(stops == 0, "two hits with a pause between them are no stuck hit")
sample(1)
assert(stops == 1, "two seconds of hit animation are ended")
sample(14)
assert(stops == 2, "and again, if she gets stuck again")
sample(10)
root.helicopter_service.state = "MOUNTED"
local before = reads
sample(20)
assert(reads == before and stops == 2, "in a helicopter session the watch rests")
root.helicopter_service.state = "ABSENT"
sample(13)
assert(stops == 2, "the count starts anew after a ride")
assert(menu_questions == 100 + 13 + 1 + 13 + 1 + 14 + 10 + 20 + 13, "the option menu is asked at every turn")
root:advance_deployment_serial(false, "recall")
sample(1)
assert(#timers == 0 and reads > 0, "a recall ends the watch")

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

print("PASS p2_mounted_lookup_cost_test stuck_hit=2s rests_while_riding=true recall_ends_watch=true null_gets=0/400 invalid_nonzero_unknown=true")
