package.path = "./?.lua;./?/init.lua;" .. package.path

local Bootstrap = require("zsf.bootstrap")
local Mock = require("tests.mock_ue4ss")
local STATICS_PATH = "/Script/Engine.Default__GameplayStatics"

-- Keep this mounted-player API surface fixture-local. Shared mocks continue
-- to exercise builds where the fallback cannot supply a usable controller.
local function fixture(mounted)
    local api, mock = Mock.new({
        active_flag = false, lifecycle_hook_loaded = true,
    })
    local f = { api = api, mock = mock, counts = {}, searches = 0 }
    local trainer = mock.objects.trainer
    local controller = mock.objects.controller
    local function count(name)
        f.counts[name] = (f.counts[name] or 0) + 1
    end
    local function object(address)
        local value = { address = address, valid = true }
        function value:IsValid() return self.valid == true end
        function value:GetAddress() return self.address end
        return value
    end
    f.object = object
    f.world = object(8001)
    f.statics = object(8101)
    f.candidate = controller
    f.local_controller = true
    f.rider = trainer
    f.trainer_world = f.world
    f.controller_world = f.world
    function f.statics:GetPlayerController(context, index)
        count("statics_controller")
        assert(context == trainer, "controller lookup used the wrong world context")
        assert(index == 0, "controller lookup used a different player index")
        return f.candidate
    end
    function controller:IsLocalController()
        count("local_controller")
        return f.local_controller
    end
    function controller:GetRiderCharacter()
        count("rider")
        return f.rider
    end
    function trainer:GetWorld()
        count("trainer_world")
        return f.trainer_world
    end
    function controller:GetWorld()
        count("controller_world")
        return f.controller_world
    end
    local original_get_controller = trainer.GetController
    function trainer:GetController()
        count("primary_controller")
        return original_get_controller(self)
    end
    local original_find = api.FindFirstOf
    api.FindFirstOf = function(class_name)
        if class_name == "PalPlayerCharacter" then
            f.searches = f.searches + 1
        end
        return original_find(class_name)
    end
    local original_static_find = api.StaticFindObject
    api.StaticFindObject = function(path)
        if path == STATICS_PATH then
            count("statics_lookup")
            return f.statics
        end
        return original_static_find(path)
    end
    if mounted then mock.controller_return = nil end
    local started = Bootstrap.start({
        api = api, environment = {}, sink = function() end,
        missile_salvo_enabled = false, log_level = "WARN",
        party_watchdog_profile = "CONTROL", party_roster_hook_enabled = false,
    })
    assert(started.ok, "fixture bootstrap failed")
    f.root = started.value
    local original_method_object = f.root.observer.ue.method_object
    function f.root.observer.ue:method_object(target, method, ...)
        local result = original_method_object(self, target, method, ...)
        if target == trainer and method == "GetController" then
            f.last_primary = result
        end
        return result
    end
    function f:pending()
        return assert(self.root.actions.entries[self.root.observation_key],
            "observer retry missing")
    end
    function f:tick() return self.mock:invoke(self:pending().handle) end
    function f:settle()
        self:tick()
        assert(not self.root.zoe.deployment_baseline_committed,
            "one sample incorrectly committed the initial baseline")
        self:tick()
        assert(self.root.zoe.deployment_baseline_committed,
            "two complete samples did not commit the initial baseline")
        assert(self.root.zoe.deployment_active == false,
            "controller resolution changed recalled Zoe into deployed Zoe")
        assert(not self.root.zoe.context_quarantined)
    end
    function f:finish(reason)
        assert(self.root:teardown(reason).ok, "fixture teardown failed")
    end
    return f
end

local fallback_names = {
    "statics_lookup", "statics_controller", "local_controller", "rider",
    "trainer_world", "controller_world",
}
local function fallback_counts(f)
    local result = {}
    for _, name in ipairs(fallback_names) do
        result[name] = f.counts[name] or 0
    end
    return result
end
local function assert_fallback_delta(f, before, expected, reason)
    for _, name in ipairs(fallback_names) do
        assert((f.counts[name] or 0) - before[name] == expected,
            reason .. ": unexpected " .. name .. " query count")
    end
end

-- Possessed pawns keep the exact original Result and do no fallback work.
local normal = fixture(false)
normal:settle()
local normal_counts = fallback_counts(normal)
local normal_result = normal.root.observer:resolve_controller(
    normal.mock.objects.trainer)
assert(normal_result == normal.last_primary and normal_result.ok)
assert(normal_result.value == normal.mock.objects.controller)
local normal_searches = normal.searches
for _ = 1, 40 do
    normal:tick()
    assert(normal:pending().delay_ms == 500, "CONTROL interval changed")
end
assert_fallback_delta(normal, normal_counts, 0, "possessed pawn")
assert(normal.searches == normal_searches, "normal trainer cache was discarded")
normal:finish("mounted-controller-normal")

-- Entering a world while riding must stabilize in two samples. Every later
-- callback resolves the local candidate afresh without another trainer search.
local mounted = fixture(true)
mounted:settle()
assert(mounted.root.observer.cached_trainer == mounted.mock.objects.trainer)
local mounted_counts = fallback_counts(mounted)
local mounted_searches = mounted.searches
local serial = mounted.root.deployment_serial
for _ = 1, 40 do
    mounted:tick()
    assert(mounted:pending().delay_ms == 500, "mounted CONTROL interval changed")
    assert(not mounted.root.zoe.context_quarantined)
    assert(mounted.root.zoe.deployment_active == false)
    assert(mounted.root.deployment_serial == serial)
end
assert_fallback_delta(mounted, mounted_counts, 40, "mounted fresh resolution")
assert(mounted.searches == mounted_searches,
    "mounted scans repeated the global trainer search")

mounted.mock.controller_return = mounted.mock.objects.controller
local dismounted_counts = fallback_counts(mounted)
for _ = 1, 3 do mounted:tick() end
assert_fallback_delta(mounted, dismounted_counts, 0, "dismounted pawn")
mounted.mock.controller_return = nil
local remounted_counts = fallback_counts(mounted)
for _ = 1, 3 do mounted:tick() end
assert_fallback_delta(mounted, remounted_counts, 3, "remounted pawn")
assert(mounted.searches == mounted_searches)
assert(mounted.root.deployment_serial == serial)
assert(mounted.root.zoe.deployment_active == false)

-- Address identity, rather than Lua wrapper identity, is authoritative. The
-- preceding statics wrapper is deliberately retired to detect long-lived use.
local old_statics = mounted.statics
local old_statics_reads = 0
function old_statics:IsValid()
    old_statics_reads = old_statics_reads + 1
    return false
end
function old_statics:GetPlayerController()
    old_statics_reads = old_statics_reads + 1
    error("retired statics wrapper was queried")
end
mounted.statics = mounted.object(8101)
function mounted.statics:GetPlayerController(context, index)
    assert(context == mounted.mock.objects.trainer and index == 0)
    return mounted.candidate
end
mounted.rider = mounted.object(mounted.mock.objects.trainer.address)
mounted.trainer_world = mounted.object(8002)
mounted.controller_world = mounted.object(8002)
mounted:tick()
assert(old_statics_reads == 0, "fallback retained a previous statics wrapper")
assert(not mounted.root.zoe.context_quarantined,
    "matching UObject addresses were rejected because Lua wrappers differed")
assert(mounted.searches == mounted_searches)

-- Cancellation cannot retract a callback already handed to UE4SS. A callback
-- invoked after map retirement must touch neither old objects nor lookup APIs.
local retired_callback = mounted.mock.delayed[mounted:pending().handle].callback
mounted.mock:invoke_load_map_pre()
assert(mounted.root.actions.entries[mounted.root.observation_key] == nil)
assert(mounted.root.observer.cached_trainer == nil)
local old_queries = 0
local seen = {}
local function count_retired_methods(value)
    if type(value) ~= "table" or seen[value] then return end
    seen[value] = true
    for key, method in pairs(value) do
        if type(method) == "function" then
            value[key] = function(...)
                old_queries = old_queries + 1
                return method(...)
            end
        end
    end
end
for _, value in pairs(mounted.mock.objects) do count_retired_methods(value) end
count_retired_methods(mounted.statics)
count_retired_methods(mounted.rider)
count_retired_methods(mounted.trainer_world)
count_retired_methods(mounted.controller_world)
local retired_searches = mounted.searches
local retired_lookups = mounted.counts.statics_lookup
retired_callback()
assert(old_queries == 0, "retired observer callback queried the previous world")
assert(mounted.searches == retired_searches,
    "retired observer callback searched the global object array")
assert(mounted.counts.statics_lookup == retired_lookups,
    "retired observer callback looked up GameplayStatics")
mounted:finish("mounted-controller-map-retirement")

local function throws() error("mounted fallback probe failure") end
local failures = {
    { "nil_statics", function(f) f.statics = nil end },
    { "invalid_statics", function(f) f.statics.valid = false end },
    { "statics_lookup_throws", function(f)
        local original = f.api.StaticFindObject
        f.api.StaticFindObject = function(path)
            if path == STATICS_PATH then throws() end
            return original(path)
        end
    end },
    { "nil_candidate", function(f) f.candidate = nil end },
    { "invalid_candidate", function(f)
        f.candidate = f.mock.objects.invalid_controller
    end },
    { "candidate_throws", function(f) f.statics.GetPlayerController = throws end },
    { "nonlocal_controller", function(f) f.local_controller = false end },
    { "nil_local_flag", function(f) f.local_controller = nil end },
    { "truthy_nonboolean_local_flag", function(f) f.local_controller = 1 end },
    { "local_flag_throws", function(f)
        f.mock.objects.controller.IsLocalController = throws
    end },
    { "wrong_rider", function(f) f.rider = f.object(5199) end },
    { "nil_rider", function(f) f.rider = nil end },
    { "invalid_rider", function(f)
        f.rider = f.object(5001)
        f.rider.valid = false
    end },
    { "rider_throws", function(f)
        f.mock.objects.controller.GetRiderCharacter = throws
    end },
    { "rider_address_throws", function(f)
        f.rider = f.object(5001)
        f.rider.GetAddress = throws
    end },
    { "rider_address_nil", function(f) f.rider = f.object(nil) end },
    { "different_world", function(f) f.controller_world = f.object(8999) end },
    { "nil_trainer_world", function(f) f.trainer_world = nil end },
    { "nil_controller_world", function(f) f.controller_world = nil end },
    { "invalid_world", function(f) f.world.valid = false end },
    { "trainer_world_throws", function(f)
        f.mock.objects.trainer.GetWorld = throws
    end },
    { "controller_world_throws", function(f)
        f.mock.objects.controller.GetWorld = throws
    end },
    { "world_address_throws", function(f) f.world.GetAddress = throws end },
    { "primary_and_fallback_throw", function(f)
        f.mock.objects.trainer.GetController = throws
        f.statics.GetPlayerController = throws
    end },
}

for _, case in ipairs(failures) do
    local label, invalidate = case[1], case[2]
    local f = fixture(false)
    f:settle()
    local prior_serial = f.root.deployment_serial
    f.mock.controller_return = nil
    invalidate(f)
    local result = f.root.observer:resolve_controller(f.mock.objects.trainer)
    assert(result == f.last_primary and not result.ok,
        label .. ": fallback replaced the primary failure Result")
    f:tick()
    assert(f.root.zoe.context_quarantined,
        label .. ": failed ownership/world validation escaped quarantine")
    assert(f.root.observer.cached_trainer == nil,
        label .. ": failed fallback retained the trainer UObject")
    assert(f.root.observer.holder_class == nil,
        label .. ": failed fallback retained the holder-class UObject")
    assert(f.root.observation_context == nil)
    assert(f.root.zoe.deployment_active == false)
    assert(f.root.deployment_serial == prior_serial,
        label .. ": failed fallback invented a deployment transition")
    assert(f.root.observer.scan_retry_pending)
    assert(f.root.observer.last_inconclusive_reason == "controller_probe_failed")
    assert(f:pending().delay_ms == 500, label .. ": prompt retry was lost")
    f:finish("mounted-controller-failure-" .. label)
end

print("PASS p2_mounted_party_controller_test primary_unchanged=true mounted_scans=40 global_trainer_searches_added=0 local_rider_world_checks=true dismount_remount=true fresh_wrappers=true map_fence=true bootstrap_samples=2 fallback_failures=" .. #failures)
