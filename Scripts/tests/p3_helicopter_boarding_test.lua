-- Boarding that breaks off. Whatever fails, the player stands on the ground, visible and solid,
-- Zoe is as she was, the helicopter is gone and the next one works.
package.path = "./?.lua;./?/init.lua;" .. package.path

local Game = require("tests.helicopter_game")
local Checks = require("tests.helicopter_checks")

local function check_boarding(title, expected, break_it)
    local game = Game.new()
    local ok, failure = xpcall(function()
        game:summon()
        game:run(2)
        game:call_helicopter()
        local mend = break_it(game, game.service)
        game:arrive()
        game:run(8)
        Checks.assert_ride_is_over(game)
        Checks.assert_condition(game, Checks.OUT, "After the failure")
        assert(expected == nil or Checks.count_reports(game, expected) == 1, "nobody was told")
        Checks.assert_no_reports(game, expected and { [expected] = true })
        mend()
        game.reports = {}
        Checks.assert_ride_works(game)
        Checks.assert_no_reports(game)
    end, debug.traceback)
    assert(ok, title .. ": " .. tostring(failure))
end

-- Lets one method of the service fail until it is mended.
local function failing(name, result)
    return function(_, service)
        service[name] = function() return result end
        return function() service[name] = nil end
    end
end

check_boarding("she has no seat", nil, failing("create_session_ride_marker", nil))
check_boarding("her action cannot be stopped", nil,
    failing("preempt_zoe_character_action", false))
check_boarding("she cannot be moved", nil, failing("teleport", false))
check_boarding("she cannot fly", nil, failing("configure_zoe_as_flying_mount", false))
check_boarding("the helicopter does not hold", nil, failing("attach_to_component", false))
check_boarding("her flight cannot be set", "helicopter_flight_tuning_failed",
    failing("apply_zoe_flight_tuning", false))

check_boarding("the game refuses the ride", "helicopter_native_ride_rejected", function(game)
    local rider = game.player.components["/Script/Pal.PalRiderComponent"]
    local ride = rider.Ride
    rider.Ride = function() return false end
    return function() rider.Ride = ride end
end)

-- The helicopter is destroyed while it waits for them, or in the moment the ride starts.
check_boarding("the helicopter is gone too early", nil, function(game, service)
    local seat = service.seat_passengers
    service.seat_passengers = function(self)
        game:helicopter():K2_DestroyActor()
        return seat(self)
    end
    return function() service.seat_passengers = nil end
end)
check_boarding("the helicopter is gone", nil, function(game)
    local rider = game.player.components["/Script/Pal.PalRiderComponent"]
    local ride = rider.Ride
    rider.Ride = function(...)
        game:helicopter().SetActorTickEnabled = function() error("destroyed") end
        return ride(...)
    end
    return function() rider.Ride = ride end
end)

-- The game never says that the player sits there.
check_boarding("not confirmed", nil, failing("mounted_rider_state", false))

-- The call fails, but the player sits there all the same: that is a ride like any other.
do
    local game = Game.new()
    game:summon()
    game:run(2)
    local rider = game.player.components["/Script/Pal.PalRiderComponent"]
    local ride = rider.Ride
    rider.Ride = function(...)
        ride(...)
        error("after the ride began")
    end
    Checks.assert_ride_works(game)
    Checks.assert_no_reports(game)
end

print("PASS p3_helicopter_boarding_test")
