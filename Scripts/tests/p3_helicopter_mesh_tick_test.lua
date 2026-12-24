package.path = './?.lua;./?/init.lua;' .. package.path
local f = assert(io.open('tests/p3_helicopter_service_test.lua', 'rb'))
local source = f:read('*a'); f:close()
local boundary = assert(source:find('local function bind_proxy_cleanup_identity', 1, true))
local new_fixture, object = assert(load(source:sub(1, boundary-1)
    .. '\nreturn new_fixture, object', '@helicopter-fixture-header'))()
local function fixture(initial)
    local s, root = new_fixture()
    local z, m = object('mesh-z'), object('primary-mesh')
    z.Mesh = m
    z.GetMesh = function() error('GetMesh is not a reflected UFunction') end
    m.tick_enabled, m.writes = initial, 0
    m.IsComponentTickEnabled = function(self) return self.tick_enabled end
    m.SetComponentTickEnabled = function(self, value)
        self.writes = self.writes + 1; self.tick_enabled = value
    end
    s.zoe = z
    return s, root, z, m
end
for _, initial in ipairs({true}) do
    local s, _, _, m = fixture(initial)
    assert(s:suspend_mounted_zoe_mesh_tick() and m.tick_enabled == false)
    assert(s.mounted_zoe_mesh_tick_snapshot.enabled == initial)
    assert(s:suspend_mounted_zoe_mesh_tick() and m.writes == 1)
    assert(s:restore_mounted_zoe_mesh_tick('dismount') and m.tick_enabled == initial)
    assert(s.mounted_zoe_mesh_tick_snapshot == nil)
    assert(s:suspend_mounted_zoe_mesh_tick())
    assert(s:restore_mounted_zoe_mesh_tick('second_dismount'))
end
do
    local s, _, _, m = fixture(false)
    assert(s:suspend_mounted_zoe_mesh_tick())
    assert(m.writes == 0 and s.mounted_zoe_mesh_tick_snapshot == nil)
    -- Native GetOff may re-enable its own mesh. The mod must not overwrite it
    -- with false merely because Ride had already disabled it when we sampled.
    m.tick_enabled = true
    assert(s:restore_mounted_zoe_mesh_tick('native_getoff'))
    assert(m.tick_enabled == true and m.writes == 0)
end
do
    local s, _, z, m = fixture(true)
    z.Mesh = nil
    z.GetMesh = function() return m end
    assert(s:suspend_mounted_zoe_mesh_tick(), 'compatible getter fallback')
end
do
    local s, _, _, m = fixture(true)
    m.IsComponentTickEnabled = function() error('unknown original tick') end
    assert(not s:suspend_mounted_zoe_mesh_tick() and m.writes == 0)
    assert(s.mounted_zoe_mesh_tick_snapshot == nil)
end
do
    local s, _, _, m = fixture(true)
    m.SetComponentTickEnabled = function(self, value)
        self.tick_enabled = value; self.writes = self.writes + 1
        if value == false then error('setter threw after mutation') end
    end
    assert(not s:suspend_mounted_zoe_mesh_tick())
    assert(m.tick_enabled == true and m.writes == 2)
    assert(s.mounted_zoe_mesh_tick_snapshot == nil)
end
do
    local s, root, _, m = fixture(true)
    assert(s:suspend_mounted_zoe_mesh_tick())
    root.deployment_serial = root.deployment_serial + 1
    m.IsValid = function() error('retired mesh accessed') end
    assert(not s:restore_mounted_zoe_mesh_tick('recalled'))
    assert(m.writes == 1 and s.mounted_zoe_mesh_tick_snapshot == nil)
end
print('PASS p3_helicopter_mesh_tick_test property=true getter_fallback=true exact_restore=true partial_failure=true stale_untouched=true')
