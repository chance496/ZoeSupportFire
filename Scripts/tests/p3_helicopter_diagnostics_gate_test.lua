package.path = "./?.lua;./?/init.lua;" .. package.path

-- One pull of the trigger at every log level: the gun fires the same, and at WARN and below
-- nothing at all is written about it.
local HelicopterService = require("zsf.helicopter.service")
local Logger = require("zsf.logger")
local fixture = require("tests.helicopter_fixture")
local assert_equal, assert_true = fixture.assert_equal, fixture.assert_true

for _, level in ipairs({ "OFF", "ERROR", "WARN", "INFO", "DEBUG" }) do
    local service, _, actions = fixture.new_fixture()
    local lines, now, held, shots = {}, 0.0, true, 0
    service.logger = Logger.new(function(line) lines[#lines + 1] = line end, level)
    service.state = HelicopterService.STATES.MOUNTED
    service.mounted_session = { phase = service.state, combat_context_ready = true }
    service.mounted_machinegun_component = fixture.object("gun")
    service.mounted_machinegun_component.ReleaseTrigger = function() end
    service.mounted_machinegun_component.ShootBullet = function() shots = shots + 1 end
    service.clock_now = function() return now end
    service.mounted_machinegun_fire_input_down = function() return held end
    service.update_mounted_machinegun_aim = function() return true end
    service.start_machinegun_sound = function() return { ok = true } end
    service.stop_machinegun_sound = function() end
    service.try_bonus_rocket = function() end

    assert_true(service:update_mounted_machinegun_input(now), "the gun starts")
    local loop = actions.entries.zsf_helicopter_machinegun_fire
    for turn = 1, 100 do
        now = turn * 0.02
        loop.callback()
    end
    held = false
    service:update_mounted_machinegun_input(now)
    assert_equal(shots, 40, "twenty shots a second at " .. level)
    if level == "INFO" or level == "DEBUG" then
        assert_equal(#lines, 2, "one line for the start and one for the end at " .. level)
        assert_true(lines[2]:find("shots=40", 1, true) ~= nil, "the end tells the shots")
        assert_true(lines[2]:find("reason=input_released", 1, true) ~= nil, "and the reason")
    else
        assert_equal(#lines, 0, "nothing is written at " .. level)
    end
end

print("PASS p3_helicopter_diagnostics_gate_test")
