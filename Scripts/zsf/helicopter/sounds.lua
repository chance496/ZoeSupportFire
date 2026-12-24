-- Rotor, machine gun and boarding sounds.
local Result = require("zsf.result")
local Support = require("zsf.helicopter.support")
local unwrap = Support.unwrap

local Sounds = {}

local PROPELLER_EVENT_PACKAGE =
    "/Game/Pal/Sound/Events/SE/MapObject/OilRig/Helicopter/"
        .. "AKE_Helicopter_Propeller_Loop"
local PROPELLER_EVENT_NAME = "AKE_Helicopter_Propeller_Loop"
local PROPELLER_EVENT_OBJECT = PROPELLER_EVENT_PACKAGE
    .. "." .. PROPELLER_EVENT_NAME
local MACHINE_GUN_EVENT_ROOT =
    "/Game/Pal/Sound/Events/SE/Weapon/Gun/GatlingGun_and_MiniGun/"
local MACHINE_GUN_SOUND_EVENTS = {
    start = {
        package = MACHINE_GUN_EVENT_ROOT
            .. "AKE_GatlingGun_MiniGun_Shot",
        name = "AKE_GatlingGun_MiniGun_Shot",
    },
    loop = {
        package = MACHINE_GUN_EVENT_ROOT
            .. "AKE_GatlingGun_MiniGun_ShotLoop",
        name = "AKE_GatlingGun_MiniGun_ShotLoop",
    },
    stop = {
        package = MACHINE_GUN_EVENT_ROOT
            .. "AKE_GatlingGun_MiniGun_ShotEnd",
        name = "AKE_GatlingGun_MiniGun_ShotEnd",
    },
}

function Sounds:load_propeller_event()
    if self:is_valid(self.propeller_event) then
        return self.propeller_event
    end
    self.propeller_event = nil
    local found = self.ue:static_find(PROPELLER_EVENT_OBJECT)
    if found.ok and self:is_valid(found.value) then
        self.propeller_event = found.value
        return self.propeller_event
    end
    local loaded = self.ue:load_packaged_object(
        PROPELLER_EVENT_PACKAGE,
        PROPELLER_EVENT_NAME
    )
    if loaded.ok and self:is_valid(loaded.value) then
        self.propeller_event = loaded.value
        return self.propeller_event
    end
    local object = self:load_object(PROPELLER_EVENT_OBJECT)
    if self:is_valid(object) then
        self.propeller_event = object
        return self.propeller_event
    end
    return nil
end

function Sounds:start_propeller_sound(actor)
    if self:is_valid(self.propeller_actor)
        and self.propeller_playing_id ~= nil
        and self.propeller_playing_id ~= 0
    then
        return Result.ok(
            false,
            "propeller_already_playing",
            "helicopter_propeller_start"
        )
    end
    if not self:is_valid(actor) then
        self.root.helicopter.propeller_failures =
            self.root.helicopter.propeller_failures + 1
        return Result.err(
            "propeller_actor_unavailable",
            "the helicopter proxy is unavailable",
            "helicopter_propeller_start"
        )
    end
    local statics = self:ak_gameplay_statics_default()
    local event = self:load_propeller_event()
    if not self:is_valid(statics) or not self:is_valid(event) then
        self.root.helicopter.propeller_failures =
            self.root.helicopter.propeller_failures + 1
        return Result.err(
            "propeller_dependency_unavailable",
            PROPELLER_EVENT_OBJECT,
            "helicopter_propeller_start"
        )
    end
    local posted = self.ue:method(
        statics,
        "PostEvent",
        function(value)
            return tonumber(unwrap(value)) ~= nil
                    and tonumber(unwrap(value)) ~= 0,
                "Ak PostEvent returned an invalid playing id"
        end,
        event,
        actor,
        0,
        nil,
        true
    )
    if not posted.ok then
        self.root.helicopter.propeller_failures =
            self.root.helicopter.propeller_failures + 1
        return posted
    end
    self.propeller_actor = actor
    self.propeller_playing_id = tonumber(unwrap(posted.value))
    self.root.helicopter.propeller_starts =
        self.root.helicopter.propeller_starts + 1
    self.logger:emit("INFO", "helicopter_propeller_started", {
        event = PROPELLER_EVENT_OBJECT,
        playing_id = self.propeller_playing_id,
    })
    return Result.ok(
        self.propeller_playing_id,
        "propeller_started",
        "helicopter_propeller_start"
    )
end

function Sounds:stop_propeller_sound(reason)
    local actor = self.propeller_actor
    local was_playing = self.propeller_playing_id ~= nil
        and self.propeller_playing_id ~= 0
    local stopped = Result.ok(
        false,
        "propeller_not_playing",
        "helicopter_propeller_stop"
    )
    if was_playing and self:is_valid(actor) then
        local statics = self:ak_gameplay_statics_default()
        if self:is_valid(statics) then
            stopped = self.ue:method(statics, "StopActor", nil, actor)
        else
            stopped = Result.err(
                "propeller_stop_dependency_unavailable",
                "the game's sound functions were not found",
                "helicopter_propeller_stop"
            )
        end
        if stopped.ok then
            self.root.helicopter.propeller_stops =
                self.root.helicopter.propeller_stops + 1
        else
            self.root.helicopter.propeller_failures =
                self.root.helicopter.propeller_failures + 1
            self.logger:result("WARN", "helicopter_propeller_stop_failed", stopped, {
                reason = reason or "unspecified",
            })
        end
    end
    self.propeller_actor = nil
    self.propeller_playing_id = nil
    if was_playing then
        self.logger:emit("INFO", "helicopter_propeller_stopped", {
            reason = reason or "unspecified",
            stop_dispatched = stopped.ok == true,
        })
    end
    return stopped
end

function Sounds:load_machinegun_sound_event(kind)
    local spec = MACHINE_GUN_SOUND_EVENTS[kind]
    if type(spec) ~= "table" then
        return nil
    end
    local cached = self.mounted_machinegun_sound_events[kind]
    if self:is_valid(cached) then
        return cached
    end
    self.mounted_machinegun_sound_events[kind] = nil
    local object_path = spec.package .. "." .. spec.name
    local found = self.ue:static_find(object_path)
    if found.ok and self:is_valid(found.value) then
        self.mounted_machinegun_sound_events[kind] = found.value
        return found.value
    end
    local loaded = self.ue:load_packaged_object(spec.package, spec.name)
    if loaded.ok and self:is_valid(loaded.value) then
        self.mounted_machinegun_sound_events[kind] = loaded.value
        return loaded.value
    end
    local object = self:load_object(object_path)
    if self:is_valid(object) then
        self.mounted_machinegun_sound_events[kind] = object
        return object
    end
    return nil
end

function Sounds:post_machinegun_sound_event(kind, actor)
    local statics = self:ak_gameplay_statics_default()
    local event = self:load_machinegun_sound_event(kind)
    if not self:is_valid(statics)
        or not self:is_valid(event)
        or not self:is_valid(actor)
    then
        return Result.err(
            "machinegun_sound_dependency_unavailable",
            tostring(kind),
            "helicopter_machinegun_sound"
        )
    end
    return self.ue:method(
        statics,
        "PostEvent",
        function(value)
            return tonumber(unwrap(value)) ~= nil
                    and tonumber(unwrap(value)) ~= 0,
                "Ak PostEvent returned an invalid playing id"
        end,
        event,
        actor,
        0,
        nil,
        true
    )
end

function Sounds:start_machinegun_sound()
    if self.mounted_machinegun_sound_playing == true then
        return Result.ok(
            false,
            "machinegun_sound_already_playing",
            "helicopter_machinegun_sound"
        )
    end
    local actor = self.controller_actor
    if not self:is_valid(actor) then
        return Result.err(
            "machinegun_sound_actor_unavailable",
            "helicopter proxy is unavailable",
            "helicopter_machinegun_sound"
        )
    end
    -- The stock Minigun sound slot starts with Shot and sustains ShotLoop.
    -- ShotEnd is posted on release; never call StopActor here because the same
    -- proxy also owns the independent helicopter propeller loop.
    local onset = self:post_machinegun_sound_event("start", actor)
    local loop = self:post_machinegun_sound_event("loop", actor)
    if not loop.ok then
        self.logger:result(
            "WARN",
            "helicopter_machinegun_sound_start_failed",
            loop,
            { onset_ok = onset.ok }
        )
        return loop
    end
    self.mounted_machinegun_sound_actor = actor
    self.mounted_machinegun_sound_playing = true
    self.mounted_machinegun_sound_playing_id =
        tonumber(unwrap(loop.value))
    self.logger:emit("INFO", "helicopter_machinegun_sound_started", {
        loop_event = MACHINE_GUN_SOUND_EVENTS.loop.name,
        onset_event = MACHINE_GUN_SOUND_EVENTS.start.name,
        onset_ok = onset.ok,
        playing_id = self.mounted_machinegun_sound_playing_id,
    })
    return loop
end

function Sounds:stop_machinegun_sound(reason)
    local was_playing = self.mounted_machinegun_sound_playing == true
    local actor = self.mounted_machinegun_sound_actor
    local stopped = Result.ok(
        false,
        "machinegun_sound_not_playing",
        "helicopter_machinegun_sound"
    )
    if was_playing and self:is_valid(actor) then
        stopped = self:post_machinegun_sound_event("stop", actor)
        if not stopped.ok then
            self.logger:result(
                "WARN",
                "helicopter_machinegun_sound_stop_failed",
                stopped,
                { reason = reason or "unspecified" }
            )
        end
    end
    self.mounted_machinegun_sound_actor = nil
    self.mounted_machinegun_sound_playing = false
    self.mounted_machinegun_sound_playing_id = nil
    if was_playing then
        self.logger:emit("INFO", "helicopter_machinegun_sound_stopped", {
            event = MACHINE_GUN_SOUND_EVENTS.stop.name,
            reason = reason or "unspecified",
            stop_dispatched = stopped.ok == true,
        })
    end
    return stopped
end

function Sounds:request_boarding_voice(mount_serial)
    self.root.helicopter.boarding_voice_requests =
        self.root.helicopter.boarding_voice_requests + 1
    if type(self.root.is_external_voice_active) == "function"
        and self.root:is_external_voice_active()
        and type(self.root.queue_voice_event) == "function"
    then
        return self.root:queue_voice_event(
            "helicopter_boarding",
            { mount_serial = mount_serial },
            "helicopter_boarding"
        )
    end
    local voice = self.root.voice_director_service
    if voice == nil
        or type(voice.request_helicopter_boarding) ~= "function"
    then
        self.root.helicopter.boarding_voice_deferred_missing_asset =
            self.root.helicopter.boarding_voice_deferred_missing_asset + 1
        return Result.ok(
            false,
            "boarding_voice_director_unavailable",
            "helicopter_boarding_voice"
        )
    end
    local requested = voice:request_helicopter_boarding(
        self.zoe,
        mount_serial
    )
    if requested.code == "voice_boarding_asset_pending" then
        self.root.helicopter.boarding_voice_deferred_missing_asset =
            self.root.helicopter.boarding_voice_deferred_missing_asset + 1
        self.logger:emit("INFO", "helicopter_boarding_voice_deferred", {
            mount_serial = mount_serial,
            reason = "user_audio_pending",
        })
    elseif not requested.ok then
        self.logger:result(
            "WARN",
            "helicopter_boarding_voice_request_failed",
            requested,
            { gameplay_continues = true, mount_serial = mount_serial }
        )
    end
    return requested
end

return Sounds
