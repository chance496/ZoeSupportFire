package.path = "./?.lua;./?/init.lua;" .. package.path

-- A salvo that begins while Zoe shoots by herself, a helicopter that is called during it, a fight
-- that ends while she shoots. Her shooting is played here the way the game does it
-- (BP_NPCAction_WeaponUse): walking, aiming, shooting and reloading are strung together by timers,
-- the action remembers only the last one, and clears only that one when it ends. With an empty hand
-- it asks for its end in every frame and so forgets the timer that was running. What is forgotten
-- goes on by itself with whatever is in her hand by then: a punch, a fifth missile, a launcher that
-- is reloaded in the middle of a salvo, a rifle that aims and does not fire (measured in the game on
-- 24 Dec 2026). Her fists follow a trigger that was pulled with an empty hand and is still held a
-- moment later, whatever becomes of the action (12 times of 12; none of 8 when it was let go at once).
-- A trigger that is held while the rifle leaves her hand is pulled again with nothing, and if she is
-- handed a new rifle meanwhile, she goes on with her fists while she holds it.
local Bootstrap = require("zsf.bootstrap")
local Mock = require("tests.mocks.native_target_runtime_mock")

local FRAME = 10
local SPAWN = 60            -- a new weapon arrives a little after it was asked for
local WALK, AIM, SHOOT, RELOAD, TAIL = 100, 500, 1500, 2200, 750
local BULLET = 200
local SYSTEM_LIBRARY = "/Script/Engine.Default__KismetSystemLibrary"
local ACTION = "/Game/Pal/Blueprint/Action/NPC/BP_NPCAction_WeaponUse"
    .. ".BP_NPCAction_WeaponUse_C:"
local ACTION_END, ACTION_SHOOT = ACTION .. "RequestEndAction", ACTION .. "StartShoot"
local ATTACHED = "/Game/Pal/Blueprint/Weapon/BP_AssaultRifleBase"
    .. ".BP_AssaultRifleBase_C:OnAttachWeapon"

local function eq(actual, expected, why)
    assert(actual == expected, why .. ": expected=" .. tostring(expected)
        .. " actual=" .. tostring(actual))
end

local address = 990000
local function native(fields)
    address = address + 1
    local own = address
    fields = fields or {}
    function fields:type() return "UObject" end
    function fields:IsValid() return true end
    function fields:GetAddress() return own end
    return fields
end

local function new_game()
    local game = {
        time = 0, timers = {}, logs = {}, bullets = 0, held = 0, watched = true,
        punches = 0, own_missiles = 0, launcher_reloads = 0, forgotten = 0,
        fists_with_the_rifle = 0,
    }
    local api, mock = Mock.new({
        combat = { candidate_sources = { zoe_native_action = true }, target_present = false },
        distance_m = 20,
        weapon = { generate_immediately = true, equip_updates_reference = true },
    })
    game.mock = mock
    -- The library stops a timer by its object and the name of the function it calls.
    local library = native()
    function library:K2_ClearTimer(action, step)
        local timer = action.timers[step]
        if timer ~= nil then
            game.timers[timer], action.timers[step] = nil, nil
        end
    end
    function library:K2_IsTimerActive(action, step) return action.timers[step] ~= nil end
    local find = api.StaticFindObject
    function api.StaticFindObject(path)
        if path == SYSTEM_LIBRARY then return library end
        if path == ACTION_END or path == ACTION_SHOOT or path == ATTACHED then
            return native()
        end
        return find(path)
    end
    game.root = assert(Bootstrap.start({ api = api, environment = {},
        clock = function() return 1000 + game.time / 1000 end,
        sink = function(line) game.logs[#game.logs + 1] = line end,
    }).value)
    local shooter, generator = mock.objects.shooter, mock.objects.generator

    -- The rifle leaves her hand while she holds the trigger: the game pulls it once more, with nothing,
    -- and the end of her action then lets go of the weapon, but not of the state. Only both together
    -- stop her. Let go by the next frame, there is nothing to be seen of it (24 Dec 2026, 6 of 6).
    local change = shooter.ChangeIsShooting
    function shooter:ChangeIsShooting(on, ...)
        if on == false then game.latched = false end
        return change(self, on, ...)
    end
    function game:take_it_while_she_shoots()
        assert(shooter.bIsShooting, "she shoots")
        mock.shooter_weapon, self.pulled_again, self.latched = nil, 2, true
    end
    -- A weapon comes into her hand. A trigger that was held until then is pulled again.
    function game:attached()
        local held, new = shooter.bIsShooting, native()
        function new:GetOwnerCharacter() return mock.objects.actor end
        if self.watched and mock.hooks[ATTACHED] ~= nil then
            mock:invoke_hook(ATTACHED, "before", new)
        end
        shooter.bIsShooting = held
    end
    -- One fight is over and the next one begins at once: a tenth of a second later she is handed a new
    -- rifle. Seldom her action misses all of it: then her fists show for that tenth of a second,
    -- whatever the mod does.
    function game:swap_her_rifle(missed)
        local rifle = mock.shooter_weapon
        self:take_it_while_she_shoots()
        self.missed = missed
        if missed then self.pulled_again = nil end
        self:after(100, function()
            self.missed = false
            if self:salvo() ~= nil or self:in_hand() ~= "nothing" then return end
            mock.shooter_weapon = rifle
            self:attached()
        end)
    end

    -- Weapons: the hand is empty from the moment another weapon is asked for.
    local generate = generator.GenerateWeapn
    function generator:GenerateWeapn(...)
        local arguments = table.pack(...)
        mock.shooter_weapon = nil
        game:after(SPAWN, function()
            generate(self, table.unpack(arguments, 1, arguments.n))
            game:attached()
        end)
    end
    function game:in_hand()
        local weapon = mock.shooter_weapon
        if weapon == nil then return "nothing" end
        return weapon:GetClass():GetFullName():find("Missile", 1, true) and "launcher" or "rifle"
    end

    -- Timers of the game.
    function game:after(delay, run, looping)
        self.serial = (self.serial or 0) + 1
        local timer = { at = self.time + delay, every = looping and delay or nil, run = run,
            serial = self.serial }
        self.timers[timer] = true
        return timer
    end
    -- What is due now, in the order in which it was asked for: a step may ask for another one or
    -- take one back.
    local function due(set, entry_of, serial_of)
        local found = {}
        for key, value in pairs(set) do
            local entry = entry_of(key, value)
            if entry.at <= game.time then found[#found + 1] = key end
        end
        table.sort(found, function(a, b) return serial_of(a) < serial_of(b) end)
        return found
    end

    -- Her shooting. `self.action` is the running action, `action.timer` the one it remembers. A
    -- function has one timer: asked for again, it starts anew.
    function game:begin_shooting()
        local action = native({ timers = {} })
        function action:GetActionCharacter() return mock.objects.actor end
        local function stop_timer(timer)
            if timer == nil then return end
            self.timers[timer] = nil
            for name, own in pairs(action.timers) do
                if own == timer then action.timers[name] = nil break end
            end
        end
        local function next_step(name, delay, step, looping)
            stop_timer(action.timers[name])
            local timer
            timer = self:after(delay, function()
                if not looping then action.timers[name] = nil end
                -- (The end itself only marks its own action. A late one does nothing to her.)
                if self.action ~= action and name ~= "SetEndAction" then
                    self.forgotten = self.forgotten + 1
                end
                step()
            end, looping)
            action.timers[name], action.timer = timer, timer
        end
        local function let_go()
            if not self.latched then shooter.bIsShooting = false end
        end
        -- UE4SS tells the mod about a function of a blueprint when it is through.
        local function is_through(path)
            if self.watched and mock.hooks[path] ~= nil then
                mock:invoke_hook(path, "before", action)
            end
        end
        local function stop()
            if self.action == action then
                stop_timer(action.timer)
                let_go()
                self.action = nil
            end
        end
        function action.request_end()
            let_go()
            local weapon = self:in_hand()
            if weapon == "launcher" then
                self.launcher_reloads = self.launcher_reloads + 1
            end
            if weapon == "nothing" then
                next_step("SetEndAction", TAIL, stop)
            else
                next_step("OnReloadMotionEnd", RELOAD, function()
                    let_go()
                    next_step("SetEndAction", TAIL, stop)
                end)
            end
            is_through(ACTION_END)
        end
        local function start_shoot()
            local weapon = self:in_hand()
            self.pulled_nothing = weapon == "nothing"
            if weapon == "launcher" then self.own_missiles = self.own_missiles + 1 end
            shooter.bIsShooting = true
            next_step("RequestEndAction",
                weapon == "rifle" and SHOOT or weapon == "launcher" and 1000 or 100,
                action.request_end)
            is_through(ACTION_SHOOT)
        end
        local begun = self.time
        next_step("MoveToRange", FRAME, function()
            if self.time - begun < WALK then return end
            stop_timer(action.timer)
            next_step("StartShoot", AIM, start_shoot)
        end, true)
        action.stop = stop
        self.action = action
    end
    local action_component = mock.objects.actor:GetActionComponent()
    function action_component:ActionIsEmpty() return game.action == nil end
    function action_component:CancelAllAction()
        if game.action ~= nil then game.action.stop() end
    end

    function game:frame()
        self.time = self.time + FRAME
        local steps = due(mock.delayed, function(_, entry)
            entry.at = entry.at or self.time - FRAME + entry.delay_ms
            return entry
        end, function(handle) return handle end)
        for _, handle in ipairs(steps) do
            local entry = mock.delayed[handle]
            if entry ~= nil then
                entry.at = self.time + entry.delay_ms
                assert(mock:invoke(handle).ok, "a scheduled step of the mod failed")
            end
        end
        -- What happens to her in this frame comes before or after her action has looked at her hand.
        if self.happens ~= nil then self.happens("before") end
        if self.action ~= nil and self:in_hand() == "nothing" and not self.missed then
            self.action.request_end()
        end
        if self.happens ~= nil then self.happens("after") end
        local timers = due(self.timers, function(timer) return timer end,
            function(timer) return timer.serial end)
        for _, timer in ipairs(timers) do
            if self.timers[timer] then
                timer.at = self.time + (timer.every or 0)
                if not timer.every then self.timers[timer] = nil end
                timer.run()
            end
        end
        if self.pulled_nothing then
            self.pulled_nothing = false
            if shooter.bIsShooting then self.punches = self.punches + 1 end
        end
        if self.pulled_again ~= nil then
            self.pulled_again = self.pulled_again > 1 and self.pulled_again - 1 or nil
            if self.pulled_again == nil and shooter.bIsShooting then self.punches = self.punches + 1 end
        end
        if self:her_ai_runs() and self.fighting and self.action == nil then
            self:begin_shooting()
        end
        if shooter.bIsShooting and self:in_hand() == "rifle" and self.latched then
            self.fists_with_the_rifle = self.fists_with_the_rifle + FRAME
        elseif shooter.bIsShooting and self:in_hand() == "rifle" and not self:salvo() then
            self.held = self.held + FRAME
            if self.held % BULLET == 0 then self.bullets = self.bullets + 1 end
        end
    end
    function game:her_ai_runs() return mock.zoe_controller.ActionsComp.tick_enabled end
    function game:play(duration)
        for _ = 1, duration / FRAME do self:frame() end
    end
    function game:salvo() return self.root.missile_salvo_service.record end
    return game
end

local PHASES = {
    { "walking", 50 },
    { "aiming", 300 },
    { "shooting", 1500 },
    { "reloading", 2600 },
    { "about to end", 4600 },
}

local function bring_zoe_out(game)
    for _ = 1, 600 do
        game:frame()
        if game.root.zoe.state == "PARTY_ZOE_DEPLOYED" then break end
    end
    eq(game.root.zoe.state, "PARTY_ZOE_DEPLOYED", "Zoe is out")
end
-- Zoe is out and the mod sees a foe. The first salvo is due in five seconds.
local function meet_a_foe(game)
    bring_zoe_out(game)
    game.mock:set_target_present(true)
    game.mock:invoke_native_target("otomo_controller.AttackForEnemy")
    game:play(FRAME)
end
local function game_with_a_foe()
    local game = new_game()
    meet_a_foe(game)
    return game, game.mock, game.root
end

local function game_with_a_salvo(name, begun_before)
    local game, mock, root = game_with_a_foe()
    -- She begins to shoot before the salvo.
    game:play((root.missile_salvo.missile_ready_at - 1000) * 1000 - game.time - begun_before)
    eq(game:salvo(), nil, "no salvo yet")
    game:begin_shooting()
    for _ = 1, 600 do
        game:frame()
        if game:salvo() ~= nil then break end
    end
    assert(game:salvo() ~= nil, name .. ": the salvo begins")
    return game, mock, root
end

for _, phase in ipairs(PHASES) do
    local name = phase[1]
    local game, mock, root = game_with_a_salvo(name, phase[2])
    local service = root.missile_salvo_service
    for _ = 1, 600 do
        game:frame()
        if game:salvo() == nil then break end
    end
    eq(root.missile_salvo.last_terminal, "COMPLETED", name .. ": the salvo is whole")
    eq(mock.missile_actual_shots, 4, name .. ": missiles of the salvo")
    local during = game.forgotten
    game.fighting = true
    game.bullets, game.held = 0, 0
    game:play(4500)
    eq(game.own_missiles, 0, name .. ": no fifth missile")
    eq(game.launcher_reloads, 0, name .. ": the launcher is not reloaded in between")
    eq(game.punches, 0, name .. ": no punch")
    eq(during, 0, name .. ": nothing of her shooting outlives it")
    eq(game.forgotten, 0, name .. ": nor afterwards")
    assert(game.bullets >= 7, name .. ": the rifle fires on after the salvo, bullets="
        .. game.bullets)
    eq(service:is_protection_window(), false, name .. ": the salvo is over")
end

-- The player calls the helicopter at any moment of a salvo. Until it is there she fights on, and
-- with her rifle: with an empty hand she would aim without end, or punch.
local CALLS = { 0, 60, 150, 400, 900, 1500, 2100 }
for _, after in ipairs(CALLS) do
    local name = "helicopter called after " .. after .. " ms"
    local game, _, root = game_with_a_salvo(name, 1500)
    game.fighting = true
    game:play(after)
    root.missile_salvo_service:quiesce_for_helicopter("helicopter_session_started")
    game.bullets, game.held = 0, 0
    game:play(2500)
    eq(game:salvo(), nil, name .. ": the salvo is over")
    eq(game:in_hand(), "rifle", name .. ": her rifle is back")
    eq(game.punches, 0, name .. ": no punch")
    eq(game.forgotten, 0, name .. ": nothing of her shooting outlives it")
    eq(game.own_missiles + game.launcher_reloads, 0, name .. ": the launcher is gone")
    assert(game.bullets > 0, name .. ": she fires until the helicopter is there")
end

-- The fight ends while she walks, aims, shoots or reloads: the game takes the rifle out of her hand,
-- or her target dies first. That needs neither a salvo nor the mod.
local function the_fight_ends(at, target_dies, watched)
    local game, mock = game_with_a_foe()
    game.watched = watched
    game:begin_shooting()
    game:play(at)
    if target_dies then
        game.action.request_end()
        game:play(50)
    end
    mock.shooter_weapon = nil
    game:play(4000)
    return game
end
local ENDS = { 40, 200, 400, 580, 900, 1700, 2500 }
local by_itself = 0
for _, target_dies in ipairs({ false, true }) do
    for _, at in ipairs(ENDS) do
        local name = (target_dies and "target dies" or "fight ends") .. " after " .. at .. " ms"
        local game = the_fight_ends(at, target_dies, true)
        eq(game.punches, 0, name .. ": no punch")
        eq(game.forgotten, 0, name .. ": nothing of her shooting outlives it")
        by_itself = by_itself + the_fight_ends(at, target_dies, false).punches
    end
end
assert(by_itself > 0, "the game as it is played here punches when nobody watches")

-- Her hand is emptied in the very frame in which the trigger is due, after her action has looked at
-- it: the trigger comes all the same, and has to be let go at once.
local function emptied_with_the_trigger(watched)
    local game, mock = game_with_a_foe()
    game.watched = watched
    game:begin_shooting()
    local emptied = 0
    function game.happens(moment)
        local trigger = game.action ~= nil and game.action.timers.StartShoot
        if moment == "after" and trigger and trigger.at <= game.time then
            mock.shooter_weapon, emptied = nil, emptied + 1
        end
    end
    game:play(4000)
    eq(emptied, 1, "her hand is emptied once, with the trigger")
    return game
end
eq(emptied_with_the_trigger(true).punches, 0, "emptied with the trigger: no punch")
eq(emptied_with_the_trigger(true).forgotten, 0, "emptied with the trigger: nothing outlives it")
eq(emptied_with_the_trigger(false).punches, 1, "the game by itself punches then")

-- Her hand is emptied in the middle of a burst while the fight goes on.
local function emptied_while_she_shoots(watched)
    local game = game_with_a_foe()
    game.watched = watched
    game:begin_shooting()
    game:play(WALK + AIM + 300)
    game:take_it_while_she_shoots()
    game:play(3000)
    return game
end
eq(emptied_while_she_shoots(true).punches, 0, "emptied in the middle of a burst: no punch")
eq(emptied_while_she_shoots(true).forgotten, 0, "emptied in the middle of a burst: nothing outlives it")
eq(emptied_while_she_shoots(false).punches, 1, "the game by itself punches then, too")

-- The same, and she is handed a new rifle at once: she must not go on with her fists.
local function swapped_while_she_shoots(missed, watched)
    local game = game_with_a_foe()
    game.watched = watched
    game:begin_shooting()
    game:play(WALK + AIM + 300)
    game:swap_her_rifle(missed)
    game:play(150)
    game.bullets, game.held = 0, 0
    game:play(1000)
    return game
end
for _, missed in ipairs({ false, true }) do
    local name = "a new rifle in the middle of a burst" .. (missed and ", unseen by her action" or "")
    eq(swapped_while_she_shoots(missed, true).fists_with_the_rifle, 0, name .. ": no fists")
    assert(swapped_while_she_shoots(missed, false).fists_with_the_rifle > 0,
        name .. ": the game by itself goes on with her fists")
end
eq(swapped_while_she_shoots(false, true).punches, 0, "a new rifle: no punch before it, either")
assert(swapped_while_she_shoots(true, true).bullets > 0, "a new rifle: she fires on with it")

-- Her first fight may be over before the mod has seen a foe: she shoots at once, the mod looks
-- around from time to time (24 Dec 2026: five seconds after the fight had begun).
for _, at in ipairs(ENDS) do
    local name = "the first fight ends after " .. at .. " ms"
    local game = new_game()
    bring_zoe_out(game)
    game:begin_shooting()
    game:play(at)
    game.mock.shooter_weapon = nil
    game:play(4000)
    eq(game.root.missile_salvo.missile_ready_at, 0, name .. ": the mod has seen no foe yet")
    eq(game.punches, 0, name .. ": no punch")
    eq(game.forgotten, 0, name .. ": nothing of her shooting outlives it")
end

-- One fight ends while she reloads and the next one begins at once: the end of that reload must not
-- take the trigger from her next burst.
do
    local game, mock = game_with_a_foe()
    game:begin_shooting()
    game:play(WALK + AIM + SHOOT + 300)
    local rifle = mock.shooter_weapon
    mock.shooter_weapon = nil
    game:play(200)
    mock.shooter_weapon = rifle
    game.action.stop()
    game.fighting, game.bullets, game.held = true, 0, 0
    game:play(WALK + AIM + SHOOT + 50)
    eq(game.forgotten, 0, "next fight: nothing of the reload outlives it")
    assert(game.bullets >= 7, "next fight: she fires her whole burst, bullets=" .. game.bullets)
end

-- All of it in any order, at any moment, before or after her action looks at her hand.
local swaps = 0
local function in_any_order(seed)
    math.randomseed(seed)
    local name = "random order " .. seed
    local game = new_game()
    bring_zoe_out(game)
    local mock, service = game.mock, game.root.missile_salvo_service
    local rifle = mock.shooter_weapon
    local function take_away()
        rifle = mock.shooter_weapon or rifle
        mock.shooter_weapon = nil
    end
    local function give_back()
        if mock.shooter_weapon ~= nil then return end
        mock.shooter_weapon = rifle
        game:attached()
    end
    local function a_fight_begins()
        give_back()
        game.fighting = true
        if math.random() < 0.7 then
            mock:set_target_present(true)
            mock:invoke_native_target("otomo_controller.AttackForEnemy")
        end
    end
    local function a_fight_ends()
        take_away()
        game.fighting = false
        if math.random() < 0.5 then mock:set_target_present(false) end
    end
    local function her_target_dies()
        if game.action ~= nil then game.action.request_end() end
    end
    local function another_target()
        if not game.fighting then return end
        if mock.objects.shooter.bIsShooting and game:in_hand() == "rifle" then
            swaps = swaps + 1
            return game:swap_her_rifle(math.random() < 0.3)
        end
        take_away()
        game:after(100, function()
            if game.fighting and game:salvo() == nil then give_back() end
        end)
    end
    local function she_rolls()
        if game.action ~= nil then game.action.stop() end
    end
    local function the_helicopter_is_called()
        service:quiesce_for_helicopter("helicopter_session_started")
    end
    local events = { a_fight_begins, a_fight_begins, a_fight_begins, a_fight_ends, a_fight_ends,
        her_target_dies, her_target_dies, another_target, another_target, she_rolls }
    local next_at, side = game.time, "before"
    function game.happens(moment)
        if game.time < next_at or moment ~= side then return end
        if math.random() < 0.1 then
            the_helicopter_is_called()
        elseif game:her_ai_runs() and game:salvo() == nil then
            events[math.random(#events)]()
        else
            return
        end
        next_at = game.time + (math.random() < 0.6 and math.random(10, 900)
            or math.random(900, 5000))
        side = math.random() < 0.5 and "before" or "after"
    end
    game:play(45000)
    game.happens, game.fighting = nil, false
    game:play(8000)
    for _ = 1, 600 do
        if game:salvo() == nil then break end
        game:frame()
    end
    eq(game:salvo(), nil, name .. ": the last salvo comes to its end")
    eq(game:her_ai_runs(), true, name .. ": her AI runs")
    eq(game.punches, 0, name .. ": punches")
    eq(game.fists_with_the_rifle, 0, name .. ": fists while she holds the rifle")
    eq(game.own_missiles, 0, name .. ": fifth missiles")
    eq(game.launcher_reloads, 0, name .. ": reloads of the launcher")
    eq(game.forgotten, 0, name .. ": forgotten timers")
    local whole = 0
    for _, line in ipairs(game.logs) do
        if line:find("event=missile_salvo_finish|", 1, true) then
            local done = line:find("shots_fired=4", 1, true) ~= nil
            assert(done or line:find("reason=helicopter_session_started", 1, true),
                name .. ": " .. line)
            whole = whole + (done and 1 or 0)
        end
    end
    return whole
end
local ORDERS = 30
local salvos = 0
for seed = 1, ORDERS do salvos = salvos + in_any_order(seed) end
assert(salvos >= ORDERS / 2, "the random orders hold enough salvos: " .. salvos)
assert(swaps >= ORDERS / 3, "the random orders hold enough new rifles: " .. swaps)

-- The world is left and another one is entered: her shooting is watched there as well.
do
    local game, mock = game_with_a_foe()
    game:play(100)
    assert(mock.hooks[ACTION_END] ~= nil, "her shooting is watched")
    mock:invoke_load_map_pre()
    mock:set_target_present(false)
    mock:invoke_load_map_post()
    meet_a_foe(game)
    game:begin_shooting()
    game:play(400)
    mock.shooter_weapon = nil
    game:play(4000)
    assert(mock.hooks[ACTION_END] ~= nil and mock.hooks[ACTION_SHOOT] ~= nil,
        "her shooting is watched in the next world")
    eq(game.punches, 0, "next world: no punch")
    eq(game.forgotten, 0, "next world: nothing of her shooting outlives it")
    for _, line in ipairs(game.logs) do
        assert(not line:find("zoe_shooting_end_unwatched", 1, true), line)
    end
end

-- Other people's shooting is none of the mod's business.
do
    local game, mock = game_with_a_foe()
    game:play(100)
    local stranger = native({ timers = { StartShoot = game:after(500, function() end) } })
    function stranger:GetActionCharacter() return mock.objects.target end
    mock:invoke_hook(ACTION_END, "before", stranger)
    assert(stranger.timers.StartShoot ~= nil, "an enemy goes on shooting")
end

print("P2_SALVO_OWN_SHOOTING_TEST PASS phases=" .. #PHASES .. " helicopter_calls=" .. #CALLS
    .. " fight_ends=" .. 3 * #ENDS .. " punches_of_the_game_itself=" .. by_itself
    .. " random_orders=" .. ORDERS .. " random_salvos=" .. salvos .. " new_rifles=" .. swaps
    .. " missiles=4 punches=0 fifth_missiles=0 launcher_reloads=0 forgotten_timers=0")
