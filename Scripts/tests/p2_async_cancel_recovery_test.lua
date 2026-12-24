package.path = './?.lua;./?/init.lua;' .. package.path
local Async = require('zsf.async_registry')
local Result = require('zsf.result')
local real_time, now = os.time, 100
os.time = function() return now end
local function fixture()
    local root = {active=true, runtime_generation=1}
    root.validate_token = function() return Result.ok(true) end
    local native, sequence, calls = {}, 0, 0
    local mode = 'ok'
    local api = {}
    local function register(_, callback)
        sequence = sequence + 1
        native[sequence] = callback
        return sequence
    end
    api.ExecuteInGameThreadWithDelay = register
    api.LoopInGameThreadWithDelay = register
    api.CancelDelayedAction = function(handle)
        calls = calls + 1
        if mode == 'throw' then error('injected cancel failure') end
        if mode == 'false' then return false end
        local present = native[handle] ~= nil
        native[handle] = nil
        return present
    end
    api.IsValidDelayedActionHandle = function(handle) return native[handle] ~= nil end
    local logger = {emit=function() end, result=function() end,
        is_enabled=function() return false end}
    return Async.new(root, api, logger), root, native,
        function(v) mode = v end, function() return calls end
end
local function token(id) return {runtime_generation=1, action_id=id} end

local ok, failure = pcall(function()
    for _, fault in ipairs({'throw', 'false'}) do
        local a, root, native, set_mode, calls = fixture()
        local fired = 0
        assert(a:schedule_loop('loop', 20, token(1), function() fired=fired+1 end).ok)
        local handle, guard = a.entries.loop.handle, a.entries.loop.callback
        guard(); assert(fired == 1)
        set_mode(fault)
        assert(not a:cancel('loop').ok)
        assert(a:count() == 0 and a.pending_cancel_count == 1)
        assert(a.pending_cancellations.loop.handle == handle)
        for _, value in pairs(a.pending_cancellations.loop) do
            assert(type(value) == 'number', 'cancellation retained non-scalar state')
        end
        local before = calls()
        for _=1,100 do guard() end
        assert(calls() == before and fired == 1, 'no backoff or stale user callback')
        assert(not a:schedule_loop('loop', 20, token(2), function() end).ok)
        assert(native[handle] == guard, 'mock must preserve failing engine loop')
        now = now + 1
        guard(); assert(calls() == before + 1)
        now = now + 1
        guard(); assert(calls() == before + 1, 'second backoff must be two seconds')
        root.active = false
        set_mode('ok'); now = now + 1
        guard()
        assert(native[handle] == nil and a.pending_cancel_count == 0,
            'retired runtime guard failed to cancel itself')
        assert(fired == 1)
        root.active = true
        assert(a:schedule_loop('loop', 20, token(2), function() fired=fired+10 end).ok)
        guard(); assert(a.entries.loop.action_id == 2 and fired == 1)
        native[a.entries.loop.handle](); assert(fired == 11)
        assert(a:clear().ok and a.pending_cancel_count == 0)
    end
    do
        local a, _, native, set_mode, calls = fixture()
        assert(a:schedule_loop('explicit', 20, token(1), function() end).ok)
        set_mode('throw'); assert(not a:cancel('explicit').ok)
        set_mode('ok'); assert(a:cancel('explicit').ok)
        assert(calls() == 2 and next(native) == nil and a.pending_cancel_count == 0)
    end
    do
        local a, _, native, set_mode = fixture()
        assert(a:schedule_loop('gone', 20, token(1), function() end).ok)
        native[a.entries.gone.handle] = nil
        set_mode('false')
        assert(a:cancel('gone').ok and a.pending_cancel_count == 0,
            'confirmed already-removed handle must not block scheduling')
    end
    do
        local a, _, native, set_mode = fixture()
        local fired = 0
        assert(a:schedule('once', 60000, token(1), function() fired=fired+1 end).ok)
        local old = a.entries.once.callback
        set_mode('throw'); assert(not a:cancel('once').ok)
        old()
        assert(fired == 0 and a.pending_cancel_count == 0,
            'completed one-shot must release its cancellation tombstone')
    end
    do
        local a, _, native, set_mode = fixture()
        local weak = setmetatable({}, {__mode='v'})
        do
            local owner = {poison='UObject-like upvalue'}
            weak[1] = owner
            assert(a:schedule_loop('owner', 20, token(1), function() return owner end).ok)
        end
        set_mode('throw'); assert(not a:cancel('owner').ok)
        collectgarbage('collect'); collectgarbage('collect')
        assert(weak[1] == nil, 'failed cancel retained user object')
        for i=2,64 do
            assert(a:schedule_loop('cap'..i, 20, token(i), function() end).ok)
            assert(not a:cancel('cap'..i).ok)
        end
        assert(a.pending_cancel_count == 64)
        assert(not a:schedule_loop('cap65', 20, token(65), function() end).ok)
        set_mode('ok')
        assert(a:clear().ok and a.pending_cancel_count == 0 and next(native) == nil)
        assert(a:schedule_loop('resumed', 20, token(66), function() end).ok)
    end
end)
os.time = real_time
assert(ok, failure)
print('PASS p2_async_cancel_recovery_test retry=true no_duplicate=true backoff=true teardown=true scalar_only=true backlog_bounded=true')
