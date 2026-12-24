package.path = './?.lua;./?/init.lua;' .. package.path
local Deferred = require('zsf.deferred_bootstrap')
local Bootstrap = require('zsf.bootstrap')
local Mock = require('tests.mock_ue4ss')
local Result = require('zsf.result')

local function deferred_case(mode)
    local pending, logs, hooks = {}, {}, {}
    local loads, starts, teardowns = 0, 0, 0
    local environment = {
        FindFirstOf = function() return nil end,
        ExecuteInGameThreadWithDelay = function(delay, callback)
            pending[#pending + 1] = { delay = delay, callback = callback }
            return #pending
        end,
        RegisterLoadMapPostHook = function(callback)
            hooks[#hooks + 1] = callback; return #hooks
        end,
    }
    local controller = Deferred.start({ sink = function(line) logs[#logs + 1] = line end }, {
        environment = environment,
        bootstrap_loader = function()
            loads = loads + 1
            if mode == 'permanent' or (mode == 'loader' and loads == 1) then
                error('injected module failure')
            end
            return { start = function()
                starts = starts + 1
                if mode == 'partial_start' and starts == 1 then
                    environment.ZoeSupportFireRuntimeV1 = {
                        active = true,
                        teardown = function(self)
                            teardowns = teardowns + 1; self.active = false
                            return Result.ok(true)
                        end,
                    }
                    error('injected start failure')
                end
                return Result.ok({ active = true })
            end }
        end,
    })
    environment.FindFirstOf = function()
        return { IsValid = function() return true end }
    end
    hooks[1]()
    pending[1].callback()
    assert(controller.started == false and controller.starting == false)
    assert(#logs == 1 and logs[1]:find('level=WARN', 1, true))
    assert(pending[2].delay == 250)
    if mode == 'permanent' then
        pending[2].callback(); pending[3].callback(); pending[4].callback()
        assert(loads == 4 and starts == 0 and #pending == 4)
        assert(pending[3].delay == 1000 and pending[4].delay == 5000)
        assert(controller.started == false and controller.scheduled == false)
        hooks[1]() -- A later external map event may attempt again.
        assert(#pending == 5)
    else
        pending[2].callback()
        assert(controller.started == true and controller.start_result.ok)
        assert(loads == 2 and #pending == 2)
        assert(starts == (mode == 'partial_start' and 2 or 1))
        assert(teardowns == (mode == 'partial_start' and 1 or 0))
        hooks[1](); assert(#pending == 2)
    end
end
deferred_case('loader')
deferred_case('partial_start')
deferred_case('permanent')

for _, retire_map in ipairs({false, true}) do
    local api, mock = Mock.new({active_flag = false, lifecycle_hook_loaded = true})
    local result = Bootstrap.start({api = api, environment = {}, sink = function() end,
        missile_salvo_enabled = false, log_level = 'WARN',
        party_watchdog_profile = 'CONTROL', party_roster_hook_enabled = false})
    assert(result.ok)
    local root = result.value
    local function tick()
        local entry = assert(root.actions.entries[root.observation_key])
        mock:invoke(entry.handle)
    end
    tick(); tick()
    local original = root.observer.scan
    root.observer.scan = function()
        if retire_map then mock:invoke_load_map_pre() end
        error('injected transient census exception')
    end
    if retire_map then
        tick()
        assert(root.actions.entries[root.observation_key] == nil)
    else
        for _, delay in ipairs({500, 1000, 2000, 4000, 8000, 10000, 10000}) do
            tick()
            assert(root.active and not root.party_observation_in_progress)
            assert(root.party_roster_dirty == false)
            assert(root.actions.entries[root.observation_key].delay_ms == delay)
        end
        root.observer.scan = original
        tick()
        assert(root.party_observation_exception_streak == 0)
        assert(root.actions.entries[root.observation_key].delay_ms == 500)
    end
    assert(root:teardown('failure-recovery-test').ok)
end
print('PASS p2_failure_recovery_test bootstrap_retry_bounded=true partial_start_retired=true observation_backoff=true map_fence=true')
