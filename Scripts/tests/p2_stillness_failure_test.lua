package.path = "./?.lua;./?/init.lua;" .. package.path

-- The pause of Zoe's AI against an engine that starts and stops it itself, and against calls that
-- fail. Whatever happens, she must not be left with a stopped AI.
local Stillness = require("zsf.combat.salvo_stillness")
local UE = require("zsf.ue")
local ue = UE.new({})

local function eq(actual, expected, why)
    assert(actual == expected, why .. ": expected=" .. tostring(expected)
        .. " actual=" .. tostring(actual))
end

local function valid(fields)
    fields.IsValid = function() return true end
    return fields
end

local function fixture()
    local f = { tick = true }
    f.component = valid({
        PrimaryComponentTick = { bCanEverTick = true },
        IsComponentTickEnabled = function()
            if f.read_fails then error("readback failed") end
            return f.tick
        end,
        SetComponentTickEnabled = function(self, enabled)
            if self.PrimaryComponentTick.bCanEverTick then f.tick = enabled end
            if f.write_fails then error("partial write") end
        end,
    })
    f.controller = valid({ ActionsComp = f.component })
    f.zoe = valid({ GetController = function() return f.controller end })
    -- The engine: something happened to one of her actions.
    function f:event() pcall(function() self.component:SetComponentTickEnabled(true) end) end
    return f
end

for _, found_running in ipairs({ true, false }) do
    local f = fixture()
    f.tick = found_running
    eq(Stillness.hold(ue, f.zoe), "held", "held, whether it ran or not")
    eq(f.tick, false, "it stands still")
    f:event()
    eq(f.tick, false, "an event does not wake it")
    eq(Stillness.hold(ue, f.zoe), "held", "holding twice changes nothing")
    eq(Stillness.let_go(ue, f.zoe), true, "it runs again")
    eq(f.tick, true, "really")
    f.tick = false
    f:event()
    eq(f.tick, true, "and listens to the engine again")
end

for _, fault in ipairs({ "write_fails", "read_fails" }) do
    local f = fixture()
    f[fault] = true
    local state = Stillness.hold(ue, f.zoe)
    eq(state, fault == "read_fails" and "awake" or "held", fault .. " is told")
    f[fault] = false
    eq(Stillness.let_go(ue, f.zoe), true, fault .. " leaves nothing behind")
    eq(f.component.PrimaryComponentTick.bCanEverTick, true, fault .. " leaves no lock")
end

-- A game whose tick settings cannot be written: her AI stops, though an event may start it.
do
    local f = fixture()
    f.component.PrimaryComponentTick = setmetatable({}, {
        __index = { bCanEverTick = true },
        __newindex = function() error("read only") end,
    })
    eq(Stillness.hold(ue, f.zoe), "tick_only", "as good as it gets")
    eq(f.tick, false, "she stands still at first")
    eq(Stillness.let_go(ue, f.zoe), true, "it runs again")
end

do
    local reads = 0
    local gone = setmetatable({ IsValid = function() return false end }, {
        __index = function() reads = reads + 1; error("expired owner") end,
    })
    eq(Stillness.hold(ue, gone), "unavailable", "a Zoe who is gone")
    eq(Stillness.let_go(ue, gone), false, "cannot be woken")
    eq(Stillness.hold(ue, nil), "unavailable", "nor one who never was")
    eq(reads, 0, "and is not looked into")
end

print("PASS p2_stillness_failure_test engine_events=true found_stopped=true failed_calls=2 "
    .. "read_only_settings=true invalid_owner=true")
