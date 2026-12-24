package.path = "./Scripts/?.lua;./Scripts/?/init.lua;./?.lua;./?/init.lua;"
    .. package.path

local Result = require("zsf.result")
local Runtime = require("zsf.runtime")

local function equal(actual, expected, message)
    assert(actual == expected, message .. ": expected=" .. tostring(expected)
        .. " actual=" .. tostring(actual))
end

local logger = { emit = function() end, result = function() end }
local old_object_accesses = 0
local poisoned_object = setmetatable({}, {
    __index = function()
        old_object_accesses = old_object_accesses + 1
        error("retired UObject accessed")
    end,
    __newindex = function()
        old_object_accesses = old_object_accesses + 1
        error("retired UObject changed")
    end,
})

local function pending_cell()
    return {
        actor_address = "123450",
        movement_address = "123460",
        move_owned = true,
        reason = "reload",
    }
end

-- The cleanup obligation is created during the real runtime teardown, after
-- acquire has begun. Only scalar identity crosses into the replacement root.
do
    local environment = {}
    local old = assert(Runtime.acquire(environment, logger))
    local pending
    old.missile_salvo_service = {
        clear = function(_, reason, options)
            equal(reason, "reload", "runtime requests a reload teardown")
            equal(options.discard_uobjects, true,
                "reload keeps the old-UObject retirement contract")
            pending = pending_cell()
            pending.actor = poisoned_object
            pending.movement = poisoned_object
            pending.other_protection = poisoned_object
            old.pending_salvo_move_release = pending
            return Result.ok(true)
        end,
    }
    local replacement, result = Runtime.acquire(environment, logger)
    equal(result.ok, true, "reload completes")
    equal(old.teardown_complete, true, "previous teardown actually ran")
    equal(replacement.runtime_generation, 2, "new runtime generation")
    equal(environment[Runtime.ROOT_NAME], replacement,
        "replacement is the sole published owner")
    equal(old.pending_salvo_move_release, nil, "old root relinquishes obligation")
    local handed = replacement.pending_salvo_move_release
    assert(type(handed) == "table" and handed ~= pending,
        "handoff copies the scalar cell")
    equal(handed.actor_address, pending.actor_address, "exact actor identity")
    equal(handed.movement_address, pending.movement_address,
        "exact movement identity")
    equal(handed.move_owned, true, "only the owned movement flag is handed off")
    equal(handed.actor, nil, "no actor wrapper crosses reload")
    equal(handed.movement, nil, "no movement wrapper crosses reload")
    equal(handed.other_protection, nil, "other protection is not transferred")
    equal(getmetatable(handed), nil, "handoff creates a plain scalar table")

    -- A second reload before the service constructor consumes the obligation
    -- must not silently lose the first reload's outstanding release.
    local next_root = assert(Runtime.acquire(environment, logger))
    equal(next_root.pending_salvo_move_release.actor_address, "123450",
        "unconsumed obligation survives a consecutive successful reload")
    equal(replacement.pending_salvo_move_release, nil,
        "consecutive reload still has one owner")
end

-- Failed teardown retains both the global owner and its release obligation.
-- Retrying later transfers responsibility once cleanup succeeds.
do
    local environment = {}
    local old = assert(Runtime.acquire(environment, logger))
    local pending = pending_cell()
    local may_clear = false
    old.missile_salvo_service = {
        clear = function()
            old.pending_salvo_move_release = pending
            return may_clear and Result.ok(true)
                or Result.err("cleanup_pending", "test")
        end,
    }
    local replacement, result = Runtime.acquire(environment, logger)
    equal(replacement, nil, "failed teardown publishes no replacement")
    equal(result.ok, false, "teardown failure propagates")
    equal(environment[Runtime.ROOT_NAME], old, "failed reload retains global root")
    equal(old.pending_salvo_move_release, pending,
        "failed reload does not consume release responsibility")
    may_clear = true
    replacement, result = Runtime.acquire(environment, logger)
    equal(result.ok, true, "cleanup retry permits reload")
    equal(replacement.pending_salvo_move_release.movement_address, "123460",
        "successful retry transfers the outstanding release")
    equal(old.pending_salvo_move_release, nil, "retry retires old responsibility")
end

-- A map retirement on either side of teardown cannot hand old-world identity
-- into the new root, even if a service tries to leave a scalar cell behind.
for _, field in ipairs({ "map_loading", "map_retirement_active" }) do
    for _, boundary in ipairs({ "before", "during" }) do
        local environment = {}
        local old = assert(Runtime.acquire(environment, logger))
        old[field] = boundary == "before"
        old.missile_salvo_service = {
            clear = function()
                old.pending_salvo_move_release = pending_cell()
                old[field] = boundary == "during"
                return Result.ok(true)
            end,
        }
        local replacement, result = Runtime.acquire(environment, logger)
        equal(result.ok, true, "map-boundary scalar retirement completes")
        equal(replacement.pending_salvo_move_release, nil,
            field .. " " .. boundary .. " blocks handoff")
        equal(old.pending_salvo_move_release, nil,
            "retired old-world cell is discarded without accessing UObjects")
    end
end

-- Even a reentrant map transition that closes both gates before teardown
-- returns retires the old world's identity.
do
    local environment = {}
    local old = assert(Runtime.acquire(environment, logger))
    old.missile_salvo_service = {
        clear = function()
            old.pending_salvo_move_release = pending_cell()
            old.map_transition_serial = old.map_transition_serial + 1
            return Result.ok(true)
        end,
    }
    local replacement = assert(Runtime.acquire(environment, logger))
    equal(replacement.pending_salvo_move_release, nil,
        "a completed map transition during teardown also blocks handoff")
end

-- Do not expand the narrow handoff into a bridge for incompatible roots,
-- unowned flags, reflective tables or raw objects in address fields.
for _, kind in ipairs({ "abi", "unowned", "actor_object", "movement_object",
    "inherited_fields", "numeric_address" }) do
    local environment = {}
    local old = assert(Runtime.acquire(environment, logger))
    local pending = pending_cell()
    if kind == "abi" then old.abi_version = Runtime.ABI_VERSION + 1 end
    if kind == "unowned" then pending.move_owned = false end
    if kind == "actor_object" then pending.actor_address = poisoned_object end
    if kind == "movement_object" then pending.movement_address = poisoned_object end
    if kind == "numeric_address" then pending.actor_address = 123450 end
    if kind == "inherited_fields" then
        pending = setmetatable({}, getmetatable(poisoned_object))
    end
    old.pending_salvo_move_release = pending
    local replacement, result = Runtime.acquire(environment, logger)
    equal(result.ok, true, "invalid scalar cell does not block teardown")
    equal(replacement.pending_salvo_move_release, nil, kind .. " is not inherited")
end

equal(old_object_accesses, 0, "all reload paths avoid retired UObject access")
print("PASS p2_salvo_move_reload_runtime_test old_object_accesses=0")
