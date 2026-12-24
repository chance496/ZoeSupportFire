-- Getting off in the air: Zoe falls together with the player. Her AI stands still until she is
-- on the ground, because its combat actions would hold her up. Played in the model of the game.
package.path = "./?.lua;./?/init.lua;" .. package.path

local Game = require("tests.helicopter_game")
local SHOOTER = "/Script/Pal.PalShooterComponent"

local function flying()
    local game = Game.new()
    game:summon()
    game:run(2)
    game:ride()
    game.cancelled = 0
    game.ai.ActionsComp.AllCancelAction_Logic_HardScript_Reaction = function(_, instigator)
        assert(instigator == game.zoe, "the stock function needs Zoe as the instigator")
        game.cancelled = game.cancelled + 1
        -- It leaves her weapon shooting.
        game.zoe.components[SHOOTER].shooting = true
    end
    -- Whenever her AI starts, her weapon has to be quiet.
    local start = game.ai.ActionsComp.SetComponentTickEnabled
    game.ai.ActionsComp.SetComponentTickEnabled = function(actions, enabled)
        assert(not enabled or not game.zoe.components[SHOOTER].shooting,
            "her AI goes on while her weapon still fires where the helicopter aimed last")
        start(actions, enabled)
    end
    return game, game.ai.ActionsComp
end

local function landing_report(game)
    local found
    for _, report in ipairs(game.reports) do
        assert(report.level == "INFO" or report.event:find("^helicopter_proxy_"),
            report.level .. " " .. report.event)
        if report.event == "helicopter_post_dismount_landing_assist" then
            assert(found == nil, "two helpers watched the same fall")
            found = report.fields
        end
    end
    return assert(found, "nobody watched her fall")
end

-- The ordinary fall takes a second and a half.
do
    local game, actions = flying()
    game:get_off()
    game:run(0.8)
    assert(actions.tick == false, "her AI steers her in the air")
    assert(game.cancelled == 1, "her last combat action goes on requesting movement")
    actions.tick = true
    game:run(0.35)
    assert(actions.tick == false, "the game has started her AI again in the air")
    game:run(0.6)
    assert(game.zoe.movement.MovementMode == 1 and actions.tick == true)
    game:run(5)
    local report = landing_report(game)
    assert(report.outcome == "grounded" and report.warped == false and report.stuck == 0)
    assert(game.service.landing_assist_active == nil)
    assert(not game.service:is_component_stopped("ai_actions"))
end

-- She hangs in the air. Her action is cancelled once more, and when that does not help she is
-- put next to the player, but not before the player has landed.
do
    local game, actions = flying()
    game.hangs = true
    game.player.movement.MovementMode = 3
    game:get_off()
    game:run(4)
    assert(game.cancelled == 2 and actions.tick == false)
    assert(game.zoe.movement.MovementMode == 3, "nobody moves her while the player still falls")
    game.player.movement.MovementMode = 1
    game:run(1)
    assert(game.zoe.location.X == game.player.location.X + 200, "she is not beside the player")
    assert(game.zoe.movement.MovementMode == 1 and actions.tick == true)
    assert(landing_report(game).warped == true)
end

-- Something stopped her body on the way down. It is started again and she falls on.
do
    local game = flying()
    local zoe, movement = game.zoe, game.zoe.movement
    game.height = 3
    game:get_off()
    game:run(0.9)
    game.hangs = true
    zoe.tick, zoe.CustomTimeDilation = false, 0
    movement.tick, movement.GravityScale = false, 0
    local start = movement.SetComponentTickEnabled
    movement.SetComponentTickEnabled = function(self, enabled)
        start(self, enabled)
        game.hangs = false
        game:fall(0.5)
    end
    game:run(3)
    assert(zoe.tick and movement.tick, "her body still stands still")
    assert(zoe.CustomTimeDilation == 1 and movement.GravityScale == 1)
    local report = landing_report(game)
    assert(report.warped == false and report.outcome == "grounded")
    assert(report.repaired == "actor_tick,time,movement_tick,gravity", report.repaired)
end

-- The next helicopter is called while she still falls from far up, and sent away again. Her AI
-- stands still until then and goes on afterwards.
do
    local game, actions = flying()
    game.height = 5
    game:get_off()
    game:run(3)
    assert(game.service.state == "ABSENT" and actions.tick == false)
    game:call_helicopter()
    assert(game.service.landing_assist_active == nil)
    game:run(2.5)
    assert(game.zoe.movement.MovementMode == 1 and actions.tick == false)
    assert(game.service:on_skill_stop().ok)
    game:run(6)
    assert(game.service.state == "ABSENT" and actions.tick == true)
end

-- The same, but the player boards that helicopter.
do
    local game, actions = flying()
    game.height = 5
    game:get_off()
    game:run(3)
    game:ride()
    assert(actions.tick == false)
    game:get_off()
    game:run(8)
    assert(actions.tick == true and not game.service:is_component_stopped("ai_actions"))
end

-- She rolls away from a hit on the way down. The roll is not cancelled.
do
    local game, actions = flying()
    local rolling = true
    game.root.dodge_counter_service = { is_rolling = function() return rolling end }
    game:get_off()
    game:run(0.7)
    assert(game.cancelled == 0 and actions.tick == true)
    rolling = false
    game:run(0.35)
    assert(game.cancelled == 1 and actions.tick == false)
    game:run(5)
    assert(actions.tick == true)
end

-- Without a next step nobody would start her AI again, so it is started at once.
do
    local game, actions = flying()
    local schedule = game.service.actions.schedule
    game.service.actions.schedule = function(registry, key, ...)
        if key:find("^zsf_landing_assist") then
            return { ok = false, code = "no_more_timers" }
        end
        return schedule(registry, key, ...)
    end
    game:get_off()
    game:run(1)
    assert(actions.tick == true and game.service.landing_assist_active == nil)
end

-- The service ends while she falls.
do
    local game, actions = flying()
    game:get_off()
    game:run(0.9)
    assert(actions.tick == false)
    assert(game.service:clear("test").ok)
    assert(actions.tick == true)
end

print("PASS p3_helicopter_landing_test")
