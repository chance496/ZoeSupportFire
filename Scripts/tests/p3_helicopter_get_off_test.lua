-- Rides that end in an unusual way: the game does not let the player off, or Zoe is knocked out.
-- And what her weapon does after an ordinary one.
package.path = "./?.lua;./?/init.lua;" .. package.path

local Game = require("tests.helicopter_game")
local Checks = require("tests.helicopter_checks")

local function in_flight()
    local game = Game.new()
    game:summon()
    game:run(2)
    game:ride()
    return game
end

-- The game ignores the get-off the player asked for. After a while the mod gives up and shows
-- the player again. When the game lets the player off after all, the next call works at once,
-- without recalling Zoe.
do
    local game = in_flight()
    game.get_off_ignored = true
    game.service:dismiss_helicopter("partner_skill_stop")
    game:run(5)
    assert(Checks.count_reports(game, "helicopter_dismount_contained") == 1)
    assert(game:helicopter().destroys == 1, "the helicopter was left behind")
    assert(game:condition()["player.mesh.visible"] == true, "the player stays invisible")
    assert(game.marker ~= nil and not game.service:partner_ready(), "nobody got off yet")
    local reports = #game.reports
    game:run(30)
    assert(#game.reports == reports, "waiting for the get-off fills the log")

    game.get_off_ignored = false
    assert(game:get_off())
    game:run(3)
    Checks.assert_ride_is_over(game)
    Checks.assert_condition(game, Checks.OUT, "After the player got off at last")
    game.reports = {}
    Checks.assert_ride_works(game)
    Checks.assert_no_reports(game)
end

-- Zoe is knocked out. The game lets her body fall and puts her away a few seconds later. All the
-- mod does is take the helicopter away: nothing of it wakes her up or makes her fly again. Once
-- she is back everything works.
local function check_knock_out(title, bring_there, left_before)
    local game = Game.new()
    game:summon()
    game:run(2)
    bring_there(game)
    game:knock_out()
    game:run(0.3)
    assert(game:lies_knocked_out(), "she does not just fall, " .. title)
    assert(game.marker == nil and game:condition()["player.mesh.visible"] == true, title)
    if game.service.state == "APPROACHING" then
        game:arrive(0)
    end
    game:run(1)
    assert(game:lies_knocked_out(), "she was disturbed, " .. title)
    assert(game:helicopter().destroys == (left_before and 0 or 1),
        "the helicopter flies on without her, " .. title)
    assert(game.service:on_skill_start().value == false, "she flies the helicopter, " .. title)
    game:run(6)
    Checks.assert_ride_is_over(game)
    Checks.assert_no_reports(game)
    game:summon()
    game:run(2)
    Checks.assert_condition(game, Checks.OUT, "After she was knocked out " .. title)
    Checks.assert_ride_works(game)
    Checks.assert_no_reports(game)
end

check_knock_out("in flight", function(game)
    game:ride()
end)

check_knock_out("on her way down after a get-off", function(game)
    local height = game.height
    game.height = 10
    game:ride()
    game:get_off()
    game:run(2)
    assert(game.service.landing_assist_active ~= nil, "nobody looks after her fall")
    game.height = height
end, true)

check_knock_out("with the helicopter on its way", function(game)
    game:call_helicopter()
    game:run(0.5)
end)

-- Her weapon fires on its own a few seconds after a ride, while she only follows the player.
-- (What the game itself does in a fight, or while an action of her body is running, is left alone.)
local SHOOTER = "/Script/Pal.PalShooterComponent"
local STRAY_FIRE = "helicopter_post_dismount_idle_shooter_reset"
local FOLLOW, FIGHT = "Class /Script/Pal.PalAIActionOtomoFollow",
    "Class /Script/Pal.PalAIActionCombat_Standard"
for _, case in ipairs({
    { action = FOLLOW, stops = true },
    { action = "Class /Script/Pal.PalAIActionOtomoStandby", stops = true },
    { action = FIGHT },
    { action = FOLLOW, body_busy = true },
    { action = FOLLOW, in_next_ride = true },
    { action = FOLLOW, recalled = true },
}) do
    local game = in_flight()
    local shooter = game.zoe.components[SHOOTER]
    game.ai.ActionsComp.GetCurrentAction_BP = function() return { class = case.action } end
    game.zoe.actions.GetCurrentAction = function()
        return case.body_busy and { class = "BP_NPCAction_WeaponUse_C" } or nil
    end
    game:get_off()
    game:run(3)
    assert(shooter.shooting == false and Checks.count_reports(game, STRAY_FIRE) == 0)
    if case.in_next_ride then game:ride() end
    if case.recalled then game:recall() end
    game:run(0.5)
    shooter.shooting = true
    game:run(20)
    -- In the next ride her weapon is off anyway.
    assert(shooter.shooting == not (case.stops or case.in_next_ride), case.action)
    assert(Checks.count_reports(game, STRAY_FIRE) == (case.stops and 1 or 0), case.action)
end

-- The fire button is held from before a ride until long after it. The gun fires while the player sits
-- in the helicopter, and never again after the end of the ride, whatever way it ends.
for title, leave in pairs({
    ["a get-off"] = function(game) game:get_off() end,
    ["a recall aboard"] = function(game) game:recall() end,
    ["a knock-out"] = function(game) game:knock_out() end,
}) do
    local game = Game.new()
    game.keys.WeaponUse = true
    for _ = 1, 3 do
        game:summon()
        game:run(2)
        game:ride()
        local gun = game.service.mounted_machinegun_component
        assert(gun.shots > 50, "the gun does not fire before " .. title .. ": " .. gun.shots)
        local shots = gun.shots
        leave(game)
        -- The empty helicopter does not hang in the air and shoot, and the player is seen at once.
        game:run(0.25)
        assert(gun.shots <= shots + 2, "nobody fires the gun after " .. title .. ": "
            .. gun.shots - shots .. " shots")
        shots = gun.shots
        assert(gun.valid == false and game.service.gun_fire == nil, "a gun is left after " .. title)
        assert(game.player.Mesh.visible ~= false, "the player stays unseen after " .. title)
        game:run(8)
        assert(gun.shots == shots, "the gun fires on after " .. title)
        Checks.assert_ride_is_over(game)
        if title == "a get-off" then
            Checks.assert_condition(game, Checks.OUT, "After " .. title)
            game:recall()
            game:run(2)
        end
        Checks.assert_condition(game, Checks.AWAY, "Put away after " .. title)
    end
    Checks.assert_no_reports(game)
end

print("PASS p3_helicopter_get_off_test")
