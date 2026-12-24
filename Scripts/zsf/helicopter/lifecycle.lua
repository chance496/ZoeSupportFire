-- Zoe is summoned or recalled. Shortly after a summon her partner component is prepared.
local Result = require("zsf.result")
local Constants = require("zsf.helicopter.constants")
local PARTNER_PREPARE_KEY = Constants.PARTNER_PREPARE_KEY

local Lifecycle = {}

local SUBJECT = "partner_component"
local PREPARE_DELAY_MS = 100

-- The game switches Zoe off for a moment while the player gets on or off. That is no recall.
function Lifecycle:call_with_native_ride_lifecycle_transition(callback)
    local depth = self.native_ride_lifecycle_transition_depth or 0
    self.native_ride_lifecycle_transition_depth = depth + 1
    local returned = table.pack(pcall(callback))
    self.native_ride_lifecycle_transition_depth = depth
    return table.unpack(returned, 1, returned.n)
end

function Lifecycle:is_recall(event)
    return event.active == false
        and event.ownership_transition ~= true
        and not self:is_native_ride_lifecycle_transition()
end

-- Runs inside the game's own function, before it changes Zoe: plain values only, no game object
-- is touched and nothing is scheduled.
function Lifecycle:on_zoe_lifecycle_changing(event)
    if not self.active or event.is_zoe ~= true then
        return
    end
    if self:is_recall(event) then
        self.partner_preparation = nil
        self:on_recall()
    elseif event.active == true then
        -- Also while a map loads: she is out from here on. A session of her last deployment
        -- that is still being ended goes on, but she is not put away again.
        self.recalled = false
        self:plan_partner_preparation()
    end
end

function Lifecycle:on_zoe_lifecycle_changed(event)
    if not self.active or event.is_zoe ~= true then
        return nil
    end
    if self:is_recall(event) then
        self:after_recall()
    elseif event.active == true and self.root.map_loading ~= true then
        if self.partner_preparation == nil then
            self:plan_partner_preparation()
        end
        return self:schedule_partner_preparation()
    end
    return nil
end

-- While a preparation is planned, nothing else prepares the component. It is over with the
-- deployment it was made for.
function Lifecycle:plan_partner_preparation()
    self.partner_preparation = self.root.map_loading ~= true and {
        actor_generation = self.root.actor_generation,
        deployment_serial = self.root.deployment_serial,
        scheduled = false,
    } or nil
end

function Lifecycle:is_partner_preparation_current(preparation)
    return self.partner_preparation == preparation
        and self.active == true
        and self.root.map_loading ~= true
        and preparation.actor_generation == self.root.actor_generation
        and preparation.deployment_serial == self.root.deployment_serial
end

function Lifecycle:schedule_partner_preparation()
    local preparation = self.partner_preparation
    if preparation == nil or preparation.scheduled
        or not self:is_partner_preparation_current(preparation)
    then
        return Result.ok(false, "partner_preparation_not_scheduled", SUBJECT)
    end
    preparation.scheduled = true
    local scheduled = self.actions:schedule(
        PARTNER_PREPARE_KEY,
        PREPARE_DELAY_MS,
        self.root:make_actor_token(self.root:next_action_id()),
        function() return self:prepare_partner_component(preparation) end
    )
    if not scheduled.ok or scheduled.value == false then
        self.logger:result(
            "WARN", "helicopter_partner_preparation_schedule_failed", scheduled
        )
        self:end_partner_preparation(preparation, scheduled.code)
    end
    return scheduled
end

function Lifecycle:prepare_partner_component(preparation)
    local prepared
    local context = self.root.observation_context
    if not self:is_partner_preparation_current(preparation)
        or self.root.zoe.deployment_active ~= true
    then
        prepared = Result.ok(false, "partner_preparation_retired", SUBJECT)
    elseif type(context) ~= "table" then
        prepared = Result.ok(false, "partner_preparation_context_unavailable", SUBJECT)
    else
        local called = Result.call("partner_component_prepare_callback", function()
            return self:ensure_partner_component(context)
        end)
        prepared = called.ok and called.value or Result.err(
            "partner_component_prepare_threw", called.message or called.code, SUBJECT
        )
    end
    self:end_partner_preparation(preparation, prepared.code)
    return prepared
end

-- However it went: from here on the tick looks after the component.
function Lifecycle:end_partner_preparation(preparation, reason)
    if self.partner_preparation == preparation then
        self.partner_preparation = nil
        self.logger:emit("INFO", "helicopter_partner_preparation_over", { reason = reason })
        self:wake_tick_driver("partner_preparation_over")
    end
end

-- The timer of a preparation dies with its deployment. Then this ends it.
function Lifecycle:retire_stale_partner_preparation()
    local preparation = self.partner_preparation
    if preparation ~= nil and not self:is_partner_preparation_current(preparation) then
        self.actions:cancel(PARTNER_PREPARE_KEY, "partner_preparation_stale")
        self:end_partner_preparation(preparation, "partner_preparation_stale")
    end
end

return Lifecycle
