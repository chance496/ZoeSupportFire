package.path = "./?.lua;./?/init.lua;" .. package.path

local Catalog = require("zsf.voice.catalog")
local UE = require("zsf.ue")
local VoiceDirector = require("zsf.voice.director")

local function assert_equal(actual, expected, message)
    if actual ~= expected then
        error((message or "values differ") .. ": expected="
            .. tostring(expected) .. " actual=" .. tostring(actual))
    end
end

local function assert_true(value, message)
    if value ~= true then
        error(message or "expected true")
    end
end

local next_address = 1000
local function valid_object(fields)
    local value = fields or {}
    value.valid = value.valid ~= false
    value.address = value.address or next_address
    next_address = next_address + 1
    function value:IsValid()
        return self.valid == true
    end
    function value:GetAddress()
        return self.address
    end
    return value
end

local now = 0.0
local spawn_calls = {}
local audio_components = {}

local attenuation = valid_object({
    path = Catalog.attenuation_object,
})
local facial_class = valid_object({ path = "/Script/Pal.PalFacialComponent" })
local region_overlap_function = valid_object({
    path = "/Script/Pal.PalRegionAreaTriggerBase:OnOverlap",
})
local gameplay_hook_functions = {
    ["/Script/Pal.PalFishingComponent:OnChangeRodState"] = valid_object(),
    ["/Script/Pal.PalCaptureJudgeObject:OnCaptureSuccess"] = valid_object(),
    ["/Script/Pal.PalCaptureJudgeObject:OnFailedByTest"] = valid_object(),
    ["/Script/Pal.PalCaptureJudgeObject:OnFailedByMP"] = valid_object(),
}
local facial = valid_object({ start_calls = 0, stop_calls = 0 })
function facial:StartNPCTalkMouth()
    self.start_calls = self.start_calls + 1
end
function facial:StopNPCTalkMouth()
    self.stop_calls = self.stop_calls + 1
end
local root_component = valid_object({ kind = "zoe_root" })
local zoe = valid_object({ RootComponent = root_component })
function zoe:K2_GetRootComponent()
    return self.RootComponent
end
function zoe:GetComponentByClass(class)
    if class == facial_class then
        return facial
    end
    return nil
end

local trainer = valid_object({
    location = { X = 0.0, Y = 0.0, Z = 100.0 },
    rotation = { Pitch = 0.0, Yaw = 0.0, Roll = 0.0 },
})
function trainer:GetFullName()
    return "BP_Player_C /Game/Pal/Maps/MainWorld5/MainWorld_5."
        .. "MainWorld_5:PersistentLevel.BP_Player_C_0"
end
function trainer:K2_GetActorLocation()
    return self.location
end
function trainer:K2_GetActorRotation()
    return self.rotation
end

local parameter = valid_object({
    hp_value = 1000000,
    max_hp = 1000,
})
function parameter:GetHP()
    return { Value = self.hp_value }
end
function parameter:GetMaxHP()
    return self.max_hp
end
function parameter:IsDead()
    return self.hp_value <= 0
end

local gameplay = valid_object()
function gameplay:SpawnSoundAttached(...)
    local arguments = table.pack(...)
    local audio = valid_object({ playing = false, stop_calls = 0 })
    function audio:IsPlaying()
        return self.playing == true
    end
    function audio:Stop()
        self.stop_calls = self.stop_calls + 1
        self.playing = false
    end
    spawn_calls[#spawn_calls + 1] = arguments
    audio_components[#audio_components + 1] = audio
    return audio
end

local sound_objects = {}
local unavailable_sound_paths = {}
local api = {}
function api.StaticFindObject(path)
    if path == "/Script/Engine.Default__GameplayStatics" then
        return gameplay
    end
    if path == "/Script/Pal.PalFacialComponent" then
        return facial_class
    end
    if path == region_overlap_function.path then
        return region_overlap_function
    end
    if gameplay_hook_functions[path] ~= nil then
        return gameplay_hook_functions[path]
    end
    if path == Catalog.attenuation_object then
        return attenuation
    end
    if path:find(Catalog.sound_root, 1, true) == 1 then
        if unavailable_sound_paths[path] == true then
            return nil
        end
        if sound_objects[path] == nil then
            sound_objects[path] = valid_object({ path = path })
        end
        return sound_objects[path]
    end
    return nil
end
function api.LoadAsset()
    return true
end
function api.FindOrAddFName(value)
    return value
end

local logs = {}
local logger = {}
function logger:emit(level, event, fields)
    logs[#logs + 1] = { level = level, event = event, fields = fields }
end
function logger:result(level, event, result, fields)
    logs[#logs + 1] = {
        level = level,
        event = event,
        fields = fields,
        result = result,
    }
end

local root = {
    active = true,
    actor_generation = 1,
    deployment_serial = 0,
    combat = { selected_target_address = nil },
    dodge_counter = { damage_callbacks = 0, rolls_started = 0 },
    missile_salvo = { salvo_serial = 0 },
    zoe = { deployment_active = false },
}
local registered_hooks = {}
local hooks = {}
function hooks:register_hook(key, path, before, after)
    registered_hooks[key] = {
        after = after,
        before = before,
        key = key,
        path = path,
    }
    return { ok = true, value = true }
end
local director = VoiceDirector.new(root, UE.new(api), logger, {
    clock = function() return now end,
    hooks = hooks,
    random = function() return 0.0 end,
})
local context = {
    trainer = trainer,
    zoe_actor = zoe,
    zoe_parameter = parameter,
}
root.observation_context = context
root.schedule_voice_observation = function()
    return { ok = true, value = true }
end

assert_equal(root.voice.event_count, 45, "voice catalog line count")
assert_equal(Catalog.region_rows.Tower_Grass.event, "region_rayne_tower",
    "Rayne tower uses the stock region row")
assert_equal(Catalog.region_rows.Tower_Forest.event, "region_pallover",
    "Free Pal Alliance tower uses the stock region row")
assert_equal(Catalog.region_rows.Preserve_001.event, "region_1st",
    "first sanctuary uses the stock region row")
assert_equal(Catalog.region_rows.Oilrig_001.once_key, "region_oil",
    "all oil facilities share one voice latch")
assert_true(director:start().ok, "voice director starts")
local registered_region_hook = registered_hooks.zsf_voice_region_overlap
assert_equal(registered_region_hook.path,
    "/Script/Pal.PalRegionAreaTriggerBase:OnOverlap",
    "stock region-name overlap boundary is hooked")
assert_equal(root.voice.gameplay_hook_state, "READY",
    "fishing and capture hooks are ready")

-- Baseline observations never speak. This prevents a load or fast-travel arrival
-- from being mistaken for a fresh summon or region entry.
assert_true(director:observe(context).ok, "recalled baseline observation")
assert_equal(#spawn_calls, 0, "baseline remains silent")

now = 1.0
root.zoe.deployment_active = true
assert_true(director:observe(context).ok, "summon observation")
assert_equal(#spawn_calls, 1, "summon speaks once")
assert_equal(
    spawn_calls[1][1].path,
    Catalog.sound_object("summon_01"),
    "summon sound path"
)
assert_equal(spawn_calls[1][2], root_component, "voice attaches to Zoe")
assert_equal(spawn_calls[1][3], "None", "voice uses the root attach point")
assert_equal(spawn_calls[1][6], 0, "voice keeps a relative offset")
assert_equal(spawn_calls[1][7], true, "voice stops with destroyed Zoe")
assert_equal(spawn_calls[1][8], 1.0, "the default volume is unchanged")
assert_equal(spawn_calls[1][11], attenuation, "3D attenuation is supplied")
assert_equal(spawn_calls[1][12], nil, "no concurrency override")
assert_equal(spawn_calls[1][13], true, "audio component auto-destroys")
assert_equal(facial.start_calls, 1, "summon starts Zoe's talk mouth")
assert_equal(root.voice.mouth_state, "TALKING", "mouth state is visible")

now = 7.0
director.volume = 0.3
root.combat.selected_target_address = "9001"
assert_true(director:observe(context).ok, "combat start observation")
assert_equal(#spawn_calls, 2, "combat start speaks")
assert_equal(spawn_calls[2][8], 0.3, "the next line uses the chosen volume")
assert_equal(spawn_calls[2][9], 1.0, "the volume does not change the pitch")
assert_equal(
    spawn_calls[2][1].path,
    Catalog.sound_object("combat_start_01"),
    "combat start line"
)
assert_equal(facial.stop_calls, 1, "completed audio closes Zoe's mouth")
assert_equal(facial.start_calls, 2, "next line restarts Zoe's talk mouth")

now = 13.0
root.missile_salvo.salvo_serial = 1
assert_true(director:observe(context).ok, "missile observation")
assert_equal(#spawn_calls, 3, "missile salvo speaks")
assert_equal(
    spawn_calls[3][1].path,
    Catalog.sound_object("missile_salvo_01"),
    "missile salvo line"
)

now = 19.0
root.dodge_counter.damage_callbacks = 1
root.dodge_counter.rolls_started = 1
assert_true(director:observe(context).ok, "dodge observation")
assert_equal(#spawn_calls, 4, "dodge counter speaks")
assert_equal(
    spawn_calls[4][1].path,
    Catalog.sound_object("dodge_counter_01"),
    "dodge takes priority over the same hit callback"
)

now = 25.0
root.dodge_counter.damage_callbacks = 2
assert_true(director:observe(context).ok, "hurt observation")
assert_equal(#spawn_calls, 5, "ordinary hurt speaks")
assert_equal(
    spawn_calls[5][1].path,
    Catalog.sound_object("hurt_01"),
    "hurt line"
)

now = 31.0
parameter.hp_value = 200000
assert_true(director:observe(context).ok, "low HP observation")
assert_equal(#spawn_calls, 6, "low HP threshold speaks")
assert_equal(
    spawn_calls[6][1].path,
    Catalog.sound_object("low_hp_01"),
    "low HP line"
)

-- Stock Ride clears the holder's deployed flag. A stock area-name overlap from
-- the moving helicopter must still preempt the active line and speak at once.
now = 37.0
local helicopter = valid_object({})
root.helicopter_service = {
    controller_actor = helicopter,
    player = trainer,
    state = "MOUNTED",
    zoe = zoe,
}
root.zoe.deployment_active = false
local mounted_context = {
    trainer = trainer,
    zoe_actor = nil,
    zoe_parameter = parameter,
}
root.observation_context = mounted_context
audio_components[#audio_components].playing = true
registered_region_hook.after({ AreaName = { Key = "Tower_Grass" } }, helicopter)
assert_equal(root.voice.queue_size, 1,
    "mounted region overlap queues the absolute-priority line")
assert_true(director:observe(mounted_context).ok,
    "mounted Rayne tower overlap is observed")
assert_equal(root.voice.region_interruptions, 1,
    "region entry interrupts the line already playing")
assert_equal(root.voice.zone_entries, 1, "region entry counted after playback")
assert_equal(#spawn_calls, 7, "mounted Rayne tower entry speaks")
assert_equal(
    spawn_calls[7][1].path,
    Catalog.sound_object("region_rayne_tower_03"),
    "mounted Rayne tower line"
)
assert_equal(root.voice.events_played.region_rayne_tower, 1,
    "Rayne line plays once")

now = 43.0
registered_region_hook.after({ AreaName = { Key = "Tower_Grass" } }, trainer)
assert_true(director:observe(mounted_context).ok,
    "repeated Rayne overlap is ignored")
assert_equal(#spawn_calls, 7, "one-time Rayne line never replays")

-- All three oil-rig rows share one latch. Entering another facility later must
-- not replay the common oil-facility recording.
now = 49.0
root.helicopter_service.state = "ABSENT"
root.zoe.deployment_active = true
root.observation_context = context
registered_region_hook.after({ AreaName = { Key = "Oilrig_001" } }, trainer)
assert_true(director:observe(context).ok, "first oil facility entry")
assert_equal(#spawn_calls, 8, "first oil facility speaks")
assert_equal(root.voice.events_played.region_oil, 1,
    "oil facility line plays once")
now = 55.0
registered_region_hook.after({ AreaName = { Key = "Oilrig_003" } }, trainer)
assert_equal(root.voice.queue_size, 0,
    "second oil facility does not enqueue a duplicate")
assert_equal(#spawn_calls, 8, "shared oil latch blocks every later facility")
assert_equal(root.voice.zone_entries, 2,
    "only successfully played regional lines are counted")

now = 61.0
root.zoe.deployment_active = false
local before_recall = #spawn_calls
local last_audio = audio_components[#audio_components]
local poison_calls = 0
local audio_is_valid = last_audio.IsValid
local audio_stop = last_audio.Stop
local facial_is_valid = facial.IsValid
local facial_stop = facial.StopNPCTalkMouth
last_audio.IsValid = function()
    poison_calls = poison_calls + 1
    error("recalled audio wrapper was probed")
end
last_audio.Stop = function()
    poison_calls = poison_calls + 1
    error("recalled audio wrapper was stopped")
end
facial.IsValid = function()
    poison_calls = poison_calls + 1
    error("recalled facial wrapper was probed")
end
facial.StopNPCTalkMouth = function()
    poison_calls = poison_calls + 1
    error("recalled facial wrapper was stopped")
end
local facial_stops_before_recall = facial.stop_calls
local recall_cancel_calls = 0
root.halt_voice_periodic = function()
    recall_cancel_calls = recall_cancel_calls + 1
    error("recall pre-hook entered native delayed-action cancellation")
end
root.deployment_serial = root.deployment_serial + 1
local recall_event = {
    active = false,
    deployment_serial = root.deployment_serial,
    is_zoe = true,
    route = "poison_recall_test",
}
assert_true(director:on_zoe_lifecycle_changing(recall_event).ok,
    "recall lifecycle pre-event")
assert_equal(director.current_audio, nil,
    "recall pre-event immediately drops audio wrapper")
assert_equal(director.current_facial, nil,
    "recall pre-event immediately drops facial wrapper")
assert_true(director:on_zoe_lifecycle_event(recall_event).ok,
    "recall lifecycle after-event")
last_audio.IsValid = audio_is_valid
last_audio.Stop = audio_stop
facial.IsValid = facial_is_valid
facial.StopNPCTalkMouth = facial_stop
assert_equal(#spawn_calls, before_recall, "unrecorded recall stays silent")
assert_equal(root.voice.last_event, "region_oil",
    "silent recall does not replace the last played event")
assert_equal(poison_calls, 0,
    "recall drops attached wrappers without any UObject method call")
assert_equal(recall_cancel_calls, 0,
    "recall listener leaves native action cancellation to the central after phase")
assert_equal(last_audio.stop_calls, 0,
    "recall never probes or stops the destroyed audio wrapper")
assert_equal(facial.start_calls, #spawn_calls,
    "every successful line starts the talk mouth")
assert_equal(facial.stop_calls, facial_stops_before_recall,
    "recall closes mouth state without probing the destroyed facial wrapper")
assert_equal(root.voice.mouth_state, "CLOSED", "recall leaves mouth closed")
assert_true(director:clear("test_complete").ok, "voice director clears")
assert_equal(last_audio.stop_calls, 0, "clear does not revisit recalled audio")
assert_equal(root.voice.state, "STOPPED", "voice state stops")

-- Mouth animation is presentation-only. An actor without PalFacialComponent
-- must still play its attached SoundWave and report the animation miss.
local silent_face_root = {
    actor_generation = 1,
    combat = { selected_target_address = nil },
    dodge_counter = { damage_callbacks = 0, rolls_started = 0 },
    missile_salvo = { salvo_serial = 0 },
    zoe = { deployment_active = false },
}
local no_facial_zoe = valid_object({ RootComponent = root_component })
function no_facial_zoe:K2_GetRootComponent()
    return self.RootComponent
end
function no_facial_zoe:GetComponentByClass()
    return nil
end
now = 2000.0
local no_facial_director = VoiceDirector.new(
    silent_face_root,
    UE.new(api),
    logger,
    {
        clock = function() return now end,
        random = function() return 0.0 end,
    }
)
local no_facial_context = {
    trainer = trainer,
    zoe_actor = no_facial_zoe,
    zoe_parameter = parameter,
}
assert_true(no_facial_director:start().ok, "no-facial director starts")
assert_true(no_facial_director:observe(no_facial_context).ok,
    "no-facial baseline observation")
now = 2001.0
silent_face_root.zoe.deployment_active = true
local before_no_facial = #spawn_calls
assert_true(no_facial_director:observe(no_facial_context).ok,
    "no-facial summon observation")
assert_equal(#spawn_calls, before_no_facial + 1,
    "missing facial component does not block audio")
assert_equal(silent_face_root.voice.plays, 1,
    "missing facial component still counts the line")
assert_equal(silent_face_root.voice.mouth_failures, 1,
    "missing facial component is recorded")
assert_true(no_facial_director:clear("no_facial_complete").ok,
    "no-facial director clears")

-- The release hot path is cache-only. A missing warmed object is skipped and
-- must never synchronously call LoadAsset or query AssetRegistryHelpers.
local directly_loaded_sound = valid_object({ path = "direct_load_sound" })
local direct_load_api = {}
local direct_load_calls = 0
function direct_load_api.StaticFindObject()
    return nil
end
function direct_load_api.LoadAsset(path)
    direct_load_calls = direct_load_calls + 1
    if path == Catalog.sound_package("summon_01") then
        return directly_loaded_sound
    end
    return nil
end
local direct_load_director = VoiceDirector.new(
    {},
    UE.new(direct_load_api),
    logger,
    {}
)
local direct_load_result = direct_load_director:get_sound("summon_01")
assert_equal(direct_load_result.ok, false,
    "an unwarmed SoundWave is reported not ready")
assert_equal(direct_load_result.code, "voice_asset_not_ready",
    "unwarmed SoundWave has a non-fatal cache miss")
assert_equal(direct_load_calls, 0,
    "voice playback never calls synchronous LoadAsset")

local registry_loaded_sound = valid_object({ path = "registry_sound" })
local registry_helpers = valid_object()
local registry_get_calls = 0
function registry_helpers:GetAsset(asset_data)
    registry_get_calls = registry_get_calls + 1
    if asset_data.PackageName == Catalog.sound_package("summon_02")
        and asset_data.AssetName == "SW_Zoe_summon_02"
    then
        return registry_loaded_sound
    end
    return nil
end
local registry_api = {}
function registry_api.StaticFindObject(path)
    if path == "/Script/AssetRegistry.Default__AssetRegistryHelpers" then
        return registry_helpers
    end
    return nil
end
function registry_api.FindOrAddFName(value)
    return value
end
function registry_api.LoadAsset()
    return nil
end
local registry_director = VoiceDirector.new({}, UE.new(registry_api), logger, {})
local registry_result = registry_director:get_sound("summon_02")
assert_equal(registry_result.ok, false,
    "Asset Registry is not used to load an unwarmed SoundWave")
assert_equal(registry_result.code, "voice_asset_not_ready",
    "registry SoundWave miss remains a cache miss")
assert_equal(registry_get_calls, 0,
    "SoundWave playback does not call AssetRegistryHelpers.GetAsset")

local registry_loaded_attenuation = valid_object({ path = "registry_attenuation" })
function registry_helpers:GetAsset(asset_data)
    if asset_data.PackageName
        == Catalog.sound_package("summon_02")
        and asset_data.AssetName == "SW_Zoe_summon_02"
    then
        return registry_loaded_sound
    end
    if asset_data.PackageName == Catalog.attenuation_package
        and asset_data.AssetName == "SA_ZoeVoice"
    then
        return registry_loaded_attenuation
    end
    return nil
end
local registry_attenuation_result = registry_director:get_attenuation()
assert_equal(registry_attenuation_result.ok, false,
    "Asset Registry is not used to load unwarmed attenuation")
assert_equal(registry_attenuation_result.code, "voice_asset_not_ready",
    "attenuation miss remains a cache miss")
assert_equal(registry_get_calls, 0,
    "attenuation playback does not call AssetRegistryHelpers.GetAsset")

local function fresh_timing_director(timestamp)
    now = timestamp
    local timing_root = {
        actor_generation = 7,
        deployment_serial = 1,
        combat = { selected_target_address = nil },
        dodge_counter = { damage_callbacks = 0, rolls_started = 0 },
        missile_salvo = { salvo_serial = 0 },
        zoe = { deployment_active = true },
    }
    local timing_director = VoiceDirector.new(
        timing_root,
        UE.new(api),
        logger,
        {
            clock = function() return now end,
            random = function() return 0.0 end,
        }
    )
    assert_true(timing_director:start().ok, "timing director starts")
    timing_director.last_deployed = true
    timing_director.last_actor = zoe
    return timing_director, timing_root
end

-- New ambient and gameplay lines use the same attached-audio path. Idle is
-- armed only after 15 stationary seconds, while fishing and capture are fed by
-- the exact native gameplay boundaries present in the current game build.
now = 3000.0
local event_root = {
    active = true,
    actor_generation = 12,
    deployment_serial = 1,
    combat = { selected_target_address = nil },
    dodge_counter = { damage_callbacks = 0, rolls_started = 0 },
    missile_salvo = { salvo_serial = 0 },
    zoe = { deployment_active = true },
}
local event_director = VoiceDirector.new(event_root, UE.new(api), logger, {
    clock = function() return now end,
    hooks = hooks,
    random = function() return 0.0 end,
})
event_root.observation_context = context
event_root.schedule_voice_observation = function()
    return { ok = true, value = true }
end
assert_true(event_director:start().ok, "gameplay event director starts")
event_director.last_deployed = true
event_director.last_actor = zoe
local before_new_events = #spawn_calls
assert_true(event_director:observe(context).ok, "idle baseline observed")
now = 3014.0
assert_true(event_director:observe(context).ok, "idle threshold not reached")
assert_equal(#spawn_calls, before_new_events,
    "stationary time below 15 seconds stays silent")
now = 3015.0
assert_true(event_director:observe(context).ok, "idle threshold reached")
assert_equal(spawn_calls[#spawn_calls][1].path,
    Catalog.sound_object("idle_01"), "15-second idle line")

event_director:stop_current("idle_test_complete")
local fishing_component = valid_object({})
function fishing_component:GetOwner()
    return trainer
end
now = 3022.0
registered_hooks.zsf_voice_fishing_state.after(fishing_component, 3)
assert_true(event_director:observe(context).ok, "fishing hook observed")
assert_equal(spawn_calls[#spawn_calls][1].path,
    Catalog.sound_object("fishing_start_01"), "fishing-start line")

event_director:stop_current("fishing_test_complete")
now = 3029.0
registered_hooks.zsf_voice_capture_success.after({}, zoe, {})
assert_true(event_director:observe(context).ok, "capture success observed")
assert_equal(spawn_calls[#spawn_calls][1].path,
    Catalog.sound_object("capture_success_01"), "capture-success line")

event_director:stop_current("capture_success_test_complete")
now = 3036.0
registered_hooks.zsf_voice_capture_fail_test.after({}, zoe, {})
registered_hooks.zsf_voice_capture_fail_mp.after({}, zoe, {})
assert_true(event_director:observe(context).ok, "capture failure observed")
assert_equal(spawn_calls[#spawn_calls][1].path,
    Catalog.sound_object("capture_fail_01"), "capture-failure line")
assert_equal(event_root.voice.gameplay_hook_events, 3,
    "duplicate failure routes collapse to one voice event")
event_director:stop_current("capture_failure_test_complete")
now = 3045.0
registered_hooks.zsf_voice_capture_success.after({}, zoe, {})
local stale_hook_drops = event_root.voice.dropped_stale
event_root.deployment_serial = event_root.deployment_serial + 1
event_director:clear_candidates()
event_director:observe_hook_events(now)
assert_equal(#event_director.candidates, 0,
    "hook event from an old deployment never becomes a candidate")
assert_equal(event_root.voice.dropped_stale, stale_hook_drops + 1,
    "old-deployment hook event is counted as stale")
assert_true(event_director:clear("gameplay_event_complete").ok,
    "gameplay event director clears")

-- A gameplay edge observed during another line is discarded immediately. It
-- must not wait for that audio component to finish and speak out of context.
local busy_director, busy_root = fresh_timing_director(2100.0)
local busy_audio = valid_object({ playing = true })
function busy_audio:IsPlaying()
    return self.playing
end
busy_director.current_audio = busy_audio
assert_true(busy_director:offer_event("hurt", now, {}).ok,
    "busy event is offered for same-observation arbitration")
local before_busy_drop = #spawn_calls
local busy_drop = busy_director:play_candidates(context, now)
assert_equal(busy_drop.code, "voice_audio_busy_dropped",
    "busy playback reports a dropped event")
assert_equal(#spawn_calls, before_busy_drop,
    "busy event never plays later")
assert_equal(#busy_director.candidates, 0,
    "busy candidate is not retained")
assert_equal(busy_root.voice.queue_size, 0,
    "compatibility queue metric remains zero")
assert_equal(busy_root.voice.dropped_busy, 1,
    "busy drop is counted")

-- The global spacing rule also skips the fresh edge instead of retaining it
-- until the spacing window ends.
local cooldown_director, cooldown_root = fresh_timing_director(2200.0)
cooldown_director.last_spoke_at = now - 0.1
assert_true(cooldown_director:offer_event("hurt", now, {}).ok,
    "cooldown event is offered for same-observation arbitration")
local cooldown_drop = cooldown_director:play_candidates(context, now)
assert_equal(cooldown_drop.code, "voice_global_cooldown_dropped",
    "global cooldown reports a dropped event")
assert_equal(#cooldown_director.candidates, 0,
    "cooldown candidate is not retained")
assert_equal(cooldown_root.voice.dropped_cooldown, 1,
    "cooldown drop is counted")

-- There is no cross-observation queue. A candidate that is not resolved in
-- the observation that created it is erased before the next observation.
local transient_director = fresh_timing_director(2300.0)
assert_true(transient_director:offer_event("hurt", now, {}).ok,
    "transient candidate is offered")
local before_transient_observe = #spawn_calls
assert_true(transient_director:observe(context).ok,
    "next observation clears foreign candidates")
assert_equal(#spawn_calls, before_transient_observe,
    "candidate from a previous observation never plays")
assert_equal(#transient_director.candidates, 0,
    "no candidate survives an observation boundary")

-- Even inside the one-second cap, state-changing events are revalidated just
-- before playback.
local state_director, state_root = fresh_timing_director(2400.0)
state_root.combat.selected_target_address = "target-A"
assert_true(state_director:offer_event("combat_start", now, {
    target_address = "target-A",
}).ok, "combat-start event is offered")
state_root.combat.selected_target_address = nil
local before_state_drop = #spawn_calls
assert_true(state_director:play_candidates(context, now).ok,
    "obsolete combat-start event is handled")
assert_equal(#spawn_calls, before_state_drop,
    "obsolete combat-start event remains silent")
assert_equal(state_root.voice.dropped_stale, 1,
    "state mismatch is counted as stale")

-- If several edges occur in one observation, priority chooses one line and
-- every lower-priority edge is discarded instead of becoming backlog.
local priority_director, priority_root = fresh_timing_director(2500.0)
assert_true(priority_director:offer_event("hurt", now, {}).ok,
    "lower-priority event is offered")
assert_true(priority_director:offer_event("dodge_counter", now, {}).ok,
    "higher-priority event is offered")
local before_priority_play = #spawn_calls
local priority_play = priority_director:play_candidates(context, now)
assert_true(priority_play.ok and priority_play.value ~= false,
    "highest-priority fresh event plays")
assert_equal(#spawn_calls, before_priority_play + 1,
    "only one same-tick event plays")
assert_equal(priority_root.voice.last_event, "dodge_counter",
    "highest-priority event wins")
assert_equal(priority_root.voice.dropped_superseded, 1,
    "lower-priority event is discarded")
assert_equal(#priority_director.candidates, 0,
    "same-observation arbitration leaves no retained state")
assert_equal(logs[#logs].fields.event_age_ms, 0,
    "played line reports zero event latency")

-- An exact event whose asynchronously requested SoundWave is not visible yet
-- is retained for at most five seconds. This is asset readiness recovery, not
-- a general-purpose voice backlog.
local pending_director, pending_root = fresh_timing_director(2550.0)
local pending_path = Catalog.sound_object("hurt_01")
unavailable_sound_paths[pending_path] = true
assert_true(pending_director:offer_event("hurt", now, {
    actor_generation = pending_root.actor_generation,
    requested_at = now,
}).ok, "asset-pending event is offered")
local pending_play = pending_director:play_candidates(context, now)
assert_equal(pending_play.code, "voice_asset_not_ready_skipped",
    "missing async asset defers the exact event")
assert_true(pending_director:has_pending_asset_work(),
    "missing async asset keeps one bounded retry")
assert_equal(pending_root.voice.asset_pending_retained, 1,
    "asset retry is counted once")
assert_equal(pending_root.voice.queue_size, 1,
    "only the exact pending event is queued")
now = 2554.0
unavailable_sound_paths[pending_path] = nil
local before_pending_retry = #spawn_calls
assert_true(pending_director:observe(context).ok,
    "asset-pending event retries after the SoundWave appears")
assert_equal(#spawn_calls, before_pending_retry + 1,
    "asset-pending event plays once within five seconds")
assert_equal(pending_root.voice.last_event, "hurt",
    "the original exact event is preserved")
assert_equal(pending_director:has_pending_asset_work(), false,
    "successful playback clears the bounded retry")

local expired_director, expired_root = fresh_timing_director(2560.0)
local expired_path = Catalog.sound_object("capture_success_01")
unavailable_sound_paths[expired_path] = true
assert_true(expired_director:offer_event("capture_success", now, {
    actor_generation = expired_root.actor_generation,
    requested_at = now,
}).ok, "expiring asset event is offered")
assert_equal(
    expired_director:play_candidates(context, now).code,
    "voice_asset_not_ready_skipped",
    "expiring asset event enters the bounded retry"
)
now = 2565.1
unavailable_sound_paths[expired_path] = nil
local before_expired_retry = #spawn_calls
assert_true(expired_director:observe(context).ok,
    "expired asset event is safely discarded")
assert_equal(#spawn_calls, before_expired_retry,
    "an event older than five seconds never plays")
assert_equal(expired_root.voice.asset_pending_expired, 1,
    "asset retry expiration is counted")
assert_equal(expired_director:has_pending_asset_work(), false,
    "expired asset retry leaves no polling work")

local generation_director, generation_root = fresh_timing_director(2570.0)
unavailable_sound_paths[pending_path] = true
assert_true(generation_director:offer_event("hurt", now, {
    actor_generation = generation_root.actor_generation,
    requested_at = now,
}).ok, "generation-bound asset event is offered")
assert_equal(
    generation_director:play_candidates(context, now).code,
    "voice_asset_not_ready_skipped",
    "generation-bound asset event enters the bounded retry"
)
generation_director.last_actor_generation = generation_root.actor_generation
generation_root.actor_generation = generation_root.actor_generation + 1
now = 2571.0
unavailable_sound_paths[pending_path] = nil
local before_generation_retry = #spawn_calls
assert_true(generation_director:observe(context).ok,
    "actor replacement invalidates the old asset event")
assert_equal(#spawn_calls, before_generation_retry,
    "an old actor generation never receives delayed speech")
assert_equal(generation_director:has_pending_asset_work(), false,
    "actor replacement clears pending asset work")

local boarding_director, boarding_root = fresh_timing_director(2580.0)
local boarding_path = Catalog.sound_object("helicopter_boarding_01")
unavailable_sound_paths[boarding_path] = true
assert_true(boarding_director:request_helicopter_boarding(zoe, 501).ok,
    "boarding request is retained independently of ambient polling")
boarding_root.helicopter_service = { state = "BOARDING", zoe = zoe }
boarding_root.zoe.deployment_active = false
assert_true(boarding_director:on_zoe_lifecycle_changing({
    active = false,
    deployment_serial = boarding_root.deployment_serial,
    is_zoe = true,
    ownership_transition = true,
}).ok, "Ride ownership edge preserves the boarding voice lifetime")
assert_true(boarding_director.priority_request ~= nil,
    "Ride ownership edge keeps the queued boarding request")
assert_equal(boarding_director.priority_request.deployment_serial,
    boarding_root.deployment_serial,
    "Ride ownership edge keeps boarding metadata on the same lifetime")
assert_true(boarding_director:observe(context).ok,
    "missing boarding asset defers without blocking Ride")
assert_true(boarding_director:has_pending_asset_work(),
    "missing boarding asset keeps the priority request alive")
now = 2585.1
unavailable_sound_paths[boarding_path] = nil
local before_expired_boarding = #spawn_calls
assert_true(boarding_director:observe(context).ok,
    "expired boarding request is discarded")
assert_equal(#spawn_calls, before_expired_boarding,
    "boarding speech never arrives after its five-second context window")
assert_equal(boarding_root.voice.asset_pending_expired, 1,
    "boarding asset timeout is counted")
assert_equal(boarding_director:has_pending_asset_work(), false,
    "expired boarding request stops exact-event polling")

-- A genuine recall while the service still says BOARDING is destructive.
-- The stale helicopter state must never exempt owner-attached voice wrappers
-- or queued work from the deployment fence.
local recalled_boarding_director, recalled_boarding_root =
    fresh_timing_director(2590.0)
recalled_boarding_root.helicopter_service = {
    state = "BOARDING",
    zoe = zoe,
}
assert_true(recalled_boarding_director:request_helicopter_boarding(
    zoe, 502
).ok, "second boarding request is queued")
recalled_boarding_root.zoe.deployment_active = false
recalled_boarding_root.deployment_serial =
    recalled_boarding_root.deployment_serial + 1
local true_recall = {
    active = false,
    deployment_serial = recalled_boarding_root.deployment_serial,
    is_zoe = true,
}
assert_true(recalled_boarding_director:on_zoe_lifecycle_changing(
    true_recall
).ok, "real boarding recall retires in the pre-listener")
assert_equal(recalled_boarding_director.priority_request, nil,
    "real boarding recall drops queued boarding work")
assert_equal(recalled_boarding_director:is_voice_available(), false,
    "stale BOARDING state cannot revive voice after real recall")
assert_true(recalled_boarding_director:on_zoe_lifecycle_event(
    true_recall
).ok, "real boarding recall stays retired in the after-listener")

-- Production event-only mode keeps only region discovery and helicopter
-- boarding. It installs no fishing/capture hooks and never synthesizes
-- summon, combat, HP or idle speech during an otherwise empty observation.
now = 2600.0
local event_only_root = {
    active = true,
    actor_generation = 20,
    combat = { selected_target_address = nil },
    dodge_counter = { damage_callbacks = 0, rolls_started = 0 },
    missile_salvo = { salvo_serial = 0 },
    zoe = { deployment_active = true },
}
local event_only_hooks = {}
local event_only_registry = {}
function event_only_registry:register_hook(key, path, before, after)
    event_only_hooks[key] = {
        after = after,
        before = before,
        path = path,
    }
    return { ok = true, value = true }
end
local event_wakes = {}
function event_only_root:schedule_voice_observation(delay_ms, exact_event)
    event_wakes[#event_wakes + 1] = {
        delay_ms = delay_ms,
        exact_event = exact_event,
    }
    return { ok = true, value = true }
end
event_only_root.observation_context = context
local event_only_director = VoiceDirector.new(
    event_only_root,
    UE.new(api),
    logger,
    {
        clock = function() return now end,
        event_only = true,
        hooks = event_only_registry,
        random = function() return 0.0 end,
    }
)
assert_true(event_only_director:start().ok,
    "event-only voice director starts")
assert_equal(event_only_root.voice.state, "EVENT_ONLY_READY",
    "event-only voice mode is visible")
assert_equal(event_only_root.voice.gameplay_hook_state,
    "DISABLED_EVENT_ONLY", "gameplay voice hooks stay disabled")
assert_true(event_only_hooks.zsf_voice_region_overlap ~= nil,
    "region discovery hook remains installed")
assert_equal(event_only_hooks.zsf_voice_fishing_state, nil,
    "fishing voice hook is not installed")
assert_equal(event_only_hooks.zsf_voice_capture_success, nil,
    "capture voice hook is not installed")

local before_event_only_idle = #spawn_calls
assert_true(event_only_director:observe(context).ok,
    "empty event-only observation succeeds")
assert_equal(#spawn_calls, before_event_only_idle,
    "event-only observation never speaks ambient or lifecycle lines")

assert_true(event_only_director:request_helicopter_boarding(zoe, 77).ok,
    "boarding event is accepted")
assert_equal(#event_wakes, 1, "boarding creates one immediate event wake")
assert_equal(event_wakes[1].delay_ms, 0,
    "boarding event wakes without a polling delay")
assert_equal(event_wakes[1].exact_event, true,
    "boarding wake bypasses only the event-only scheduler gate")
assert_true(event_only_director:observe(context).ok,
    "boarding event-only observation succeeds")
assert_equal(event_only_root.voice.last_event, "helicopter_boarding",
    "boarding remains an allowed event-only line")

event_only_director:stop_current("event_only_boarding_complete")
now = 2610.0
assert_true(event_only_director:queue_region_event("Tower_Grass", now).ok,
    "region event is accepted")
assert_equal(#event_wakes, 2, "region creates one immediate event wake")
assert_equal(event_wakes[2].exact_event, true,
    "region wake bypasses only the event-only scheduler gate")
assert_true(event_only_director:observe(context).ok,
    "region event-only observation succeeds")
assert_equal(event_only_root.voice.last_event, "region_rayne_tower",
    "region discovery remains an allowed event-only line")

-- Production runtime calls narrow observers: native events wake exact work,
-- HP/idle stay on the deployed-only ambient cadence, and combat end/taunts
-- own one-shot deadlines.
now = 4000.0
parameter.hp_value = 1000000
local split_root = {
    active = true,
    actor_generation = 30,
    combat = { selected_target_address = nil },
    dodge_counter = { damage_callbacks = 0, rolls_started = 0 },
    performance_metrics_enabled = true,
    missile_salvo = { salvo_serial = 0 },
    zoe = { deployment_active = true },
}
local split_wakes = {}
function split_root:schedule_voice_observation(delay_ms, exact_event, reason)
    split_wakes[#split_wakes + 1] = {
        delay_ms = delay_ms,
        exact_event = exact_event,
        reason = reason,
    }
    return { ok = true, value = true }
end
function split_root:schedule_voice_deadline(delay_ms, reason)
    split_wakes[#split_wakes + 1] = {
        deadline = true,
        delay_ms = delay_ms,
        reason = reason,
    }
    return { ok = true, value = true }
end
function split_root:halt_voice_deadline()
    return { ok = true, value = true }
end
split_root.observation_context = context
local split_director = VoiceDirector.new(
    split_root,
    UE.new(api),
    logger,
    {
        clock = function() return now end,
        hooks = hooks,
        random = function() return 0.0 end,
    }
)
assert_true(split_director:start().ok, "split voice director starts")
assert_true(split_director:initialize_context(context).ok,
    "split voice context initializes without speech")
local before_split = #spawn_calls
assert_true(split_director:queue_runtime_event("hurt", {
    damage_callbacks = 1,
}, "native_damage").ok, "native hurt event queues")
assert_equal(split_wakes[#split_wakes].exact_event, true,
    "native hurt creates an exact wake")
assert_true(split_director:observe_event(context).ok,
    "exact event observer succeeds")
assert_equal(#spawn_calls, before_split + 1,
    "exact event observer plays the hurt line")
assert_equal(split_root.voice.last_event, "hurt",
    "exact event observer never needs counter polling")

split_director:stop_current("split_hurt_complete")
now = 4006.0
split_root.combat.selected_target_address = "target-split"
assert_true(split_director:on_combat_target_changed(
    "target-split",
    nil,
    "native_target"
).ok, "combat start event queues from target edge")
assert_true(split_director:observe_event(context).ok,
    "combat-start exact observer succeeds")
assert_equal(split_root.voice.last_event, "combat_start",
    "combat start is event-driven")

split_director:stop_current("split_combat_start_complete")
now = 4012.0
split_root.combat.selected_target_address = nil
assert_true(split_director:on_combat_target_changed(
    nil,
    "target-split",
    "native_target_clear"
).ok, "combat end deadline schedules")
assert_true(split_wakes[#split_wakes].deadline == true,
    "combat end owns a one-shot deadline")
assert_equal(split_wakes[#split_wakes].delay_ms, 3000,
    "combat end keeps the three-second delay")
now = 4015.0
assert_true(split_director:observe_deadline(context).ok,
    "combat deadline observer succeeds")
assert_equal(split_root.voice.last_event, "combat_end",
    "combat end speaks only at its deadline")

split_director:stop_current("split_combat_end_complete")
now = 4021.0
split_director:reset_idle(
    now,
    split_director:trainer_idle_snapshot(context.trainer)
)
assert_true(split_director:observe_ambient(context).ok,
    "ambient HP baseline succeeds")
parameter.hp_value = 0
now = 4021.5
assert_true(split_director:observe_ambient(context).ok, "a knock-out is observed")
assert_equal(split_root.voice.last_event, "combat_end", "knocked out, she says nothing")
parameter.hp_value = 1000000
assert_true(split_director:observe_ambient(context).ok, "she is back")
parameter.hp_value = 200000
now = 4022.0
assert_true(split_director:observe_ambient(context).ok,
    "ambient low-HP edge succeeds")
assert_equal(split_root.voice.last_event, "low_hp",
    "ambient observer retains only HP/idle presentation")
assert_equal(split_root.voice.event_ticks, 2,
    "only exact callbacks count as event ticks")
assert_equal(split_root.voice.deadline_ticks, 1,
    "only the deadline callback counts as a deadline tick")
assert_equal(split_root.voice.ambient_ticks, 4,
    "only deployed HP/idle callbacks count as ambient ticks")
assert_true(split_director:clear("split_complete").ok,
    "split voice director clears")

print("p2_voice_director_test: PASS")
