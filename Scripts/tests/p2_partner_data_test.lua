package.path = './?.lua;./?/init.lua;' .. package.path
local PartnerData = require('zsf.partner_data')

local SKILL = '/Game/Pal/DataTable/PartnerSkill/DT_PartnerSkill.DT_PartnerSkill'
local PARAMETER = '/Game/Pal/DataTable/PassiveSkill/DT_PartnerSkillParameter.DT_PartnerSkillParameter'
local SKILL_STRUCT = '/Script/Pal.PalPartnerSkillDatabaseRow'
local PARAMETER_STRUCT = '/Script/Pal.PalPartnerSkillParameterDataRow'
local ACTIVE_STRUCT = '/Script/Pal.PalPassivePartnerSkillActiveSkillParameters'
local ROW = 'ZoeSupportFire'

local function fname(value)
    return { ToString = function() return value end, is_fname = true }
end

local function object(full_name)
    local value = { live = true, full_name = full_name }
    function value:IsValid() return self.live end
    function value:GetFullName() return self.full_name end
    return value
end

local function fixture()
    local f = { objects = {}, tables = {}, calls = { add = 0, find = 0, load = 0 }, failures = {} }
    local enum_fields = {
        TriggerType = 'EPalPartnerSkillTriggerType', WazaID = 'EPalWazaID',
        RidingActiveSkillNotWeaponCondition = 'EPalRidingActiveSkillNotWeaponCondition',
    }
    local function metadata(path, definitions)
        local value = object('ScriptStruct ' .. path)
        value.fields = {}
        for name, definition in pairs(definitions) do
            local kind = type(definition) == 'table' and definition.kind or definition
            local field = { kind = kind }
            function field:GetFName() return fname(name) end
            function field:GetClass() return { GetFName = function() return fname(self.kind) end } end
            function field:GetStruct() return f.objects[definition.struct] end
            function field:GetEnum() return f.objects['/Script/Pal.' .. enum_fields[name]] end
            value.fields[name] = field
        end
        function value:ForEachProperty(callback)
            for _, field in pairs(self.fields) do if callback(field) then break end end
        end
        f.objects[path] = value
        return value
    end
    metadata(ACTIVE_STRUCT, {
        SkillName = 'NameProperty', WazaID = 'EnumProperty',
        bIdlelCostDecreaseEveryFrame = 'BoolProperty', bIsExecSkillContinuation = 'BoolProperty',
        bIsOneShotRideAction = 'BoolProperty', ActiveSkill_MainValue_Overview_EditorOnly = 'NameProperty',
        IsRidingActiveSkillNotWeapon = 'BoolProperty', RidingActiveSkillNotWeaponCondition = 'EnumProperty',
        bIsToggleRidingActiveSkillNotWeapon = 'BoolProperty',
    })
    metadata(SKILL_STRUCT, {
        DevName = 'NameProperty', EffectTime = 'FloatProperty', CoolDownTime = 'FloatProperty',
        ExecCost = 'FloatProperty', IdleCost = 'FloatProperty', CanThrowPal = 'BoolProperty',
        CanChangeWeapon = 'BoolProperty', IsToggleKey = 'BoolProperty', TriggerType = 'EnumProperty',
    })
    metadata(PARAMETER_STRUCT, {
        RestrictionItems = 'ArrayProperty', PassiveSkills = 'ArrayProperty',
        ActiveSkill = { kind = 'StructProperty', struct = ACTIVE_STRUCT },
    })
    local function enumeration(name, member, number)
        local value = object('Enum /Script/Pal.' .. name)
        value.member, value.number = member, number
        function value:ForEachName(callback)
            callback(fname(name .. '::Unrelated'), 999)
            callback(fname(name .. '::' .. self.member), self.number)
        end
        f.objects['/Script/Pal.' .. name] = value
    end
    -- Deliberately non-default values catch guessed enum constants.
    enumeration('EPalPartnerSkillTriggerType', 'PlayerTrigger', 17)
    enumeration('EPalWazaID', 'None', 91)
    enumeration('EPalRidingActiveSkillNotWeaponCondition', 'None', 37)

    local function convert(payload, schema)
        local row = {}
        for name, value in pairs(payload) do
            local property = assert(schema.fields[name], 'unknown field in payload')
            if property.kind == 'NameProperty' then
                assert(type(value) == 'table' and value.is_fname, 'FName userdata contract')
                row[name] = fname(value:ToString())
            elseif property.kind == 'EnumProperty' then
                assert(math.type(value) == 'integer', 'enum setter requires integer')
                row[name] = value
            elseif property.kind == 'BoolProperty' then
                assert(type(value) == 'boolean', 'bool setter contract')
                row[name] = value
            elseif property.kind == 'ArrayProperty' then
                assert(type(value) == 'table' and next(value) == nil, 'empty array contract')
                row[name] = { count = 0, GetArrayNum = function(self) return self.count end }
            elseif property.kind == 'StructProperty' then
                assert(type(value) == 'table', 'nested struct setter contract')
                row[name] = convert(value, property:GetStruct())
            else
                assert(type(value) == 'number', 'float setter contract')
                row[name] = value
            end
        end
        return row
    end
    function f:new_tables()
        for _, entry in ipairs({ { SKILL, SKILL_STRUCT }, { PARAMETER, PARAMETER_STRUCT } }) do
            local path, struct = entry[1], entry[2]
            if self.tables[path] then self.tables[path].live = false end
            local value = object('DataTable ' .. path)
            value.rows, value.adds, value.finds = {}, 0, 0
            value.row_struct = self.objects[struct]
            function value:GetRowStruct() return self.row_struct end
            function value:FindRow(name)
                assert(self.live, 'stale table was accessed')
                assert(name == ROW)
                self.finds = self.finds + 1
                f.calls.find = f.calls.find + 1
                return self.rows[name]
            end
            function value:AddRow(name, payload)
                assert(self.live and name == ROW)
                assert(self.rows[name] == nil, 'existing row must never be overwritten')
                self.adds = self.adds + 1
                f.calls.add = f.calls.add + 1
                if f.failures[path] == 'throw' then error('injected AddRow failure') end
                if f.failures[path] == 'no_row' then return true end
                self.rows[name] = convert(payload, self.row_struct)
                if f.failures[path] == 'bad_readback' then self.rows[name].ActiveSkill.SkillName = fname('Wrong') end
                return nil -- Real AddRow has no meaningful success result.
            end
            function value:RemoveRow() error('RemoveRow is forbidden') end
            self.tables[path], self.objects[path] = value, value
        end
    end
    f:new_tables()
    local ue = {}
    function ue:static_find(path)
        local value = f.objects[path]
        return { ok = value ~= nil and value.live == true, value = value }
    end
    function ue:is_valid(value) return { ok = value ~= nil and value:IsValid() == true } end
    function ue:fname(value) return { ok = true, value = fname(value) } end
    function ue:load_packaged_object(package, asset)
        f.calls.load = f.calls.load + 1
        local value = f.tables[package .. '.' .. asset]
        if f.failures.load then return { ok = false } end
        return { ok = value ~= nil and value.live == true, value = value }
    end
    f.ue = ue
    f.service = PartnerData.new({ ue = ue, api = {}, logger = {} })
    return f
end

local function ready(f)
    local ok, reason = f.service:ensure_ready()
    assert(ok, reason)
end
local function fails(f, fragment)
    local ok, reason = f.service:ensure_ready()
    assert(ok == false and type(reason) == 'string', 'failure must include reason')
    assert(reason:find(fragment, 1, true), reason)
end

do
    local f = fixture()
    ready(f)
    assert(f.calls.add == 2)
    local skill = f.tables[SKILL].rows[ROW]
    local parameter = f.tables[PARAMETER].rows[ROW]
    assert(skill.DevName:ToString() == ROW and skill.TriggerType == 17)
    assert(skill.CanThrowPal and skill.CanChangeWeapon and skill.IsToggleKey)
    assert(skill.EffectTime == 0 and skill.CoolDownTime == 0 and skill.ExecCost == 0 and skill.IdleCost == 0)
    assert(parameter.RestrictionItems:GetArrayNum() == 0 and parameter.PassiveSkills:GetArrayNum() == 0)
    assert(parameter.ActiveSkill.SkillName:ToString() == 'Unknown')
    assert(parameter.ActiveSkill.ActiveSkill_MainValue_Overview_EditorOnly:ToString() == 'None')
    assert(parameter.ActiveSkill.WazaID == 91 and parameter.ActiveSkill.RidingActiveSkillNotWeaponCondition == 37)
    for _, field in ipairs({ 'bIdlelCostDecreaseEveryFrame', 'bIsExecSkillContinuation', 'bIsOneShotRideAction',
        'IsRidingActiveSkillNotWeapon', 'bIsToggleRidingActiveSkillNotWeapon' }) do
        assert(parameter.ActiveSkill[field] == false)
    end
    ready(f)
    assert(f.calls.add == 2, 'matching rows require zero writes')
    assert(f.service:teardown())
    ready(f)
    assert(f.calls.add == 2, 'teardown must preserve rows')
    f:new_tables()
    ready(f)
    assert(f.calls.add == 4 and f.tables[SKILL].adds == 1 and f.tables[PARAMETER].adds == 1,
        'a new map must resolve new tables and register exactly once each')
end
do
    local f = fixture()
    f.tables[PARAMETER].live = false
    fails(f, 'DT_PartnerSkillParameter')
    assert(f.calls.add == 0, 'both tables must pass preflight before the first write')
end
do
    local f = fixture()
    f.tables[PARAMETER].row_struct = f.objects[SKILL_STRUCT]
    fails(f, 'RowStruct: unexpected object identity')
    assert(f.calls.add == 0)
end
do
    local f = fixture()
    f.objects[ACTIVE_STRUCT].fields.SkillName.kind = 'TextProperty'
    fails(f, 'ActiveSkill.SkillName: field type mismatch')
    assert(f.calls.add == 0)
end
do
    local f = fixture()
    f.objects[ACTIVE_STRUCT].fields.bIsOneShotRideAction = nil
    fails(f, 'bIsOneShotRideAction: required reflected field is missing')
    assert(f.calls.add == 0)
end
do
    local f = fixture()
    f.objects['/Script/Pal.EPalWazaID'].member = 'Renamed'
    fails(f, 'enum member is unavailable')
    assert(f.calls.add == 0)
end
do
    local f = fixture()
    f.objects[SKILL_STRUCT].fields.TriggerType.GetEnum = function()
        return f.objects['/Script/Pal.EPalWazaID']
    end
    fails(f, 'TriggerType reflected enum: unexpected object identity')
    assert(f.calls.add == 0, 'same-sized but different enum types must not pass preflight')
end
do
    local f = fixture()
    f.objects[SKILL] = nil
    ready(f)
    assert(f.calls.load == 1 and f.calls.add == 2, 'load the exact packaged table if not already resident')
end
for _, failure in ipairs({ 'throw', 'no_row' }) do
    local f = fixture()
    f.failures[PARAMETER] = failure
    fails(f, failure == 'throw' and 'injected AddRow failure' or 'AddRow did not create the row')
    assert(f.tables[SKILL].adds == 1 and f.tables[SKILL].rows[ROW] ~= nil)
    f.failures[PARAMETER] = nil
    ready(f)
    assert(f.tables[SKILL].adds == 1 and f.tables[PARAMETER].adds == 2, 'retry only the missing row')
end
do
    local f = fixture()
    ready(f)
    f.tables[SKILL].rows[ROW] = nil
    f.tables[PARAMETER].rows[ROW].ActiveSkill.SkillName = fname('ForeignMod')
    local before = f.calls.add
    fails(f, 'ActiveSkill.SkillName: existing/read-back value conflicts')
    assert(f.calls.add == before and f.tables[SKILL].rows[ROW] == nil,
        'a conflict in table two must prevent a write to table one')
end
do
    local f = fixture()
    f.failures[PARAMETER] = 'bad_readback'
    fails(f, 'ActiveSkill.SkillName: existing/read-back value conflicts')
    f.failures[PARAMETER] = nil
    local before = f.calls.add
    fails(f, 'ActiveSkill.SkillName: existing/read-back value conflicts')
    assert(f.calls.add == before, 'mismatched newly created rows must not be overwritten on retry')
end
do
    local f = fixture()
    ready(f)
    f.tables[PARAMETER].rows[ROW].RestrictionItems.count = 1
    fails(f, 'RestrictionItems: existing/read-back value conflicts')
    assert(f.calls.add == 2)
end
do
    local f = fixture()
    local original = f.tables[SKILL].AddRow
    f.tables[SKILL].AddRow = function(self, name, payload)
        local ok, reason = f.service:ensure_ready()
        assert(ok == false and reason:find('already in progress', 1, true))
        return original(self, name, payload)
    end
    ready(f)
    assert(f.calls.add == 2, 'reentrant calls cannot register additional rows')
end

print('PASS p2_partner_data_test')
