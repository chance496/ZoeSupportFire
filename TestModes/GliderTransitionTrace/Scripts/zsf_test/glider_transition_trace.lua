local Result = require("zsf.result")

-- Test-profile only. Never loaded by the shipping entry point. This records
-- reflected event boundaries, NOT the unreflected native async callback itself.
local Trace = {}
Trace.__index = Trace
Trace.MAX_EVENTS = 128
Trace.MAX_INSTALL_ATTEMPTS = 3
Trace.VISIBILITY_PATH = "/Game/Pal/Blueprint/Component/Glider/"
    .. "BP_GliderComponent.BP_GliderComponent_C:OnChangeGliderVisibility"
local NATIVE_EVENTS = {
    "OnUpdateOtomoHolderSlot", "OnUpdateIndividualActor",
    "OnUpdateEquipmentSlot", "OnUpdateInventoryContainer",
    "OnRep_CurrentGliderSoftClass", "RequestCheckAndUpdateCurrentGlider_ToAll",
}

local function live(ue, value)
    return value ~= nil and ue:is_valid(value).ok == true
end

local function scalar(value)
    local kind = type(value)
    if kind == "string" then return value:sub(1, 320) end
    if kind == "number" or kind == "boolean" then return tostring(value) end
    return "unknown"
end

local function get(ue, value, name)
    local result = ue:member(value, name, nil)
    if result.ok then return result.value end
    return nil
end

local function call(ue, value, name)
    local result = ue:method(value, name, nil)
    if result.ok then return result.value end
    return nil
end

local function address(ue, value)
    if not live(ue, value) then return nil end
    local result = ue:address(value)
    return result.ok and scalar(result.value) or nil
end

local function class_name(ue, value)
    if not live(ue, value) then return "unknown" end
    return scalar(call(ue, value, "GetFullName"))
end

function Trace.new(root, ue, hooks, logger, options)
    options = options or {}
    return setmetatable({ root = root, ue = ue, hooks = hooks, logger = logger,
        enabled = options.enabled == true,
        selection_hooks = options.selection_hooks == true,
        events = 0, attempts = {}, remaining_polls = 0 }, Trace)
end

function Trace:current_epoch()
    return tostring(self.root.runtime_generation) .. ":"
        .. tostring(self.root.map_transition_serial)
end

function Trace:allowed()
    return self.enabled and self.root.active == true
        and self.root.map_loading ~= true
end

function Trace:emit(fields)
    -- Logger failures never escape into gameplay; every field is a scalar.
    pcall(function() self.logger:emit("WARN", "glider_transition_trace", fields) end)
end

function Trace:record(component, source)
    local ue = self.ue
    local current = get(ue, component, "CurrentGlider")
    local current_live = live(ue, current)
    local current_class = current_live and call(ue, current, "GetClass") or nil
    local cached_class = get(ue, component, "CurrentGliderClass")
    local parameter = get(ue, component, "CurrentGliderIndividualParameter")
    local id = get(ue, component, "CurrentGliderPalID")
    local id_result = ue:text(id)
    self:emit({ source = source, epoch = self.epoch, event_index = self.events,
        glider_address = self.glider_address,
        trainer_address = self.trainer_address,
        current_pal_id = id_result.ok and scalar(id_result.value) or "unknown",
        current_parameter_address = address(ue, parameter) or "unknown",
        current_actor_address = address(ue, current) or "unknown",
        current_actor_class = class_name(ue, current_class),
        cached_class = class_name(ue, cached_class),
        is_gliding = scalar(get(ue, component, "bIsGliding")),
        party_transition_pending = self.root.party_transition_pending == true,
        repair_attempts = type(self.root.party_recovery) == "table"
            and scalar(self.root.party_recovery.attempts) or "unknown",
        zoe_actor_address = type(self.root.zoe) == "table"
            and scalar(self.root.zoe.actor_address) or "unknown",
        selection_hooks = self.selection_hooks,
        -- No guessed TSoftClassPtr layout or load-resolving getter. A native
        -- request token/soft path is not observed by this profile.
        soft_class_path = "not_observed",
    })
end

function Trace:on_event(source, context)
    if not self:allowed() or self.epoch ~= self:current_epoch()
        or self.glider_address == nil or self.events >= Trace.MAX_EVENTS then
        return nil
    end
    -- Count admission, including foreign objects, before any UObject work.
    -- Never unwrap or dereference anything once the finite budget is spent.
    self.events = self.events + 1
    local result = self.ue:unwrap_once(context)
    local component = result.ok and result.value or nil
    if address(self.ue, component) ~= self.glider_address then return nil end
    self:record(component, source)
    if self.events == Trace.MAX_EVENTS then
        self:emit({ source = "budget_exhausted", epoch = self.epoch,
            event_index = self.events })
    end
    -- No parameter or return override, even on methods with a return value.
    return nil
end

function Trace:install_one(key, path, native)
    key = "glider_trace:" .. key
    if self.hooks.entries[key] ~= nil then return end
    local attempts = self.attempts[key] or 0
    if attempts >= Trace.MAX_INSTALL_ATTEMPTS then return end
    self.attempts[key] = attempts + 1
    local found = self.ue:static_find(path)
    if not found.ok then
        if attempts + 1 == Trace.MAX_INSTALL_ATTEMPTS then
            self:emit({ source = "hook_unavailable", path = path,
                epoch = self.epoch, attempt = attempts + 1 })
        end
        return
    end
    -- For script functions UE4SS only registers the first callback; calling
    -- it a native 'pre' or supplying a pretend script post-hook is misleading.
    local before = function(context)
        return self:on_event(path .. (native and ":pre" or ":script_event"), context)
    end
    local after = native and function(context)
        return self:on_event(path .. ":post", context)
    end or nil
    local registered = self.hooks:register_hook(key, path, before, after)
    self:emit({ source = registered.ok and "hook_installed" or "hook_failed",
        path = path, epoch = self.epoch, attempt = attempts + 1 })
end

function Trace:sample_impl(context, phase)
    if not self:allowed() or type(context) ~= "table" then
        return Result.ok(false, "glider_trace_disabled")
    end
    local epoch = self:current_epoch()
    if self.epoch ~= epoch then
        self.epoch = epoch
        self.events, self.remaining_polls = 0, 0
        self.glider_address, self.trainer_address = nil, nil
        self.roster_signature, self.attempts = nil, {}
    end
    local roster = context.glider_probe_roster
    if type(roster) ~= "table" then
        return Result.ok(false, "glider_trace_no_scalar_census")
    end
    local parts = {}
    for index = 1, math.min(#roster, 5) do
        local slot = roster[index]
        if type(slot) == "table" then
            parts[#parts + 1] = table.concat({ scalar(slot.slot),
                scalar(slot.character_id), scalar(slot.handle_address),
                scalar(slot.parameter_address) }, ":")
        end
    end
    local signature = table.concat(parts, ";")
    if self.roster_signature ~= signature then
        self.roster_signature, self.remaining_polls = signature, 4
    end
    if self.remaining_polls <= 0 or self.events >= Trace.MAX_EVENTS then
        return Result.ok(false, "glider_trace_idle")
    end
    self.remaining_polls = self.remaining_polls - 1
    local trainer = context.trainer
    if not live(self.ue, trainer) then return Result.ok(false, "glider_trace_no_owner") end
    local component = get(self.ue, trainer, "BP_GliderComponent")
    local component_address = address(self.ue, component)
    if component_address == nil then return Result.ok(false, "glider_trace_no_component") end
    self.trainer_address = address(self.ue, trainer)
    self.glider_address = component_address
    self:install_one("visibility", Trace.VISIBILITY_PATH, false)
    if self.selection_hooks then
        for _, name in ipairs(NATIVE_EVENTS) do
            self:install_one(name, "/Script/Pal.PalGliderComponent:" .. name, true)
        end
    end
    self.events = self.events + 1
    self:record(component, scalar(phase))
    return Result.ok(true, "glider_trace_sampled")
end

function Trace:sample(context, phase)
    local ok, result = pcall(self.sample_impl, self, context, phase)
    if not ok then return Result.ok(false, "glider_trace_read_failed") end
    return result
end

return Trace
