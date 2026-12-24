-- Parts of Zoe that stand still during a ride: the actions of her AI, which would steer her
-- against the rider, and the component of her partner skill.
--
-- Whoever stops a part holds it and starts it again: the ride, or the landing helper, which
-- keeps her AI still until she is on the ground. The game itself stops her AI at the moment the
-- player boards, so what was found then says nothing: a held part is always started again.
local Support = require("zsf.helicopter.support")
local reflected_call, unwrap = Support.reflected_call, Support.unwrap

local ComponentTick = {}

local PARTS = {
    ai_actions = {
        -- Held even when it already stands still. The other part then belongs to whoever
        -- stopped it.
        always_held = true,
        find = function(self)
            local controller = self.ue:method_object(self.zoe, "GetController")
            return controller.ok and self:zoe_ai_action_component(controller.value) or nil
        end,
    },
    partner_component = {
        find = function(self) return self.partner_component end,
    },
}

-- nil when it cannot be told.
local function is_running(component)
    local read, running = reflected_call(component, "IsComponentTickEnabled")
    running = unwrap(running)
    if read and type(running) == "boolean" then
        return running
    end
    return nil
end

function ComponentTick:is_component_stopped(name)
    return self.stopped_components[name] ~= nil
end

-- Stops a part for this holder, or makes sure that it still stands: the game may have started
-- it in the meantime. True when it stands still.
function ComponentTick:stop_component(name, holder)
    local held = self.stopped_components[name]
    if held ~= nil and not self:is_valid(held.component) then
        self.stopped_components[name], held = nil, nil
    end
    local component = held ~= nil and held.component or PARTS[name].find(self)
    local running = nil
    if self:is_valid(component) then
        running = is_running(component)
    end
    if running == nil then
        self.logger:emit("WARN", "helicopter_component_unavailable", {
            holder = holder,
            part = name,
        })
        return false
    end
    if held == nil then
        if not running and PARTS[name].always_held ~= true then
            return true
        end
        held = { component = component, stops = 0 }
        self.stopped_components[name] = held
    end
    held.holder = holder
    if not running then
        return true
    end
    held.stops = held.stops + 1
    pcall(function() component:SetComponentTickEnabled(false) end)
    if self.stopped_components[name] ~= held then
        -- The call ended the ride.
        return false
    end
    if is_running(component) ~= false then
        self.logger:emit("WARN", "helicopter_component_not_stopped", {
            holder = holder,
            part = name,
        })
        return false
    end
    return true
end

-- Starts a part again. With a holder: only if that one holds it.
function ComponentTick:start_component(name, holder)
    local held = self.stopped_components[name]
    if held == nil or (holder ~= nil and held.holder ~= holder) then
        return true
    end
    -- First, because the call below can end the ride.
    self.stopped_components[name] = nil
    local started = self:is_valid(held.component) and pcall(function()
        held.component:SetComponentTickEnabled(true)
    end)
    self.logger:emit(started and "INFO" or "WARN",
        started and "helicopter_component_started" or "helicopter_component_not_started", {
            holder = held.holder,
            part = name,
            stops = held.stops,
        })
    return started
end

function ComponentTick:start_ride_components()
    self:start_component("ai_actions", "ride")
    self:start_component("partner_component", "ride")
end

return ComponentTick
