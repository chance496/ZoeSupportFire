-- Whole helicopter rides, with Zoe recalled at every point of them. Whatever the moment, the
-- ride has to end on its ordinary path: the player is off, visible and solid, the helicopter is
-- gone, Zoe and her AI are switched off. After the next summon she is exactly as she would be
-- without any ride, and the helicopter can be used again.
package.path = "./?.lua;./?/init.lua;" .. package.path

local Game = require("tests.helicopter_game")
local Checks = require("tests.helicopter_checks")
local OUT, AWAY = Checks.OUT, Checks.AWAY
local assert_condition, assert_no_reports = Checks.assert_condition, Checks.assert_no_reports
local assert_ride_is_over, assert_ride_works = Checks.assert_ride_is_over, Checks.assert_ride_works
local count_reports = Checks.count_reports

local function check_recall(title, bring_there)
    local game = Game.new()
    local ok, failure = xpcall(function()
        game:summon()
        game:run(2)
        bring_there(game)
        local riding, unused = game.marker ~= nil, game.service.state == "ABSENT"
        game:recall()
        game:run(3)
        assert_ride_is_over(game)
        assert_condition(game, AWAY, "While she is away")
        -- The mod puts her away itself only after a ride.
        local put_away = count_reports(game, "helicopter_ridden_zoe_put_away")
        assert(not riding or put_away == 1, "the game does not put her away during a ride")
        assert(not unused or put_away == 0, "the game had put her away already")
        game:summon()
        game:run(2)
        assert_condition(game, OUT, "After the next summon")
        assert_ride_works(game)
        assert_no_reports(game)
    end, debug.traceback)
    assert(ok, "recall " .. title .. ": " .. tostring(failure))
end

check_recall("without any ride", function() end)

check_recall("long after a ride", function(game)
    game:ride()
    game:get_off()
    game:run(6)
end)

check_recall("while the helicopter is on its way", function(game)
    game:call_helicopter()
    game:run(1)
end)

check_recall("while the player is boarding", function(game)
    game:call_helicopter()
    game:arrive()
    game:run_until("BOARDING")
end)

check_recall("in flight", function(game)
    game:ride()
end)

check_recall("in flight with the fire button held", function(game)
    game:ride()
    game.keys.WeaponUse = true
    game:run(1)
end)

-- At first the mod has not noticed the get-off yet. A recall about half a second after it, when
-- the helicopter is being removed, used to lock the helicopter for good.
for delay = 0, 2, 0.05 do
    check_recall(string.format("%.2f s after a get-off", delay), function(game)
        game:ride()
        game:get_off()
        game:run(delay)
    end)
end

check_recall("during the mod's own get-off", function(game)
    game:ride()
    game.service:dismiss_helicopter("test")
    assert(game.service.state == "DISMOUNTING" and game.marker == nil)
end)

check_recall("while the helicopter flies away", function(game)
    game:ride()
    game.service:dismiss_helicopter("test")
    game:run_until("ABSENT")
    game:run(1)
end)

-- The game puts a knocked-out Zoe away itself, about four seconds later.
check_recall("after she was knocked out in flight", function(game)
    game:ride()
    game:knock_out()
    game:run(4)
end)

-- Recalled and at once summoned again: the ride still ends, and nobody puts her away any more.
local function check_quick_summon(title, pause, bring_there)
    local game = Game.new()
    local ok, failure = xpcall(function()
        game:summon()
        game:run(2)
        bring_there(game)
        game:recall()
        game:run(pause)
        game:summon()
        game:run(4)
        assert_ride_is_over(game)
        assert_condition(game, OUT, "Summoned again")
        assert_ride_works(game)
        assert_no_reports(game)
    end, debug.traceback)
    assert(ok, "recall and summon " .. title .. ", " .. pause .. " s apart: "
        .. tostring(failure))
end

for _, pause in ipairs({ 0, 0.05, 0.15, 0.4, 1 }) do
    check_quick_summon("while the player is boarding", pause, function(game)
        game:call_helicopter()
        game:arrive()
        game:run_until("BOARDING")
    end)
    check_quick_summon("in flight", pause, function(game)
        game:ride()
    end)
    check_quick_summon("during the mod's own get-off", pause, function(game)
        game:ride()
        game.service:dismiss_helicopter("test")
    end)
    for _, delay in ipairs({ 0, 0.2, 0.5, 0.55, 0.7, 1.2 }) do
        check_quick_summon(delay .. " s after a get-off", pause, function(game)
            game:ride()
            game:get_off()
            game:run(delay)
        end)
    end
end

-- Recalled and summoned over and over, before the ride has ended.
for _, pause in ipairs({ 0, 0.1, 0.25 }) do
    for _, ends_out in ipairs({ true, false }) do
        local game = Game.new()
        local ok, failure = xpcall(function()
            game:summon()
            game:run(2)
            game:ride()
            for _ = 1, 3 do
                game:recall()
                game:run(pause)
                game:summon()
                game:run(pause)
            end
            if not ends_out then
                game:recall()
            end
            game:run(4)
            assert_ride_is_over(game)
            assert_condition(game, ends_out and OUT or AWAY, "At the end")
            if not ends_out then
                game:summon()
                game:run(2)
            end
            assert_ride_works(game)
            assert_no_reports(game)
        end, debug.traceback)
        assert(ok, "recalled three times " .. pause .. " s apart: " .. tostring(failure))
    end
end

-- The game never lets the player off. The mod gives up after a while, but it does not lock the
-- helicopter: as soon as the player is off, everything works again.
do
    local game = Game.new()
    game:summon()
    game:run(2)
    game:ride()
    game.get_off_ignored = true
    game:recall()
    game:run(8)
    assert(game.service.state == "ABSENT" and game.service.retiring ~= true)
    assert(game:helicopter().destroys == 1, "the helicopter was left behind")
    assert(count_reports(game, "helicopter_recall_dismount_unconfirmed") == 1)
    assert(count_reports(game, "helicopter_dismount_contained") == 1)
    assert(count_reports(game, "helicopter_ridden_zoe_put_away") == 0,
        "Zoe was switched off under a player who still sits on her")
    assert(game:condition()["player.mesh.visible"] == true, "the player stays invisible")

    -- The seat could not be removed under the player. The next ride uses it again.
    game.seat_left_behind = true
    game.get_off_ignored = false
    assert(game:get_off())
    game:run(1)
    game:summon()
    game:run(2)
    assert_condition(game, OUT, "After the player got off at last")
    game.reports = {}
    assert_ride_works(game)
    assert_no_reports(game)
end

print("PASS p3_helicopter_recall_test")
