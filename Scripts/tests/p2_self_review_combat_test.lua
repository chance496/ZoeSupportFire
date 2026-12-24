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

check("exhausted hook retries recover in a new actor generation", function()
    local pending, sequence = nil, 0
    local schedules, registrations, reads = 0, 0, 0
    local visible = false
    local root = { actor_generation = 1, deployment_serial = 1, actions = {} }
    function root:next_action_id()
        sequence = sequence + 1
        return sequence
    end
    function root:make_actor_token(action_id)
        return { action_id = action_id, actor_generation = self.actor_generation,
            deployment_serial = self.deployment_serial }
    end
    function root.actions:schedule(_, delay, token, callback)
        equal(delay, 200, "retry cadence")
        equal(token.actor_generation, root.actor_generation, "current lifetime")
        schedules = schedules + 1
        pending = callback
        return Result.ok(true)
    end
    local salvo = MissileSalvo.new(root, {
        static_find = function()
            reads = reads + 1
            if visible then return Result.ok({}) end
            return Result.err("not_found", "projectile class has not loaded")
        end,
    }, logger, nil, {
        register_hook = function()
            registrations = registrations + 1
            return Result.ok(true)
        end,
    })
    salvo.active = true
    salvo:ensure_projectile_damage_hook(true)
    local fired = 0
    while pending ~= nil do
        local callback = pending
        pending = nil
        callback()
        fired = fired + 1
        assert(fired <= 8, "missing class must not cause unbounded retry")
    end
    equal(schedules, 8, "one generation has eight retries")
    equal(reads, 9, "initial probe and eight retries")
    salvo:ensure_projectile_damage_hook(true)
    equal(pending, nil, "same generation remains bounded")

    -- Party-context recovery can advance actor_generation without calling clear.
    root.actor_generation = 2
    salvo:ensure_projectile_damage_hook(true)
    equal(type(pending), "function", "new generation receives a new retry budget")
    equal(schedules, 9, "new generation schedules its first retry")
    visible = true
    local callback = pending
    pending = nil
    callback()
    equal(registrations, 1, "late-loaded projectile class receives its damage hook")
    equal(salvo.projectile_hook_registered, true, "hook recovery is recorded")
    equal(pending, nil, "successful recovery stops retries")
end)

assert(#failures == 0, table.concat(failures, "\n"))
print("PASS p2_self_review_combat_test launcher_userdata=true false_flags=true retry_generation_recovery=true")
