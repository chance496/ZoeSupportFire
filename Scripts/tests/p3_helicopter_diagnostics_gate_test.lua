package.path = "./?.lua;./?/init.lua;" .. package.path

local HelicopterService = require("zsf.helicopter.service")
local Logger = require("zsf.logger")
local Result = require("zsf.result")

local function eq(actual, expected, message)
    assert(actual == expected, (message or "values differ")
        .. ": expected=" .. tostring(expected) .. " actual=" .. tostring(actual))
end

local function fixture(level)
    local root, lines = {}, {}
    local counts = { counter_reads = 0, addresses = 0 }
    local logger = Logger.new(function(line) lines[#lines + 1] = line end, level)
    local ue = {}
    function ue:is_valid(object)
        return object ~= nil and Result.ok(true, "valid", "mock")
            or Result.err("invalid", "missing", "mock")
    end
    function ue:address(object)
        counts.addresses = counts.addresses + 1
        return Result.ok(object.address, "address", "mock")
    end
    local service = HelicopterService.new(root, ue, logger, {}, {})
    service.active = true
    service.state = HelicopterService.STATES.MOUNTED
    service.mounted_damage_mode = "native_bridge"
    service.zoe = { address = "zoe" }
    service.player = { address = "player" }
    service.mounted_machinegun_component = setmetatable({}, {
        __index = function(_, member)
            if member == "CurrentShootCount" then
                counts.counter_reads = counts.counter_reads + 1
                return 0 -- The existing non-authoritative stock counter.
            end
        end,
    })
    return service, root.helicopter, counts, lines, logger
end

for _, level in ipairs({ "OFF", "ERROR", "WARN", "INFO", "DEBUG" }) do
    local service, metrics, counts, lines = fixture(level)
    local visible = level == "INFO" or level == "DEBUG"
    service:start_mounted_machinegun_cadence(0)
    for second = 1, 60 do
        metrics.mounted_machinegun_direct_shots = second * 20
        eq(service:observe_mounted_machinegun_cadence(second, false), true,
            "one-second cadence sample")
    end
    metrics.mounted_machinegun_direct_shots = 1205
    eq(service:observe_mounted_machinegun_cadence(60.25, true), true,
        "final partial-second sample")
    eq(metrics.mounted_machinegun_cadence_samples, 61, "sample metric retained")
    eq(metrics.mounted_machinegun_cadence_observed_shots, 1205,
        "all dispatches retained")
    eq(metrics.mounted_machinegun_cadence_last_rps, 20, "last cadence retained")
    eq(metrics.mounted_machinegun_cadence_peak_rps, 20, "peak cadence retained")
    eq(service.mounted_machinegun_cadence_last_at, nil, "final clock cleared")
    eq(service.mounted_machinegun_cadence_last_count, nil, "final count cleared")
    eq(service.mounted_machinegun_cadence_next_at, 0, "final due time cleared")
    eq(counts.counter_reads, visible and 61 or 0, level .. " diagnostic reads")
    eq(#lines, visible and 61 or 0, level .. " cadence logs")
    if visible then
        assert(lines[1]:find("blueprint_counter=0", 1, true))
        assert(lines[1]:find("blueprint_counter_authoritative=false", 1, true))
        assert(lines[61]:find("final=true", 1, true))
    end

    local before_damage_logs = #lines
    for _ = 1, 100 do
        eq(service:before_native_damage(service.zoe, nil, 200, 75), true,
            "native Zoe damage multiplier still requested")
        eq(service:before_native_damage(service.player, nil, 200, 75), false,
            "player damage remains untouched")
    end
    eq(metrics.mounted_zoe_damage_observations, 100, "Zoe hit metric")
    eq(metrics.mounted_player_damage_observations, 100, "player hit metric")
    eq(metrics.reduced_damage_hits, 100, "reduction metric")
    -- Two identity comparisons (four address calls) are required per hit.
    -- The fifth address call is only the INFO field, never the damage decision.
    eq(counts.addresses, visible and 1000 or 800, level .. " damage addresses")
    eq(#lines - before_damage_logs, visible and 200 or 0, level .. " damage logs")
    service.mounted_damage_mode = "reflected_rate"
    eq(service:before_native_damage(service.zoe, nil, 200, 75), false,
        "reflected fallback never double-applies the multiplier")
    eq(metrics.reduced_damage_hits, 100, "fallback reduction metric unchanged")
end

-- Diagnostics follow the live logger level, without changing cadence or
-- requiring a service/session restart when INFO is turned on or off.
do
    local service, metrics, counts, lines, logger = fixture("WARN")
    service:start_mounted_machinegun_cadence(0)
    for second, level in ipairs({ "WARN", "INFO", "WARN" }) do
        logger.minimum_level = level
        metrics.mounted_machinegun_direct_shots = second * 20
        service:observe_mounted_machinegun_cadence(second, false)
    end
    eq(metrics.mounted_machinegun_cadence_samples, 3, "level change sample count")
    eq(metrics.mounted_machinegun_cadence_observed_shots, 60,
        "level change dispatch count")
    eq(counts.counter_reads, 1, "only the live INFO sample reads the counter")
    eq(#lines, 1, "only the live INFO sample logs")
    logger:emit("WARN", "audit_warning", {})
    logger:emit("ERROR", "audit_error", {})
    eq(#lines, 3, "WARN and ERROR remain observable")
end

print("PASS: helicopter diagnostic gates preserve cadence/damage; WARN counter reads 0/61, damage addresses 800/1000")
