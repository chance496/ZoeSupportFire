package.path = "./?.lua;./?/init.lua;" .. package.path

local Bootstrap = require("zsf.bootstrap")
local Mock = require("tests.mocks.integrated_weapon_runtime_mock")

local function assert_equal(actual, expected, message)
    if actual ~= expected then
        error((message or "values differ") .. ": expected="
            .. tostring(expected) .. " actual=" .. tostring(actual))
    end
end

local function assert_true(value, message)
    if value ~= true then
        error(message or "expected true")
    end
end

local cases = {
    { mode = "shotgun", distance_m = 8, weapon_type = 4 },
    { mode = "grenade", distance_m = 20, weapon_type = 1 },
    { mode = "sniper", distance_m = 35, weapon_type = 5 },
    { mode = "rocket", distance_m = 60, weapon_type = 6 },
}

for _, case in ipairs(cases) do
    local api, mock = Mock.new(case)
    local started = Bootstrap.start({
        api = api,
        environment = {},
        sink = function() end,
    })
    assert_true(started.ok, case.mode .. " startup")
    local root = started.value
    local owner_max = 0
    for _ = 1, 14 do
        local handle = mock:current_action()
        assert_true(handle ~= nil, case.mode .. " observer action")
        assert_true(mock:invoke(handle).ok, case.mode .. " tick")
        local status = root:status()
        owner_max = math.max(owner_max, status.discharge_action_owner_count)
        assert_true(status.weapon_director_owner_count <= 1, "director owner max")
        assert_true(status.discharge_action_owner_count <= 1, "action owner max")
        if mock.pull_requests == 1 then
            break
        end
    end
    assert_equal(mock.last_generated_weapon_type, case.weapon_type, case.mode .. " identity")
    assert_equal(mock.pull_requests, 1, case.mode .. " PullTrigger")
    assert_equal(mock.release_requests, 1, case.mode .. " ReleaseTrigger")
    assert_true(owner_max <= 1, case.mode .. " owner maximum")
    assert_true(root:teardown(case.mode).ok, case.mode .. " teardown")
    assert_equal(mock:count(mock.hooks), 0, case.mode .. " final hooks")
end

do
    local api, mock = Mock.new({ mode = "shotgun", distance_m = 20 })
    local started = Bootstrap.start({
        api = api,
        environment = {},
        sink = function() end,
    })
    assert_true(started.ok, "fallback startup")
    local root = started.value
    for _ = 1, 14 do
        local handle = mock:current_action()
        assert_true(mock:invoke(handle).ok, "fallback tick")
    end
    assert_equal(
        mock.objects.generator.WeaponActorBP.WeaponType,
        3,
        "assault fallback"
    )
    assert_equal(mock.weapon_generation_requests, 0, "fallback generation")
    assert_equal(mock.pull_requests, 0, "assault fallback discharge")
    assert_true(root:teardown("fallback").ok, "fallback teardown")
end

io.write(
    "P2_INTEGRATED_WEAPON_DIRECTOR_TEST PASS shotgun=true sniper=true ",
    "grenade=true rocket=true assault_fallback=true pull_once=true ",
    "release_once=true owner_max=1 selection_blast_scan=false\n"
)
