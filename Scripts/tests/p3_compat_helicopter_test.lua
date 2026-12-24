package.path = "./?.lua;./?/init.lua;" .. package.path
local H = require("zsf.helicopter.service")
local function fixture()
    local values, writes = { AimingSpeedRateInRide = 0.2 }, {}
    local read_fails = false
    local setting = setmetatable({}, {
        __index = function(_, key)
            if read_fails then error("setting unavailable") end
            return values[key]
        end,
        __newindex = function(_, key, value)
            writes[#writes + 1] = { key, value }
            values[key] = value
        end,
    })
    local service = setmetatable({
        root = { helicopter = {
            mounted_aim_speed_failures = 0, mounted_aim_speed_overrides = 0,
            mounted_aim_speed_restores = 0,
        } },
        logger = { emit = function() end },
        is_valid = function(_, object) return object == setting end,
        pal_game_setting_default = function() return setting end,
    }, H)
    return service, values, writes, function() read_fails = true end
end
local failures = {}
local function check(fn)
    local ok, err = pcall(fn)
    if not ok then failures[#failures + 1] = tostring(err) end
end
check(function()
    local service, values = fixture()
    assert(service:apply_mounted_aim_speed_override())
    assert(values.AimingSpeedRateInRide == 1)
    assert(service:restore_mounted_aim_speed_override("normal_dismount"))
    assert(values.AimingSpeedRateInRide == 0.2)
end)
check(function()
    local service, values, writes = fixture()
    assert(service:apply_mounted_aim_speed_override())
    values.AimingSpeedRateInRide = 0.6
    service:restore_mounted_aim_speed_override("other_mod_changed_setting")
    assert(values.AimingSpeedRateInRide == 0.6,
        "helicopter teardown overwrote the other mod's current aiming speed")
    assert(#writes == 1 and service.ride_aim_speed_rate_snapshot == nil)
end)
check(function()
    local service, _, writes, fail_reads = fixture()
    assert(service:apply_mounted_aim_speed_override())
    fail_reads()
    service:restore_mounted_aim_speed_override("unreadable_setting")
    assert(#writes == 1, "unreadable shared state must not be blindly restored")
end)
assert(#failures == 0, table.concat(failures, "\n"))
print("PASS p3_compat_helicopter_test owned_restore=true foreign_write_preserved=true unreadable_preserved=true")
