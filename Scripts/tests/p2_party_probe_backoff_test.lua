package.path = "./?.lua;./?/init.lua;" .. package.path

local Bootstrap = require("zsf.bootstrap")
local Mock = require("tests.mock_ue4ss")
local Lifecycle = require("zsf.lifecycle_dispatcher")

local function fixture()
    local api, mock = Mock.new({
        active_flag = false, lifecycle_hook_loaded = true,
    })
    local searches = 0
    local find_first = api.FindFirstOf
    api.FindFirstOf = function(class_name)
        if class_name == "PalPlayerCharacter" then searches = searches + 1 end
        return find_first(class_name)
    end
    local started = Bootstrap.start({
        api = api, environment = {}, sink = function() end,
        missile_salvo_enabled = false, log_level = "WARN",
        party_watchdog_profile = "CONTROL", party_roster_hook_enabled = false,
    })
    assert(started.ok)
    local root = started.value
    local function pending()
        return assert(root.actions.entries[root.observation_key], "missing retry")
    end
    local function tick() mock:invoke(pending().handle) end
    tick(); tick()
    assert(root.zoe.deployment_baseline_committed)
    assert(not root.lifecycle_dispatcher.roster_registered)
    assert(mock.hooks[Lifecycle.ROSTER_HOOK_PATH] == nil)
    return root, mock, tick, pending, function() return searches end
end

local root, mock, tick, pending, searches = fixture()
local initial_searches = searches()
for _ = 1, 40 do
    tick()
    assert(pending().delay_ms == 500, "normal CONTROL discovery slowed down")
end
assert(searches() == initial_searches, "valid trainer cache was discarded")

local controller = mock.controller_return
local serial = root.deployment_serial
mock.controller_return = nil
local before_failure_searches = searches()
tick()
assert(root.zoe.context_quarantined and root.observer.cached_trainer == nil)
assert(root.deployment_serial == serial, "failed read invented a recall")
assert(pending().delay_ms == 500, "first failed probe lost its prompt retry")

-- Advance only the scheduled observer in a 60-second virtual window. This
-- counts actual calls through the mock API; it is not an FPS benchmark.
local elapsed_ms, scans = 0, 1
while elapsed_ms + pending().delay_ms <= 60000 do
    elapsed_ms = elapsed_ms + pending().delay_ms
    tick()
    scans = scans + 1
end
local failed_searches = searches() - before_failure_searches
print(string.format(
    "PARTY_PROBE_WINDOW virtual_ms=60000 scans=%d global_searches=%d next_delay_ms=%d",
    scans, failed_searches, pending().delay_ms))
assert(pending().delay_ms == 10000,
    "CONTROL repeated controller failures still retry at 500ms")
assert(scans == 15 and failed_searches == 14,
    "repeated failure did not retain the finite initial retry burst")
assert(root.zoe.context_quarantined and root.observer.cached_trainer == nil)
assert(root.deployment_serial == serial, "retry backoff changed deployment")

-- The real lifecycle dispatcher's wake must replace a long retry immediately
-- and retain its two-scan stabilization budget even while reads still fail.
root.lifecycle_dispatcher:wake_recovery("party_probe_regression", 2)
assert(pending().delay_ms == 0, "lifecycle wake waited for the backoff")
tick()
assert(pending().delay_ms == 500, "lifecycle wake lost its second sample")
tick()
assert(pending().delay_ms == 10000, "failed lifecycle burst did not terminate")

mock.controller_return = controller
tick()
assert(pending().delay_ms == 500, "successful probe did not restore CONTROL")
assert(not root.observer.scan_retry_pending)
assert(not root.zoe.context_quarantined)
assert(root.deployment_serial == serial)
local recovered_searches = searches()
for _ = 1, 40 do tick() end
assert(searches() == recovered_searches, "recovered cache was not reused")

mock.controller_return = nil
tick()
assert(pending().delay_ms == 500, "new failure inherited the old streak")
assert(root.observer.consecutive_inconclusive_scans == 1)
mock:invoke_load_map_pre()
assert(root.actions.entries[root.observation_key] == nil,
    "map retirement retained the failed-world retry")
assert(root:teardown("party-probe-backoff-test").ok)

-- Preserve the existing helicopter-owned pause before any observer reflection.
local ride_root, _, ride_tick, _, ride_searches = fixture()
local saved_helicopter = ride_root.helicopter_service
ride_root.helicopter_service = {
    is_native_ride_party_observation_current = function() return true end,
}
local before_ride = ride_searches()
ride_tick()
assert(ride_searches() == before_ride and ride_root.party_watchdog_halted)
assert(ride_root.actions.entries[ride_root.observation_key] == nil)
ride_root.helicopter_service = saved_helicopter
assert(ride_root:teardown("party-probe-native-ride-test").ok)

print("PASS p2_party_probe_backoff_test normal_control=true failure_bounded=true lifecycle_wake=true recovery=true map_fence=true native_ride_pause=true")
