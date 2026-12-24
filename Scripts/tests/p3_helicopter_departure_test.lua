-- A session of the helicopter ends at once, whatever ends it. The helicopter itself is still seen: it
-- flies off, the engine removes it a few seconds later, and the next one does not wait for that. Only
-- when Zoe is knocked out it is destroyed.
package.path = "./?.lua;./?/init.lua;" .. package.path

local Game = require("tests.helicopter_game")
local Checks = require("tests.helicopter_checks")

local function new_game()
    local game = Game.new()
    game:summon()
    game:run(2)
    return game
end

local function near(actual, expected)
    return math.abs(actual - expected) < 0.001
end

-- Straight on where its nose points, `climb` metres up for each metre ahead.
local function assert_flies_off(game, helicopter, yaw, climb, title)
    local departure = rawget(helicopter, "departure")
    assert(departure ~= nil, "it does not fly off " .. title)
    assert(helicopter.destroys == 0 and helicopter.valid and not departure.removed, title)
    assert(not departure.attached and not departure.hidden and not departure.solid
        and not departure.still, "it hangs on something or is not seen " .. title)
    assert(departure.follows_itself and departure.mode == 1 and departure.height == 0
        and departure.speed == 3000, "it does not move by itself " .. title)
    local course = departure.course
    local ahead = math.sqrt(course.X ^ 2 + course.Y ^ 2)
    assert(near(course.X / ahead, math.cos(math.rad(yaw)))
        and near(course.Y / ahead, math.sin(math.rad(yaw))), "it turns around " .. title)
    assert(near(course.Z / ahead, climb), "it climbs " .. course.Z / ahead .. " " .. title)
    assert(ahead > departure.speed * departure.seconds * 2, "it stops on its way " .. title)
end

local function in_flight(game)
    game:ride()
end

local function on_its_way(game)
    game:call_helicopter()
    game:run(1)
end

for title, case in pairs({
    ["after a get-off"] = { in_flight, function(game) game:get_off() end, out = true },
    ["after the partner key in flight"] =
        { in_flight, function(game) game.service:on_skill_stop() end, out = true },
    ["after the partner key on its way"] =
        { on_its_way, function(game) game.service:on_skill_stop() end, out = true },
    ["after a recall aboard"] = { in_flight, function(game) game:recall() end },
    ["after a recall on its way"] = { on_its_way, function(game) game:recall() end },
    ["when it never arrives"] = { on_its_way, function(game) game:run(10) end, out = true },
}) do
    local game = new_game()
    case[1](game)
    local helicopter = game:helicopter()
    helicopter.K2_GetActorRotation = function() return { Pitch = 0, Yaw = 120, Roll = 0 } end
    local stops = game.sound_stops
    case[2](game)
    game:run(0.25)
    assert_flies_off(game, helicopter, 120, 0, title)
    assert(game.sound_stops == stops, "its sound ends before it is gone " .. title)
    Checks.assert_ride_is_over(game)
    if case.out then
        -- Called now, the next one comes as soon as the player and Zoe are surely visible again.
        game:run(0.2)
        game.service:schedule_partner_toggle({ desired = "start" }, "test")
        game:run(2.2)
        assert(#game.helicopters == 2 and game.service.state == "APPROACHING", "nobody comes " .. title)
        assert(not rawget(helicopter, "departure").removed, title)
        game.service:on_skill_stop()
        game:run(0.5)
        Checks.assert_ride_works(game)
    end
    game:run(12)
    assert(rawget(helicopter, "departure").removed, "it is never removed " .. title)
    Checks.assert_no_reports(game, { helicopter_approach_timeout = true })
end

-- High up it flies straight on. What stands in the way it flies over, and it keeps away from the
-- ground: with the ground just below it climbs a little.
for _, case in ipairs({
    { below = -0.2, climb = 0.0 },
    { below = 0.0, climb = 0.2 },
    { below = 0.3, climb = 0.5 },
    { below = 0.8, climb = 1.0 },
    { below = 2.0, climb = 3.0 },
    { below = 9.0, climb = 3.0 },
}) do
    local game = new_game()
    game:ride()
    game.obstacle = function(from, to)
        return (to.Z - from.Z) < case.below * math.sqrt((to.X - from.X) ^ 2 + (to.Y - from.Y) ^ 2)
    end
    game:get_off()
    game:run(0.25)
    assert_flies_off(game, game:helicopter(), 0, case.climb, "over an obstacle")
    Checks.assert_no_reports(game)
end

-- Knocked out in flight, she does not leave a helicopter behind that flies on without her. Not even
-- in the moment the player gets off.
for title, begin in pairs({
    ["in flight"] = function() end,
    ["during the get-off"] = function(game)
        game.service:on_skill_stop()
        assert(game.service.state == "DISMOUNTING")
    end,
}) do
    local game = new_game()
    game:ride()
    local stops = game.sound_stops
    begin(game)
    game:knock_out()
    game:run(2)
    assert(game:helicopter().destroys == 1, title)
    assert(rawget(game:helicopter(), "departure") == nil, title)
    assert(game.sound_stops > stops, "a destroyed helicopter is still heard " .. title)
    Checks.assert_ride_is_over(game)
    Checks.assert_no_reports(game)
end

-- One that cannot be sent off is destroyed instead of hanging in the air.
for _, broken in ipairs({ "SetLifeSpan", "K2_GetActorRotation" }) do
    local game = new_game()
    game:ride()
    local helicopter = game:helicopter()
    helicopter[broken] = function() error("injected failure") end
    game:get_off()
    game:run(1)
    assert(helicopter.destroys == 1 and rawget(helicopter, "departure") == nil, broken)
    Checks.assert_ride_is_over(game)
    game:run(2)
    Checks.assert_ride_works(game)
    Checks.assert_no_reports(game)
end

print("PASS p3_helicopter_departure_test")
