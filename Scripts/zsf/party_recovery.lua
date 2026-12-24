local Result = require("zsf.result")
local GliderProbe = require("zsf.glider_probe")

-- Runs on the existing party scan, never in a native slot/activation hook.
-- Only scalar identities survive a scan. No slot/actor/array wrapper is cached.
local Recovery = {}
Recovery.__index = Recovery
local PARTNER_CLASS = "/Script/Pal.PalPartnerSkillParameterComponent"
local ITEM_GLIDER_CLASS = "/Game/Pal/Blueprint/Equipment/Glider/"
    .. "BP_Glider_Item_Base.BP_Glider_Item_Base_C"
local REBIND_FLAG = "ZSF_PresetGliderRebind"
local MAX_SAMPLES = 8

function Recovery.new(root, ue, logger)
    return setmetatable({ root = root, ue = ue, logger = logger }, Recovery)
end

function Recovery:reset_epoch()
    local epoch = tostring(self.root.runtime_generation) .. ":"
        .. tostring(self.root.map_transition_serial)
    if self.epoch ~= epoch then
        self.epoch = epoch
        self.signature, self.candidate = nil, nil
        self.had_zoe, self.pending_seen = false, false
        self.remaining, self.attempts = 0, 0
        self.cleanup_pending = false
        self.diagnostic_samples, self.last_diagnostic_code = 0, nil
        self.root.party_transition_pending = false
    end
end

function Recovery:pending(holder)
    self:reset_epoch()
    local total = 0
    for _, name in ipairs({ "PendingPalLoadoutSlotUpdateSlots",
        "PendingOtomoSlotUpdateSlots" }) do
        local read = self.ue:member(holder, name, nil)
        if not read.ok or read.value == nil then return nil end
        local ok, count = pcall(function() return read.value:GetArrayNum() end)
        if not ok or type(count) ~= "number" or count < 0
            or count % 1 ~= 0 or count > 10000 then return nil end
        total = total + count
    end
    if total > 0 then
        self.pending_seen = true
        self.root.party_transition_pending = true
        self.candidate = nil
    end
    return total
end

function Recovery:accept_census(roster, pending)
    self:reset_epoch()
    -- An older/unknown reflection contract must not disable Zoe permanently.
    -- It also must not authorize a speculative vanilla glider mutation.
    if pending == nil then
        self.root.party_transition_pending = false
        self.remaining = 0
        return true
    end
    if pending > 0 then return false end
    local parts, has_zoe = {}, false
    for _, slot in ipairs(roster or {}) do
        if slot.character_id == "unknown" or slot.handle_address == "unknown"
            or slot.parameter_address == "unknown" then return false end
        has_zoe = has_zoe or slot.character_id == "GrassBoss"
        parts[#parts + 1] = table.concat({ tostring(slot.slot),
            slot.character_id, slot.handle_address, slot.parameter_address }, ":")
    end
    local signature = table.concat(parts, ";")
    local changed = self.signature ~= nil and signature ~= self.signature
    local in_scope = has_zoe or self.had_zoe
    if in_scope and (changed or self.pending_seen) then
        if self.candidate ~= signature then
            self.candidate = signature
            self.root.party_transition_pending = true
            return false
        end
        self.remaining, self.attempts = MAX_SAMPLES, 0
        self.diagnostic_samples, self.last_diagnostic_code = 0, nil
    end
    self.signature, self.candidate = signature, nil
    self.had_zoe, self.pending_seen = has_zoe, false
    self.root.party_transition_pending = false
    return true
end

local function object(ue, value)
    return value ~= nil and ue:is_valid(value).ok == true
end

local function address(ue, value)
    if not object(ue, value) then return nil end
    local read = ue:address(value)
    return read.ok and tostring(read.value) or nil
end

local function member(ue, value, name)
    local read = ue:member(value, name, nil)
    if read.ok then return read.value end
    return nil
end

local function method(ue, value, name, ...)
    local read = ue:method(value, name, nil, ...)
    if read.ok then return read.value end
    return nil
end

local function text(ue, value)
    local read = ue:text(value)
    return read.ok and read.value or nil
end

function Recovery:glider_state(glider)
    local current = member(self.ue, glider, "CurrentGlider")
    local present = object(self.ue, current)
    local kind = "missing"
    if present then
        -- Presets can leave Eagle's cached ID/individual intact while the
        -- actual actor is an equipment glider. Resolve inheritance afresh;
        -- neither UE4SS offsets nor a particular Eagle tier/speed are assumed.
        local class = self.ue:static_find(ITEM_GLIDER_CLASS)
        local item = nil
        if class.ok then item = method(self.ue, current, "IsA", class.value) end
        kind = item == true and "item" or (item == false and "non_item" or "unknown")
    end
    return text(self.ue, member(self.ue, glider, "CurrentGliderPalID")),
        address(self.ue, member(self.ue, glider, "CurrentGliderIndividualParameter")),
        present, kind
end

function Recovery:observe_impl(context)
    self:reset_epoch()
    if self.root.active == false or self.root.map_loading == true
        or self.root.party_transition_pending == true
        or type(context) ~= "table"
        or ((self.remaining or 0) <= 0 and not self.cleanup_pending) then
        return Result.ok(false, "party_recovery_idle", "party_recovery")
    end
    self.remaining = math.max(0, (self.remaining or 0) - 1)
    local ue = self.ue
    local trainer, holder = context.trainer, context.holder
    if not object(ue, trainer) or not object(ue, holder)
        or method(ue, trainer, "HasAuthority") ~= true
        or self:pending(holder) ~= 0 then
        return Result.ok(false, "party_recovery_not_settled", "party_recovery")
    end
    local eagle = nil
    for _, slot in ipairs(context.glider_probe_roster or {}) do
        if slot.character_id == "Eagle" then
            if eagle ~= nil then
                return Result.ok(false, "party_recovery_multiple_eagles", "party_recovery")
            end
            eagle = slot
        end
    end
    if eagle == nil then return Result.ok(false, "party_recovery_no_eagle", "party_recovery") end
    local handle = method(ue, holder, "GetOtomoIndividualHandle", eagle.slot)
    if address(ue, handle) ~= eagle.handle_address then
        return Result.ok(false, "party_recovery_handle_changed", "party_recovery")
    end
    local parameter = method(ue, handle, "TryGetIndividualParameter")
    if address(ue, parameter) ~= eagle.parameter_address
        or text(ue, method(ue, parameter, "GetCharacterID")) ~= "Eagle"
        or method(ue, parameter, "IsDead") ~= false then
        return Result.ok(false, "party_recovery_parameter_not_ready", "party_recovery")
    end
    local actor = method(ue, handle, "TryGetIndividualActor")
    local class = ue:static_find(PARTNER_CLASS)
    local partner = class.ok and method(ue, actor, "GetComponentByClass", class.value) or nil
    if not object(ue, actor) or not object(ue, partner)
        or address(ue, method(ue, partner, "GetOwner")) ~= address(ue, actor) then
        return Result.ok(false, "party_recovery_partner_not_ready", "party_recovery")
    end
    local flag = ue:fname(REBIND_FLAG)
    if not flag.ok then return flag end
    -- An ambiguous prior release never loses its rollback obligation. Removing
    -- only our unique key cannot clear the game's or another mod's restrictions.
    if self.cleanup_pending then
        local cleared = ue:method(partner, "SetDisableGlider_ToAll", nil, flag.value, false)
        if not cleared.ok then return cleared end
        self.cleanup_pending = false
    end
    local glider = member(ue, trainer, "BP_GliderComponent")
    if not object(ue, glider) or method(ue, glider, "IsGliding") ~= false
        or member(ue, glider, "bIsGliding") ~= false
        or method(ue, partner, "IsDisableGlider") ~= false
        or method(ue, partner, "IsRestrictedByItems", trainer) ~= false then
        return Result.ok(false, "party_recovery_vanilla_restricted", "party_recovery")
    end
    local before_id, before_parameter, before_object, before_kind = self:glider_state(glider)
    if before_kind == "unknown" then
        return Result.ok(false, "party_recovery_glider_class_unknown", "party_recovery")
    end
    if before_id == "Eagle" and before_parameter == eagle.parameter_address
        and before_object and before_kind == "non_item" then
        return Result.ok(false, "party_recovery_glider_current", "party_recovery")
    end
    -- Never override a different, legitimately selected glider Pal.
    if before_id ~= "Eagle" and before_id ~= "None" and before_id ~= "none" then
        return Result.ok(false, "party_recovery_other_glider", "party_recovery")
    end
    if (self.attempts or 0) >= 2 then
        return Result.ok(false, "party_recovery_attempts_exhausted", "party_recovery")
    end
    self.attempts = (self.attempts or 0) + 1
    local refreshed = ue:method(glider, "RequestCheckAndUpdateCurrentGlider_ToAll", nil)
    local id, linked, present, kind = self:glider_state(glider)
    local rebound = false
    if refreshed.ok and id == "Eagle" and kind ~= "unknown"
        and (linked ~= eagle.parameter_address or not present or kind == "item") then
        -- Shipping refresh returns early when the soft class is unchanged,
        -- even when the individual or actual glider actor is inconsistent.
        -- Use native selection/delegate cleanup in a synchronous scoped pulse;
        -- never write cached pointers/soft paths or remove foreign flag keys.
        self.cleanup_pending = true
        local disabled = ue:method(partner, "SetDisableGlider_ToAll", nil, flag.value, true)
        if disabled.ok then
            ue:method(glider, "RequestCheckAndUpdateCurrentGlider_ToAll", nil)
        end
        local released = ue:method(partner, "SetDisableGlider_ToAll", nil, flag.value, false)
        self.cleanup_pending = not released.ok
        if released.ok then
            refreshed = ue:method(glider, "RequestCheckAndUpdateCurrentGlider_ToAll", nil)
        end
        rebound = true
        id, linked, present, kind = self:glider_state(glider)
    end
    local verified = refreshed.ok and not self.cleanup_pending
        and id == "Eagle" and linked == eagle.parameter_address
        and present and kind == "non_item"
    self.logger:emit("WARN", verified and "party_glider_recovered"
        or "party_glider_recovery_unverified", {
        before_id = before_id, before_parameter = before_parameter or "none",
        expected_parameter = eagle.parameter_address, after_id = id or "unknown",
        after_parameter = linked or "none", native_rebind = rebound,
        before_object_kind = before_kind, after_object_kind = kind,
        attempt = self.attempts, rollback_pending = self.cleanup_pending,
    })
    return Result.ok(verified, verified and "party_glider_recovered"
        or "party_glider_recovery_unverified", "party_recovery")
end

function Recovery:observe(context)
    self:reset_epoch()
    local observing = (self.remaining or 0) > 0 or self.cleanup_pending
    local result = self:observe_impl(context)
    -- Four read-only, change-only snapshots per settled roster transition.
    -- Production WARN logs must explain why a recovery did not run; a silent
    -- early return is not evidence that the native glider was healthy.
    if observing and type(context) == "table"
        and result.code ~= "party_recovery_idle"
        and (self.diagnostic_samples or 0) < 4
        and (self.last_diagnostic_code ~= result.code or self.remaining == 0) then
        self.diagnostic_samples = (self.diagnostic_samples or 0) + 1
        self.last_diagnostic_code = result.code
        local snapshot = Result.call("party_recovery_snapshot", function()
            return GliderProbe.read_snapshot({ ue = self.ue }, context)
        end)
        local fields = snapshot.ok and snapshot.value or {}
        fields.reason, fields.remaining = result.code, self.remaining
        fields.sample = self.diagnostic_samples
        self.logger:emit("WARN", "party_glider_recovery_observed", fields)
    end
    return result
end

return Recovery
