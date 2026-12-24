-- Character parameters, SP and the combat context of a ride.
local Constants = require("zsf.helicopter.constants")
local Support = require("zsf.helicopter.support")
local CONFIG, STATES = Constants.CONFIG, Constants.STATES
local non_nil, unwrap = Support.non_nil, Support.unwrap

local CombatContext = {}

local PARAMETER_COMPONENT_CLASS =
    "/Script/Pal.PalCharacterParameterComponent"
-- Two seconds.
local FAILURES_BEFORE_REPORT = 5

local function copy_fixed_point(value)
    if value == nil then
        return nil
    end
    local ok, raw = pcall(function()
        return value.Value
    end)
    raw = ok and tonumber(raw) or nil
    if raw == nil then
        return nil
    end
    return { Value = raw }
end

function CombatContext:parameter(actor)
    return self:get_component(actor, PARAMETER_COMPONENT_CLASS)
end

function CombatContext:cached_parameter(actor, field)
    local cached = self[field]
    if self:is_valid(cached) then
        return cached
    end
    cached = self:parameter(actor)
    if self:is_valid(cached) then
        self[field] = cached
        return cached
    end
    self[field] = nil
    return nil
end

function CombatContext:is_mounted_sp_session_current(session, snapshot)
    -- Reject retirement by scalar identity before touching a retained UObject.
    if type(session) ~= "table" or self.mounted_session ~= session
        or self.active ~= true or self.root.active ~= true
        or self.root.map_loading == true or self.finish_session_in_progress == true
        or self.state ~= STATES.MOUNTED
        or session.phase ~= STATES.MOUNTED
        or session.runtime_generation ~= self.root.runtime_generation
        or session.actor_generation ~= self.root.actor_generation
        or session.deployment_serial ~= self:session_deployment()
        or session.owner_session_token ~= tostring(self.session_token)
    then
        return false
    end
    if snapshot ~= nil then
        -- These retained aliases were checked against the native session on
        -- acquisition. Compare Lua identities during the repeated reads so a
        -- healthy refresh does not resolve every rider/marker address again.
        return session.sp_snapshot == snapshot
            and snapshot.owner_root == self.root
            and snapshot.mount_token == session.token
            and snapshot.map_transition_serial == self.root.map_transition_serial
            and rawequal(snapshot.parameter, self.zoe_parameter)
            and rawequal(snapshot.zoe, self.zoe) and rawequal(snapshot.player, self.player)
            and rawequal(snapshot.rider, self.rider_component)
            and rawequal(snapshot.marker, self.ride_marker)
    end
    if session.zoe_address == nil
        or session.zoe_address ~= self:address(self.zoe)
        or session.player_address == nil
        or session.player_address ~= self:address(self.player)
        or session.rider_address == nil
        or session.rider_address ~= self:address(self.rider_component)
        or session.marker_address == nil
        or session.marker_address ~= self:address(self.ride_marker)
    then
        return false
    end
    return true
end

function CombatContext:validate_mounted_sp_lease(parameter_address, lease_id)
    -- Called only for a native decrease on the cached exact parameter. No
    -- UObject access, address lookup, SP read, or periodic refresh is needed.
    local session = self.mounted_session
    local snapshot = type(session) == "table" and session.sp_snapshot or nil
    return type(parameter_address) == "number" and type(lease_id) == "number"
        and snapshot ~= nil and session.sp_ready == true
        and session.sp_native_enabled == true
        and session.sp_native_lease == lease_id and lease_id > 0
        and snapshot.parameter_numeric_address == parameter_address
        and self:is_mounted_sp_session_current(session, snapshot)
end

function CombatContext:release_mounted_sp_lease(session)
    if type(session) ~= "table" then return true end
    local lease_id, release = session.sp_native_lease, session.sp_native_release
    -- Invalidate Lua permission before crossing the native boundary. Even a
    -- failed release leaves a cached native pointer unable to suppress costs.
    session.sp_native_enabled = false
    session.sp_native_retired = true
    session.sp_ready = false
    session.sp_native_lease = nil
    session.sp_native_release = nil
    if type(lease_id) ~= "number" or lease_id <= 0 then return true end
    local ok, released = false, false
    if type(release) == "function" then ok, released = pcall(release, lease_id) end
    local counter = ok and released == true and "sp_native_releases"
        or "sp_native_release_failures"
    self.root.helicopter[counter] = (self.root.helicopter[counter] or 0) + 1
    -- Recall and LoadMapPre require scalar-only cleanup: do not inspect a
    -- parameter, retry a native call, or emit a logger callback here.
    return ok and released == true
end

function CombatContext:begin_mounted_sp_session(session)
    local snapshot = type(session) == "table" and session.sp_snapshot or nil
    if not self:is_mounted_sp_session_current(session, snapshot) then return false end
    local acquire = rawget(_G, "ZSF_NativeMountedSPAcquireV1")
    local release = rawget(_G, "ZSF_NativeMountedSPReleaseV1")
    if type(acquire) ~= "function" or type(release) ~= "function"
        or type(rawget(_G, "ZSF_NativeMountedSPValidateV1")) ~= "function"
    then
        return false
    end
    if snapshot == nil then
        local parameter = self:cached_parameter(self.zoe, "zoe_parameter")
        if not self:is_valid(parameter)
            or not self:is_mounted_sp_session_current(session)
        then
            return false
        end
        local sp = self.ue:method(parameter, "GetSP", non_nil)
        if not self:is_mounted_sp_session_current(session)
            or parameter ~= self.zoe_parameter
        then
            return false
        end
        local address = self:address(parameter)
        local numeric_address = tonumber(address)
        snapshot = {
            parameter = parameter, parameter_address = address,
            parameter_numeric_address = numeric_address,
            owner_root = self.root, zoe = self.zoe, player = self.player,
            rider = self.rider_component, marker = self.ride_marker,
            mount_token = session.token,
            map_transition_serial = self.root.map_transition_serial,
            sp = sp.ok and copy_fixed_point(sp.value) or nil,
        }
        local flags = pcall(function()
            snapshot.infinity = unwrap(parameter.bIsInfinitySP)
            snapshot.overheat = unwrap(parameter.IsSPOverheat)
        end)
        if snapshot.sp == nil or not flags
            or numeric_address == nil or numeric_address <= 0
            or numeric_address % 1 ~= 0
            or type(snapshot.infinity) ~= "boolean"
            or type(snapshot.overheat) ~= "boolean"
            or not self:is_mounted_sp_session_current(session)
        then
            return false
        end
        session.sp_snapshot = snapshot
    end
    if not self:is_valid(snapshot.parameter)
        or self:address(snapshot.parameter) ~= snapshot.parameter_address
        or not self:is_mounted_sp_session_current(session, snapshot)
    then
        return false
    end
    if not session.sp_prepared then
        local parameter = snapshot.parameter
        local reset = self.ue:method(parameter, "ResetSP", nil)
        if not self:is_mounted_sp_session_current(session, snapshot) then return false end
        if not reset.ok then return false end
        local flags = pcall(function()
            parameter.bIsInfinitySP = true
            parameter.IsSPOverheat = false
        end)
        if not self:is_mounted_sp_session_current(session, snapshot) then return false end
        if not flags then return false end
        session.sp_prepared = true
    end
    local acquired, lease_id = pcall(acquire, snapshot.parameter_numeric_address)
    if not acquired or type(lease_id) ~= "number" or lease_id <= 0
        or lease_id % 1 ~= 0
    then
        return false
    end
    if not self:is_mounted_sp_session_current(session, snapshot) then
        -- Acquisition can reenter a retirement callback. The returned token
        -- must be closed without publishing it into a replacement session.
        pcall(release, lease_id)
        return false
    end
    session.sp_native_lease = lease_id
    session.sp_native_release = release
    session.sp_native_enabled = true
    session.sp_ready = true
    return true
end

function CombatContext:restore_mounted_sp_session(session)
    self:release_mounted_sp_lease(session)
    local snapshot = type(session) == "table" and session.sp_snapshot or nil
    if type(snapshot) ~= "table" then
        return true
    end
    session.sp_snapshot = nil
    session.sp_prepared = nil
    local function current()
        return snapshot.owner_root == self.root
            and self.mounted_session == session
            and self.root.map_loading ~= true
            and session.runtime_generation == self.root.runtime_generation
            and session.actor_generation == self.root.actor_generation
            and session.owner_session_token == tostring(self.session_token)
            and snapshot.map_transition_serial == self.root.map_transition_serial
            and rawequal(snapshot.zoe, self.zoe)
            and rawequal(snapshot.parameter, self.zoe_parameter)
    end
    if not current() then return false end
    if not self:is_valid(snapshot.parameter)
        or snapshot.parameter_address ~= self:address(snapshot.parameter)
    then
        return false
    end
    local restored_sp = self.ue:method(
        snapshot.parameter,
        "SetSP",
        nil,
        snapshot.sp
    )
    if not current() then return false end
    local restored_flags = pcall(function()
        snapshot.parameter.bIsInfinitySP = snapshot.infinity
        snapshot.parameter.IsSPOverheat = snapshot.overheat
    end)
    if not restored_sp.ok or not restored_flags then
        return false
    end
    return true
end

function CombatContext:try_begin_mounted_sp_session(session, now)
    local snapshot = type(session) == "table" and session.sp_snapshot or nil
    if not self:is_mounted_sp_session_current(session, snapshot) then
        self:release_mounted_sp_lease(session)
        return false
    end
    if session.sp_native_retired == true then return false end
    if session.sp_ready == true then
        -- This existing 0.5-second caller is now a scalar lifetime guard only.
        return snapshot ~= nil and self:validate_mounted_sp_lease(
            snapshot.parameter_numeric_address, session.sp_native_lease)
    end
    if session.sp_exhausted == true then
        return false
    end

    now = tonumber(now) or self:clock_now()
    session.sp_attempts = (session.sp_attempts or 0) + 1
    if self:begin_mounted_sp_session(session) then
        session.sp_ready = true
        self.logger:emit("INFO", "helicopter_mounted_sp_ready", {
            attempts = session.sp_attempts,
            gameplay_continues = true,
            native_lease = session.sp_native_lease,
            parameter_address = session.sp_snapshot.parameter_numeric_address,
        })
        return true
    end

    local deadline = tonumber(session.sp_deadline) or now
    local retry_allowed = session.sp_attempts
            < CONFIG.mounted_combat_context_attempt_limit
        and now < deadline
    if retry_allowed then
        return false
    end

    session.sp_exhausted = true
    self:restore_mounted_sp_session(session)
    self.logger:emit("WARN", "helicopter_mounted_sp_unavailable", {
        attempts = session.sp_attempts,
        gameplay_continues = true,
    })
    return false
end

-- Twice a second during a ride: the weapons of both stay blocked, Zoe's stamina stays full and the
-- helicopter's gun stays in place. What is missing is tried again; the ride goes on without it.
function CombatContext:try_prepare_mounted_combat_context(now)
    local session = self.mounted_session
    if self.state ~= STATES.MOUNTED
        or type(session) ~= "table"
        or session.phase ~= STATES.MOUNTED
    then
        return false
    end
    self.next_mounted_combat_context_refresh_at = now
        + CONFIG.mounted_combat_context_refresh_seconds
    self:try_begin_mounted_sp_session(session, now)
    local player_blocked = self:block_weapon("player", "ride")
    local zoe_blocked = self:block_weapon("zoe", "ride")
    if self.mounted_session ~= session then
        return false
    end
    local gun_ready, route = self:ensure_mounted_machinegun_component()
    local aimed = session.combat_context_ready == true and route == "machinegun_component_reused"
    local ready = player_blocked and zoe_blocked and gun_ready
        and (aimed or self:update_mounted_machinegun_aim() == true)
    if not ready then
        session.combat_context_failures = (session.combat_context_failures or 0) + 1
        if session.combat_context_failures == FAILURES_BEFORE_REPORT then
            self.logger:emit("WARN", "helicopter_mounted_combat_unavailable", {
                gameplay_continues = true,
                gun = route,
                player_weapon_blocked = player_blocked,
                zoe_weapon_blocked = zoe_blocked,
            })
        end
    elseif not aimed then
        self.logger:emit("INFO", "helicopter_mounted_combat_ready", {
            component_address = self:address(self.mounted_machinegun_component),
            recovered = (session.combat_context_failures or 0) >= FAILURES_BEFORE_REPORT,
        })
    end
    if ready then
        session.combat_context_failures = 0
    end
    session.combat_context_ready = ready
    return ready
end

function CombatContext:read_hp_raw(parameter)
    if not self:is_valid(parameter) then
        return nil
    end
    local ok, hp = pcall(function()
        return parameter:GetHP()
    end)
    if not ok or hp == nil then
        return nil
    end
    local numeric = tonumber(hp)
    if numeric ~= nil then
        return numeric
    end
    local member_ok, member = pcall(function()
        return hp.Value
    end)
    return member_ok and tonumber(member) or nil
end

function CombatContext:is_session_active()
    return self.state ~= STATES.ABSENT
        and self.state ~= STATES.DESTROYED
end

return CombatContext
