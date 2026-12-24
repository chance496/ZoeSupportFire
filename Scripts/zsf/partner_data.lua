local PartnerData = {}
PartnerData.__index = PartnerData

local ROW_NAME = 'ZoeSupportFire'
local ACTIVE_STRUCT = '/Script/Pal.PalPassivePartnerSkillActiveSkillParameters'
local SPECS = {
    {
        package = '/Game/Pal/DataTable/PartnerSkill/DT_PartnerSkill',
        asset = 'DT_PartnerSkill',
        struct = '/Script/Pal.PalPartnerSkillDatabaseRow',
        fields = {
            DevName = { kind = 'NameProperty', value = 'ZoeSupportFire' },
            EffectTime = { kind = 'FloatProperty', value = 0 },
            CoolDownTime = { kind = 'FloatProperty', value = 0 },
            ExecCost = { kind = 'FloatProperty', value = 0 },
            IdleCost = { kind = 'FloatProperty', value = 0 },
            CanThrowPal = { kind = 'BoolProperty', value = true },
            CanChangeWeapon = { kind = 'BoolProperty', value = true },
            IsToggleKey = { kind = 'BoolProperty', value = true },
            TriggerType = {
                kind = 'EnumProperty', enum = 'EPalPartnerSkillTriggerType', value = 'PlayerTrigger',
            },
        },
    },
    {
        package = '/Game/Pal/DataTable/PassiveSkill/DT_PartnerSkillParameter',
        asset = 'DT_PartnerSkillParameter',
        struct = '/Script/Pal.PalPartnerSkillParameterDataRow',
        fields = {
            RestrictionItems = { kind = 'ArrayProperty' },
            PassiveSkills = { kind = 'ArrayProperty' },
            ActiveSkill = {
                kind = 'StructProperty', struct = ACTIVE_STRUCT,
                fields = {
                    SkillName = { kind = 'NameProperty', value = 'Unknown' },
                    WazaID = { kind = 'EnumProperty', enum = 'EPalWazaID', value = 'None' },
                    bIdlelCostDecreaseEveryFrame = { kind = 'BoolProperty', value = false },
                    bIsExecSkillContinuation = { kind = 'BoolProperty', value = false },
                    bIsOneShotRideAction = { kind = 'BoolProperty', value = false },
                    ActiveSkill_MainValue_Overview_EditorOnly = { kind = 'NameProperty', value = 'None' },
                    IsRidingActiveSkillNotWeapon = { kind = 'BoolProperty', value = false },
                    RidingActiveSkillNotWeaponCondition = {
                        kind = 'EnumProperty', enum = 'EPalRidingActiveSkillNotWeaponCondition', value = 'None',
                    },
                    bIsToggleRidingActiveSkillNotWeapon = { kind = 'BoolProperty', value = false },
                },
            },
        },
    },
}

local function fail(message)
    error(message, 0)
end

local function require_live(ue, object, label)
    local valid = ue:is_valid(object)
    if not valid.ok then fail(label .. ': object is unavailable or invalid') end
end

local function require_identity(object, expected, label)
    if object:GetFullName() ~= expected then
        fail(label .. ': unexpected object identity')
    end
end

local function require_result(result, label)
    if type(result) ~= 'table' or not result.ok or result.value == nil then
        fail(label .. ': lookup or conversion failed')
    end
    return result.value
end

local function enum_value(ue, descriptor, label)
    local path = '/Script/Pal.' .. descriptor.enum
    local object = require_result(ue:static_find(path), label .. ' enum')
    require_live(ue, object, label .. ' enum')
    require_identity(object, 'Enum ' .. path, label .. ' enum')
    local expected = descriptor.enum .. '::' .. descriptor.value
    local value
    object:ForEachName(function(name, number)
        if name:ToString() == expected then value = number end
    end)
    if type(value) ~= 'number' or value % 1 ~= 0 then
        fail(label .. ': enum member is unavailable: ' .. expected)
    end
    return value
end

-- UE4SS 2281fa31: AddRow(table) initializes a temporary row, converts fields,
-- calls the engine AddRow, and destroys that temporary row. NameProperty needs
-- FName userdata; EnumProperty needs an integer; StructProperty accepts a table.
-- Unknown fields are otherwise silently ignored, so validate reflection first.
local function prepare_fields(ue, metadata, fields, label)
    local properties = {}
    metadata:ForEachProperty(function(property)
        properties[property:GetFName():ToString()] = property
    end)
    local payload, expected = {}, {}
    for name, descriptor in pairs(fields) do
        local field_label = label .. '.' .. name
        local property = properties[name]
        if property == nil then fail(field_label .. ': required reflected field is missing') end
        local actual_kind = property:GetClass():GetFName():ToString()
        if actual_kind ~= descriptor.kind then
            fail(field_label .. ': field type mismatch (' .. tostring(actual_kind) .. ')')
        end
        if descriptor.kind == 'StructProperty' then
            local nested = property:GetStruct()
            require_live(ue, nested, field_label)
            require_identity(nested, 'ScriptStruct ' .. descriptor.struct, field_label)
            payload[name], expected[name] = prepare_fields(ue, nested, descriptor.fields, field_label)
        elseif descriptor.kind == 'NameProperty' then
            payload[name] = require_result(ue:fname(descriptor.value), field_label)
            if payload[name]:ToString() ~= descriptor.value then fail(field_label .. ': FName conversion mismatch') end
            expected[name] = descriptor.value
        elseif descriptor.kind == 'EnumProperty' then
            local reflected_enum = property:GetEnum()
            require_live(ue, reflected_enum, field_label .. ' reflected enum')
            require_identity(reflected_enum, 'Enum /Script/Pal.' .. descriptor.enum, field_label .. ' reflected enum')
            payload[name] = enum_value(ue, descriptor, field_label)
            expected[name] = payload[name]
        elseif descriptor.kind == 'ArrayProperty' then
            payload[name] = {}
            expected[name] = 0
        else
            payload[name] = descriptor.value
            expected[name] = descriptor.value
        end
    end
    return payload, expected
end

local function verify_fields(row, fields, expected, label)
    for name, descriptor in pairs(fields) do
        local value = row[name]
        local field_label = label .. '.' .. name
        if descriptor.kind == 'StructProperty' then
            if value == nil then fail(field_label .. ': nested row is missing') end
            verify_fields(value, descriptor.fields, expected[name], field_label)
        else
            if descriptor.kind == 'NameProperty' then
                if value == nil then fail(field_label .. ': FName is missing') end
                value = value:ToString()
            elseif descriptor.kind == 'ArrayProperty' then
                if value == nil then fail(field_label .. ': array is missing') end
                value = value:GetArrayNum()
            end
            if value ~= expected[name] then
                fail(field_label .. ': existing/read-back value conflicts with this mod')
            end
        end
    end
end

local function find_and_verify(plan)
    -- A FindRow wrapper references live table storage. Never retain it after
    -- this call, across AddRow, or across a world transition.
    local row = plan.object:FindRow(ROW_NAME)
    if row == nil then return false end
    verify_fields(row, plan.spec.fields, plan.expected, plan.spec.asset .. '/' .. ROW_NAME)
    return true
end

local function prepare_table(self, spec)
    local path = spec.package .. '.' .. spec.asset
    local found = self.ue:static_find(path)
    if not found.ok then found = self.ue:load_packaged_object(spec.package, spec.asset) end
    local object = require_result(found, spec.asset)
    require_live(self.ue, object, spec.asset)
    require_identity(object, 'DataTable ' .. path, spec.asset)
    local row_struct = object:GetRowStruct()
    require_live(self.ue, row_struct, spec.asset .. ' RowStruct')
    require_identity(row_struct, 'ScriptStruct ' .. spec.struct, spec.asset .. ' RowStruct')
    -- GetRowStruct currently returns a generic UObject wrapper. Resolve the
    -- same metadata through StaticFindObject for UStruct:ForEachProperty.
    local metadata = require_result(self.ue:static_find(spec.struct), spec.asset .. ' metadata')
    require_live(self.ue, metadata, spec.asset .. ' metadata')
    require_identity(metadata, 'ScriptStruct ' .. spec.struct, spec.asset .. ' metadata')
    local payload, expected = prepare_fields(self.ue, metadata, spec.fields, spec.asset)
    return { object = object, spec = spec, payload = payload, expected = expected }
end

function PartnerData.new(options)
    assert(type(options) == 'table' and options.ue ~= nil, 'partner_data requires ue')
    return setmetatable({ ue = options.ue, api = options.api, logger = options.logger, busy = false }, PartnerData)
end

-- Caller must invoke synchronously on the game thread after world readiness.
-- Every attempt resolves fresh objects and preflights BOTH tables before any
-- write. A partially completed attempt is safe to retry without deleting rows.
function PartnerData:ensure_ready()
    if self.busy then return false, 'partner_data: registration already in progress' end
    self.busy = true
    local ok, reason = pcall(function()
        local plans = {}
        for index, spec in ipairs(SPECS) do plans[index] = prepare_table(self, spec) end
        for _, plan in ipairs(plans) do find_and_verify(plan) end
        for _, plan in ipairs(plans) do
            require_live(self.ue, plan.object, plan.spec.asset)
            if not find_and_verify(plan) then
                -- AddRow's Lua return is not a success contract. The refreshed
                -- FindRow and full field read-back are the success condition.
                plan.object:AddRow(ROW_NAME, plan.payload)
                if not find_and_verify(plan) then fail(plan.spec.asset .. ': AddRow did not create the row') end
            end
        end
        for _, plan in ipairs(plans) do
            if not find_and_verify(plan) then fail(plan.spec.asset .. ': row disappeared during registration') end
        end
    end)
    self.busy = false
    if not ok then return false, 'partner_data: ' .. tostring(reason) end
    return true
end

function PartnerData:teardown()
    -- Data table rows can already be referenced by the game. Do not RemoveRow.
    -- There are no retained UObject or row references to release here.
    return true
end

return PartnerData
