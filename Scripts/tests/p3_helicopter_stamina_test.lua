package.path = "./?.lua;./?/init.lua;" .. package.path

local HelicopterService = require("zsf.helicopter.service")
local DodgeCounter = require("zsf.combat.dodge_counter")
local Result = require("zsf.result")
local ACQUIRE = "ZSF_NativeMountedSPAcquireV1"
local RELEASE = "ZSF_NativeMountedSPReleaseV1"
local VALIDATE = "ZSF_NativeMountedSPValidateV1"

local function equal(actual, expected, message)
    assert(actual == expected, (message or "value mismatch")
        .. ": expected=" .. tostring(expected) .. " actual=" .. tostring(actual))
end

local function fixture(options)
    options = options or {}
    local previous = {}
    for _, key in ipairs({ ACQUIRE, RELEASE, VALIDATE, "ZSF_NativeBridgeReadyLatched" }) do
        previous[key] = rawget(_G, key)
        rawset(_G, key, nil)
    end
    local root = {
        active = true, runtime_generation = 1, actor_generation = 2,
        deployment_serial = 3, map_transition_serial = 4,
        helicopter = { sp_failures = 0, sp_sessions = 0, sp_restores = 0, sp_retries = 0 },
    }
    local parameter = { address = "101", valid = true, sp = 2750, max_sp = 5000,
        resets = 0, sets = 0, reads = 0, flag_writes = 0 }
    local flags = { bIsInfinitySP = false, IsSPOverheat = false }
    setmetatable(parameter, {
        __index = function(_, key) return flags[key] end,
        __newindex = function(value, key, data)
            if flags[key] ~= nil then
                value.flag_writes = value.flag_writes + 1
                flags[key] = data
            else rawset(value, key, data) end
        end,
    })
    local native = { acquires = 0, releases = 0, checks = 0, blocked = 0, serial = 40 }
    local service
    function parameter:GetSP()
        self.reads = self.reads + 1
        if self.on_read then self.on_read() end
        return { Value = self.sp }
    end
    function parameter:GetMaxSP() error("mounted SP must not poll maximum") end
    function parameter:ResetSP()
        self.resets = self.resets + 1
        if self.fail_reset then error("transient reset failure") end
        self.sp = self.max_sp
        if self.on_reset then self.on_reset() end
    end
    -- Boundary adapter for the independently tested native SetSP hook. The
    -- native side compares only decreases and its cached exact parameter;
    -- actual authorization comes from the installed production Lua callback.
    function native:write(target, new_sp)
        if tonumber(target.address) == self.parameter and new_sp < target.sp then
            self.checks = self.checks + 1
            local validate = rawget(_G, VALIDATE)
            if type(validate) == "function" and validate(tonumber(target.address), self.lease) then
                self.blocked = self.blocked + 1
                return false
            end
        end
        target.sp = new_sp
        return true
    end
    function parameter:SetSP(value)
        self.sets = self.sets + 1
        if self.on_set then self.on_set() end
        native:write(self, value.Value)
    end
    local logger = { events = {} }
    function logger:emit(level, event, fields)
        self.events[#self.events + 1] = { level = level, event = event, fields = fields }
    end
    local ue = { calls = 0 }
    function ue:method(object, method, _, ...)
        self.calls = self.calls + 1
        local ok, value = pcall(object[method], object, ...)
        if ok then return Result.ok(value, "ok", "test") end
        return Result.err("test_failure", value, "test")
    end
    service = HelicopterService.new(root, ue, logger, {}, {}, {})
    local mounted_fields = {
        active = true, state = "MOUNTED", session_token = "flight",
        zoe = { address = "201", valid = true }, player = { address = "202", valid = true },
        rider_component = { address = "203", valid = true },
        ride_marker = { address = "204", valid = true }, zoe_parameter = parameter,
    }
    for key, value in pairs(mounted_fields) do service[key] = value end
    local probes = 0
    function service:is_valid(object)
        probes = probes + 1
        return object ~= nil and object.valid == true
    end
    function service:address(object) probes = probes + 1; return object and object.address end
    function service:cached_parameter() probes = probes + 1; return self.zoe_parameter end
    function service:clock_now() return 0 end
    local session = { token = "flight:mount:1", owner_session_token = "flight",
        phase = "MOUNTED", serial = 1, runtime_generation = 1,
        actor_generation = 2, deployment_serial = 3, zoe_address = "201",
        player_address = "202", rider_address = "203", marker_address = "204", sp_deadline = 2 }
    service.mounted_session, root.helicopter_service = session, service
    local counter = DodgeCounter.new(root, ue, logger, {}, {}, {})
    equal(counter:install_native_bridge_callback().ok, true, "validator installed")
    native.acquire = function(address)
        native.acquires = native.acquires + 1
        equal(type(address), "number", "native parameter address is numeric")
        equal(address, 101, "only current Zoe parameter is acquired")
        if native.acquire_throw then error("native acquire unavailable") end
        if native.acquire_result ~= nil then return native.acquire_result end
        native.serial = native.serial + 1
        native.parameter, native.lease = address, native.serial
        if native.on_acquire then native.on_acquire() end
        return native.lease
    end
    native.release = function(lease_id)
        native.releases = native.releases + 1
        equal(service:validate_mounted_sp_lease(101, lease_id), false,
            "Lua permission closes before native release")
        if native.release_throw then error("native release failure") end
        if lease_id ~= native.lease then return false end
        native.parameter, native.lease = nil, nil
        return true
    end
    function native:install()
        rawset(_G, ACQUIRE, self.acquire)
        rawset(_G, RELEASE, self.release)
    end
    function native:probes() return probes end
    function native:close()
        service:release_mounted_sp_lease(service.mounted_session)
        counter:remove_native_bridge_callback()
        for _, key in ipairs({ ACQUIRE, RELEASE, VALIDATE, "ZSF_NativeBridgeReadyLatched" }) do
            rawset(_G, key, previous[key])
        end
    end
    native.counter = counter
    if not options.no_api then native:install() end
    if not options.defer then
        equal(service:try_begin_mounted_sp_session(session, 0), true, "native SP lease acquired")
        equal(parameter.sp, 5000)
        equal(session.sp_snapshot.sp.Value, 2750)
    end
    return service, session, parameter, root, native, logger, ue
end

do
    local service, session, parameter, _, native, _, ue = fixture()
    local calls, probes = ue.calls, native:probes()
    for _, value in ipairs({ 3400, 0, -50 }) do
        equal(native:write(parameter, value), false, "cost rejected at entry")
        equal(parameter.sp, 5000, "first and later costs never reduce SP")
    end
    equal(parameter.IsSPOverheat, false, "rejected zero never overheats")
    equal(ue.calls, calls, "cost decisions use no reflected calls")
    equal(native:probes(), probes, "cost decisions use no UObject probes")
    local checks = native.checks
    equal(native:write(parameter, 5000), true, "equal write passes")
    equal(native:write(parameter, 6500), true, "recovery/increase passes")
    local foreign = { address = "999", sp = 100 }
    equal(native:write(foreign, 25), true, "other actor cost passes")
    equal(native.checks, checks, "non-decrease and other actors need no Lua validation")
    parameter.sp = 0 -- A direct field mutation is outside the SetSP contract.
    local resets, reads, writes = parameter.resets, parameter.reads, parameter.flag_writes
    for i = 1, 100 do equal(service:try_begin_mounted_sp_session(session, i * 0.5), true) end
    equal(parameter.sp, 0, "periodic refill is removed")
    equal(parameter.resets, resets, "no periodic reset")
    equal(parameter.reads, reads, "no periodic SP read")
    equal(parameter.flag_writes, writes, "no periodic flag writes")
    equal(native.acquires, 1, "no periodic acquisition")
    equal(native:probes(), probes, "periodic guard is scalar-only")
    parameter.sp = 5000
    service:set_bp_state("DISMOUNTING", "test")
    equal(native.releases, 1, "state transition releases synchronously")
    equal(native:write(parameter, 4000), true, "first dismount cost passes")
    equal(service:restore_mounted_sp_session(session), true)
    equal(parameter.sp, 2750, "original SP restored after lease release")
    equal(parameter.bIsInfinitySP, false)
    equal(parameter.IsSPOverheat, false)
    equal(native.releases, 1, "restore release is idempotent")
    local old_lease = 41
    service.state, session.phase, session.token = "MOUNTED", "MOUNTED", "flight:mount:2"
    session.sp_attempts, session.sp_exhausted = 0, false
    session.sp_native_retired = nil
    equal(service:try_begin_mounted_sp_session(session, 0), true)
    equal(session.sp_native_lease, 42, "remount owns a fresh lease")
    equal(native.release(old_lease), false, "stale release cannot close new lease")
    equal(native:write(parameter, 0), false, "first remount cost is blocked")
    native:close()
end

do
    -- Party observations can return new Lua wrappers for the exact same
    -- native actors. Exercise the real preparation path: it must not replace
    -- the aliases acquired by the mounted SP lease or strand its restore.
    local service, session, parameter, root, native, _, ue = fixture()
    local original_zoe, original_player = service.zoe, service.player
    local original_snapshot, original_lease = session.sp_snapshot, session.sp_native_lease
    local controller = { address = "205", valid = true }
    service.user_enabled = true
    service.player_controller = controller
    service.player_interact_component = { address = "206", valid = true }
    service.partner_component = { address = "207", valid = true }
    service.partner_component_verified = true
    service.partner_component_deployment_active = true
    service.proxy_preload_attempt_generation = root.actor_generation
    function service:sync_recall_recovery_world_fault() return false end
    function service:is_partner_component_retry_deferred() return false end
    function service:can_mutate_partner_component() return true end
    function service:ensure_partner_coop_request_hook() end
    function service:is_zoe_available_for_session() return true end
    function service:clear_partner_component_retry() end
    for i = 1, 5 do
        local context = {
            zoe_actor = { address = original_zoe.address, valid = true },
            trainer = { address = original_player.address, valid = true },
            controller = controller, actor_generation = root.actor_generation,
            deployment_serial = root.deployment_serial,
        }
        equal(rawequal(context.zoe_actor, original_zoe), false)
        equal(rawequal(context.trainer, original_player), false)
        equal(service:is_same(context.zoe_actor, original_zoe), true)
        equal(service:is_same(context.trainer, original_player), true)
        local refreshed = service:ensure_partner_component(context)
        equal(refreshed.ok, true)
        equal(refreshed.code, "partner_component_current")
        equal(rawequal(service.zoe, original_zoe), true,
            "same native Zoe observation preserves the leased Lua alias")
        equal(rawequal(service.player, original_player), true,
            "same native player observation preserves the leased Lua alias")
        local probes, calls = native:probes(), ue.calls
        equal(native:write(parameter, 0), false,
            "first cost after fresh observation remains blocked")
        equal(service:try_begin_mounted_sp_session(session, i * 0.5), true)
        equal(session.sp_snapshot, original_snapshot)
        equal(session.sp_native_lease, original_lease)
        equal(native.acquires, 1, "same actor observations do not renew the lease")
        equal(native:probes(), probes, "cost and periodic guard stay scalar-only")
        equal(ue.calls, calls, "fresh observation does not reintroduce SP polling")
    end
    service:set_bp_state("DISMOUNTING", "observation_refresh_test")
    equal(service:restore_mounted_sp_session(session), true,
        "same native wrapper refresh must not strand the original snapshot")
    equal(parameter.sp, 2750)
    equal(parameter.bIsInfinitySP, false)
    equal(parameter.IsSPOverheat, false)
    native:close()
end

for _, mutate in ipairs({
    function(service) service.mounted_session = {} end,
    function(service) service.state = "DISMOUNTING" end,
    function(_, session) session.phase = "DISMOUNTING" end,
    function(_, _, _, root) root.runtime_generation = 9 end,
    function(_, _, _, root) root.actor_generation = 9 end,
    function(_, _, _, root) root.deployment_serial = 9 end,
    function(_, _, _, root) root.map_transition_serial = 9 end,
    function(_, _, _, root) root.map_loading = true end,
    function(_, _, _, root) root.active = false end,
    function(service) service.active = false end,
    function(service) service.finish_session_in_progress = true end,
    function(service) service.session_token = "new-flight" end,
    function(service) service.zoe = {} end,
    function(service) service.zoe_parameter = {} end,
    function(service) service.player = {} end,
    function(service) service.rider_component = {} end,
    function(service) service.ride_marker = {} end,
    function(_, session) session.sp_native_enabled = false end,
}) do
    local service, session, parameter, root, native, _, ue = fixture()
    local calls, probes = ue.calls, native:probes()
    mutate(service, session, parameter, root)
    equal(native:write(parameter, 4500), true, "stale cached pointer cannot approve a cost")
    equal(parameter.sp, 4500)
    equal(ue.calls, calls)
    equal(native:probes(), probes, "stale validation touches no UObject")
    native:close()
end

do
    local service, session, parameter, _, native, _, ue = fixture({ no_api = true, defer = true })
    for i = 0, 3 do equal(service:try_begin_mounted_sp_session(session, i * 0.1), false) end
    equal(ue.calls, 0, "missing native API does not read or write SP")
    equal(parameter.bIsInfinitySP, false)
    native:install()
    equal(service:try_begin_mounted_sp_session(session, 0.5), true, "late native readiness retried")
    equal(native:write(parameter, 0), false)
    native:close()
end

do
    local service, session, parameter, _, native = fixture({ defer = true })
    native.acquire_result = 0
    for i = 0, 3 do equal(service:try_begin_mounted_sp_session(session, i * 0.1), false) end
    equal(parameter.reads, 1, "acquire retries preserve first snapshot")
    equal(parameter.resets, 1, "acquire retries do not refill SP")
    equal(session.sp_snapshot.sp.Value, 2750)
    native.acquire_result = nil
    equal(service:try_begin_mounted_sp_session(session, 0.5), true)
    native:close()
end

for _, invalid_ack in ipairs({ -1, 0.5, "41", false, math.huge }) do
    local service, session, _, _, native = fixture({ defer = true })
    native.acquire_result = invalid_ack
    equal(service:try_begin_mounted_sp_session(session, 0), false,
        "invalid native acknowledgment cannot grant readiness")
    equal(session.sp_ready, nil)
    equal(session.sp_native_lease, nil)
    equal(service:validate_mounted_sp_lease(101, 41), false)
    native:close()
end

do
    local service, session, parameter, _, native, _, ue = fixture({ defer = true })
    rawset(_G, VALIDATE, nil)
    equal(service:try_begin_mounted_sp_session(session, 0), false,
        "native acquire requires registered validation callback")
    equal(ue.calls, 0)
    equal(native.acquires, 0)
    equal(parameter.resets, 0)
    native:close()
end

do
    local service, session, parameter, _, native, logger = fixture({ defer = true })
    native.acquire_throw = true
    for i = 0, 5 do service:try_begin_mounted_sp_session(session, i * 0.5) end
    equal(session.sp_exhausted, true, "initial retries are bounded")
    equal(parameter.sp, 2750, "failed startup restores original SP")
    equal(parameter.bIsInfinitySP, false)
    local warnings = 0
    for _, event in ipairs(logger.events) do if event.level == "WARN" then warnings = warnings + 1 end end
    equal(warnings, 1, "unavailable bridge logs once")
    local acquires = native.acquires
    for i = 1, 20 do service:try_begin_mounted_sp_session(session, 4 + i) end
    equal(native.acquires, acquires, "exhausted mount does not retry forever")
    native:close()
end

do
    local service, session, parameter, _, native = fixture()
    native.release_throw = true
    equal(service:release_mounted_sp_lease(session), false)
    equal(native:write(parameter, 0), true, "release failure still disables Lua permission")
    equal(service.root.helicopter.sp_native_release_failures, 1)
    equal(service:try_begin_mounted_sp_session(session, 0.5), false,
        "retired lease cannot reopen on the next combat check")
    equal(native.acquires, 1)
    native:close()
end

do
    local service, session, _, root, native = fixture({ defer = true })
    native.on_acquire = function() root.map_loading = true end
    equal(service:try_begin_mounted_sp_session(session, 0), false)
    equal(native.releases, 1, "reentrant acquire is immediately released")
    equal(native.lease, nil)
    equal(session.sp_native_lease, nil, "stale acquisition never publishes")
    native:close()
end

do
    local service, session, parameter, root, native = fixture()
    native.release_throw = true
    root.map_loading = true
    service.is_map_loading_retirement = function() return true end
    service.map_session_references_retired = true
    service.map_session_retirement_epoch = root.map_retirement_epoch
    local probes = native:probes()
    equal(service:retire_map_loading_session_references("test"), true)
    equal(native:probes(), probes, "map release dereferences no retired wrapper")
    equal(service:validate_mounted_sp_lease(101, 41), false)
    equal(service:restore_mounted_sp_session(session), false, "map restore avoids old UObject")
    equal(parameter.sets, 0)
    native:close()
end

for _, boundary in ipairs({ "recall", "map", "finish", "force", "clear", "passengers" }) do
    local service, session, _, root, native = fixture()
    local probes = native:probes()
    if boundary == "recall" then
        equal(service:retire_recalled_deployment("test"), true)
    elseif boundary == "map" then
        root.map_loading, root.map_retirement_active = true, true
        root.map_retirement_epoch = root.map_transition_serial
        equal(service:retire_map_loading_session_references("test"), true)
    elseif boundary == "finish" then
        service.finish_session_owned = function() return false end
        equal(service:finish_session("test"), false)
    elseif boundary == "force" then
        service.restore_passengers = function() return false end
        equal(service:force_teardown("test"), false)
    elseif boundary == "clear" then
        service.force_teardown = function() return false end
        equal(service:clear("test").ok, false)
    elseif boundary == "passengers" then
        service.is_native_getoff_retry_fenced = function() return true end
        equal(service:restore_passengers("test"), false)
    end
    equal(native.releases, 1, boundary .. " synchronously releases before pending cleanup")
    equal(native:probes(), probes, boundary .. " release crosses no UObject boundary")
    equal(service:validate_mounted_sp_lease(101, 41), false)
    equal(session.sp_native_retired, true)
    native:close()
end

do
    local service, session, _, _, native = fixture()
    local validate = rawget(_G, VALIDATE)
    equal(validate(101, session.sp_native_lease), true)
    equal(validate("101", session.sp_native_lease), false, "wrong pointer type refused")
    equal(validate(101, session.sp_native_lease + 1), false, "wrong lease refused")
    service.validate_mounted_sp_lease = function() error("validator failure") end
    equal(validate(101, 41), false, "callback failure passes native operation through")
    service.validate_mounted_sp_lease = HelicopterService.validate_mounted_sp_lease
    local replacement = function() return false end
    rawset(_G, VALIDATE, replacement)
    equal(native.counter:remove_native_bridge_callback().ok, true)
    equal(rawget(_G, VALIDATE), replacement, "callback removal preserves a newer owner")
    native:close()
end

print("P3_HELICOPTER_STAMINA PASS immediate_no_cost no_refill exact_parameter scalar_validation native_lease retry release_lifecycle")
