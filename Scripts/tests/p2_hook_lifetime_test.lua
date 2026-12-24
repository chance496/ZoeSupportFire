package.path = './?.lua;./?/init.lua;' .. package.path
local HookRegistry = require('zsf.hook_registry')

local function fixture()
    local root = { active = true, runtime_generation = 1 }
    local native, mode, events = {}, 'ok', {}
    local api = {
        RegisterHook = function(path, before, after)
            native[#native + 1] = { before = before, after = after, path = path }
            if mode == 'install_throw' then error('partial install failure') end
            return #native, #native + 100
        end,
        UnregisterHook = function()
            if mode == 'throw' then error('native unregister failure') end
            return mode ~= 'false'
        end,
    }
    local logger = {
        is_enabled = function() return false end,
        emit = function() end,
        result = function(_, level, event) events[#events + 1] = event end,
    }
    return HookRegistry.new(root, api, logger), root, native,
        function(value) mode = value end, events
end

for _, mode in ipairs({ 'ok', 'false', 'throw' }) do
    local hooks, root, native, set_mode = fixture()
    local calls = 0
    local weak = setmetatable({}, { __mode = 'v' })
    do
        local owner = { name = 'old world UObject-like owner' }
        weak[1] = owner
        assert(hooks:register_hook('world', '/Test:Hook', function(...)
            assert(owner.name ~= nil)
            calls = calls + 1
            return ...
        end, function() calls = calls + 10 end).ok)
    end
    local old = native[1]
    local returned = table.pack(old.before(false, nil, 23, nil))
    assert(returned.n == 4 and returned[1] == false and returned[3] == 23,
        'hook return false / interior and trailing nils must survive')
    set_mode(mode)
    local removed = hooks:unregister('world', 'map_clear')
    assert(removed.ok == (mode == 'ok'))
    old.before(); old.after()
    assert(calls == 1, 'retired hook still called the old world handler: ' .. mode)
    collectgarbage('collect'); collectgarbage('collect')
    assert(weak[1] == nil, 'native hook retained an old object closure: ' .. mode)
    if mode ~= 'ok' then
        assert(hooks:count() == 1, 'failed uninstall must remain retryable')
        assert(not hooks:register_hook('world', '/Test:Hook', function() end).ok)
        set_mode('ok')
        assert(hooks:unregister('world', 'retry').ok)
    end
    assert(hooks:register_hook('world', '/Test:Hook', nil,
        function() calls = calls + 100; return false end).ok)
    assert(type(native[2].before) == 'function', 'post-only native hook needs pre bridge')
    old.before(); old.after()
    assert(calls == 1, 'old handle revived after same-key registration')
    assert(native[2].after() == false and calls == 101)
    root.runtime_generation = 2
    native[2].after()
    assert(calls == 101, 'stale runtime must remain inert')
end

do
    local hooks, _, native, set_mode = fixture()
    local calls = 0
    set_mode('install_throw')
    assert(not hooks:register_hook('partial', '/Test:Hook', function() calls = calls + 1 end).ok)
    native[1].before()
    assert(calls == 0, 'partially installed hook retained its callback')
end

do
    local hooks = fixture()
    local removed = false
    assert(not hooks:register_resource('partial', 'test', function() return false end,
        function() return removed end, function() return false end,
        function(value) return value == true end).ok)
    assert(hooks:count() == 1, 'failed install compensation lost the cleanup handle')
    removed = true
    assert(hooks:clear('retry_compensation').ok and hooks:count() == 0)
end

do
    local hooks, _, native, _, events = fixture()
    assert(hooks:register_hook('throws', '/Test:Hook', function() error('injected') end).ok)
    assert(native[1].before() == nil)
    assert(events[#events] == 'hook_callback_failed', 'Lua error must be reported and contained')
end

do
    local hooks, _, native = fixture()
    assert(hooks:register_hook('arity', '/Test:Hook', function(...) return ... end).ok)
    assert(select('#', native[1].before()) == 0)
    assert(select('#', native[1].before(nil)) == 1)
    local original_pack, packs = table.pack, 0
    table.pack = function(...) packs = packs + 1; return original_pack(...) end
    local ok, failure = pcall(function()
        for _ = 1, 1000 do assert(native[1].before(false) == false) end
    end)
    table.pack = original_pack
    assert(ok, failure)
    assert(packs == 1000, 'hot hook dispatch must allocate only one packed array per call')
    assert(hooks:clear().ok)
    packs = 0
    table.pack = function(...) packs = packs + 1; return original_pack(...) end
    ok, failure = pcall(function() for _ = 1, 1000 do native[1].before() end end)
    table.pack = original_pack
    assert(ok, failure)
    assert(packs == 0, 'retired native callback must not pack arguments or results')
end

print('PASS p2_hook_lifetime_test late_callback=true failed_uninstall=true released_upvalues=true retry=true partial_install=true return_contract=true')
