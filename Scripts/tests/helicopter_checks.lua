-- What the tests that play whole rides compare: Zoe and the player as they are without any ride,
-- and the traces a ride must not leave.
local Game = require("tests.helicopter_game")

-- Notes about loading the helicopter's class, not faults.
local EXPECTED_REPORTS = {
    helicopter_proxy_class_load_begin = true,
    helicopter_proxy_class_loaded = true,
}

local function differences(actual, expected)
    local found = {}
    for key, value in pairs(expected) do
        if actual[key] ~= value then
            found[#found + 1] = key .. ": " .. tostring(value) .. " -> " .. tostring(actual[key])
        end
    end
    for key, value in pairs(actual) do
        if expected[key] == nil then
            found[#found + 1] = key .. ": nothing -> " .. tostring(value)
        end
    end
    table.sort(found)
    return found
end

local function condition_of(game)
    local values = game:condition()
    for key in pairs(values) do
        -- The component the interaction key needs in flight stays on her for the next ride.
        if key:find("^zoe%.PalInteractComponent")
            or game.seat_left_behind and key:find("^zoe%.PalRideMarkerComponent")
        then
            values[key] = nil
        end
    end
    -- Recalled in the air she stays there, unseen, until the next summon puts her on the ground.
    if not game.out then
        values["zoe.movement.MovementMode"] = nil
    end
    return values
end

local function assert_condition(game, expected, when)
    local found = differences(condition_of(game), expected)
    assert(#found == 0, when .. ", something is not as without a ride:\n  "
        .. table.concat(found, "\n  "))
end

local function assert_no_reports(game, allowed)
    for _, report in ipairs(game.reports) do
        if report.level ~= "INFO" and not EXPECTED_REPORTS[report.event]
            and not (allowed and allowed[report.event])
        then
            local fields = {}
            for key, value in pairs(report.fields or {}) do
                fields[#fields + 1] = tostring(key) .. "=" .. tostring(value)
            end
            table.sort(fields)
            error(report.level .. " " .. report.event .. " " .. table.concat(fields, " "))
        end
    end
end

local function count_reports(game, event)
    local count = 0
    for _, report in ipairs(game.reports) do
        count = count + (report.event == event and 1 or 0)
    end
    return count
end

-- What Zoe and the player are like without any ride.
local plain = Game.new()
plain:summon()
plain:run(2)
local OUT = condition_of(plain)
plain:recall()
plain:run(2)
local AWAY = condition_of(plain)
plain:summon()
plain:run(2)
assert_condition(plain, OUT, "After a recall and a summon")
assert(#plain.helicopters == 0 and AWAY["zoe.bIsPalActiveActor"] == false
    and AWAY["ai.bIsActive"] == false and AWAY["zoe.mesh.visible"] == false)

local function assert_ride_is_over(game)
    local service = game.service
    assert(service.state == "ABSENT", "the helicopter is still " .. service.state)
    assert(service.retiring ~= true, "the end of the ride never finished")
    assert(service.mounted_session == nil and service.controller_actor == nil)
    assert(game.marker == nil, "the player still sits in the helicopter")
    assert(game.boom.offsets == 0, "the camera is still that of the helicopter")
    assert(next(game.leases) == nil, "her stamina is still held full")
    for _, helicopter in ipairs(game.helicopters) do
        assert(rawget(helicopter, "departure") ~= nil or helicopter.destroys == 1,
            "a helicopter was left behind")
    end
end

-- One more ride from the call to the get-off, as if nothing had happened before.
local function assert_ride_works(game)
    game:ride()
    assert(game.service.mounted_session.combat_context_ready == true, "her guns are not ready")
    assert(next(game.leases) ~= nil, "her stamina is not held full")
    game:get_off()
    game:run(5)
    assert_ride_is_over(game)
    assert_condition(game, OUT, "After another ride")
    game:recall()
    game:run(2)
    assert_condition(game, AWAY, "Recalled after another ride")
end

return {
    AWAY = AWAY,
    OUT = OUT,
    assert_condition = assert_condition,
    assert_no_reports = assert_no_reports,
    assert_ride_is_over = assert_ride_is_over,
    assert_ride_works = assert_ride_works,
    count_reports = count_reports,
}
