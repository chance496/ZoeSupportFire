package.path = './?.lua;./?/init.lua;' .. package.path
local PartnerIcon = require('zsf.partner_icon')
local HookRegistry = require('zsf.hook_registry')
local UE = require('zsf.ue')
local Result = require('zsf.result')

local ICON = '/Game/Mods/ZoeSupportFire/UI/T_ZSFPartnerIcon.T_ZSFPartnerIcon'
local HOOK = '/Game/Pal/Blueprint/UI/System/BP_PalUIFunctionLibrary.BP_PalUIFunctionLibrary_C:GetPartnerSkillIcon'
local function fixture(mode)
    local root = { active = true, runtime_generation = 1, map_loading = false }
    function root:next_action_id() return 1 end
    function root:make_runtime_token(id) return { action_id = id } end
    local api, native, pending, events, calls = {}, {}, {}, {}, { engine = 0, loads = 0 }
    local logger = {
        is_enabled = function() return false end,
        emit = function(_, _, event) events[#events + 1] = event end,
        result = function(_, _, event) events[#events + 1] = event end,
    }
    local system = { IsValid = function() return true end }
    function system:MakeSoftObjectPath(path)
        calls.engine = calls.engine + 1
        assert(path == ICON)
        return { AssetPath = path }
    end
    function system:Conv_SoftObjPathToSoftObjRef(path)
        calls.engine = calls.engine + 1
        if mode == 'conversion_failure' then error('injected conversion failure') end
        return { soft_path = path.AssetPath, type = function() return 'TSoftObjectPtrUserdata' end }
    end
    function system:Conv_SoftObjectReferenceToString(soft)
        calls.engine = calls.engine + 1
        return mode == 'wrong_path' and '/Other' or soft.soft_path
    end
    function api.StaticFindObject(path)
        calls.engine = calls.engine + 1
        if path == '/Script/Engine.Default__KismetSystemLibrary' then return system end
        assert(path == HOOK)
        return { IsValid = function() return true end }
    end
    function api.RegisterHook(path, callback, ignored_post)
        assert(path == HOOK and type(callback) == 'function' and ignored_post == nil,
            'Blueprint hook must place the post callback in argument two')
        native[#native + 1] = callback
        return #native, #native + 100
    end
    function api.UnregisterHook() return mode ~= 'unregister_failure' end
    function api.FindAllOf() error('global scan forbidden') end
    function api.FindFirstOf() error('global scan forbidden') end
    function api.LoadAsset() error('texture loading belongs to stock UI') end
    local actions = {}
    function actions:schedule_unique(key, delay, _, callback)
        assert(delay == 0 and pending[key] == nil)
        pending[key] = callback
        return Result.ok(true)
    end
    function actions:cancel(key) pending[key] = nil; return Result.ok(true) end
    local hooks = HookRegistry.new(root, api, logger)
    local service = PartnerIcon.new(root, UE.new(api), logger, hooks, actions)
    local function fire()
        local callback = pending.zsf_partner_icon_prepare
        assert(callback ~= nil, 'one preparation must be scheduled')
        pending.zsf_partner_icon_prepare = nil
        return callback()
    end
    return service, root, native, fire, calls, pending, hooks, events
end

local function param(value)
    return {
        value = value, writes = 0,
        get = function(self) return self.value end,
        set = function(self, new) self.value = new; self.writes = self.writes + 1 end,
    }
end
local function name(value)
    return param({ ToString = function() return value end })
end
-- 1.1 inserted IsSubCoop between the Pal name and the world context. UE4SS
-- passes parameters by position, so a hook that keeps the 1.0 order writes the
-- icon into the world context object.
local world_context = param({ IsValid = function() return true end })
local function request(callback, id, icon, square)
    local result = callback(nil, name(id), param(false), world_context, icon, square)
    assert(world_context.writes == 0, 'the world context parameter was overwritten')
    return result
end

do
    local service, root, native, fire, calls, pending = fixture()
    assert(service:start().ok and #native == 0 and calls.engine == 0,
        'preparation must execute on the game thread')
    assert(service:start().value == false)
    assert(fire().ok and root.partner_icon.ready)
    assert(next(pending) == nil and #native == 1, 'no polling or duplicate hook')
    local stock = { owner = 'another mod' }
    local icon, square = param(stock), param(true)
    for _, id in ipairs({ 'Human', 'SheepBall', 'SphereSaving', 'GrassBoss_1', 'NPC_GrassBoss', '' }) do
        assert(request(native[1], id, icon, square) == nil)
        assert(icon.value == stock and square.value == true and icon.writes == 0 and square.writes == 0,
            'foreign character output changed: ' .. id)
    end
    local before = calls.engine
    for _ = 1, 1000 do request(native[1], 'GrassBoss', icon, square) end
    assert(icon.value.soft_path == ICON and square.value == false)
    assert(root.partner_icon.replacements == 1000 and calls.engine == before,
        'render callbacks must not find, load, or convert any asset')
    local old = native[1]
    local weak = setmetatable({ service.soft_icon }, { __mode = 'v' })
    icon.value = stock
    assert(service:clear('map_pre').ok and service.soft_icon == nil and not root.partner_icon.ready)
    collectgarbage('collect'); collectgarbage('collect')
    assert(weak[1] == nil, 'soft reference retained after world clear')
    local writes = icon.writes
    request(old, 'GrassBoss', icon, square)
    assert(icon.writes == writes, 'late callback survived clear')
    assert(service:start().ok and fire().ok and #native == 2)
    request(old, 'GrassBoss', icon, square)
    assert(icon.writes == writes, 'old callback revived after restart')
    root.map_loading = true
    request(native[2], 'GrassBoss', icon, square)
    assert(icon.writes == writes, 'map transition must block outputs')
    root.map_loading = false
    root.runtime_generation = 2
    request(native[2], 'GrassBoss', icon, square)
    assert(icon.writes == writes, 'old runtime must block outputs')
end

for _, mode in ipairs({ 'conversion_failure', 'wrong_path' }) do
    local service, root, native, fire, _, pending, _, events = fixture(mode)
    assert(service:start().ok and fire().ok, 'cosmetic preparation must fail open')
    assert(not root.partner_icon.ready and #native == 0 and next(pending) == nil)
    assert(events[#events] == 'partner_icon_unavailable')
end

do
    local service, root, native, fire = fixture()
    assert(service:start().ok and fire().ok)
    local stock = { owner = 'stock' }
    local icon, square = param(stock), param(true)
    function square:set(new)
        if new == false then error('injected output failure') end
        self.value = new
    end
    request(native[1], 'GrassBoss', icon, square)
    assert(icon.value == stock and square.value == true, 'partial output failure did not roll back')
    assert(not root.partner_icon.ready and root.partner_icon.failures == 1)
    local writes = icon.writes
    request(native[1], 'GrassBoss', icon, square)
    assert(icon.writes == writes and root.partner_icon.failures == 1, 'failed hook kept retrying')
end

do
    local service, root, native, fire, _, _, hooks = fixture('unregister_failure')
    assert(service:start().ok and fire().ok)
    assert(not service:clear('map_pre').ok and hooks:count() == 1)
    assert(service.soft_icon == nil and not root.partner_icon.ready)
    local icon, square = param('stock'), param(true)
    request(native[1], 'GrassBoss', icon, square)
    assert(icon.writes == 0 and square.writes == 0, 'failed native unregister retained behavior')
end

do
    local service, root, native, fire, calls = fixture()
    assert(service:start().ok)
    root.map_loading = true
    assert(fire().ok and calls.engine == 0 and #native == 0)
end

do
    local schema = assert(io.open('../PalSchema/raw/partner_skill_icon.json', 'r'))
    local text = schema:read('*a')
    schema:close()
    assert(text:match('^%s*{%s*}%s*$'),
        'shared partner icon rows must remain untouched by PalSchema')
end

-- Real bootstrap, timer registry, map lifecycle, and runtime teardown must
-- own the new service. Merely testing its clear method would miss a bind gap.
do
    local Bootstrap = require('zsf.bootstrap')
    local Mock = require('tests.mock_ue4ss')
    local api, mock = Mock.new({ lifecycle_hook_loaded = true })
    local original_find = api.StaticFindObject
    local system = {
        IsValid = function() return true end,
        MakeSoftObjectPath = function(_, path) return { path = path } end,
        Conv_SoftObjPathToSoftObjRef = function(_, path) return { soft_path = path.path } end,
        Conv_SoftObjectReferenceToString = function(_, ref) return ref.soft_path end,
    }
    function api.StaticFindObject(path)
        if path == '/Script/Engine.Default__KismetSystemLibrary' or path == HOOK then return system end
        return original_find(path)
    end
    local function boot(environment, enabled)
        local started = Bootstrap.start({ api = api, environment = environment,
            diagnostics_enabled = false, missile_salvo_enabled = false,
            dodge_counter_enabled = false, helicopter_enabled = enabled,
            voice_enabled = false, sink = function() end })
        assert(started.ok)
        return started.value
    end
    local environment = {}
    local root = boot(environment, true)
    local function prepare()
        local action = assert(root.actions.entries.zsf_partner_icon_prepare)
        assert(mock:invoke(action.handle).ok)
        assert(root.partner_icon.ready and mock.hooks[HOOK] ~= nil)
    end
    prepare()
    local late = mock.hooks[HOOK].before
    local icon, square = param('stock'), param(true)
    request(late, 'GrassBoss', icon, square)
    assert(icon.value.soft_path == ICON)
    mock:invoke_load_map_pre()
    assert(root.map_loading and not root.partner_icon.ready and root.partner_icon_service.soft_icon == nil)
    assert(mock.hooks[HOOK] == nil and root.actions.entries.zsf_partner_icon_prepare == nil)
    local writes = icon.writes
    request(late, 'GrassBoss', icon, square)
    assert(icon.writes == writes)
    mock:invoke_load_map_post()
    assert(not root.map_loading)
    prepare()
    assert(root.partner_icon.prepare_count == 2)
    local old_root = root
    root = boot(environment, true)
    assert(old_root.teardown_complete and old_root.partner_icon_service.soft_icon == nil)
    prepare()
    assert(root:teardown('integration_end').ok and root.partner_icon_service.soft_icon == nil)
    assert(mock.hooks[HOOK] == nil and root.actions.entries.zsf_partner_icon_prepare == nil)
    root = boot(environment, false)
    assert(root.actions.entries.zsf_partner_icon_prepare == nil,
        'disabled helicopter must not install a helicopter partner icon')
    assert(root:teardown('disabled_end').ok)
end

print('PASS p2_partner_icon_test scoped=true no_polling=true no_texture_load=true soft_roundtrip=true lifetime=true rollback=true')
