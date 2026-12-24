local Probe = {}
local MODES = { baseline = true, no_restriction = true, no_partner_setup = true,
    no_warmup = true, no_helicopter = true }

function Probe.options(mode)
    assert(MODES[mode], "unknown glider cause comparison mode")
    return {
        asset_warmup_enabled = mode ~= "no_warmup",
        diagnostics_enabled = false,
        dodge_applicability_fallback_enabled = false,
        dodge_counter_enabled = true,
        helicopter_enabled = mode ~= "no_helicopter",
        glider_probe_enabled = false,
        log_level = "WARN",
        party_watchdog_profile = "CONTROL",
        party_roster_hook_enabled = false,
        performance_profiler_enabled = false,
        performance_profiler_gc_probe = false,
        performance_profiler_report_seconds = 15,
        voice_enabled = true,
        missile_salvo_enabled = true,
    }
end

function Probe.install(mode, dependencies)
    assert(MODES[mode], "unknown glider cause comparison mode")
    local deps = dependencies or {
        Helicopter = require("zsf.helicopter.service"),
        Hooks = require("zsf.hook_registry"),
        Warmup = require("zsf.asset_warmup"),
        Recovery = require("zsf.party_recovery"),
        Result = require("zsf.result"),
        sink = print,
    }
    local previous = rawget(deps.Helicopter, "_glider_cause_probe")
    if previous then
        assert(previous.mode == mode, "comparison mode requires full game restart")
        return previous
    end
    local state = { mode = mode, remaining = 512, sequence = 0, scope_id = 0, counts = {},
        roster_remaining = 32, roster_sequence = 0 }
    local function emit(event, scope, id, phase, root)
        state.sequence = state.sequence + 1
        -- Only mod-owned scalar fields. No UObject methods, addresses,
        -- reflected-property reads, new hooks, timers or asset loads for markers.
        root = type(root) == "table" and root or {}
        local line = string.format(
            "ZSFCAUSE|profile=%s|seq=%d|event=%s|scope=%s|id=%d|phase=%s|runtime=%s|map=%s|actor=%s|deployment=%s\n",
            mode, state.sequence, event, scope or "none", id or 0, phase or "none",
            tostring(root.runtime_generation or 0), tostring(root.map_transition_serial or 0),
            tostring(root.actor_generation or 0), tostring(root.deployment_serial or 0))
        pcall(deps.sink or print, line)
    end
    function state:mark(event, scope, root)
        if self.remaining < 1 then return end
        self.remaining = self.remaining - 1
        emit(event, scope, 0, "scalar_marker", root)
    end
    -- Reuse the completed scalar census, including when Zoe is absent.
    -- No new UObject access, hook, timer, state mutation or recovery attempt.
    local function mark_roster(self, roster)
        if type(roster) ~= "table" or rawlen(roster) > 16 then return end
        local root = type(self) == "table" and rawget(self, "root")
        if type(root) ~= "table" then return end
        local runtime, map = rawget(root, "runtime_generation"), rawget(root, "map_transition_serial")
        if math.type(runtime) ~= "integer" or math.type(map) ~= "integer" then return end
        local parts, has_zoe = {}, false
        for i = 1, rawlen(roster) do
            local slot = rawget(roster, i)
            if type(slot) ~= "table" then return end
            local index, id = rawget(slot, "slot"), rawget(slot, "character_id")
            local handle, parameter = rawget(slot, "handle_address"), rawget(slot, "parameter_address")
            if math.type(index) ~= "integer" or index < 0 or index > 15
                or type(id) ~= "string" or #id > 96 or not id:match("^[%w_]+$")
                or type(handle) ~= "string" or #handle > 32 or not handle:match("^[%w]+$")
                or type(parameter) ~= "string" or #parameter > 32 or not parameter:match("^[%w]+$")
                or id == "unknown" or handle == "unknown" or parameter == "unknown" then return end
            parts[#parts + 1] = string.format("%d:%s@%s#%s", index, id, handle, parameter)
            has_zoe = has_zoe or id == "GrassBoss"
        end
        local order = table.concat(parts, ";")
        local signature = runtime .. ":" .. map .. ":" .. order
        if state.last_roster_signature == signature then return end
        state.last_roster_signature = signature
        state.roster_remaining = state.roster_remaining - 1
        state.roster_sequence = state.roster_sequence + 1
        local line = string.format(
            "ZSFCAUSE_ROSTER|profile=%s|seq=%d|runtime=%d|map=%d|pending=0|accepted=true|has_zoe=%s|party_order=%s\n",
            mode, state.roster_sequence, runtime, map, tostring(has_zoe), order)
        pcall(deps.sink or print, line)
    end
    local original_census = assert(deps.Recovery.accept_census, "missing census probe target")
    deps.Recovery.accept_census = function(self, roster, pending, ...)
        local returned = table.pack(original_census(self, roster, pending, ...))
        if pending == 0 and returned[1] == true and state.roster_remaining > 0 then
            -- A diagnostic formatting/sink failure must not affect the scan.
            pcall(mark_roster, self, roster)
        end
        return table.unpack(returned, 1, returned.n)
    end
    local function wrap_scope(class, name, suppress)
        local original = assert(class[name], "missing probe target: " .. name)
        class[name] = function(self, ...)
            if state.remaining < 2 and not suppress then return original(self, ...) end
            local root = self.root
            local key = name .. ":" .. tostring(root.runtime_generation or 0)
                .. ":" .. tostring(root.map_transition_serial or 0)
                .. ":" .. tostring(root.actor_generation or 0)
                .. ":" .. tostring(root.deployment_serial or 0)
            local count = state.counts[key] or 0
            local tracing = state.remaining >= 2 and count < 4
            if not tracing and not suppress then return original(self, ...) end
            local id = 0
            if tracing then
                state.remaining = state.remaining - 2 -- reserve END even for nested scopes
                state.counts[key] = count + 1
                state.scope_id = state.scope_id + 1; id = state.scope_id
                emit("SCOPE", name, id, "begin", root)
            end
            local returned
            if suppress then
                -- Explicitly unavailable; never claim a component or skill
                -- became ready. No PAK/data removal or existing actor deletion.
                returned = table.pack(true, deps.Result.ok(false,
                    "cause_probe_partner_setup_disabled", "glider_cause_probe"))
            else
                returned = table.pack(pcall(original, self, ...))
            end
            if tracing then
                emit("SCOPE", name, id, suppress and "suppressed"
                    or (returned[1] and "end" or "error"), root)
            end
            if not returned[1] then error(returned[2], 0) end
            return table.unpack(returned, 2, returned.n)
        end
    end
    wrap_scope(deps.Helicopter, "ensure_partner_component", mode == "no_partner_setup")
    wrap_scope(deps.Helicopter, "prepare_partner_component_before_deploy", mode == "no_partner_setup")
    wrap_scope(deps.Helicopter, "ensure_single_zoe_partner_component", false)
    wrap_scope(deps.Warmup, "load_helper_class", false)
    wrap_scope(deps.Warmup, "spawn", false)
    local original_query = deps.Helicopter.on_partner_restriction_query
    deps.Helicopter.on_partner_restriction_query = function(self, ...)
        if state.remaining < 1 then return original_query(self, ...) end
        local before = self.root.helicopter.partner_restriction_overrides or 0
        local returned = table.pack(original_query(self, ...))
        if (self.root.helicopter.partner_restriction_overrides or 0) > before then
            state:mark("RESTRICTION_OVERRIDDEN", "IsRestrictedByItems", self.root)
        end
        return table.unpack(returned, 1, returned.n)
    end
    local original_register = deps.Hooks.register_hook
    deps.Hooks.register_hook = function(self, key, path, before, after)
        if mode == "no_restriction" and key == "zsf_helicopter_partner_restriction"
            and path == "/Script/Pal.PalPartnerSkillParameterComponent:IsRestrictedByItems" then
            state:mark("HOOK_NOT_REGISTERED", key, self.root)
            -- No native registration, no fake hook IDs, no cleanup entry.
            return deps.Result.ok(false, "cause_probe_hook_omitted", "glider_cause_probe")
        end
        return original_register(self, key, path, before, after)
    end
    rawset(deps.Helicopter, "_glider_cause_probe", state)
    state:mark("PROFILE_INSTALLED", mode)
    return state
end

function Probe.start(mode)
    local Deferred = require("zsf.deferred_bootstrap")
    local state
    return Deferred.start(Probe.options(mode), {
        -- Preserve the production 100ms bootstrap quarantine. Instrumentation
        -- is installed only inside the same deferred loader, before services start.
        bootstrap_loader = function()
            local bootstrap = require("zsf.bootstrap")
            state = Probe.install(mode)
            return bootstrap
        end,
        profile_callback = function()
            local bridge = rawget(_G, Deferred.BRIDGE_NAME)
            local controller = type(bridge) == "table" and bridge.controller
            local result = type(controller) == "table" and controller.start_result
            if state then state:mark(type(result) == "table" and result.ok == true
                and "BOOTSTRAP_READY" or "BOOTSTRAP_NOT_READY", mode) end
        end,
    })
end

return Probe
