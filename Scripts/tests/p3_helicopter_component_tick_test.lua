-- The parts of Zoe that stand still during a ride: stopping them, holding them and starting
-- them again. See zsf/helicopter/component_tick.lua.
package.path = "./?.lua;./?/init.lua;" .. package.path
local Fixture = require("tests.helicopter_fixture")
local object = Fixture.object

local function part(address, running)
    local value = object(address)
    value.running, value.writes = running, 0
    value.IsComponentTickEnabled = function(self) return self.running end
    value.SetComponentTickEnabled = function(self, enabled)
        self.running, self.writes = enabled, self.writes + 1
    end
    return value
end

-- Zoe with an AI and the component of her partner skill.
local function fixture(running)
    local service = Fixture.new_fixture()
    local zoe, controller = object("zoe"), object("controller")
    -- The live BP_MonsterAIController_Otomo has this property but no GetAIActionComponent.
    controller.ActionsComp = part("ai_actions", running)
    zoe.GetController = function() return controller end
    service.zoe, service.partner_component = zoe, part("partner", running)
    return service, {
        ai_actions = controller.ActionsComp,
        partner_component = service.partner_component,
    }, zoe, controller
end

for _, name in ipairs({ "ai_actions", "partner_component" }) do
    local service, parts = fixture(true)
    local held = parts[name]
    assert(service:stop_component(name, "ride") and held.running == false)
    assert(service:is_component_stopped(name))
    assert(service:stop_component(name, "ride") and held.writes == 1, "stopped only once")
    -- The game starts it again during the ride.
    held.running = true
    assert(service:stop_component(name, "ride") and held.running == false)
    service:start_ride_components()
    assert(held.running == true and not service:is_component_stopped(name))
    service:start_ride_components()
    assert(held.writes == 3, "nothing is started twice")
end

-- A partner component that already stands still belongs to somebody else.
do
    local service, parts = fixture(false)
    assert(service:stop_component("partner_component", "ride"))
    assert(not service:is_component_stopped("partner_component"))
    service:start_ride_components()
    assert(parts.partner_component.running == false and parts.partner_component.writes == 0)
end

-- Boarding, the game stops her AI itself. The ride has to start it again all the same.
do
    local service, parts = fixture(false)
    assert(service:stop_component("ai_actions", "ride"))
    assert(service:is_component_stopped("ai_actions") and parts.ai_actions.writes == 0)
    service:start_ride_components()
    assert(parts.ai_actions.running == true)
end

-- The landing helper holds her AI: the end of the ride leaves it alone.
do
    local service, parts = fixture(true)
    assert(service:stop_component("ai_actions", "landing"))
    service:start_ride_components()
    assert(parts.ai_actions.running == false)
    assert(service:start_component("ai_actions", "landing") and parts.ai_actions.running == true)
    -- Without a holder it is started whoever holds it.
    assert(service:stop_component("ai_actions", "landing"))
    assert(service:start_component("ai_actions") and parts.ai_actions.running == true)
end

-- During the ride she is under the player's controller, which has no such component. The part
-- held since the boarding stays the one that counts.
do
    local service, parts, zoe = fixture(true)
    assert(service:stop_component("ai_actions", "ride"))
    zoe.GetController = function() return object("player_controller") end
    parts.ai_actions.running = true
    assert(service:stop_component("ai_actions", "ride") and parts.ai_actions.running == false)
    service:start_ride_components()
    assert(parts.ai_actions.running == true)
end

-- A part that is gone is not touched any more, and its successor is found.
do
    local service, parts, _, controller = fixture(true)
    assert(service:stop_component("ai_actions", "ride"))
    parts.ai_actions.valid = false
    controller.ActionsComp = part("next_ai_actions", true)
    assert(service:stop_component("ai_actions", "ride"))
    assert(controller.ActionsComp.running == false and parts.ai_actions.writes == 1)
    controller.ActionsComp.valid = false
    assert(service:start_component("ai_actions") == false)
    assert(controller.ActionsComp.writes == 1 and not service:is_component_stopped("ai_actions"))
end

-- What cannot be read is left alone.
do
    local service, parts = fixture(true)
    local held = parts.partner_component
    held.IsComponentTickEnabled = function() error("unreadable") end
    assert(not service:stop_component("partner_component", "ride") and held.writes == 0)
    assert(not service:is_component_stopped("partner_component"))
end

-- An error after the change does not lose the part: the end of the ride starts it.
do
    local service, parts = fixture(true)
    local held = parts.partner_component
    local write = held.SetComponentTickEnabled
    held.SetComponentTickEnabled = function(self, enabled)
        write(self, enabled)
        if not enabled then error("after the change") end
    end
    assert(service:stop_component("partner_component", "ride") and held.running == false)
    service:start_ride_components()
    assert(held.running == true)
end

-- The call itself can end the ride. Then nothing is held afterwards.
do
    local service, parts = fixture(true)
    parts.ai_actions.SetComponentTickEnabled = function(self, enabled)
        self.running = enabled
        if not enabled then service:start_ride_components() end
    end
    assert(service:stop_component("ai_actions", "ride") == false)
    assert(parts.ai_actions.running == true and not service:is_component_stopped("ai_actions"))
end

print("PASS p3_helicopter_component_tick_test")
