package.path = "./?.lua;./?/init.lua;" .. package.path
local Bootstrap = require("zsf.bootstrap")
local Runtime = require("zsf.runtime")
local AsyncRegistry = require("zsf.async_registry")
local Mock = require("tests.mocks.native_target_runtime_mock")
local Result = require("zsf.result")
local logger = { emit = function() end, result = function() end }
local function equal(actual, expected, message)
    assert(actual == expected, message .. ": expected=" .. tostring(expected) .. " actual=" .. tostring(actual))
end

-- Exercise production Bootstrap, PartnerData and map lifecycle with empty tables.
do
    local api, state = Mock.new({ combat = { target_present = false } })
    local started = Bootstrap.start({ api = api, environment = {}, helicopter_enabled = true,
        diagnostics_enabled = false, sink = function() end })
    assert(started.ok, started.code)
    local root = started.value
    equal(state.partner_data_add_row_calls, 2, "initial boot registers the two partner rows")
    local reads = state.partner_data_find_row_calls
    state:invoke_load_map_pre()
    equal(root.map_loading, true, "map pre suspends world work")
    equal(root.map_cleanup_complete, true, "map pre releases the old world")
    state:invoke_load_map_post()
    equal(root.map_loading, false, "map post resumes the new world")
    equal(root.map_resume_blocked, false, "verified rows permit world resume")
    equal(state.partner_data_add_row_calls, 2, "same live tables are not overwritten on map return")
    assert(state.partner_data_find_row_calls > reads, "map return revalidates the live rows")
    local ensure = root.partner_data.ensure_ready
    local checks = 0
    function root.partner_data:ensure_ready()
        checks = checks + 1
        return ensure(self)
    end
    state.world_ready = false
    state:invoke_load_map_pre()
    state:invoke_load_map_post()
    equal(checks, 0, "title map must not attempt partner table registration")
    equal(state.partner_data_add_row_calls, 2, "title map makes no row writes")
    equal(root.map_loading, true, "title map keeps world services suspended")
    local pending = assert(root.actions.entries.zsf_map_resume_retry, "world readiness has a bounded retry")
    equal(math.type(state.delayed[pending.handle].delay_ms), "integer",
        "UE4SS's native dispatcher requires an integer delay, including title waits")
    state.world_ready = true
    state:invoke(pending.handle)
    equal(checks, 1, "world readiness rechecks rows through the real module")
    equal(root.map_loading, false, "a ready world resumes on the pending retry")
    equal(state.partner_data_add_row_calls, 2, "ready world preserves existing rows")
    assert(root:teardown("partner_data_lifecycle_test").ok)
end

local function runtime_fixture()
    local root = assert((Runtime.acquire({}, logger)))
    local api, state = Mock.new()
    local order = {}
    local data = { ready = false, checks = 0 }
    function data:ensure_ready()
        self.checks = self.checks + 1
        order[#order + 1] = "data"
        return self.ready, "injected partner data unavailable"
    end
    local function dependent(name)
        return {
            starts = 0,
            start = function(self)
                self.starts = self.starts + 1
                order[#order + 1] = name
                return Result.ok(true)
            end,
            clear = function() return Result.ok(true) end,
            suspend = function() return Result.ok(true) end,
        }
    end
    local lifecycle, helicopter = dependent("lifecycle"), dependent("heli")
    root.features.helicopter_enabled = true
    root.features.combat_observation_enabled = false
    root:bind({ partner_data = data, lifecycle_dispatcher = lifecycle, helicopter = helicopter,
        observer = { clear = function() return Result.ok(true) end },
        combat_observer = { clear = function() return Result.ok(true) end },
        actions = AsyncRegistry.new(root, api, logger) })
    return root, data, lifecycle, helicopter, order, state
end

-- Failed readiness must never let listeners/components start; retry preserves ordering.
do
    local root, data, lifecycle, helicopter, order = runtime_fixture()
    local failed = root:start_services()
    equal(failed.ok, false, "missing data rejects startup")
    equal(failed.code, "partner_data_not_ready", "startup identifies the unavailable prerequisite")
    equal(lifecycle.starts, 0, "no lifecycle listener starts without rows")
    equal(helicopter.starts, 0, "no partner component service starts without rows")
    data.ready = true
    assert(root:start_services().ok)
    equal(table.concat(order, ","), "data,data,lifecycle,heli", "data precedes all dependents on retry")
end

-- Map resume failure remains gated while bounded delayed retries re-check data.
do
    local root, data, lifecycle, helicopter, _, state = runtime_fixture()
    assert(root:on_load_map_pre().ok)
    equal(root:on_load_map_post().ok, false, "unready data prevents map resume")
    for attempt, delay in ipairs({ 250, 500, 1000 }) do
        equal(root.map_loading, true, "failed resume keeps world work gated")
        equal(root.map_resume_blocked, true, "failed resume is visibly blocked")
        equal(lifecycle.starts, 0, "retry cannot start lifecycle prematurely")
        equal(helicopter.starts, 0, "retry cannot start helicopter prematurely")
        equal(root.map_retirement_active, false, "retry cannot reopen old-world retirement")
        local pending = assert(root.actions.entries.zsf_map_resume_retry, "bounded retry is scheduled")
        equal(state.delayed[pending.handle].delay_ms, delay, "retry delay backs off")
        equal(math.type(state.delayed[pending.handle].delay_ms), "integer",
            "UE4SS's native dispatcher rejects floating point delay arguments")
        equal(root.map_resume_retry_count, attempt, "retry attempt is bounded")
        state:invoke(pending.handle)
    end
    equal(data.checks, 4, "one resume and three retries check readiness")
    equal(root.actions.entries.zsf_map_resume_retry, nil, "exhausted retries schedule no more work")
    equal(root.map_loading, true, "exhaustion remains safely suspended")
    equal(lifecycle.starts + helicopter.starts, 0, "exhaustion starts no dependent services")
end

-- Readiness returning during the first retry releases the gate in the same order.
do
    local root, data, lifecycle, helicopter, order, state = runtime_fixture()
    assert(root:on_load_map_pre().ok)
    equal(root:on_load_map_post().ok, false, "first map resume fails")
    data.ready = true
    state:invoke(assert(root.actions.entries.zsf_map_resume_retry).handle)
    equal(table.concat(order, ","), "data,data,lifecycle,heli", "successful resume preserves prerequisite order")
    equal(root.map_loading, false, "readiness recovery resumes world work")
    equal(root.map_resume_blocked, false, "readiness recovery clears the block")
    equal(root.map_resume_retry_count, 0, "successful recovery resets the retry budget")
    equal(lifecycle.starts, 1, "lifecycle starts once after recovery")
    equal(helicopter.starts, 1, "helicopter starts once after recovery")
end

print("PASS p2_partner_data_lifecycle_test bootstrap=true map_revalidation=true ordered_start=true bounded_retry=true")
