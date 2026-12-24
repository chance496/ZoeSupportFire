package.path = "./?.lua;./?/init.lua;" .. package.path

local HelicopterService = require("zsf.helicopter.service")
local UE = require("zsf.ue")

local function equal(actual, expected, message)
    assert(actual == expected, message .. ": expected=" .. tostring(expected)
        .. " actual=" .. tostring(actual))
end

local function fixture(owned)
    local stats = {
        hook_calls = 0, unsafe_native_accesses = 0, weak_reads = 0,
        detach_calls = 0, destroy_calls = 0, visibility_writes = 0,
        scale_restores = 0,
    }
    local delayed = {}
    local player = { scale = 0.001 }
    function player:SetActorScale3D(scale)
        equal(scale.X, 1, "native dismount callback restores X scale")
        equal(scale.Y, 1, "native dismount callback restores Y scale")
        equal(scale.Z, 1, "native dismount callback restores Z scale")
        self.scale = scale.X
        stats.scale_restores = stats.scale_restores + 1
    end
    local live_rider = { GetOuter = function() return player end }
    -- UE4SS weak:get() can return an invalid UObject wrapper instead of nil.
    -- A table models that return contract. The poison counter catches unsafe
    -- native dispatch even when the production helper's pcall swallows error.
    local invalid_rider = { IsValid = function() return false end }
    function invalid_rider:GetOuter()
        stats.unsafe_native_accesses = stats.unsafe_native_accesses + 1
        error("simulated native GetOuter access on an invalid UObject")
    end
    local current_rider = invalid_rider
    local marker = { valid = true }
    marker.Rider = {
        get = function()
            stats.weak_reads = stats.weak_reads + 1
            return current_rider
        end,
    }
    -- Mock external SetRidingFlag hook: it resolves Rider before checking the
    -- flag and queues scale restoration on dismount. This deliberately models
    -- the observed interoperability contract; no Workshop files are loaded.
    local function external_ride_hook(context, is_riding)
        stats.hook_calls = stats.hook_calls + 1
        local observed_marker = context:get()
        local rider_component = observed_marker.Rider:get()
        local rider = rider_component:GetOuter()
        if not is_riding:get() then
            delayed[#delayed + 1] = {
                delay_ms = 300,
                callback = function()
                    rider:SetActorScale3D({ X = 1, Y = 1, Z = 1 })
                end,
            }
        end
    end
    function marker:IsValid() return self.valid end
    function marker:SetRidingFlag(riding)
        return external_ride_hook(
            { get = function() return self end },
            { get = function() return riding end }
        )
    end
    function marker:SetVisibility() stats.visibility_writes = stats.visibility_writes + 1 end
    function marker:SetHiddenInGame() stats.visibility_writes = stats.visibility_writes + 1 end
    function marker:K2_DetachFromComponent() stats.detach_calls = stats.detach_calls + 1 end
    function marker:K2_DestroyComponent()
        stats.destroy_calls = stats.destroy_calls + 1
        self.valid = false
    end
    local service = HelicopterService.new({}, UE.new({}), { emit = function() end }, {}, {})
    service.destroy_session_player_interact_sphere = function() end
    service.ride_marker, service.ride_marker_created = marker, owned
    return {
        service = service, marker = marker, stats = stats, delayed = delayed,
        player = player,
        native_dismount = function()
            current_rider = live_rider
            marker:SetRidingFlag(false)
            current_rider = invalid_rider
        end,
    }
end

local selected = arg and arg[1]
local passed, failed = 0, 0
local function test(name, body)
    if selected ~= nil and selected ~= name then return end
    local ok, failure = xpcall(body, debug.traceback)
    if ok then
        passed = passed + 1
        print("PASS " .. name)
    else
        failed = failed + 1
        print("FAIL " .. name .. "\n" .. tostring(failure))
    end
end

test("owned_marker_cleanup_after_native_dismount", function()
    local f = fixture(true)
    f.native_dismount()
    local native_events = f.stats.hook_calls
    f.service:destroy_session_ride_marker()
    equal(f.stats.unsafe_native_accesses, 0,
        "cleanup never dispatches an external hook onto the cleared Rider wrapper")
    equal(f.stats.hook_calls, native_events, "cleanup emits no synthetic dismount event")
    equal(f.stats.weak_reads, 1, "only the native event reads Rider while still associated")
    equal(f.stats.detach_calls, 1, "the owned marker is detached once")
    equal(f.stats.destroy_calls, 1, "the owned marker is destroyed once")
    equal(f.service.ride_marker, nil, "the marker reference is retired")
    equal(f.service.ride_marker_created, false, "the creation lease is retired")
    equal(#f.delayed, 1, "the original native scale callback remains scheduled")
    f.delayed[1].callback()
    equal(f.stats.scale_restores, 1, "cleanup preserves normal native scale restoration")
end)

test("owned_unridden_marker_cleanup", function()
    local f = fixture(true)
    f.service:destroy_session_ride_marker()
    equal(f.stats.unsafe_native_accesses, 0,
        "failed boarding cleanup never accesses an unassigned native Rider")
    equal(f.stats.hook_calls, 0, "an unridden marker emits no dismount event")
    equal(f.stats.detach_calls, 1, "an unused owned marker is still detached")
    equal(f.stats.destroy_calls, 1, "an unused owned marker is still destroyed")
end)

test("borrowed_marker_remains_untouched", function()
    local f = fixture(false)
    f.service:destroy_session_ride_marker()
    equal(f.stats.hook_calls, 0, "borrowed marker emits no event")
    equal(f.stats.weak_reads, 0, "borrowed marker's Rider is never inspected")
    equal(f.stats.visibility_writes, 0, "borrowed marker visibility is unchanged")
    equal(f.stats.detach_calls, 0, "borrowed marker is not detached")
    equal(f.stats.destroy_calls, 0, "borrowed marker is not destroyed")
    equal(f.marker.valid, true, "borrowed marker stays alive")
    equal(f.service.ride_marker, nil, "only the borrowed Lua reference is released")
end)

test("repeated_cleanup_is_idempotent", function()
    local f = fixture(true)
    f.service:destroy_session_ride_marker()
    local hook_calls = f.stats.hook_calls
    local weak_reads = f.stats.weak_reads
    f.service:destroy_session_ride_marker()
    equal(f.stats.hook_calls, hook_calls, "repeat cleanup emits no new event")
    equal(f.stats.weak_reads, weak_reads, "repeat cleanup never revisits the retired marker")
    equal(f.stats.detach_calls, 1, "repeat cleanup does not detach twice")
    equal(f.stats.destroy_calls, 1, "repeat cleanup does not destroy twice")
end)

test("native_dismount_scale_restore_is_preserved", function()
    local f = fixture(true)
    f.native_dismount()
    equal(f.stats.unsafe_native_accesses, 0, "ordinary native event resolves a live Rider")
    equal(f.stats.hook_calls, 1, "ordinary native event still reaches the external hook")
    equal(#f.delayed, 1, "ordinary native event schedules one scale callback")
    equal(f.delayed[1].delay_ms, 300, "external callback delay is preserved")
    f.delayed[1].callback()
    equal(f.player.scale, 1, "external callback restores player scale")
    equal(f.stats.scale_restores, 1, "external callback executes once")
end)

print("RIDE_MARKER_COMPATIBILITY passed=" .. passed .. " failed=" .. failed)
assert(passed + failed > 0, "no ride marker compatibility tests selected")
assert(failed == 0, "ride marker compatibility regressions failed")
