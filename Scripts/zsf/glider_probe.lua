local Result = require("zsf.result")

local GliderProbe = {}
GliderProbe.__index = GliderProbe
GliderProbe.MAX_SAMPLES_PER_MAP = 32
GliderProbe.SAMPLES_PER_ROSTER_CHANGE = 4

local UNKNOWN = "unknown"
local NONE = "none"

local function scalar(value, fallback)
    local kind = type(value)
    if kind == "string" then
        return value:sub(1, 160)
    end
    if kind == "number" or kind == "boolean" then
        return tostring(value)
    end
    return fallback or UNKNOWN
end

local function error_field(errors, field, code)
    errors[#errors + 1] = field .. ":" .. scalar(code, "read_failed")
end

local function invoke(ue, operation, errors, field, ...)
    local arguments = table.pack(...)
    local ok, result = pcall(function()
        return ue[operation](ue, table.unpack(arguments, 1, arguments.n))
    end)
    if not ok or type(result) ~= "table" or result.ok ~= true then
        error_field(errors, field, ok and type(result) == "table"
            and result.code or "read_exception")
        return nil, false
    end
    return result.value, true
end

local function object_value(ue, value, errors, field)
    if value == nil then
        return nil, NONE
    end
    local ok, result = pcall(function() return ue:is_valid(value) end)
    if ok and type(result) == "table" and result.ok == true then
        return value, "present"
    end
    -- UE4SS can represent a null UObject as an invalid wrapper. Only an
    -- explicit zero address proves absence; invalid non-null objects remain
    -- unknown and are never passed to gameplay getters.
    local address_ok, address = pcall(function() return ue:address(value) end)
    if address_ok and type(address) == "table" and address.ok == true
        and (address.value == 0 or address.value == "0")
    then
        return nil, NONE
    end
    error_field(errors, field, ok and type(result) == "table"
        and result.code or "invalid_object")
    return nil, UNKNOWN
end

local function address_of(ue, object, errors, field)
    local address, ok = invoke(ue, "address", errors, field, object)
    return ok and scalar(address) or UNKNOWN
end

local function character_id_of(ue, parameter, errors, field)
    local id, ok = invoke(ue, "method", errors, field, parameter,
        "GetCharacterID", nil)
    if not ok or id == nil then
        if ok then error_field(errors, field, "missing_name") end
        return UNKNOWN
    end
    local text, converted = invoke(ue, "text", errors, field, id)
    if converted and type(text) == "string" then
        return scalar(text)
    end
    if converted then error_field(errors, field, "invalid_name") end
    return UNKNOWN
end

local function handle_summary(ue, handle, errors, field)
    local object, presence = object_value(ue, handle, errors, field)
    if object == nil then
        return presence .. "@" .. presence .. "#" .. presence
    end
    local address = address_of(ue, object, errors, field .. "_address")
    local parameter, ok = invoke(ue, "method", errors, field .. "_parameter",
        object, "TryGetIndividualParameter", nil)
    local id = UNKNOWN
    local parameter_address = UNKNOWN
    if ok then
        local valid, status = object_value(ue, parameter, errors,
            field .. "_parameter")
        id = valid and character_id_of(ue, valid, errors, field .. "_id")
            or status
        parameter_address = valid and address_of(ue, valid, errors,
            field .. "_parameter_address") or status
    end
    return id .. "@" .. address .. "#" .. parameter_address
end

local function roster_summary(ue, context, holder, errors)
    local supplied = context.glider_probe_roster
    local slots = {}
    if type(supplied) == "table" then
        -- A reused roster is a dense Lua array of scalar summaries, never
        -- handles: { { slot = 0, character_id = "Eagle", handle_address = "1",
        -- parameter_address = "2" } }. Encoded slots are ID@handle#parameter.
        for index = 1, 5 do
            local entry = rawget(supplied, index)
            if type(entry) == "table" then
                local slot = rawget(entry, "slot")
                if type(slot) == "number" and slot >= 0 and slot <= 4
                    and slot % 1 == 0
                then
                    slots[slot] = scalar(rawget(entry, "character_id"))
                        .. "@" .. scalar(rawget(entry, "handle_address"))
                        .. "#" .. scalar(rawget(entry, "parameter_address"))
                end
            end
        end
    elseif holder ~= nil then
        for slot = 0, 4 do
            local handle, ok = invoke(ue, "method", errors, "slot_" .. slot,
                holder, "GetOtomoIndividualHandle", nil, slot)
            slots[slot] = ok and handle_summary(ue, handle, errors,
                "slot_" .. slot) or UNKNOWN .. "@" .. UNKNOWN .. "#" .. UNKNOWN
        end
    end
    local entries = {}
    for slot = 0, 4 do
        entries[#entries + 1] = tostring(slot) .. ":"
            .. (slots[slot] or UNKNOWN .. "@" .. UNKNOWN .. "#" .. UNKNOWN)
    end
    return table.concat(entries, ";")
end

local function signature_of(fields)
    local keys, parts = {}, {}
    for key in pairs(fields) do keys[#keys + 1] = key end
    table.sort(keys)
    for _, key in ipairs(keys) do
        -- Composite roster/errors strings are already bounded by their
        -- constituent scalars. Do not truncate away later party slots.
        local value = type(fields[key]) == "string" and fields[key]
            or scalar(fields[key])
        parts[#parts + 1] = key .. "=" .. #value .. ":" .. value
    end
    return table.concat(parts, "|")
end

function GliderProbe.new(root, ue, logger)
    return setmetatable({
        root = root,
        ue = ue,
        logger = logger,
        epoch = nil,
        samples = 0,
        last_signature = nil,
        roster_signature = nil,
        remaining_roster_samples = 0,
    }, GliderProbe)
end

function GliderProbe:is_enabled()
    if self.root.glider_probe_enabled ~= true or self.root.active == false
        or self.root.map_loading == true
    then
        return false
    end
    local ok, enabled = pcall(function()
        return self.logger:is_enabled("INFO")
    end)
    return ok and enabled == true
end

function GliderProbe:read_snapshot(context)
    local ue, errors = self.ue, {}
    local fields = {
        zoe_party_slot = scalar(context.zoe_party_slot, NONE),
        glider_address = UNKNOWN,
        current_glider_pal_id = UNKNOWN,
        current_glider_address = UNKNOWN,
        current_glider_class_address = UNKNOWN,
        current_glider_parameter_address = UNKNOWN,
        current_glider_parameter_id = UNKNOWN,
        is_gliding = UNKNOWN,
    }
    local trainer, trainer_status = object_value(ue, context.trainer,
        errors, "trainer")
    local holder, holder_status = object_value(ue, context.holder,
        errors, "holder")
    fields.trainer_address = trainer
        and address_of(ue, trainer, errors, "trainer_address") or trainer_status
    fields.holder_address = holder
        and address_of(ue, holder, errors, "holder_address") or holder_status
    fields.party_order = roster_summary(ue, context, holder, errors)
    if trainer ~= nil then
        local candidate, read = invoke(ue, "member", errors, "glider",
            trainer, "BP_GliderComponent", nil)
        local glider, status
        if read then
            glider, status = object_value(ue, candidate, errors, "glider")
        end
        fields.glider_address = glider
            and address_of(ue, glider, errors, "glider_address")
            or (status or UNKNOWN)
        if glider ~= nil then
            for _, item in ipairs({
                { member = "CurrentGlider", field = "current_glider_address" },
                { member = "CurrentGliderClass", field = "current_glider_class_address" },
            }) do
                local raw_object, member_read = invoke(ue, "member", errors,
                    item.field, glider, item.member, nil)
                if member_read then
                    local valid_object, object_status = object_value(ue,
                        raw_object, errors, item.field)
                    fields[item.field] = valid_object and address_of(ue,
                        valid_object, errors, item.field) or object_status
                end
            end
            local id, id_read = invoke(ue, "member", errors,
                "current_glider_pal_id", glider, "CurrentGliderPalID", nil)
            if id_read and id ~= nil then
                local name, converted = invoke(ue, "text", errors,
                    "current_glider_pal_id", id)
                if converted and type(name) == "string" then
                    fields.current_glider_pal_id = scalar(name)
                end
            elseif id_read then
                error_field(errors, "current_glider_pal_id", "missing_name")
            end
            local gliding, gliding_read = invoke(ue, "member", errors,
                "is_gliding", glider, "bIsGliding", nil)
            if gliding_read and type(gliding) == "boolean" then
                fields.is_gliding = gliding
            elseif gliding_read then
                error_field(errors, "is_gliding", "invalid_boolean")
            end
            local candidate_parameter, parameter_read = invoke(ue, "member",
                errors, "current_glider_parameter", glider,
                "CurrentGliderIndividualParameter", nil)
            if parameter_read then
                local parameter, parameter_status = object_value(ue,
                    candidate_parameter, errors, "current_glider_parameter")
                fields.current_glider_parameter_address = parameter
                    and address_of(ue, parameter, errors,
                        "current_glider_parameter_address") or parameter_status
                fields.current_glider_parameter_id = parameter
                    and character_id_of(ue, parameter, errors,
                        "current_glider_parameter_id") or parameter_status
            end
        end
    end
    -- Deliberately do NOT call the native glider-handle selector.
    -- Its shipping native body registers delegates despite BlueprintPure in
    -- the SDK. HasGliderPal calls the same mutating native helper and is also
    -- forbidden. No refresh, activation, setter, RPC, hook or timer belongs here.
    table.sort(errors)
    fields.field_errors = #errors > 0 and table.concat(errors, ";") or NONE
    return fields
end

function GliderProbe:sample(context, phase)
    if not self:is_enabled() then
        return Result.ok(false, "glider_probe_disabled", "glider_probe")
    end
    local epoch = scalar(self.root.runtime_generation) .. ":"
        .. scalar(self.root.map_transition_serial)
    if epoch ~= self.epoch then
        self.epoch = epoch
        self.samples = 0
        self.last_signature = nil
        self.roster_signature = nil
        self.remaining_roster_samples = 0
    end
    if self.samples >= GliderProbe.MAX_SAMPLES_PER_MAP then
        return Result.ok(false, "glider_probe_budget_spent", "glider_probe")
    end
    context = type(context) == "table" and context or {}
    local roster_signature = "fallback_without_scalar_roster"
    if type(context.glider_probe_roster) == "table" then
        -- Admission only touches caller-supplied Lua scalars. Unchanged
        -- 500ms observation cycles must not spend the sample cap before the
        -- user can edit their party or perform any additional UObject work.
        roster_signature = roster_summary(nil, context, nil, {})
    end
    if roster_signature ~= self.roster_signature then
        self.roster_signature = roster_signature
        -- The changed scan's before/after pair plus one follow-up scan pair.
        -- With no supplied roster only the initial bounded window is used.
        self.remaining_roster_samples = GliderProbe.SAMPLES_PER_ROSTER_CHANGE
    end
    if self.remaining_roster_samples <= 0 then
        return Result.ok(false, "glider_probe_roster_unchanged", "glider_probe")
    end
    self.remaining_roster_samples = self.remaining_roster_samples - 1
    self.samples = self.samples + 1
    local ok, fields = pcall(function()
        return self:read_snapshot(context)
    end)
    if not ok then
        fields = { field_errors = "snapshot:read_exception" }
    end
    local signature = signature_of(fields)
    if signature == self.last_signature then
        return Result.ok(false, "glider_probe_unchanged", "glider_probe")
    end
    self.last_signature = signature
    fields.phase = scalar(phase)
    fields.sample_index = self.samples
    fields.sample_limit = GliderProbe.MAX_SAMPLES_PER_MAP
    fields.probe_epoch = epoch
    -- Retained probe state contains only scalar signatures/counters. Fresh
    -- context and every UObject wrapper die with this synchronous sample.
    local logged, result = pcall(function()
        return self.logger:emit("INFO", "glider_probe_snapshot", fields)
    end)
    if not logged or type(result) ~= "table" or result.ok ~= true then
        return Result.ok(false, "glider_probe_log_failed", "glider_probe")
    end
    return Result.ok(fields, "glider_probe_sampled", "glider_probe")
end

return GliderProbe
