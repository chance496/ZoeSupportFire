package.path = "./?.lua;./?/init.lua;" .. package.path

local MissileSalvo = require("zsf.combat.missile_salvo")
local Result = require("zsf.result")
local UE = require("zsf.ue")
local logger = { emit = function() end }
local failures = {}

local function equal(actual, expected, label)
    assert(actual == expected, label .. ": expected=" .. tostring(expected)
        .. " actual=" .. tostring(actual))
end

local function check(label, callback)
    local ok, failure = pcall(callback)
    if not ok then failures[#failures + 1] = label .. ": " .. tostring(failure) end
end

-- RemoteUnrealParam is userdata in UE4SS. Table-only mocks miss this failure.
local handles = {}
local function userdata_wrap(value)
    local handle = assert(io.tmpfile())
    handles[#handles + 1] = { handle, debug.getmetatable(handle) }
    debug.setmetatable(handle, { __index = {
        type = function() return "RemoteUnrealParam" end,
        get = function() return value end,
    } })
    equal(type(handle), "userdata", "parameter fixture")
    return handle
end

for index, wrap in ipairs({
    function(value) return value end,
    function(value) return { get = function() return value end } end,
    userdata_wrap,
}) do
    check("launcher return representation " .. tostring(index), function()
        local values = { IsCoolTime = true }
        local fallback_writes, reset_calls = 0, 0
        local weapon = setmetatable({
            IsValid = function() return true end,
            ResetCoolTime = function()
                reset_calls = reset_calls + 1
                values.IsCoolTime = false
            end,
        }, {
            __index = function(_, key) return wrap(values[key]) end,
            __newindex = function(_, key, value)
                if key == "IsCoolTime" then fallback_writes = fallback_writes + 1 end
                values[key] = value
            end,
        })
        local salvo = MissileSalvo.new({}, UE.new({}), logger)
        local record = { launcher = weapon, shots_fired = 0, serial = 1 }
        local verified = salvo:reset_launcher_cooldown(record)
        equal(verified, true, "cleared cooldown must permit a shot")
        equal(reset_calls, 1, "native reset is invoked once")
        equal(fallback_writes, 0, "verified native reset needs no fallback mutation")
        equal(salvo:set_burst_blueprint_state(record, true, false, false), true,
            "active salvo fields verify including false flags and zero shots")
        record.shots_fired = 4
        equal(salvo:set_burst_blueprint_state(record, false, false, false), true,
            "completed salvo fields verify including zero remaining shots")
    end)
end

for _, saved in ipairs(handles) do
    debug.setmetatable(saved[1], saved[2])
    assert(saved[1]:close())
end

assert(#failures == 0, table.concat(failures, "\n"))
print("PASS p2_self_review_combat_test launcher_userdata=true false_flags=true")
