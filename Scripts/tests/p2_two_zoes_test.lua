package.path = "./?.lua;./?/init.lua;" .. package.path

-- Two Zoes in one party. The game's summon event names the one that comes out: she is the current
-- Zoe from that moment on, and the scan that follows starts nothing over.
local Bootstrap = require("zsf.bootstrap")
local MockUE4SS = require("tests.mock_ue4ss")

local function equal(actual, expected, message)
    if actual ~= expected then
        error(message .. ": expected " .. tostring(expected) .. ", got " .. tostring(actual), 2)
    end
end

local function new_party(options)
    options = options or {}
    options.active_skill = { additional_party_zoe = true }
    options.spawned_actor_route = true
    local api, mock = MockUE4SS.new(options)
    local states = {}
    local started = Bootstrap.start({
        api = api,
        environment = {},
        missile_salvo_enabled = false,
        sink = function(line)
            states[#states + 1] = line:match("event=zoe_observer_state|.*|to=([%u_]+)")
        end,
    })
    assert(started.ok, "the runtime did not start")
    local party = { mock = mock, root = started.value, states = states }
    local holder = mock.objects.holder
    party.first = holder:GetOtomoIndividualHandle(0)
    party.second = holder:GetOtomoIndividualHandle(2)

    function party:scan()
        assert(self.root:wake_party_recovery("two_zoes_test", 1).ok, "no scan was scheduled")
        self.mock:invoke(self.root.actions.entries[self.root.observation_key].handle)
    end
    -- What the game reports, and then does.
    function party:event(handle, active)
        local context = {
            controller = mock.objects.controller,
            holder = holder,
            trainer = mock.objects.trainer,
            zoe_actor = handle:TryGetIndividualActor(),
        }
        assert(self.root.observer:accept_lifecycle_context(context, active).ok, "refused")
        self.root:advance_deployment_serial(active, "two_zoes_test")
        mock.spawned_actor_available = active
        mock.spawned_actor = handle == self.second and "secondary" or "primary"
    end
    function party:check(handle, state, message)
        equal(self.root.zoe.state, state, message .. ", state")
        equal(self.root.zoe.primary_handle, tostring(handle:GetAddress()), message .. ", handle")
        equal(self.root.zoe.actor_address, tostring(handle:TryGetIndividualActor():GetAddress()),
            message .. ", body")
    end
    party:scan()
    party:scan()
    party:check(party.first, "PARTY_ZOE_DEPLOYED", "the first Zoe is out when the world starts")
    return party
end

-- Out and in, one after the other.
do
    local party = new_party()
    local root = party.root
    for turn, handle in ipairs({ party.second, party.first, party.second }) do
        local what = "turn " .. turn
        party:event(turn % 2 == 1 and party.first or party.second, false)
        party:scan()
        party:event(handle, true)
        local serial, generation, seen = root.deployment_serial, root.actor_generation, #party.states
        party:scan()
        party:check(handle, "PARTY_ZOE_DEPLOYED", what)
        equal(root.zoe.deployment_active, true, what .. ", out")
        equal(root.zoe.context_authorized, true, what .. ", may be used")
        equal(root.deployment_serial, serial, what .. ", still the same summon")
        equal(root.actor_generation, generation, what .. ", still the same body")
        equal(#party.states, seen, what .. ", no detour")
        party:scan()
        equal(root.deployment_serial, serial, what .. ", and it stays so")
    end
end

-- She is recalled before any scan saw her handle: she is still the one looked at.
do
    local party = new_party()
    party:event(party.first, false)
    party:event(party.second, true)
    party:event(party.second, false)
    local serial = party.root.deployment_serial
    party:scan()
    party:check(party.second, "PARTY_ZOE_RECALLED", "recalled at once")
    equal(party.root.deployment_serial, serial, "recalled at once, nothing new")
end

-- Without the event another Zoe is believed only after two scans, as at the start of a world.
do
    local party = new_party()
    party.mock.spawned_actor = "secondary"
    party:scan()
    equal(party.root.zoe.deployment_active, nil, "one scan is not enough")
    party:scan()
    party:check(party.second, "PARTY_ZOE_DEPLOYED", "seen by two scans")
end

print("ok")
