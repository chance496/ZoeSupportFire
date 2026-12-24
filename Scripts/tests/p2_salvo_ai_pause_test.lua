package.path = "./?.lua;./?/init.lua;" .. package.path

-- The AI of Zoe is paused for as long as a salvo runs. Awake, it ends the fight as soon as the
-- target is dead or the player is far away, and with the fight the game takes the launcher out of
-- her hand: salvos broke off after two or three missiles (24 Dec 2026). The game is played here:
-- its AI thinks whenever it is awake.
local Bootstrap = require("zsf.bootstrap")
local Mock = require("tests.mocks.native_target_runtime_mock")

local EQUIP = "missile_salvo:equip_step"
local NEXT = "missile_salvo:next_pulse"
local TERMINAL = "missile_salvo:burst_terminal"
local RESTORE = "missile_salvo:restore_step"

local function eq(actual, expected, why)
    assert(actual == expected, why .. ": expected=" .. tostring(expected)
        .. " actual=" .. tostring(actual))
end

local function fixture(dashing)
    local f = { now = 1000, logs = {}, player_far = false, fights_ended = 0 }
    local api, mock = Mock.new({
        combat = { candidate_sources = { zoe_native_action = true }, target_present = false },
        distance_m = 20,
        weapon = { generate_immediately = true, generation_native_equips = true },
    })
    f.mock = mock
    f.root = assert(Bootstrap.start({ api = api, environment = {},
        clock = function() return f.now end,
        sink = function(line) f.logs[#f.logs + 1] = line end,
    }).value)
    f.ai = mock.zoe_controller.ActionsComp

    -- The engine stops the AI itself while the running action has nothing to do in it, and starts
    -- it again with the next event.
    function f:event() self.ai:SetComponentTickEnabled(true) end

    -- A moment of the game: her AI, unless it is paused, then what the mod had scheduled.
    function f:play(key)
        if self.events then self:event() end
        if self.ai.tick_enabled and (mock.target_dead or self.player_far) then
            mock.shooter_weapon = nil
            self.fights_ended = self.fights_ended + 1
        end
        local entry = assert(self.root.actions.entries[key], "missing " .. key)
        assert(mock:invoke(entry.handle).ok, "failed " .. key)
    end
    function f:logged(needle)
        for _, line in ipairs(self.logs) do
            if line:find(needle, 1, true) then return line end
        end
        return nil
    end

    for _ = 1, 6 do
        f:play(f.root.observation_key)
        if f.root.zoe.state == "PARTY_ZOE_DEPLOYED" then break end
    end
    mock:set_target_present(true)
    mock:invoke_native_target("otomo_controller.AttackForEnemy")
    f:play("zsf_native_target_reserve")
    f.now = f.now + 6
    assert(f.root:observe_weapon_service(f.root.observation_context, "ai_pause_test").ok)
    eq(f.ai.tick_enabled, true, "until the launcher is drawn her AI decides")
    if dashing then
        f.ai:SetComponentTickEnabled(false)
    end
    f:play(EQUIP)
    eq(f.ai.tick_enabled, false, "from then on it is paused")
    f.logs = {}
    return f
end

local function finish(f, reason)
    if reason == nil then
        f:play(TERMINAL)
        eq(f.root.missile_salvo.last_terminal, "COMPLETED", "a whole salvo")
        eq(f.ai.tick_enabled, false, "her AI waits for the rifle")
    end
    f:play(RESTORE)
    eq(f.root.missile_salvo.last_failure_reason, reason, "how it ended")
    eq(f.ai.tick_enabled, true, "afterwards her AI decides again")
    eq(f.mock.objects.zoe_movement:IsMoveDisabled(), false, "and she can walk")
    eq(f.root.missile_salvo.record, nil, "the salvo is over")
    eq(f.fights_ended, 0, "the AI never took the launcher out of her hand")
    assert(f.root:teardown("ai_pause_test").ok)
end

-- The target dies, or the player runs away, after any of the shots: she fires all four.
for _, why in ipairs({ "target_dead", "player_far" }) do
    for shots = 1, 3 do
        local f = fixture()
        for shot = 1, 4 do
            f:play(NEXT)
            if shot == shots then
                if why == "target_dead" then
                    f.mock:set_target_dead(true)
                    f.root.combat.target_verdict = "DENY"
                else
                    f.player_far = true
                end
            end
        end
        eq(f.root.missile_salvo.shots_fired_total, 4, why .. " after shot " .. shots)
        eq(f:logged("level=WARN"), nil, "a target may die: no warning")
        f.mock:set_target_dead(false)
        f.player_far = false
        finish(f)
    end
end

-- The salvo begins while the engine has stopped her AI (she dashes to some place), and something
-- happens to it before every shot: the dash ends, an order comes, she is hit.
for shots = 1, 3 do
    local f = fixture(true)
    f.events = true
    for shot = 1, 4 do
        f:play(NEXT)
        eq(f.ai.tick_enabled, false, "an event does not wake her in the middle of a salvo")
        if shot == shots then
            f.mock:set_target_dead(true)
            f.root.combat.target_verdict = "DENY"
        end
    end
    eq(f.root.missile_salvo.shots_fired_total, 4, "events, target dead after shot " .. shots)
    f.mock:set_target_dead(false)
    finish(f)
end

-- What really ends a salvo still does, and leaves her AI awake.
do
    local f = fixture()
    f:play(NEXT)
    f:play(NEXT)
    f.mock.objects.parameter_component.hp_value = 0
    f:play(NEXT)
    eq(f.root.missile_salvo.shots_fired_total, 2, "she does not fire while she lies there")
    eq(f.mock.objects.shooter.bIsShooting == true, false, "nor hold the trigger")
    eq(f.ai.tick_enabled, true, "and her fall does not wait for the rifle")
    finish(f, "zoe_knocked_out")
end
do
    local f = fixture()
    f:play(NEXT)
    local service = f.root.missile_salvo_service
    service:quiesce_for_helicopter("helicopter_session_started")
    eq(f.root.actions.entries[NEXT], nil, "a helicopter call ends the salvo")
    eq(f.ai.tick_enabled, false, "her AI waits until the rifle is back in her hand")
    local generated = #f.mock.generated_weapon_types
    service:quiesce_for_helicopter("helicopter_session_started")
    eq(#f.mock.generated_weapon_types, generated, "a second call changes nothing")
    finish(f, "helicopter_session_started")
end
-- A recall ends it as well, but on the way into the sphere nothing of her may be touched. What was
-- left is put right when she comes out again: her AI, and the launcher in place of her rifle.
for _, armed in ipairs({ false, true }) do
    local f = fixture()
    f:play(NEXT)
    local service, mock = f.root.missile_salvo_service, f.mock
    service:on_zoe_recalled({ deployment_serial = 3 })
    eq(f.root.missile_salvo.record, nil, "a recall ends the salvo")
    eq(f.ai.tick_enabled, false, "nothing is touched on the way into the sphere")
    eq(#mock.generated_weapon_types, 1, "no weapon either")
    f.root.deployment_serial = f.root.deployment_serial + 2
    if not armed then
        mock.shooter_weapon = nil
    end
    local changes, equips = mock.weapon_change_requests, mock.weapon_equip_requests
    service:authorize_context(f.root.observation_context)
    eq(mock.generated_weapon_types[2], 3, "she gets a rifle for the launcher")
    f:play(RESTORE)
    eq(f.ai.tick_enabled, true, "her AI is awake when she comes out again")
    eq(f.ai.PrimaryComponentTick.bCanEverTick, true, "and listens to the engine")
    local once = armed and 1 or 0
    eq(mock.weapon_change_requests - changes, once, "the rifle goes into her hand only if")
    eq(mock.weapon_equip_requests - equips, once, "a weapon was in it")
    eq(service:is_protection_window(), false, "nothing is left of the salvo")
    assert(f:logged("event=missile_salvo_rifle_returned"), "the return is told")
    eq(f:logged("event=missile_salvo_finish|"), nil, "it is not a salvo")
    service:authorize_context(f.root.observation_context)
    eq(#mock.generated_weapon_types, 2, "looked at once per summon")
    assert(f.root:teardown("ai_pause_test").ok)
end

-- An ordinary Zoe is left alone when she comes out.
do
    local f = fixture()
    for _ = 1, 4 do f:play(NEXT) end
    f:play(TERMINAL)
    f:play(RESTORE)
    local made = #f.mock.generated_weapon_types
    f.root.missile_salvo_service:on_zoe_recalled({ deployment_serial = 3 })
    f.root.deployment_serial = f.root.deployment_serial + 2
    f.root.missile_salvo_service:authorize_context(f.root.observation_context)
    eq(#f.mock.generated_weapon_types, made, "she has her rifle already")
    eq(f.ai.tick_enabled, true, "and her AI runs")
    assert(f.root:teardown("ai_pause_test").ok)
end

-- The generator still holds the weapon before for a moment. If that is a launcher, it is not the
-- new one: a salvo with it never got to fire (24 Dec 2026).
do
    local f = fixture()
    local service, mock = f.root.missile_salvo_service, f.mock
    for _ = 1, 4 do f:play(NEXT) end
    f:play(TERMINAL)
    f:play(RESTORE)
    local generator = mock.objects.generator
    service:generate_weapon(generator, 14)
    local old_launcher = generator.WeaponActorBP
    local generate, pending = generator.GenerateWeapn, nil
    function generator:GenerateWeapn(...)
        local arguments = { ... }
        pending = function() generate(self, table.unpack(arguments)) end
    end
    f.now = f.now + 16
    assert(f.root:observe_weapon_service(f.root.observation_context, "late_launcher").ok)
    f:play(EQUIP)
    eq(service.record.launcher, nil, "the old launcher is not taken for the new one")
    pending()
    f:play(EQUIP)
    assert(service.record.launcher ~= nil and service.record.launcher ~= old_launcher,
        "the new launcher is waited for")
    generator.GenerateWeapn = generate
    for _ = 1, 4 do f:play(NEXT) end
    f:play(TERMINAL)
    eq(f.root.missile_salvo.last_terminal, "COMPLETED", "and fires all four")
    assert(f.root:teardown("ai_pause_test").ok)
end

print("P2_SALVO_AI_PAUSE_TEST PASS target_dead=3 player_far=3 engine_events=3 knocked_out=1 "
    .. "helicopter=1 recall=3 late_launcher=1")
