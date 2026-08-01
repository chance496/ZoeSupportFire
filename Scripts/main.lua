local PREFIX = "[ZoeSupportFire]"

local PAL_UTILITY_CLASS = "/Script/Pal.PalUtility"
local GAMEPLAY_STATICS_CLASS = "/Script/Engine.GameplayStatics"
local PARTNER_SKILL_NAME_FUNCTION =
    "/Script/Pal.PalUIUtility:GetPartnerSkillName"
local PARTNER_SKILL_DISPLAY_NAME = "헬기 탑승 요청"
local CHARACTER_PARAMETER_COMPONENT_CLASS =
    "/Script/Pal.PalCharacterParameterComponent"
local INDIVIDUAL_CHARACTER_PARAMETER_CLASS =
    "/Script/Pal.PalIndividualCharacterParameter"
local PARTNER_SKILL_PARAMETER_COMPONENT_CLASS =
    "/Script/Pal.PalPartnerSkillParameterComponent"
local SHOOTER_COMPONENT_CLASS =
    "/Script/Pal.PalShooterComponent"
local OTOMO_HOLDER_COMPONENT_CLASS =
    "/Game/Pal/Blueprint/Component/OtomoHolder/"
        .. "BP_OtomoPalHolderComponent."
        .. "BP_OtomoPalHolderComponent_C"
local COMBAT_HELICOPTER_CLASS =
    "/Game/Pal/Blueprint/Character/Machine/CombatHeli/"
        .. "BP_CombatHeli.BP_CombatHeli_C"
local COMBAT_HELICOPTER_SKELETAL_MESH =
    "/Game/Pal/Model/Other/AttackHelicopter/"
        .. "SK_AttackHelicopter.SK_AttackHelicopter"
local COMBAT_HELICOPTER_ANIMATION =
    "/Game/Pal/Model/Other/AttackHelicopter/"
        .. "AS_AttackHelicopter.AS_AttackHelicopter"
local ONE_HAND_GLIDE_IDLE_MONTAGE =
    "/Game/Pal/Animation/Character/Player/Female/"
        .. "AM_Player_Female_OneHandGlide_Idle."
        .. "AM_Player_Female_OneHandGlide_Idle"
local ONE_HAND_GLIDE_IDLE_SEQUENCE =
    "/Game/Pal/Animation/Character/Player/Female/"
        .. "AS_Player_Female_OneHandGlide_Idle."
        .. "AS_Player_Female_OneHandGlide_Idle"
local SAFE_HELICOPTER_ROCKET_CLASS =
    "/Game/Pal/Blueprint/Weapon/Bullet/"
        .. "BP_RocketBullet.BP_RocketBullet_C"
local WEAPON_THROW_OBJECT = 1
local WEAPON_ASSAULT_RIFLE = 3
local WEAPON_SHOTGUN = 4
local WEAPON_SNIPER_RIFLE = 5
local WEAPON_ROCKET_LAUNCHER = 6

local SHOTGUN_MAX_DISTANCE = 1100.0
local SNIPER_MIN_DISTANCE = 4200.0
local GRENADE_MIN_DISTANCE = 1300.0
local GRENADE_MAX_DISTANCE = 2700.0
local GRENADE_SAFE_DISTANCE = 900.0
local MISSILE_MIN_DISTANCE = 1500.0
local MISSILE_MAX_DISTANCE = 6500.0
local MISSILE_SAFE_DISTANCE = 1200.0
local AI_COMMAND_INTERVAL = 0.8
local AI_REENGAGE_INTERVAL = 1.5
local AI_APPROACH_INTERVAL = 1.0
local AI_APPROACH_DISTANCE = 4800.0
local AI_TARGET_MEMORY_SECONDS = 2
local MISSILE_COOLDOWN = 24
local ASSAULT_BURST_ROUNDS = 17
local ASSAULT_BURST_FALLBACK_MS = 1900
local ASSAULT_RELOAD_MS = 2600
local DODGE_COOLDOWN = 5.5
local DODGE_MIN_DISTANCE = 700.0
local DODGE_MAX_DISTANCE = 3600.0
local DODGE_DISTANCE = 650.0
local DODGE_DURATION_MS = 800
local HELICOPTER_REAR_OFFSET = 1100.0
local HELICOPTER_HEIGHT = 1250.0
local HELICOPTER_PRESENTATION_SETTLE_TIME = 1.5
local HELICOPTER_MISSILE_INTERVAL = 7
local HELICOPTER_MISSILE_BURST_MS = 1600
local HELICOPTER_ROCKET_SAFE_DISTANCE = 1100.0
local FLIGHT = {
    COMBAT_END_GRACE = 6,
    ENTRY_DISTANCE = 6500.0,
    ENTRY_HEIGHT = 2200.0,
    ENTRY_SPEED = 2600.0,
    SUPPORT_SPEED = 850.0,
    DEPARTURE_DISTANCE = 9000.0,
    DEPARTURE_HEIGHT = 3000.0,
    BOARDING_HEIGHT = 900.0,
    BOARDING_SPEED = 1900.0,
    SPEED = 1350.0,
    BOOST_MULTIPLIER = 1.85,
    VERTICAL_SPEED = 850.0,
    ACCEL_RESPONSE = 3.0,
    BRAKE_RESPONSE = 5.5,
    TURN_RESPONSE = 4.2,
    TILT_RESPONSE = 3.5,
    MAX_FORWARD_TILT = 10.0,
    MAX_SIDE_TILT = 12.0,
    ARRIVAL_SLOW_DISTANCE = 1100.0,
    MOTION_INTERVAL_MS = 50,
    MOTION_DELTA = 0.05,
    F_HOLD_CONFIRM_MS = 650,
    F_HOLD_MIN_SECONDS = 0.45,
    F_HOLD_DEDUP_SECONDS = 0.8,
    ACTOR_PITCH = 0.0,
    PLAYER_MOVEMENT_MODE = 3,
    PLAYER_CUSTOM_MOVEMENT_MODE = 0,
    PASSENGER_OFFSET = {X = 0.0, Y = 0.0, Z = -80.0},
    CAMERA_OFFSET = {X = -2100.0, Y = 0.0, Z = 720.0},
    AIM_CAMERA_OFFSET = {X = -1250.0, Y = 0.0, Z = 360.0},
    CAMERA_FOV = 82.0,
    AIM_CAMERA_FOV = 58.0,
    CAMERA_MIN_PITCH = -28.0,
    CAMERA_MAX_PITCH = 18.0,
    BOARDING_FLASH_AT = 0.55,
    BOARDING_FINISH_AT = 0.85,
    MISSILE_COOLDOWN = 3
}
local PARTY_SCAN_INTERVAL = 1
local INSTALLED_IDLE_SCAN_INTERVAL_MS = 250
local DORMANT_SCAN_INTERVAL_MS = 500
local STARTUP_RETRY_INTERVAL_MS = 1000
local ZOE_AUTO_REVIVE_DELAY = 2
local VISIBLE_STATE_REFRESH_INTERVAL = 10

local HELICOPTER_FRONT_GUN_PROPERTY =
    "BP_CombatHeliRpidWeaponComponent_FrontMG"
local HELICOPTER_WING_MISSILE_PROPERTY =
    "BP_CombatHeliRpidWeaponComponent_WingMiso"
local HELICOPTER_BOMBER_PROPERTY =
    "BP_CombatHeliRpidWeaponComponent_Bomber"
local HELICOPTER_WEAPON_PROPERTIES = {
    HELICOPTER_FRONT_GUN_PROPERTY,
    HELICOPTER_WING_MISSILE_PROPERTY,
    HELICOPTER_BOMBER_PROPERTY
}
local HELICOPTER_HIDDEN_COMPONENTS = {
    "CombatHeli_HeliBody",
    "CombatHeli_Gun",
    "CollisionCylinder",
    "PalBodyPartsBox",
    "PalBodyPartsBox1",
    "PalBodyPartsBox2",
    "PalBodyPartsBox3",
    "PalBodyPartsCapsule2",
    "PalBodyPartsCapsule3"
}
local HELICOPTER_PHYSICS_COMPONENTS = {
    "CollisionCylinder",
    "CharacterMesh0",
    "CombatHeli_HeliBody",
    "CombatHeli_Gun",
    "PalBodyPartsBox",
    "PalBodyPartsBox1",
    "PalBodyPartsBox2",
    "PalBodyPartsBox3",
    "PalBodyPartsCapsule2",
    "PalBodyPartsCapsule3"
}

local previous_runtime = rawget(_G, "ZoeSupportFireRuntime")
if type(previous_runtime) == "table" then
    if type(previous_runtime.teardown_all) == "function" then
        pcall(previous_runtime.teardown_all)
    end
    previous_runtime.active = false
    if type(CancelDelayedAction) == "function" then
        for _, handle_name in ipairs({"scan_handle", "retry_handle"}) do
            local handle = previous_runtime[handle_name]
            if type(handle) == "number" then
                pcall(function()
                    CancelDelayedAction(handle)
                end)
            end
        end
    end
    if type(UnregisterHook) == "function"
        and type(previous_runtime.hooks) == "table"
    then
        for _, hook in ipairs(previous_runtime.hooks) do
            pcall(function()
                UnregisterHook(hook.path, hook.pre, hook.post)
            end)
        end
    end
end

local runtime_state = {
    active = true,
    generation = type(previous_runtime) == "table"
        and (previous_runtime.generation or 0) + 1
        or 1,
    hooks = {}
}
_G.ZoeSupportFireRuntime = runtime_state

local function runtime_is_active()
    return runtime_state.active == true
        and rawget(_G, "ZoeSupportFireRuntime") == runtime_state
end

local installed_zoes = {}
local scanner_started = false
local class_cache = {}
local asset_cache = {}
local cdo_cache = {}
local cached_pal_utility = nil
local cached_trainer = nil
local cached_holder = nil
local last_party_scan = 0
local partner_skill_hold_hook_registered = false
local partner_skill_hold_fallback_registered = false
local partner_skill_hold_fallback_pending = false
local partner_skill_name_hook_registered = false
local partner_skill_name_override_logged = false
local grass_boss_character_name = nil
local mounted_input_flag_name = nil
local ue_helpers = nil
local restore_player_from_helicopter_mount = nil
-- Reuse one out-parameter table only for the rare actor-transform fallback.
-- Never pass it through the 20 Hz helicopter motion path: FHitResult contains
-- weak UObject members that this UE4SS build cannot safely marshal back.
local transform_hit_result = {}
-- UE4SS keeps native callback references outside Lua's normal ownership.
-- Retain every asynchronous callback for the lifetime of the mod so Lua GC
-- cannot turn a later key/timer dispatch into "Ref was not function".
local persistent_callbacks = {}
persistent_callbacks.input_key_cache = {}
_G.ZoeSupportFirePersistentCallbacks = persistent_callbacks

pcall(function()
    ue_helpers = require("UEHelpers")
end)

local function log(message)
    print(string.format("%s %s\n", PREFIX, message))
end

local function is_valid(object)
    if object == nil then
        return false
    end

    local ok, valid = pcall(function()
        return object:IsValid()
    end)
    return ok and valid
end

local function get_cached_class(class_path)
    local cached = class_cache[class_path]
    if is_valid(cached) then
        return cached
    end

    local class = StaticFindObject(class_path)
    if is_valid(class) then
        class_cache[class_path] = class
        return class
    end
    return nil
end

local function get_loadable_class(class_path)
    local class = get_cached_class(class_path)
    if is_valid(class) then
        return class
    end

    pcall(function()
        if type(LoadAsset) == "function" then
            LoadAsset(class_path)
        end
    end)
    return get_cached_class(class_path)
end

local function get_loadable_asset(asset_path)
    local cached = asset_cache[asset_path]
    if is_valid(cached) then
        return cached
    end

    local asset = StaticFindObject(asset_path)
    if not is_valid(asset) then
        pcall(function()
            if type(LoadAsset) == "function" then
                LoadAsset(asset_path)
            end
        end)
        asset = StaticFindObject(asset_path)
    end
    if is_valid(asset) then
        asset_cache[asset_path] = asset
        return asset
    end
    return nil
end

local function get_pal_utility()
    if is_valid(cached_pal_utility) then
        return cached_pal_utility
    end

    local utility_class = get_cached_class(PAL_UTILITY_CLASS)
    if not is_valid(utility_class) then
        return nil
    end

    local utility = utility_class:GetCDO()
    if is_valid(utility) then
        cached_pal_utility = utility
        return utility
    end
    return nil
end

local function get_cdo(class_path)
    local cached = cdo_cache[class_path]
    if is_valid(cached) then
        return cached
    end

    local class = get_cached_class(class_path)
    if not is_valid(class) then
        return nil
    end

    local ok, cdo = pcall(function()
        return class:GetCDO()
    end)
    if ok and is_valid(cdo) then
        cdo_cache[class_path] = cdo
        return cdo
    end
    return nil
end

local function text_to_string(value)
    if value == nil then
        return "<nil>"
    end

    local ok, converted = pcall(function()
        return value:ToString()
    end)
    if ok then
        return tostring(converted)
    end
    return tostring(value)
end

local function unwrap_parameter(value)
    local ok, unwrapped = pcall(function()
        return value:get()
    end)
    if ok then
        return unwrapped
    end
    return value
end

local function get_mounted_input_flag_name()
    if mounted_input_flag_name == nil then
        pcall(function()
            mounted_input_flag_name = FName(
                "ZoeSupportFireMounted"
            )
        end)
    end
    return mounted_input_flag_name or "ZoeSupportFireMounted"
end

persistent_callbacks.get_input_key = function(key_name)
    local key = persistent_callbacks.input_key_cache[key_name]
    if key == nil then
        key = {KeyName = FName(key_name)}
        persistent_callbacks.input_key_cache[key_name] = key
    end
    return key
end

persistent_callbacks.is_input_key_down = function(controller, key_name)
    if not is_valid(controller) then
        return false
    end
    local down = false
    pcall(function()
        down = controller:IsInputKeyDown(
            persistent_callbacks.get_input_key(key_name)
        ) == true
    end)
    return down
end

persistent_callbacks.was_input_key_just_pressed = function(
    controller,
    key_name
)
    if not is_valid(controller) then
        return false
    end
    local pressed = false
    pcall(function()
        pressed = controller:WasInputKeyJustPressed(
            persistent_callbacks.get_input_key(key_name)
        ) == true
    end)
    return pressed
end

local function is_grass_boss_character_id(character_id)
    if text_to_string(character_id) == "GrassBoss" then
        return true
    end

    if grass_boss_character_name == nil then
        pcall(function()
            grass_boss_character_name = FName("GrassBoss")
        end)
    end
    return grass_boss_character_name ~= nil
        and character_id == grass_boss_character_name
end

local function get_controller(actor)
    local ok, controller = pcall(function()
        return actor:GetController()
    end)
    if ok and is_valid(controller) then
        return controller
    end
    return nil
end

local function get_component(actor, class_path)
    local component_class = get_cached_class(class_path)
    if not is_valid(component_class) then
        return nil
    end

    local ok, component = pcall(function()
        return actor:GetComponentByClass(component_class)
    end)
    if ok and is_valid(component) then
        return component
    end
    return nil
end

local function get_character_parameter_component(actor)
    if not is_valid(actor) then
        return nil
    end

    local component = get_component(
        actor,
        CHARACTER_PARAMETER_COMPONENT_CLASS
    )
    if not is_valid(component) then
        pcall(function()
            component =
                actor:GetCharacterParameterComponent()
        end)
    end
    if not is_valid(component) then
        pcall(function()
            component = actor.CharacterParameterComponent
        end)
    end
    if is_valid(component) then
        return component
    end
    return nil
end

local function get_trainer(zoe)
    local utility = get_pal_utility()
    if is_valid(utility) then
        local ok, trainer = pcall(function()
            return utility:GetTrainerPlayer(zoe)
        end)
        if ok and is_valid(trainer) then
            cached_trainer = trainer
            return trainer
        end
    end

    if is_valid(cached_trainer) then
        return cached_trainer
    end

    local fallback = FindFirstOf("PalPlayerCharacter")
    if is_valid(fallback) then
        cached_trainer = fallback
        return fallback
    end
    return nil
end

local function copy_vector(vector)
    return {
        X = vector.X,
        Y = vector.Y,
        Z = vector.Z
    }
end

local function get_time_seconds()
    local world_context = cached_trainer
    if is_valid(world_context) then
        local gameplay_statics = get_cdo(GAMEPLAY_STATICS_CLASS)
        if is_valid(gameplay_statics) then
            local ok, seconds = pcall(function()
                return gameplay_statics:GetTimeSeconds(world_context)
            end)
            if ok and type(seconds) == "number" then
                return seconds
            end
        end
    end
    return os.time()
end

local function get_location(actor)
    if not is_valid(actor) then
        return nil
    end

    local ok, location = pcall(function()
        return actor:K2_GetActorLocation()
    end)
    if ok and location ~= nil then
        return copy_vector(location)
    end
    return nil
end

local function subtract_vector(a, b)
    return {
        X = a.X - b.X,
        Y = a.Y - b.Y,
        Z = a.Z - b.Z
    }
end

local function vector_length(vector)
    return math.sqrt(
        vector.X * vector.X
            + vector.Y * vector.Y
            + vector.Z * vector.Z
    )
end

local function distance_between(a, b)
    local a_location = get_location(a)
    local b_location = get_location(b)
    if a_location == nil or b_location == nil then
        return nil
    end
    return vector_length(subtract_vector(a_location, b_location))
end

local function normalized_direction(from_location, to_location)
    local direction = subtract_vector(to_location, from_location)
    local length = vector_length(direction)
    if length < 1.0 then
        return nil
    end

    return {
        X = direction.X / length,
        Y = direction.Y / length,
        Z = direction.Z / length
    }
end

local function add_vector(a, b)
    return {
        X = a.X + b.X,
        Y = a.Y + b.Y,
        Z = a.Z + b.Z
    }
end

local function scale_vector(vector, scalar)
    return {
        X = vector.X * scalar,
        Y = vector.Y * scalar,
        Z = vector.Z * scalar
    }
end

local function get_rotation(actor)
    if not is_valid(actor) then
        return nil
    end

    local rotation = nil
    pcall(function()
        rotation = actor:K2_GetActorRotation()
    end)
    if rotation == nil then
        return nil
    end
    return {
        Pitch = rotation.Pitch,
        Yaw = rotation.Yaw,
        Roll = rotation.Roll
    }
end

local function set_actor_transform(actor, location, rotation)
    if not is_valid(actor)
        or location == nil
        or rotation == nil
    then
        return false
    end

    local teleported_ok, teleported = pcall(function()
        return actor:K2_TeleportTo(location, rotation)
    end)
    if teleported_ok and teleported == true then
        return true
    end

    -- Some Pal actors reject K2_TeleportTo even though the call itself does
    -- not raise a Lua error.  Fall back to the regular actor transform path
    -- and preserve the native boolean result instead of mistaking pcall's
    -- success flag for a successful move.
    local moved_ok, moved = pcall(function()
        return actor:K2_SetActorLocationAndRotation(
            location,
            rotation,
            false,
            transform_hit_result,
            true
        )
    end)
    return moved_ok and moved == true
end

local function move_actor_toward(
    actor,
    destination,
    speed,
    delta_seconds,
    face_destination
)
    local location = get_location(actor)
    if location == nil or destination == nil then
        return nil
    end

    local offset = subtract_vector(destination, location)
    local distance = vector_length(offset)
    local next_location = copy_vector(destination)
    if distance > 1.0 then
        local step = math.min(distance, speed * delta_seconds)
        next_location = add_vector(
            location,
            scale_vector(offset, step / distance)
        )
    end

    local rotation = get_rotation(actor) or {
        Pitch = 0.0,
        Yaw = 0.0,
        Roll = 0.0
    }
    rotation.Pitch = face_destination
        and FLIGHT.ACTOR_PITCH
        or 0.0
    rotation.Roll = 0.0
    if face_destination
        and (math.abs(offset.X) > 1.0
            or math.abs(offset.Y) > 1.0)
    then
        rotation.Yaw = math.deg(math.atan(offset.Y, offset.X))
    end
    set_actor_transform(actor, next_location, rotation)
    return distance
end

local function rotate_local_offset(offset, yaw)
    local radians = math.rad(yaw or 0.0)
    local cosine = math.cos(radians)
    local sine = math.sin(radians)
    return {
        X = offset.X * cosine - offset.Y * sine,
        Y = offset.X * sine + offset.Y * cosine,
        Z = offset.Z
    }
end

persistent_callbacks.look_at_rotation = function(
    from_location,
    to_location
)
    local offset = subtract_vector(to_location, from_location)
    local planar = math.sqrt(
        offset.X * offset.X + offset.Y * offset.Y
    )
    return {
        Pitch = math.deg(math.atan(offset.Z, math.max(planar, 0.001))),
        Yaw = math.deg(math.atan(offset.Y, offset.X)),
        Roll = 0.0
    }
end

local function call_controller_event(controller, event_name, ...)
    local arguments = {...}
    return pcall(function()
        local event = controller[event_name]
        if event == nil then
            error(event_name .. " is unavailable")
        end
        return event(controller, table.unpack(arguments))
    end)
end

local function get_otomo_holder(trainer)
    if not is_valid(trainer) then
        return nil
    end

    if trainer == cached_trainer and is_valid(cached_holder) then
        return cached_holder
    end

    local player_controller = get_controller(trainer)
    if not is_valid(player_controller) then
        return nil
    end

    local holder = get_component(
        player_controller,
        OTOMO_HOLDER_COMPONENT_CLASS
    )
    if is_valid(holder) then
        cached_trainer = trainer
        cached_holder = holder
        return holder
    end
    return nil
end

local function apply_visible_native_state(zoe, trainer, restart_action)
    if not is_valid(zoe) then
        return false
    end

    local controller = get_controller(zoe)
    if not is_valid(controller) then
        return false
    end

    local parameter_component = get_component(
        zoe,
        CHARACTER_PARAMETER_COMPONENT_CLASS
    )
    if is_valid(parameter_component) then
        pcall(function()
            parameter_component:SetTrainer(trainer)
        end)
    end

    -- These are the same native state switches used when a party member is
    -- summoned normally.  Keeping the existing Zoe actor preserves her
    -- character movement, assault-rifle weapon system, aim offsets and
    -- shooting montages instead of imitating them with a flying funnel.
    pcall(function()
        zoe:SetActorHiddenInGame(false)
    end)
    pcall(function()
        zoe:SetActorEnableCollision(true)
    end)
    pcall(function()
        zoe:SetVisibleCharacterMesh(true)
    end)
    pcall(function()
        zoe:SetVisibleHandAttachMesh(true)
    end)
    pcall(function()
        zoe:SetActiveActorStayVisible(true)
    end)
    pcall(function()
        zoe:SetActiveActor(true)
    end)
    pcall(function()
        zoe:SetActiveCollisionMovement(true)
    end)
    pcall(function()
        zoe:SetOtomoCollisionProfile(true)
    end)

    call_controller_event(controller, "SetIsReturningFromFar", false)

    if restart_action then
        -- Trainer events rebuild the native companion action graph.  Repeating
        -- them every scan can interrupt combat and send Zoe back to the player,
        -- so only run them after a real summon, respawn, or actor replacement.
        call_controller_event(controller, "OnSetTrainer", trainer)
        call_controller_event(controller, "OnTrainer", trainer)
        call_controller_event(
            controller,
            "Play Otomo Default Composite Action"
        )
    end

    return true
end

local function ensure_zoe_partner_skill_component(
    state,
    zoe
)
    if not is_valid(zoe) then
        return false
    end
    local component = get_component(
        zoe,
        PARTNER_SKILL_PARAMETER_COMPONENT_CLASS
    )
    if not is_valid(component) then
        log(
            "Zoe native partner-skill component is missing; "
                .. "check ZoeSupportFire_Native.pak installation"
        )
        return false
    end

    local set_name_ok, set_name_error = pcall(function()
        component:SetName(FName("ZoeSupportFire"))
    end)
    if not set_name_ok then
        log(
            "Could not initialize Zoe native partner skill: "
                .. tostring(set_name_error)
        )
    end
    pcall(function()
        component:OnActivatedAsPartner()
    end)

    local has_active_skill = false
    local is_player_trigger = false
    local can_execute = false
    local restricted_by_items = false
    local skill_name = "<unavailable>"
    pcall(function()
        has_active_skill = component:IsExistActiveSkill()
    end)
    pcall(function()
        is_player_trigger = component:IsPlayerTrigger()
    end)
    pcall(function()
        can_execute = component:CanExec()
    end)
    if state ~= nil and is_valid(state.trainer) then
        pcall(function()
            restricted_by_items =
                component:IsRestrictedByItems(state.trainer)
        end)
    end
    pcall(function()
        skill_name = text_to_string(
            component:GetSkillName()
        )
    end)

    if state ~= nil then
        state.partner_skill_component = component
    end

    log(
        "Zoe native partner skill detected: name="
            .. skill_name
            .. ", active="
            .. tostring(has_active_skill)
            .. ", player-trigger="
            .. tostring(is_player_trigger)
            .. ", can-exec="
            .. tostring(can_execute)
            .. ", restricted="
            .. tostring(restricted_by_items)
    )

    return has_active_skill
        and is_player_trigger
end

local function refresh_zoe_partner_skill_ui(zoe)
    local function refresh_after(delay_ms)
        ExecuteWithDelay(delay_ms, function()
            ExecuteInGameThread(function()
                if not is_valid(zoe) then
                    return
                end

                local widgets = nil
                local find_ok = pcall(function()
                    widgets =
                        FindAllOf("WBP_PartnerSkillInfo_C")
                end)
                if not find_ok or type(widgets) ~= "table" then
                    return
                end

                local refreshed = 0
                for _, widget in pairs(widgets) do
                    if is_valid(widget) then
                        local activate_ok = pcall(function()
                            widget:OnActivateOtomo()
                        end)
                        local display_ok = pcall(function()
                            widget:SetupDisplay()
                        end)
                        if activate_ok or display_ok then
                            refreshed = refreshed + 1
                        end
                    end
                end
                if refreshed > 0 then
                    log(
                        "Partner-skill UI refreshed after Zoe summon: "
                            .. tostring(refreshed)
                    )
                end
            end)
        end)
    end

    -- The HUD receives the first Otomo activation event before this Lua mod
    -- finishes naming the native component.  Refresh twice during the short
    -- summon transition so the standard icon is available on the first call.
    refresh_after(120)
    refresh_after(650)
end

local function get_weapon_generator(zoe)
    local generator = nil
    pcall(function()
        generator = zoe.WeaponGenerator
    end)
    if is_valid(generator) then
        return generator
    end
    return nil
end

local function get_current_generated_weapon(generator)
    if not is_valid(generator) then
        return nil
    end

    local weapon = nil
    pcall(function()
        weapon = generator.WeaponActorBP
    end)
    if is_valid(weapon) then
        return weapon
    end
    return nil
end

local function is_battle_mode(zoe)
    local ok, battle_mode = pcall(function()
        return zoe:GetBattleMode()
    end)
    return ok and battle_mode == true
end

local function read_action_combat_context(action)
    if not is_valid(action) then
        return nil, nil
    end

    local target = nil
    local combat_module = nil
    pcall(function()
        target = action.TargetActor
    end)
    pcall(function()
        combat_module = action.CombatModule
    end)
    return target, combat_module
end

local function find_native_action_target(action)
    if not is_valid(action) then
        return nil
    end

    -- The native companion-follow action keeps track of enemies attacked by
    -- the trainer even while its combat child action is between transitions.
    -- Reading that target closes the idle gap where Zoe used to abandon a
    -- fight and run back to the player.
    local ok, target = pcall(function()
        return action:FindTrainerKillEnemy()
    end)
    if ok and is_valid(target) then
        return target
    end
    return nil
end

local function get_combat_context(zoe)
    local controller = get_controller(zoe)
    if not is_valid(controller) then
        return nil, nil
    end

    local action_component = nil
    pcall(function()
        action_component = controller:GetAIActionComponent()
    end)

    local target = nil
    local combat_module = nil
    if is_valid(action_component) then
        local current_action = nil
        local top_action = nil
        pcall(function()
            current_action = action_component:GetCurrentAction_BP()
        end)
        pcall(function()
            top_action =
                action_component:GetCurrentTopParentAction_BP()
        end)

        target, combat_module =
            read_action_combat_context(current_action)
        if not is_valid(target) then
            local top_target, top_module =
                read_action_combat_context(top_action)
            target = top_target
            if not is_valid(combat_module) then
                combat_module = top_module
            end
        end

        if not is_valid(target) then
            target = find_native_action_target(current_action)
        end
        if not is_valid(target) then
            target = find_native_action_target(top_action)
        end
    end

    if is_valid(combat_module) and not is_valid(target) then
        pcall(function()
            target = combat_module:GetTargetActor()
        end)
    end
    if not is_valid(target) then
        pcall(function()
            target = controller.R1AttackTarget
        end)
    end
    return target, combat_module
end

local function count_valid_targets(combat_module)
    if not is_valid(combat_module) then
        return 0
    end

    local targets = nil
    local ok = pcall(function()
        targets = combat_module:GetAllTargetActors()
    end)
    if not ok or targets == nil then
        return 0
    end

    local count = 0
    if type(targets) == "table" then
        for _, target in pairs(targets) do
            if is_valid(target) then
                count = count + 1
            end
        end
        return count
    end

    local length_ok, length = pcall(function()
        return #targets
    end)
    if length_ok and type(length) == "number" then
        for index = 1, length do
            local item_ok, target = pcall(function()
                return targets[index]
            end)
            if item_ok and is_valid(target) then
                count = count + 1
            end
        end
    end
    return count
end

local function get_state_actor(state)
    if state == nil or not is_valid(state.handle) then
        return nil
    end

    local ok, actor = pcall(function()
        return state.handle:TryGetIndividualActor()
    end)
    if ok and is_valid(actor) then
        return actor
    end
    return nil
end

local function get_actor_address(actor)
    if not is_valid(actor) then
        return nil
    end

    local ok, address = pcall(function()
        return actor:GetAddress()
    end)
    if ok then
        return address
    end
    return nil
end

local function generation_actor(state, expected_generation)
    if not runtime_is_active()
        or state == nil
        or state.generation ~= expected_generation
    then
        return nil
    end

    local actor = state.actor
    if is_valid(actor)
        and get_actor_address(actor) == state.actor_address
    then
        return actor
    end

    actor = get_state_actor(state)
    if not is_valid(actor)
        or get_actor_address(actor) ~= state.actor_address
    then
        return nil
    end
    return actor
end

local function is_forbidden_party_target(state, target_address)
    if state == nil or target_address == nil then
        return true
    end

    local trainer_address = get_actor_address(state.trainer)
    if target_address == trainer_address
        or target_address == state.actor_address
        or target_address == state.helicopter_address
    then
        return true
    end

    for _, party_state in pairs(installed_zoes) do
        if target_address == party_state.actor_address
            or target_address == party_state.helicopter_address
        then
            return true
        end
    end
    return false
end

local function is_live_target_reference(state, target)
    if state == nil or not is_valid(target) then
        return false
    end
    local target_address = get_actor_address(target)
    return target_address ~= nil
        and not is_forbidden_party_target(state, target_address)
end

local function is_safe_enemy_target(state, target)
    if not is_live_target_reference(state, target) then
        return false
    end

    local active_ok, active = pcall(function()
        return target:GetActiveActorFlag()
    end)
    if active_ok and active == false then
        return false
    end

    local parameter = get_character_parameter_component(target)
    if is_valid(parameter) then
        local dead_ok, dead = pcall(function()
            return parameter:IsDead()
        end)
        if dead_ok and dead == true then
            return false
        end
    end

    local utility = get_pal_utility()
    if is_valid(utility) and is_valid(state.trainer) then
        local friend_ok, friend = pcall(function()
            return utility:IsFriend(state.trainer, target)
        end)
        if friend_ok and friend == true then
            return false
        end

        local enemy_ok, enemy = pcall(function()
            return utility:IsEnemy(state.trainer, target)
        end)
        if enemy_ok and enemy == false then
            return false
        end
    end
    return true
end

local function remember_combat_target(
    state,
    target,
    combat_module,
    shared_target
)
    if not is_safe_enemy_target(state, target) then
        return nil, nil, false
    end
    state.remembered_target = target
    state.remembered_target_address = get_actor_address(target)
    -- Do not retain the action/combat module across ticks.  Those objects are
    -- transient during native action graph transitions; only the actor target
    -- is safe enough for the short loss-grace window.
    state.remembered_target_module = nil
    state.remembered_target_shared = shared_target == true
    state.remembered_target_at = get_time_seconds()
    return target, combat_module, shared_target == true
end

local function get_remembered_combat_target(state)
    local remembered_at = state and state.remembered_target_at or nil
    if type(remembered_at) ~= "number"
        or get_time_seconds() - remembered_at
            > AI_TARGET_MEMORY_SECONDS
        or not is_safe_enemy_target(state, state.remembered_target)
        or get_actor_address(state.remembered_target)
            ~= state.remembered_target_address
    then
        return nil, nil, false
    end
    return state.remembered_target,
        nil,
        state.remembered_target_shared == true
end

local function get_runtime_components(state, expected_generation)
    local actor = generation_actor(state, expected_generation)
    if not is_valid(actor) then
        return nil, nil, nil
    end

    if state.runtime_generation == expected_generation
        and is_valid(state.runtime_shooter)
        and is_valid(state.runtime_generator)
    then
        return actor, state.runtime_shooter, state.runtime_generator
    end

    local shooter = get_component(actor, SHOOTER_COMPONENT_CLASS)
    local generator = get_weapon_generator(actor)
    if not is_valid(shooter) or not is_valid(generator) then
        return actor, nil, nil
    end
    state.runtime_generation = expected_generation
    state.runtime_shooter = shooter
    state.runtime_generator = generator
    return actor, shooter, generator
end

local function initialize_tactical_state(state)
    local actor = get_state_actor(state)
    if not is_valid(actor) then
        return false
    end

    state.actor = actor
    state.actor_address = get_actor_address(actor)
    state.generation = (state.generation or 0) + 1
    state.runtime_generation = nil
    state.runtime_shooter = nil
    state.runtime_generator = nil
    state.controller = get_controller(actor)
    state.current_weapon_type = nil
    state.weapon_switch_pending = false
    state.grenade_in_progress = false
    state.missile_in_progress = false
    state.fire_in_progress = false
    state.reload_in_progress = false
    state.dodge_in_progress = false
    state.remembered_target = nil
    state.remembered_target_address = nil
    state.remembered_target_module = nil
    state.remembered_target_shared = nil
    state.remembered_target_at = nil

    local now = get_time_seconds()
    state.last_weapon_change = now - 4
    state.last_grenade = state.last_grenade or (now - 30)
    state.last_missile =
        state.last_missile or (now - MISSILE_COOLDOWN)
    state.last_fire = now - 3
    state.last_attack_command = now - AI_COMMAND_INTERVAL
    state.last_forced_attack = now - AI_REENGAGE_INTERVAL
    state.last_approach_command = now - AI_APPROACH_INTERVAL
    state.last_dodge = now - DODGE_COOLDOWN
    state.dodge_side = state.dodge_side or 1
    state.idle_combat_cleared = false
    state.last_target_address = nil

    local _, shooter, generator =
        get_runtime_components(state, state.generation)
    local ready = is_valid(shooter) and is_valid(generator)
    if ready then
        log(
            "Neutral-safe tactical AI ready: accurate 17-round rifle "
                .. "bursts, reloads, evasive movement and explosives"
        )
    else
        log(
            "Tactical components are not ready; native Zoe AI "
                .. "will be retried without cached objects"
        )
    end
    return ready
end

local function get_shared_combat_context(state)
    local actor = generation_actor(state, state.generation)
    if not is_valid(actor) then
        return nil, nil, false
    end

    -- A support Zoe may only inherit a target that the party is already
    -- fighting.  Never scan nearby wild Pals and turn neutral actors hostile.
    local active_pal = nil
    if is_valid(state.holder) then
        pcall(function()
            active_pal = state.holder:TryGetSpawnedOtomo()
        end)
    end
    if is_valid(active_pal)
        and get_actor_address(active_pal) ~= state.actor_address
        and is_battle_mode(active_pal)
    then
        local shared_target, shared_module =
            get_combat_context(active_pal)
        if is_safe_enemy_target(state, shared_target) then
            return remember_combat_target(
                state,
                shared_target,
                shared_module,
                true
            )
        end
    end

    local trainer_target, trainer_module =
        get_combat_context(state.trainer)
    if is_safe_enemy_target(state, trainer_target) then
        return remember_combat_target(
            state,
            trainer_target,
            trainer_module,
            true
        )
    end

    local target, combat_module = get_combat_context(actor)
    if is_battle_mode(actor) and is_safe_enemy_target(state, target) then
        return remember_combat_target(
            state,
            target,
            combat_module,
            false
        )
    end
    return get_remembered_combat_target(state)
end

local function get_helicopter_weapon(helicopter, property_name)
    if not is_valid(helicopter) then
        return nil
    end

    local weapon = nil
    pcall(function()
        weapon = helicopter[property_name]
    end)
    if is_valid(weapon) then
        return weapon
    end
    return nil
end

local function get_cached_helicopter_weapon(
    state,
    property_name,
    cache_name
)
    if state == nil then
        return nil
    end

    local weapon = state[cache_name]
    if is_valid(weapon) then
        return weapon
    end
    weapon = get_helicopter_weapon(state.helicopter, property_name)
    state[cache_name] = weapon
    return weapon
end

local function release_helicopter_weapons(helicopter)
    for _, property_name in ipairs(
        HELICOPTER_WEAPON_PROPERTIES
    ) do
        local weapon =
            get_helicopter_weapon(helicopter, property_name)
        if is_valid(weapon) then
            pcall(function()
                weapon:ReleaseTrigger()
            end)
        end
    end
end

local function suppress_helicopter_status_ui(state, helicopter)
    if state == nil
        or not is_valid(state.trainer)
        or not is_valid(helicopter)
    then
        return
    end

    -- BP_CombatHeli registers itself in the player's forced boss HP list
    -- when its proximity sphere overlaps the player.  A temporary partner
    -- support actor must never expose that hostile boss name, level or HP UI.
    pcall(function()
        state.trainer:UpdateForceHPGaugeList(
            helicopter,
            false
        )
    end)
    pcall(function()
        state.trainer:UpdateForceWarningLoupeList(
            helicopter,
            false,
            false
        )
    end)
end

local function clear_helicopter_state(state, destroy_actor, reason)
    if state == nil then
        return
    end
    if state.helicopter_clearing then
        return
    end
    state.helicopter_clearing = true

    if restore_player_from_helicopter_mount ~= nil
        and (
            state.helicopter_mode == "mounted"
            or state.helicopter_mode == "zoe_boarding"
            or state.helicopter_mode == "boarding_approach"
        )
    then
        restore_player_from_helicopter_mount(state, true)
    end

    local helicopter = state.helicopter
    if is_valid(helicopter) then
        suppress_helicopter_status_ui(state, helicopter)
        release_helicopter_weapons(helicopter)
        pcall(function()
            helicopter.TargetActor = nil
        end)
        if destroy_actor then
            pcall(function()
                helicopter:K2_DestroyActor()
            end)
        end
    end

    local had_helicopter = state.helicopter ~= nil
    state.helicopter = nil
    state.helicopter_address = nil
    state.helicopter_mode = nil
    state.helicopter_target = nil
    state.helicopter_aim_target_address = nil
    state.helicopter_last_combat_at = nil
    state.helicopter_departure_target = nil
    state.helicopter_departure_started_at = nil
    state.helicopter_boarding_progress = nil
    state.helicopter_boarding_anchor = nil
    state.helicopter_velocity = nil
    state.helicopter_smoothed_yaw = nil
    state.helicopter_visual_pitch = nil
    state.helicopter_visual_roll = nil
    state.helicopter_mesh_relative_rotation = nil
    state.helicopter_posture_write_failed = nil
    state.helicopter_stabilize_at = nil
    state.helicopter_stabilized = nil
    state.last_helicopter_missile = nil
    state.helicopter_level_synced = nil
    state.helicopter_reported_level = nil
    state.helicopter_level = nil
    state.helicopter_safe_rockets = nil
    state.helicopter_front_gun = nil
    state.helicopter_wing_missiles = nil
    state.mounted_primary_fire = false
    state.mounted_player_release_pending = false
    state.mounted_player_release_guard = false
    state.mounted_player_shooter = nil
    state.mounted_last_missile = nil
    state.mounted_aim_target = nil
    state.mounted_aim_target_refreshed_at = nil
    state.mounted_aiming = false
    state.mounted_boosting = false
    state.player_restore_location = nil
    state.player_restore_rotation = nil
    state.boarding_effects_started = false
    state.boarding_flash_started = false
    persistent_callbacks.destroy_mounted_camera(state)
    state.mounted_pose_instance = nil
    state.mounted_pose_montage = nil
    state.helicopter_missile_burst_id =
        (state.helicopter_missile_burst_id or 0) + 1
    state.helicopter_clearing = false
    if had_helicopter and reason ~= nil then
        log("Armed helicopter support ended: " .. reason)
    end
end

local function get_helicopter_station_location(actor, target)
    local actor_location = get_location(actor)
    if actor_location == nil then
        return nil
    end

    local station = copy_vector(actor_location)
    local rear_offset_applied = false
    local target_location = get_location(target)
    if target_location ~= nil then
        local x = target_location.X - actor_location.X
        local y = target_location.Y - actor_location.Y
        local planar_length = math.sqrt(x * x + y * y)
        if planar_length >= 1.0 then
            station.X =
                station.X
                    - (x / planar_length)
                        * HELICOPTER_REAR_OFFSET
            station.Y =
                station.Y
                    - (y / planar_length)
                        * HELICOPTER_REAR_OFFSET
            rear_offset_applied = true
        end
    end
    if not rear_offset_applied then
        local actor_rotation = nil
        pcall(function()
            actor_rotation = actor:K2_GetActorRotation()
        end)
        local yaw = actor_rotation and actor_rotation.Yaw or 0.0
        local yaw_radians = math.rad(yaw)
        station.X =
            station.X
                - math.cos(yaw_radians)
                    * HELICOPTER_REAR_OFFSET
        station.Y =
            station.Y
                - math.sin(yaw_radians)
                    * HELICOPTER_REAR_OFFSET
    end
    station.Z = station.Z + HELICOPTER_HEIGHT
    return station
end

local function get_view_yaw(actor)
    local yaw = nil
    local controller = get_controller(actor)
    if is_valid(controller) then
        pcall(function()
            yaw = controller:GetControlRotation().Yaw
        end)
    end
    if type(yaw) ~= "number" then
        local rotation = get_rotation(actor)
        yaw = rotation and rotation.Yaw or 0.0
    end
    return yaw
end

local function get_view_pitch(actor)
    local pitch = nil
    local controller = get_controller(actor)
    if is_valid(controller) then
        pcall(function()
            pitch = controller:GetControlRotation().Pitch
        end)
    end
    if type(pitch) ~= "number" then
        pitch = 0.0
    end
    pitch = ((pitch + 180.0) % 360.0) - 180.0
    return math.max(
        FLIGHT.CAMERA_MIN_PITCH,
        math.min(FLIGHT.CAMERA_MAX_PITCH, pitch)
    )
end

local function get_helicopter_entry_location(actor)
    local location = get_location(actor)
    if location == nil then
        return nil
    end

    local yaw = get_view_yaw(actor)
    local radians = math.rad(yaw)
    return {
        X = location.X
            - math.cos(radians) * FLIGHT.ENTRY_DISTANCE,
        Y = location.Y
            - math.sin(radians) * FLIGHT.ENTRY_DISTANCE,
        Z = location.Z + FLIGHT.ENTRY_HEIGHT
    }
end

local function get_helicopter_boarding_location(actor)
    local location = get_location(actor)
    if location == nil then
        return nil
    end
    location.Z = location.Z + FLIGHT.BOARDING_HEIGHT
    return location
end

local function get_playable_world(actor)
    local world = nil
    if is_valid(actor) then
        pcall(function()
            world = actor:GetWorld()
        end)
    end
    if not is_valid(world)
        and ue_helpers ~= nil
        and type(ue_helpers.GetWorld) == "function"
    then
        pcall(function()
            world = ue_helpers.GetWorld()
        end)
    end
    if is_valid(world) then
        return world
    end
    return nil
end

persistent_callbacks.set_character_hidden = function(actor, hidden)
    if not is_valid(actor) then
        return
    end
    pcall(function()
        actor:SetVisibleCharacterMesh(not hidden)
    end)
    pcall(function()
        actor:SetVisibleHandAttachMesh(not hidden)
    end)
    -- Human partners can omit one of the mesh helpers.  Keep the actor-level
    -- hide in its own protected call so a missing helper cannot leave an
    -- attached ride/NPC mesh visible below the helicopter.
    pcall(function()
        actor:SetActorHiddenInGame(hidden)
    end)

    -- GrassBoss is assembled from several scene components (including the
    -- companion/weapon visuals).  ActorHidden alone does not reliably reach
    -- every one of those components, so mirror the visibility state across
    -- the complete component tree and propagate it to attached children.
    local scene_component_class = get_cached_class(
        "/Script/Engine.SceneComponent"
    )
    if not is_valid(scene_component_class) then
        return
    end
    local ok, components = pcall(function()
        return actor:K2_GetComponentsByClass(scene_component_class)
    end)
    if not ok or components == nil then
        return
    end
    pcall(function()
        components:ForEach(function(_, component_parameter)
            local component = component_parameter
            pcall(function()
                component = component_parameter:get()
            end)
            if is_valid(component) then
                pcall(function()
                    component:SetHiddenInGame(hidden, true)
                end)
                pcall(function()
                    component:SetVisibility(not hidden, true)
                end)
            end
        end)
    end)
end

persistent_callbacks.set_return_to_ball_glow = function(actor, enabled)
    if not is_valid(actor) then
        return
    end
    local component = get_component(
        actor,
        "/Script/Pal.PalVisualEffectComponent"
    )
    if not is_valid(component) then
        return
    end
    pcall(function()
        if enabled then
            -- EPalVisualEffectID::ReturnToBallEmissive
            component:AddVisualEffect_Local(3, {FloatValues = {}})
        else
            component:RemoveVisualEffect_Local(3)
        end
    end)
end

persistent_callbacks.fade_player_camera = function(
    controller,
    from_alpha,
    to_alpha,
    duration, hold_when_finished)
    if not is_valid(controller) then
        return
    end
    local camera_manager = nil
    pcall(function()
        camera_manager = controller.PlayerCameraManager
    end)
    if not is_valid(camera_manager) then
        return
    end
    pcall(function()
        camera_manager:StartCameraFade(
            from_alpha,
            to_alpha,
            duration,
            {R = 1.0, G = 1.0, B = 1.0, A = 1.0},
            false,
            hold_when_finished == true
        )
    end)
end

persistent_callbacks.destroy_mounted_camera = function(state)
    if state == nil then
        return
    end
    if is_valid(state.mounted_camera) then
        pcall(function()
            state.mounted_camera:K2_DestroyActor()
        end)
    end
    state.mounted_camera = nil
    state.mounted_camera_component = nil
    state.mounted_camera_active = false
    state.mounted_camera_fov = nil
end

persistent_callbacks.ensure_mounted_camera = function(state)
    if state == nil
        or not is_valid(state.helicopter)
        or not is_valid(state.trainer)
    then
        return nil
    end
    if is_valid(state.mounted_camera) then
        return state.mounted_camera
    end

    local world = get_playable_world(state.trainer)
    local camera_class = get_cached_class("/Script/Engine.CameraActor")
    local helicopter_location = get_location(state.helicopter)
    if not is_valid(world)
        or not is_valid(camera_class)
        or helicopter_location == nil
    then
        return nil
    end

    local camera = nil
    pcall(function()
        camera = world:SpawnActor(
            camera_class,
            helicopter_location,
            {Pitch = 0.0, Yaw = 0.0, Roll = 0.0}
        )
    end)
    if not is_valid(camera) then
        return nil
    end
    state.mounted_camera = camera
    state.mounted_camera_component = get_component(
        camera,
        "/Script/Engine.CameraComponent"
    )
    return camera
end

persistent_callbacks.update_mounted_camera = function(
    state,
    yaw,
    pitch,
    aiming
)
    local camera = persistent_callbacks.ensure_mounted_camera(state)
    local helicopter_location = get_location(state.helicopter)
    if not is_valid(camera) or helicopter_location == nil then
        return false
    end

    local offset = aiming
        and FLIGHT.AIM_CAMERA_OFFSET
        or FLIGHT.CAMERA_OFFSET
    local camera_location = add_vector(
        helicopter_location,
        rotate_local_offset(offset, yaw)
    )
    set_actor_transform(
        camera,
        camera_location,
        {
            Pitch = pitch or 0.0,
            Yaw = yaw or 0.0,
            Roll = 0.0
        }
    )

    local desired_fov = aiming
        and FLIGHT.AIM_CAMERA_FOV
        or FLIGHT.CAMERA_FOV
    if is_valid(state.mounted_camera_component)
        and state.mounted_camera_fov ~= desired_fov
    then
        local fov_applied = pcall(function()
            state.mounted_camera_component:SetFieldOfView(desired_fov)
        end)
        if fov_applied then
            state.mounted_camera_fov = desired_fov
        end
    end

    if not state.mounted_camera_active then
        local controller = get_controller(state.trainer)
        if is_valid(controller) then
            local switched = pcall(function()
                controller:SetViewTargetWithBlend(
                    camera,
                    0.25,
                    0,
                    0.0,
                    false
                )
            end)
            state.mounted_camera_active = switched == true
        end
    end
    return state.mounted_camera_active == true
end

local function get_zoe_level(state)
    local actor = generation_actor(state, state.generation)
    local zoe_parameter =
        get_character_parameter_component(actor)
    if not is_valid(zoe_parameter) then
        return nil
    end

    local zoe_level = nil
    pcall(function()
        zoe_level = zoe_parameter:GetLevel()
    end)
    if type(zoe_level) ~= "number" or zoe_level < 1 then
        return nil
    end
    return math.floor(zoe_level)
end

local function get_or_create_helicopter_individual_parameter(
    helicopter_parameter,
    helicopter
)
    if not is_valid(helicopter_parameter)
        or not is_valid(helicopter)
    then
        return nil
    end

    local helicopter_individual = nil
    pcall(function()
        helicopter_individual =
            helicopter_parameter:GetIndividualParameter()
    end)
    if is_valid(helicopter_individual) then
        return helicopter_individual
    end

    local individual_class = get_cached_class(
        INDIVIDUAL_CHARACTER_PARAMETER_CLASS
    )
    if not is_valid(individual_class)
        or type(StaticConstructObject) ~= "function"
    then
        return nil
    end

    pcall(function()
        helicopter_individual =
            StaticConstructObject(
                individual_class,
                helicopter
            )
    end)
    if not is_valid(helicopter_individual) then
        return nil
    end

    pcall(function()
        helicopter_individual.IndividualActor =
            helicopter
        helicopter_parameter.IndividualParameter =
            helicopter_individual
        helicopter_parameter:OnInitialize_AfterSetIndividualParameter(
            helicopter
        )
        helicopter_parameter:OnRep_IndividualParameter()
    end)
    return helicopter_individual
end

local function try_apply_helicopter_actor_level(
    helicopter_parameter,
    zoe_level,
    helicopter
)
    if not is_valid(helicopter_parameter)
        or type(zoe_level) ~= "number"
        or not is_valid(helicopter)
    then
        return false, nil
    end
    local helicopter_individual =
        get_or_create_helicopter_individual_parameter(
            helicopter_parameter,
            helicopter
        )
    if not is_valid(helicopter_individual) then
        return false, nil
    end

    local synchronized = pcall(function()
        -- A raw BP_CombatHeli spawn starts with an empty individual record.
        -- Set both replicated save copies as well as the transient override so
        -- every consumer (stats, UI and weapon scaling) sees Zoe's level.
        helicopter_individual.SaveParameter.Level =
            zoe_level
        helicopter_individual.SaveParameterMirror.Level =
            zoe_level
        helicopter_individual:SetOverrideLevel(
            zoe_level
        )
    end)
    if not synchronized then
        return false, nil
    end

    local reported_level = nil
    pcall(function()
        reported_level = helicopter_individual:GetLevel()
    end)
    if reported_level ~= zoe_level then
        pcall(function()
            helicopter_parameter:OnRep_IndividualParameter()
        end)
        pcall(function()
            reported_level =
                helicopter_individual:GetLevel()
        end)
    end
    return reported_level == zoe_level, reported_level
end

local function configure_helicopter_weapon_power(
    helicopter,
    zoe_level
)
    if not is_valid(helicopter)
        or type(zoe_level) ~= "number"
    then
        return false
    end

    local configured = false
    local safe_rockets_configured = false
    local front_gun = get_helicopter_weapon(
        helicopter,
        HELICOPTER_FRONT_GUN_PROPERTY
    )
    if is_valid(front_gun) then
        local ok = pcall(function()
            front_gun.Const_WeaponDamage =
                math.floor(40 + zoe_level * 5)
            front_gun.Const_BulletAngle = 0.35
        end)
        pcall(function()
            front_gun:SetComponentTickEnabled(true)
            front_gun:Activate(true)
        end)
        configured = configured or ok
    end

    local safe_rocket_class =
        get_loadable_class(SAFE_HELICOPTER_ROCKET_CLASS)
    local wing_missiles = get_helicopter_weapon(
        helicopter,
        HELICOPTER_WING_MISSILE_PROPERTY
    )
    if is_valid(wing_missiles)
        and is_valid(safe_rocket_class)
    then
        safe_rockets_configured = pcall(function()
            -- Never allow BP_HomingMissile_CombatHeli here.  That oil-rig
            -- projectile explicitly searches for player characters.
            wing_missiles:ReleaseTrigger()
            wing_missiles.Const_BulletClass =
                safe_rocket_class
        end)
        local ok = pcall(function()
            wing_missiles.Const_WeaponDamage =
                math.floor(350 + zoe_level * 35)
            wing_missiles.Const_BulletSpeed = 3600.0
            wing_missiles.Const_BulletAngle = 0.0
            wing_missiles.Const_ShootInterval = 0.45
            wing_missiles.Const_ShootingTime = 1.35
        end)
        configured =
            configured or (safe_rockets_configured and ok)
    end
    return configured, safe_rockets_configured
end

local function get_station_rotation(spawn_location, target, actor)
    local target_location = get_location(target)
    if spawn_location ~= nil and target_location ~= nil then
        local x = target_location.X - spawn_location.X
        local y = target_location.Y - spawn_location.Y
        if math.abs(x) >= 1.0 or math.abs(y) >= 1.0 then
            return {
                Pitch = FLIGHT.ACTOR_PITCH,
                Yaw = math.deg(math.atan(y, x)),
                Roll = 0.0
            }
        end
    end

    local actor_rotation = nil
    if is_valid(actor) then
        pcall(function()
            actor_rotation = actor:K2_GetActorRotation()
        end)
    end
    return {
        Pitch = FLIGHT.ACTOR_PITCH,
        Yaw = actor_rotation and actor_rotation.Yaw or 0.0,
        Roll = 0.0
    }
end

local function get_support_helicopter_mesh(helicopter)
    if not is_valid(helicopter) then
        return nil
    end

    local mesh_component = nil
    pcall(function()
        mesh_component = helicopter:GetMainMesh()
    end)
    if not is_valid(mesh_component) then
        pcall(function()
            mesh_component = helicopter:GetMesh()
        end)
    end
    if not is_valid(mesh_component) then
        pcall(function()
            mesh_component = helicopter.CharacterMesh0
        end)
    end
    if is_valid(mesh_component) then
        return mesh_component
    end
    return nil
end

persistent_callbacks.capture_helicopter_posture = function(state)
    if state == nil or not is_valid(state.helicopter) then
        return
    end
    local mesh = get_support_helicopter_mesh(state.helicopter)
    if not is_valid(mesh) then
        return
    end
    local relative_rotation = nil
    pcall(function()
        relative_rotation = mesh.RelativeRotation
    end)
    if relative_rotation ~= nil then
        state.helicopter_mesh_relative_rotation = {
            Pitch = relative_rotation.Pitch or 0.0,
            Yaw = relative_rotation.Yaw or 0.0,
            Roll = relative_rotation.Roll or 0.0
        }
    end
end

persistent_callbacks.enforce_helicopter_posture = function(state)
    if state == nil or not is_valid(state.helicopter) then
        return
    end
    local mesh_rotation = state.helicopter_mesh_relative_rotation
    if mesh_rotation == nil then
        persistent_callbacks.capture_helicopter_posture(state)
        mesh_rotation = state.helicopter_mesh_relative_rotation
    end
    if mesh_rotation == nil then
        return
    end
    local mesh = get_support_helicopter_mesh(state.helicopter)
    if is_valid(mesh) then
        local applied = pcall(function()
            local relative_rotation = mesh.RelativeRotation
            relative_rotation.Pitch = mesh_rotation.Pitch
            relative_rotation.Yaw = mesh_rotation.Yaw
            relative_rotation.Roll = mesh_rotation.Roll
        end)
        if applied then
            pcall(function()
                mesh:OnRep_Transform()
            end)
        end
        if not applied and not state.helicopter_posture_write_failed then
            state.helicopter_posture_write_failed = true
            log(
                "Could not apply the helicopter mesh posture through "
                    .. "the safe direct transform path"
            )
        end
    end
end

persistent_callbacks.move_helicopter_smooth = function(
    state,
    destination,
    maximum_speed,
    face_destination
)
    local helicopter = state and state.helicopter or nil
    local location = get_location(helicopter)
    if not is_valid(helicopter)
        or location == nil
        or destination == nil
    then
        return nil
    end

    local offset = subtract_vector(destination, location)
    local distance = vector_length(offset)
    local desired_velocity = {X = 0.0, Y = 0.0, Z = 0.0}
    if distance > 1.0 then
        local slowing_ratio = math.min(
            1.0,
            distance / FLIGHT.ARRIVAL_SLOW_DISTANCE
        )
        local desired_speed = maximum_speed
            * math.max(0.12, slowing_ratio)
        desired_velocity = scale_vector(
            offset,
            desired_speed / distance
        )
    end

    local velocity = state.helicopter_velocity
        or {X = 0.0, Y = 0.0, Z = 0.0}
    local response_rate = FLIGHT.BRAKE_RESPONSE
    if distance > 8.0 then
        response_rate = FLIGHT.ACCEL_RESPONSE
    end
    local alpha = math.min(
        1.0,
        response_rate * FLIGHT.MOTION_DELTA
    )
    velocity = {
        X = velocity.X
            + (desired_velocity.X - velocity.X) * alpha,
        Y = velocity.Y
            + (desired_velocity.Y - velocity.Y) * alpha,
        Z = velocity.Z
            + (desired_velocity.Z - velocity.Z) * alpha
    }

    local next_location = add_vector(
        location,
        scale_vector(velocity, FLIGHT.MOTION_DELTA)
    )
    local step_distance = vector_length(
        subtract_vector(next_location, location)
    )
    if distance <= 3.0 or step_distance >= distance then
        next_location = copy_vector(destination)
        velocity = {X = 0.0, Y = 0.0, Z = 0.0}
    end
    state.helicopter_velocity = velocity

    local actor_rotation = get_rotation(helicopter) or {
        Pitch = FLIGHT.ACTOR_PITCH,
        Yaw = 0.0,
        Roll = 0.0
    }
    local target_yaw = state.helicopter_smoothed_yaw
        or actor_rotation.Yaw
        or 0.0
    if face_destination
        and (math.abs(offset.X) > 1.0
            or math.abs(offset.Y) > 1.0)
    then
        target_yaw = math.deg(math.atan(offset.Y, offset.X))
    end
    local current_yaw = state.helicopter_smoothed_yaw
        or actor_rotation.Yaw
        or target_yaw
    local yaw_delta = ((target_yaw - current_yaw + 180.0) % 360.0)
        - 180.0
    local yaw_alpha = math.min(
        1.0,
        FLIGHT.TURN_RESPONSE * FLIGHT.MOTION_DELTA
    )
    local smoothed_yaw = current_yaw + yaw_delta * yaw_alpha
    state.helicopter_smoothed_yaw = smoothed_yaw

    set_actor_transform(
        helicopter,
        next_location,
        {
            Pitch = FLIGHT.ACTOR_PITCH,
            Yaw = smoothed_yaw,
            Roll = 0.0
        }
    )
    return distance
end

local function keep_support_helicopter_visible(helicopter)
    if not is_valid(helicopter) then
        return
    end

    -- The two CombatHeli static meshes live under TestMesh and are only white
    -- block-out geometry.  Never display them.  The actual helicopter is the
    -- SK_AttackHelicopter skeletal mesh used by CharacterMesh0.
    pcall(function()
        helicopter:SetActorHiddenInGame(false)
    end)
    pcall(function()
        helicopter:SetVisibleCharacterMesh(true)
    end)
    pcall(function()
        helicopter:SetActiveActorStayVisible(true)
    end)
    pcall(function()
        helicopter:SetActiveActor(true)
    end)

    local mesh_component =
        get_support_helicopter_mesh(helicopter)
    if is_valid(mesh_component) then
        local skeletal_mesh =
            get_loadable_asset(
                COMBAT_HELICOPTER_SKELETAL_MESH
            )
        if is_valid(skeletal_mesh) then
            pcall(function()
                mesh_component:SetSkeletalMeshAsset(
                    skeletal_mesh
                )
            end)
        end
        local animation =
            get_loadable_asset(
                COMBAT_HELICOPTER_ANIMATION
            )
        if is_valid(animation) then
            pcall(function()
                mesh_component:SetAnimationMode(1)
                mesh_component:PlayAnimation(
                    animation,
                    true
                )
            end)
        end
        pcall(function()
            mesh_component:SetComponentTickEnabled(true)
            -- Do not propagate visibility to the attached collision shapes.
            -- PalBodyParts boxes become a visible frame when recursively
            -- unhidden together with the skeletal mesh.
            mesh_component:SetHiddenInGame(false, false)
            mesh_component:SetVisibility(true, false)
            mesh_component:MarkRenderStateDirty()
        end)
    end

    for _, property_name in ipairs(
        HELICOPTER_HIDDEN_COMPONENTS
    ) do
        local component = nil
        pcall(function()
            component = helicopter[property_name]
        end)
        if is_valid(component) then
            pcall(function()
                component:SetHiddenInGame(true, false)
                component:SetVisibility(false, false)
                component:SetCollisionEnabled(0)
                component:SetGenerateOverlapEvents(false)
                component:MarkRenderStateDirty()
            end)
        end
    end
end

local function stabilize_support_helicopter(
    helicopter,
    disable_actor_tick
)
    if not is_valid(helicopter) then
        return
    end

    local controller = get_controller(helicopter)
    if is_valid(controller) then
        call_controller_event(controller, "SetActiveAI", false)
        pcall(function()
            controller:StopMovement()
        end)
        pcall(function()
            controller:SetActorTickEnabled(false)
        end)
    end

    local movement = nil
    pcall(function()
        movement = helicopter:GetMovementComponent()
    end)
    if not is_valid(movement) then
        pcall(function()
            movement = helicopter:GetCharacterMovement()
        end)
    end
    if is_valid(movement) then
        pcall(function()
            movement:StopMovementImmediately()
        end)
        pcall(function()
            movement:SetComponentTickEnabled(false)
        end)
        pcall(function()
            movement:Deactivate()
        end)
    end

    for _, property_name in ipairs(
        HELICOPTER_PHYSICS_COMPONENTS
    ) do
        local component = nil
        pcall(function()
            component = helicopter[property_name]
        end)
        if is_valid(component) then
            pcall(function()
                component:SetSimulatePhysics(false)
            end)
            pcall(function()
                component:SetEnableGravity(false)
            end)
        end
    end

    pcall(function()
        helicopter.TargetActor = nil
    end)
    pcall(function()
        helicopter:SetActorEnableCollision(false)
    end)
    pcall(function()
        helicopter:SetReplicateMovement(false)
    end)
    if disable_actor_tick then
        pcall(function()
            helicopter:SetActorTickEnabled(false)
        end)
    end
end

local function summon_support_helicopter(
    state,
    target,
    now,
    requested_mode
)
    local actor = generation_actor(state, state.generation)
    if not is_valid(actor)
        or not is_valid(state.trainer)
    then
        return false
    end
    if is_valid(state.helicopter) then
        return false
    end

    local helicopter_class =
        get_loadable_class(COMBAT_HELICOPTER_CLASS)
    local world = get_playable_world(actor)
    local station_anchor = state.trainer
    local spawn_location =
        get_helicopter_entry_location(station_anchor)
    if not is_valid(helicopter_class)
        or not is_valid(world)
        or spawn_location == nil
    then
        return false
    end

    local helicopter = nil
    local station_rotation =
        get_station_rotation(
            spawn_location,
            target,
            station_anchor
        )
    local spawned = pcall(function()
        helicopter = world:SpawnActor(
            helicopter_class,
            spawn_location,
            station_rotation
        )
    end)
    if not spawned or not is_valid(helicopter) then
        return false
    end

    state.helicopter = helicopter
    state.helicopter_clearing = false
    state.helicopter_address = get_actor_address(helicopter)
    state.helicopter_velocity = {X = 0.0, Y = 0.0, Z = 0.0}
    state.helicopter_smoothed_yaw = station_rotation.Yaw or 0.0
    state.helicopter_mesh_relative_rotation = nil
    state.helicopter_posture_write_failed = false
    state.helicopter_mode = requested_mode or "arriving"
    state.helicopter_target = is_valid(target) and target or nil
    state.helicopter_last_combat_at =
        is_valid(target) and now or nil
    state.helicopter_departure_target = nil
    state.helicopter_departure_started_at = nil
    state.helicopter_stabilize_at =
        now + HELICOPTER_PRESENTATION_SETTLE_TIME
    state.helicopter_stabilized = false
    state.last_helicopter_missile =
        now - HELICOPTER_MISSILE_INTERVAL
    state.helicopter_missile_burst_id =
        (state.helicopter_missile_burst_id or 0) + 1

    local parameter_component =
        get_character_parameter_component(helicopter)
    if is_valid(parameter_component) then
        pcall(function()
            parameter_component:SetTrainer(state.trainer)
        end)
    end
    local helicopter_level = get_zoe_level(state)
    local actor_level_applied, reported_level =
        try_apply_helicopter_actor_level(
            parameter_component,
            helicopter_level,
            helicopter
        )
    local weapon_power_applied, safe_rockets_applied =
        configure_helicopter_weapon_power(
            helicopter,
            helicopter_level
        )
    state.helicopter_level_synced =
        actor_level_applied == true
    state.helicopter_reported_level = reported_level
    state.helicopter_level = helicopter_level
    state.helicopter_safe_rockets =
        safe_rockets_applied == true
    state.helicopter_front_gun = get_helicopter_weapon(
        helicopter,
        HELICOPTER_FRONT_GUN_PROPERTY
    )
    state.helicopter_wing_missiles = get_helicopter_weapon(
        helicopter,
        HELICOPTER_WING_MISSILE_PROPERTY
    )
    pcall(function()
        helicopter:SetOwner(actor)
        helicopter:SetActorEnableCollision(false)
        helicopter:SetLifeSpan(0.0)
    end)
    suppress_helicopter_status_ui(state, helicopter)
    keep_support_helicopter_visible(helicopter)

    -- The oil-rig controller is hostile by default.  Disable its autonomous
    -- targeting immediately and drive only the two explicitly selected weapon
    -- components against Zoe's already-validated shared combat target.
    local helicopter_controller = get_controller(helicopter)
    if is_valid(helicopter_controller) then
        call_controller_event(
            helicopter_controller,
            "SetActiveAI",
            false
        )
    end
    stabilize_support_helicopter(helicopter, true)
    persistent_callbacks.capture_helicopter_posture(state)
    set_actor_transform(helicopter, spawn_location, station_rotation)
    persistent_callbacks.enforce_helicopter_posture(state)

    log(
        "Armed helicopter entered from outside the camera; Zoe level="
            .. tostring(helicopter_level or "unavailable")
            .. ", helicopter level="
            .. tostring(reported_level or "unavailable")
            .. ", weapon power synced="
            .. tostring(weapon_power_applied == true)
    )
    return true
end

local function schedule_helicopter_missile_release(
    state,
    burst_id
)
    local expected_generation = state.generation
    local expected_helicopter_address =
        state.helicopter_address
    ExecuteWithDelay(
        HELICOPTER_MISSILE_BURST_MS,
        function()
            ExecuteInGameThread(function()
                if state.generation ~= expected_generation
                    or state.helicopter_missile_burst_id
                        ~= burst_id
                then
                    return
                end

                local helicopter = state.helicopter
                if not is_valid(helicopter)
                    or get_actor_address(helicopter)
                        ~= expected_helicopter_address
                then
                    return
                end

                local wing_missiles = get_helicopter_weapon(
                    helicopter,
                    HELICOPTER_WING_MISSILE_PROPERTY
                )
                if is_valid(wing_missiles) then
                    pcall(function()
                        wing_missiles:ReleaseTrigger()
                    end)
                end
            end)
        end
    )
end

local function get_character_movement(actor)
    if not is_valid(actor) then
        return nil
    end

    local movement = nil
    pcall(function()
        movement = actor:GetCharacterMovement()
    end)
    if not is_valid(movement) then
        pcall(function()
            movement = actor:GetMovementComponent()
        end)
    end
    if is_valid(movement) then
        return movement
    end
    return nil
end

local function get_player_anim_instance(player)
    if not is_valid(player) then
        return nil
    end

    local mesh = nil
    pcall(function()
        mesh = player:GetMainMesh()
    end)
    if not is_valid(mesh) then
        pcall(function()
            mesh = player:GetMesh()
        end)
        if not is_valid(mesh) then
            return nil
        end
    end

    local animation_instance = nil
    pcall(function()
        animation_instance = mesh:GetAnimInstance()
    end)
    if is_valid(animation_instance) then
        return animation_instance, mesh
    end
    return nil, mesh
end

local function get_anim_instance_owner(animation_instance)
    if not is_valid(animation_instance) then
        return nil
    end

    local owner = nil
    pcall(function()
        owner = animation_instance:TryGetPawnOwner()
    end)
    if is_valid(owner) then
        return owner
    end
    return nil
end

persistent_callbacks.objects_match = function(first, second)
    if not is_valid(first) or not is_valid(second) then
        return false
    end

    local first_address = get_actor_address(first)
    local second_address = get_actor_address(second)
    if first_address ~= nil and second_address ~= nil then
        return first_address == second_address
    end
    return first == second
end

persistent_callbacks.get_component_owner = function(component)
    if not is_valid(component) then
        return nil
    end

    local owner = nil
    pcall(function()
        owner = component:GetOwner()
    end)
    if is_valid(owner) then
        return owner
    end
    return nil
end

persistent_callbacks.add_player_animation_target = function(
    targets,
    seen,
    animation_instance,
    mesh,
    source
)
    if not is_valid(animation_instance) then
        return
    end

    local address = get_actor_address(animation_instance)
    local key = tostring(address or animation_instance)
    if seen[key] then
        return
    end
    seen[key] = true
    targets[#targets + 1] = {
        instance = animation_instance,
        mesh = mesh,
        source = source
    }
end

persistent_callbacks.add_mesh_animation_targets = function(
    targets,
    seen,
    mesh,
    source
)
    if not is_valid(mesh) then
        return
    end

    local animation_instance = nil
    pcall(function()
        animation_instance = mesh:GetAnimInstance()
    end)
    persistent_callbacks.add_player_animation_target(
        targets,
        seen,
        animation_instance,
        mesh,
        source .. ":GetAnimInstance"
    )

    local script_instance = nil
    pcall(function()
        script_instance = mesh.AnimScriptInstance
    end)
    persistent_callbacks.add_player_animation_target(
        targets,
        seen,
        script_instance,
        mesh,
        source .. ":AnimScriptInstance"
    )

    local post_process_instance = nil
    pcall(function()
        post_process_instance = mesh.PostProcessAnimInstance
    end)
    persistent_callbacks.add_player_animation_target(
        targets,
        seen,
        post_process_instance,
        mesh,
        source .. ":PostProcessAnimInstance"
    )
end

persistent_callbacks.collect_player_animation_targets = function(player)
    local targets = {}
    local seen = {}
    if not is_valid(player) then
        return targets
    end

    local main_mesh = nil
    pcall(function()
        main_mesh = player:GetMainMesh()
    end)
    persistent_callbacks.add_mesh_animation_targets(
        targets,
        seen,
        main_mesh,
        "GetMainMesh"
    )

    local inherited_mesh = nil
    pcall(function()
        inherited_mesh = player:GetMesh()
    end)
    persistent_callbacks.add_mesh_animation_targets(
        targets,
        seen,
        inherited_mesh,
        "GetMesh"
    )

    local meshes = nil
    pcall(function()
        meshes = FindAllOf("PalSkeletalMeshComponent")
    end)
    if type(meshes) == "table" then
        for _, mesh in pairs(meshes) do
            if persistent_callbacks.objects_match(
                persistent_callbacks.get_component_owner(mesh),
                player
            ) then
                persistent_callbacks.add_mesh_animation_targets(
                    targets,
                    seen,
                    mesh,
                    "OwnedPalMesh"
                )
            end
        end
    end

    local player_animation_instances = nil
    pcall(function()
        player_animation_instances = FindAllOf("ABP_Player_C")
    end)
    if type(player_animation_instances) == "table" then
        for _, animation_instance in pairs(
            player_animation_instances
        ) do
            if is_valid(animation_instance) then
                local owner = get_anim_instance_owner(
                    animation_instance
                )
                if not is_valid(owner) then
                    pcall(function()
                        owner = animation_instance:GetOwningActor()
                    end)
                end

                local mesh = nil
                pcall(function()
                    mesh = animation_instance:GetOwningComponent()
                end)
                if not is_valid(mesh) then
                    pcall(function()
                        mesh = animation_instance
                            .TSCached_SkeletalMeshComponent
                    end)
                end
                if persistent_callbacks.objects_match(owner, player)
                    or persistent_callbacks.objects_match(
                        persistent_callbacks.get_component_owner(mesh),
                        player
                    )
                then
                    persistent_callbacks.add_player_animation_target(
                        targets,
                        seen,
                        animation_instance,
                        mesh,
                        "ABP_Player"
                    )
                end
            end
        end
    end
    return targets
end

persistent_callbacks.force_hanging_graph_values = function(
    animation_instance,
    glide_sequence
)
    if not is_valid(animation_instance) then
        return false
    end

    return pcall(function()
        animation_instance.IsGliding = true
        animation_instance.IsJetpackGliding = false
        if is_valid(glide_sequence) then
            animation_instance.GlidingAS = glide_sequence
        end
    end)
end

persistent_callbacks.apply_hanging_graph_to_target = function(
    state,
    target,
    glide_sequence
)
    if state == nil
        or type(target) ~= "table"
        or not is_valid(target.instance)
    then
        return false
    end

    state.mounted_hook_instances =
        state.mounted_hook_instances or {}
    local address = get_actor_address(target.instance)
    local key = tostring(address or target.instance)
    if state.mounted_hook_instances[key] == nil then
        local previous_is_gliding = false
        local previous_gliding_sequence = nil
        pcall(function()
            previous_is_gliding = target.instance.IsGliding == true
            previous_gliding_sequence = target.instance.GlidingAS
        end)
        state.mounted_hook_instances[key] = {
            instance = target.instance,
            previous_is_gliding = previous_is_gliding,
            previous_gliding_sequence = previous_gliding_sequence
        }
    end

    return persistent_callbacks.force_hanging_graph_values(
        target.instance,
        glide_sequence
    )
end

local function play_one_hand_hanging_pose(state)
    if state == nil or not is_valid(state.trainer) then
        return false
    end

    local animation_targets = persistent_callbacks
        .collect_player_animation_targets(state.trainer)
    local primary_target = animation_targets[1]
    if type(primary_target) ~= "table"
        or not is_valid(primary_target.instance)
    then
        return false
    end
    local animation_instance = primary_target.instance
    local main_mesh = primary_target.mesh

    local montage = get_loadable_asset(
        ONE_HAND_GLIDE_IDLE_MONTAGE
    )
    local glide_sequence = get_loadable_asset(
        ONE_HAND_GLIDE_IDLE_SEQUENCE
    )
    local direct_duration = nil
    local character_duration = nil
    local called = false
    local proxy = nil
    local player_idle_started = false
    if is_valid(montage) then
        -- PalPlayerCharacter owns a dedicated route for persistent character
        -- montages.  Unlike a raw AnimInstance proxy, this reaches the mesh
        -- that actually drives the modular player body.
        called = pcall(function()
            state.trainer:PlayIdleAnimation(montage)
        end)
        player_idle_started = called
    end
    if is_valid(montage) and not player_idle_started then
        -- Pal's own action blueprints use this callback proxy with GetMainMesh.
        -- Retain the returned proxy for the whole mount so UE cannot collect it
        -- while the montage is still driving the visible modular player body.
        local proxy_cdo = get_cdo(
            "/Script/AnimGraphRuntime.PlayMontageCallbackProxy"
        )
        if is_valid(proxy_cdo) and is_valid(main_mesh) then
            called = pcall(function()
                proxy = proxy_cdo:CreateProxyObjectForPlayMontage(
                    main_mesh,
                    montage,
                    1.0,
                    0.0,
                    FName("None")
                )
            end)
        end
    end
    local played = player_idle_started
        or (called and is_valid(proxy))

    if is_valid(montage) then
        -- Some player subclasses expose the montage slot directly on their
        -- visible AnimInstance.  A successful PlayIdleAnimation call does not
        -- report whether the montage reached that mesh, so always exercise
        -- this route as well.
        local direct_called = pcall(function()
            direct_duration = animation_instance:Montage_Play(
                montage,
                1.0,
                0,
                0.0,
                false
            )
        end)
        played = played or (direct_called
            and type(direct_duration) == "number"
            and direct_duration > 0.0)
    end

    -- Retain the character-level route for subclasses whose visible body is
    -- still wired to the inherited character mesh.
    if is_valid(montage) then
        local character_called = pcall(function()
            character_duration = state.trainer:PlayAnimMontage(
                montage,
                1.0,
                FName("None")
            )
        end)
        played = played or (character_called
            and type(character_duration) == "number"
            and character_duration > 0.0)
    end

    if is_valid(montage) then
        for index, target in ipairs(animation_targets) do
            if index > 1 and is_valid(target.instance) then
                local target_duration = nil
                local target_called = pcall(function()
                    target_duration = target.instance:Montage_Play(
                        montage,
                        1.0,
                        0,
                        0.0,
                        false
                    )
                end)
                if target_called
                    and type(target_duration) == "number"
                    and target_duration > 0.0
                then
                    played = true
                end
            end
        end
    end

    local graph_applied_count = 0
    for _, target in ipairs(animation_targets) do
        if persistent_callbacks.apply_hanging_graph_to_target(
            state,
            target,
            glide_sequence
        ) then
            graph_applied_count = graph_applied_count + 1
        end
    end
    if not state.mounted_pose_route_reported then
        state.mounted_pose_route_reported = true
        log(
            "One-hand hanging pose routes ready: targets="
                .. tostring(#animation_targets)
                .. ", montage="
                .. tostring(played)
                .. ", graph="
                .. tostring(graph_applied_count > 0)
        )
    end
    if played or graph_applied_count > 0 then
        state.mounted_pose_character = state.trainer
        state.mounted_pose_instance = animation_instance
        state.mounted_pose_instances = animation_targets
        state.mounted_pose_montage = montage
        state.mounted_pose_proxy = proxy
        state.mounted_pose_via_player_idle = player_idle_started
        state.mounted_pose_via_anim_graph = graph_applied_count > 0
        state.mounted_pose_sequence = glide_sequence
        return true
    end
    log("Player one-hand glide pose unavailable")
    return false
end

local function stop_one_hand_hanging_pose(state)
    if state == nil then
        return
    end

    local character = state.mounted_pose_character
    local animation_instance = state.mounted_pose_instance
    local montage = state.mounted_pose_montage
    if state.mounted_pose_via_player_idle
        and is_valid(character)
    then
        pcall(function()
            character:StopIdleAnimation()
        end)
    end
    if type(state.mounted_hook_instances) == "table" then
        for _, saved in pairs(state.mounted_hook_instances) do
            if type(saved) == "table"
                and is_valid(saved.instance)
            then
                pcall(function()
                    saved.instance.IsGliding =
                        saved.previous_is_gliding == true
                    saved.instance.GlidingAS =
                        saved.previous_gliding_sequence
                end)
            end
        end
    end
    if is_valid(character) and is_valid(montage) then
        pcall(function()
            character:StopAnimMontage(montage)
        end)
    end
    if type(state.mounted_pose_instances) == "table"
        and is_valid(montage)
    then
        for _, target in ipairs(state.mounted_pose_instances) do
            if type(target) == "table"
                and is_valid(target.instance)
            then
                pcall(function()
                    target.instance:Montage_Stop(0.2, montage)
                end)
            end
        end
    elseif is_valid(animation_instance) and is_valid(montage) then
        pcall(function()
            animation_instance:Montage_Stop(0.2, montage)
        end)
    end
    state.mounted_pose_character = nil
    state.mounted_pose_instance = nil
    state.mounted_pose_instances = nil
    state.mounted_pose_montage = nil
    state.mounted_pose_proxy = nil
    state.mounted_pose_via_player_idle = nil
    state.mounted_pose_via_anim_graph = nil
    state.mounted_pose_sequence = nil
    state.mounted_pose_previous_saved = nil
    state.mounted_pose_previous_is_gliding = nil
    state.mounted_pose_previous_gliding_sequence = nil
    state.mounted_pose_previous_use_default_slot_blend = nil
    state.mounted_pose_route_reported = nil
    state.mounted_animation_hook_seen = nil
    state.mounted_hook_instances = nil
end

local function is_one_hand_hanging_pose_playing(state)
    if state == nil then
        return false
    end
    local montage = state.mounted_pose_montage
    if type(state.mounted_pose_instances) == "table"
        and is_valid(montage)
    then
        for _, target in ipairs(state.mounted_pose_instances) do
            if type(target) == "table"
                and is_valid(target.instance)
            then
                local montage_playing = false
                pcall(function()
                    montage_playing = target.instance
                        :Montage_IsPlaying(montage)
                end)
                if montage_playing == true then
                    return true
                end
            end
        end
    end
    if state.mounted_pose_via_anim_graph then
        return type(state.mounted_hook_instances) == "table"
    end

    return false
end

local function maintain_one_hand_hanging_pose(state)
    if state == nil or not state.mounted_pose_via_anim_graph then
        return
    end
    if type(state.mounted_pose_instances) ~= "table" then
        return
    end
    for _, target in ipairs(state.mounted_pose_instances) do
        persistent_callbacks.apply_hanging_graph_to_target(
            state,
            target,
            state.mounted_pose_sequence
        )
    end
end

local function prepare_zoe_for_boarding(state)
    local zoe = generation_actor(state, state.generation)
    if not is_valid(zoe) then
        return false
    end

    local controller = get_controller(zoe)
    if is_valid(controller) then
        call_controller_event(controller, "SetActiveAI", false)
        pcall(function()
            controller:StopMovement()
        end)
    end
    local shooter = get_component(zoe, SHOOTER_COMPONENT_CLASS)
    if is_valid(shooter) then
        pcall(function()
            shooter:SetShootingHold(false)
            shooter:ReleaseTrigger()
        end)
    end
    pcall(function()
        zoe:SetActorEnableCollision(false)
        zoe:SetActiveCollisionMovement(false)
    end)
    state.zoe_hidden_for_mount = false
    return true
end

persistent_callbacks.prepare_player_for_boarding = function(state)
    local player = state and state.trainer or nil
    if not is_valid(player) then
        return false
    end

    state.player_restore_location = get_location(player)
    state.player_restore_rotation = get_rotation(player)
    local movement = get_character_movement(player)
    if is_valid(movement) then
        pcall(function()
            movement:StopMovementImmediately()
            movement:SetMovementMode(
                FLIGHT.PLAYER_MOVEMENT_MODE,
                FLIGHT.PLAYER_CUSTOM_MOVEMENT_MODE
            )
        end)
    end
    local controller = get_controller(player)
    if is_valid(controller) then
        pcall(function()
            controller:SetDisableThrowPalFlag(
                get_mounted_input_flag_name(),
                true
            )
            controller:SetDisableSwitchPalFlag(
                get_mounted_input_flag_name(),
                true
            )
            controller:SetIgnoreMoveInput(true)
        end)
    end
    pcall(function()
        player:SetActorEnableCollision(false)
    end)
    state.player_mount_prepared = true
    return true
end

persistent_callbacks.start_passenger_absorption = function(state)
    if state.boarding_effects_started then
        return
    end
    local zoe = generation_actor(state, state.generation)
    persistent_callbacks.set_return_to_ball_glow(state.trainer, true)
    persistent_callbacks.set_return_to_ball_glow(zoe, true)
    state.boarding_effects_started = true
end

local function hide_zoe_inside_helicopter(state)
    local zoe = generation_actor(state, state.generation)
    if not is_valid(zoe) then
        return
    end

    persistent_callbacks.set_character_hidden(zoe, true)
    state.zoe_hidden_for_mount = true
end

restore_player_from_helicopter_mount = function(state, restore_zoe)
    if state == nil then
        return
    end

    local player_was_mounted = state.player_mount_prepared == true
    local trainer = state.trainer
    if player_was_mounted and is_valid(trainer) then
        local player_controller = get_controller(trainer)
        if is_valid(player_controller) then
            pcall(function()
                player_controller:SetDisableThrowPalFlag(
                    get_mounted_input_flag_name(),
                    false
                )
                player_controller:SetDisableSwitchPalFlag(
                    get_mounted_input_flag_name(),
                    false
                )
                player_controller:SetIgnoreMoveInput(false)
            end)
        end

        local restore_location = state.player_restore_location
        local restore_rotation = state.player_restore_rotation
        if state.helicopter_mode == "mounted"
            and is_valid(state.helicopter)
        then
            local helicopter_location = get_location(state.helicopter)
            local helicopter_rotation = get_rotation(state.helicopter)
            if helicopter_location ~= nil then
                local yaw = helicopter_rotation
                    and helicopter_rotation.Yaw
                    or get_view_yaw(trainer)
                restore_location = add_vector(
                    helicopter_location,
                    rotate_local_offset(
                        {X = -220.0, Y = 0.0, Z = -430.0},
                        yaw
                    )
                )
                restore_rotation = {
                    Pitch = 0.0,
                    Yaw = yaw,
                    Roll = 0.0
                }
            end
        end
        if restore_location ~= nil then
            set_actor_transform(
                trainer,
                restore_location,
                restore_rotation or {
                    Pitch = 0.0,
                    Yaw = 0.0,
                    Roll = 0.0
                }
            )
        end
        persistent_callbacks.set_return_to_ball_glow(trainer, false)
        persistent_callbacks.set_character_hidden(trainer, false)
        local movement = get_character_movement(trainer)
        if is_valid(movement) then
            pcall(function()
                movement:StopMovementImmediately()
                movement:SetMovementMode(3, 0)
            end)
        end
        pcall(function()
            trainer:SetActorEnableCollision(true)
        end)
        if is_valid(player_controller) then
            pcall(function()
                player_controller:SetViewTargetWithBlend(
                    trainer,
                    0.2,
                    0,
                    0.0,
                    false
                )
            end)
            persistent_callbacks.fade_player_camera(
                player_controller,
                0.75,
                0.0,
                0.25,
                false
            )
        end
    end
    persistent_callbacks.destroy_mounted_camera(state)

    if restore_zoe then
        local zoe = generation_actor(state, state.generation)
        if is_valid(zoe) and is_valid(trainer) then
            local trainer_location = get_location(trainer)
            if trainer_location ~= nil then
                local yaw = get_view_yaw(trainer)
                local radians = math.rad(yaw)
                local zoe_location = {
                    X = trainer_location.X
                        - math.cos(radians) * 180.0,
                    Y = trainer_location.Y
                        - math.sin(radians) * 180.0,
                    Z = trainer_location.Z + 20.0
                }
                set_actor_transform(
                    zoe,
                    zoe_location,
                    get_rotation(zoe) or {
                        Pitch = 0.0,
                        Yaw = yaw,
                        Roll = 0.0
                    }
                )
            end
            apply_visible_native_state(zoe, trainer, false)
            persistent_callbacks.set_return_to_ball_glow(zoe, false)
            local zoe_controller = get_controller(zoe)
            if is_valid(zoe_controller) then
                call_controller_event(
                    zoe_controller,
                    "SetActiveAI",
                    true
                )
            end
        end

    end

    state.zoe_hidden_for_mount = false
    state.player_mount_prepared = false
    state.helicopter_boarding_progress = nil
    state.helicopter_boarding_anchor = nil
    state.mounted_primary_fire = false
    state.mounted_player_release_pending = false
    state.mounted_player_release_guard = false
    state.mounted_player_shooter = nil
    state.player_restore_location = nil
    state.player_restore_rotation = nil
    state.boarding_effects_started = false
    state.boarding_flash_started = false
    state.passenger_hidden_refreshed_at = nil
    state.mounted_aiming = false
    state.mounted_boosting = false
    state.helicopter_visual_pitch = nil
    state.helicopter_visual_roll = nil
end

local function begin_helicopter_mount(state)
    if state == nil
        or not is_valid(state.helicopter)
        or not is_valid(state.trainer)
    then
        return false
    end

    release_helicopter_weapons(state.helicopter)
    local movement = get_character_movement(state.trainer)
    if is_valid(movement) then
        pcall(function()
            movement:StopMovementImmediately()
            movement:SetMovementMode(
                FLIGHT.PLAYER_MOVEMENT_MODE,
                FLIGHT.PLAYER_CUSTOM_MOVEMENT_MODE
            )
        end)
    end
    local player_controller = get_controller(state.trainer)
    pcall(function()
        state.trainer:SetActorEnableCollision(false)
    end)

    state.player_mount_prepared = true
    state.helicopter_mode = "mounted"
    state.mounted_primary_fire = false
    state.mounted_player_release_pending = false
    state.mounted_player_release_guard = false
    state.mounted_player_shooter = get_component(
        state.trainer,
        SHOOTER_COMPONENT_CLASS
    )
    state.mounted_last_missile =
        get_time_seconds() - FLIGHT.MISSILE_COOLDOWN
    state.mounted_aiming = false
    state.mounted_boosting = false
    state.helicopter_visual_pitch = 0.0
    state.helicopter_visual_roll = 0.0

    local helicopter_location = get_location(state.helicopter)
    local helicopter_rotation = get_rotation(state.helicopter) or {
        Pitch = FLIGHT.ACTOR_PITCH,
        Yaw = get_view_yaw(state.trainer),
        Roll = 0.0
    }
    if helicopter_location ~= nil then
        set_actor_transform(
            state.trainer,
            add_vector(
                helicopter_location,
                rotate_local_offset(
                    FLIGHT.PASSENGER_OFFSET,
                    helicopter_rotation.Yaw
                )
            ),
            helicopter_rotation
        )
    end
    persistent_callbacks.update_mounted_camera(
        state,
        get_view_yaw(state.trainer),
        get_view_pitch(state.trainer),
        false
    )
    hide_zoe_inside_helicopter(state)
    persistent_callbacks.set_return_to_ball_glow(
        state.trainer,
        false
    )
    persistent_callbacks.set_character_hidden(state.trainer, true)
    persistent_callbacks.fade_player_camera(
        player_controller,
        1.0,
        0.0,
        0.35,
        false
    )
    log(
        "Helicopter mounted: passengers hidden, external camera and "
            .. "flying-Pal controls enabled"
    )
    return true
end

local function begin_helicopter_departure(state, now)
    if state == nil or not is_valid(state.helicopter) then
        return false
    end

    local helicopter_location = get_location(state.helicopter)
    local trainer_location = get_location(state.trainer)
    if helicopter_location == nil then
        return false
    end

    local direction = nil
    if trainer_location ~= nil then
        direction = normalized_direction(
            trainer_location,
            helicopter_location
        )
    end
    if direction == nil then
        local yaw = get_view_yaw(state.trainer)
        local radians = math.rad(yaw)
        direction = {
            X = -math.cos(radians),
            Y = -math.sin(radians),
            Z = 0.0
        }
    end
    direction.Z = 0.0

    state.helicopter_mode = "departing"
    state.helicopter_departure_started_at = now
    state.helicopter_departure_target = {
        X = helicopter_location.X
            + direction.X * FLIGHT.DEPARTURE_DISTANCE,
        Y = helicopter_location.Y
            + direction.Y * FLIGHT.DEPARTURE_DISTANCE,
        Z = helicopter_location.Z + FLIGHT.DEPARTURE_HEIGHT
    }
    release_helicopter_weapons(state.helicopter)
    log("Combat ended; armed helicopter is leaving the area")
    return true
end

local function is_player_aiming(state)
    local shooter = state and state.mounted_player_shooter or nil
    if not is_valid(shooter) then
        return false
    end
    local aiming = false
    pcall(function()
        aiming = shooter:IsAiming()
    end)
    return aiming == true
end

local function get_player_move_input(controller)
    local x = 0.0
    local y = 0.0
    if is_valid(controller) then
        -- GetKeyboardMoveValue uses Pal's internal axis layout, which is
        -- rotated for this non-Pal pawn.  Read physical keys explicitly so
        -- W/S always mean forward/back and A/D always mean left/right.
        x = (persistent_callbacks.is_input_key_down(
            controller,
            "D"
        ) and 1.0 or 0.0) - (persistent_callbacks.is_input_key_down(
            controller,
            "A"
        ) and 1.0 or 0.0)
        y = (persistent_callbacks.is_input_key_down(
            controller,
            "W"
        ) and 1.0 or 0.0) - (persistent_callbacks.is_input_key_down(
            controller,
            "S"
        ) and 1.0 or 0.0)
        if math.abs(x) + math.abs(y) < 0.01 then
            pcall(function()
                local stick = controller:GetControllerLeftStickValue()
                x = stick.X or 0.0
                y = stick.Y or 0.0
            end)
        end
    end
    local length = math.sqrt(x * x + y * y)
    if length > 1.0 then
        x = x / length
        y = y / length
    end
    return x, y
end

local function get_vertical_flight_input(controller)
    local ascend = persistent_callbacks.is_input_key_down(
        controller,
        "SpaceBar"
    )
    local descend = persistent_callbacks.is_input_key_down(
        controller,
        "LeftControl"
    ) or persistent_callbacks.is_input_key_down(
        controller,
        "RightControl"
    )
    return (ascend and 1.0 or 0.0)
        - (descend and 1.0 or 0.0)
end

local function refresh_mounted_aim_target(state, now)
    if state == nil then
        return nil
    end
    if type(state.mounted_aim_target_refreshed_at) == "number"
        and now - state.mounted_aim_target_refreshed_at < 0.1
        and is_live_target_reference(state, state.mounted_aim_target)
    then
        return state.mounted_aim_target
    end

    local target = nil
    local utility = get_pal_utility()
    if is_valid(utility) and is_valid(state.trainer) then
        pcall(function()
            target = utility:FindNearestTargetableCharacterToReticle(
                state.trainer,
                MISSILE_MAX_DISTANCE,
                35.0,
                false
            )
        end)
    end
    if not is_safe_enemy_target(state, target) then
        target = nil
    end
    state.mounted_aim_target = target
    state.mounted_aim_target_refreshed_at = now
    return target
end

local function update_mounted_helicopter(state)
    local helicopter = state.helicopter
    local player = state.trainer
    if not is_valid(helicopter) or not is_valid(player) then
        return false
    end

    local controller = get_controller(player)
    local movement = get_character_movement(player)
    local yaw = get_view_yaw(player)
    local view_pitch = get_view_pitch(player)
    local input_x, input_y = get_player_move_input(controller)
    local vertical_input = get_vertical_flight_input(controller)
    local aiming = persistent_callbacks.is_input_key_down(
        controller,
        "RightMouseButton"
    )
    local boosting = persistent_callbacks.is_input_key_down(
        controller,
        "LeftShift"
    ) or persistent_callbacks.is_input_key_down(
        controller,
        "RightShift"
    )
    local speed_multiplier = boosting
        and FLIGHT.BOOST_MULTIPLIER
        or 1.0
    state.mounted_aiming = aiming
    state.mounted_boosting = boosting
    local radians = math.rad(yaw)
    local forward = {
        X = math.cos(radians),
        Y = math.sin(radians)
    }
    local right = {
        X = -math.sin(radians),
        Y = math.cos(radians)
    }
    local helicopter_location = get_location(helicopter)
    if helicopter_location == nil then
        return false
    end

    local desired_velocity = {
        X = (forward.X * input_y + right.X * input_x)
            * FLIGHT.SPEED
            * speed_multiplier,
        Y = (forward.Y * input_y + right.Y * input_x)
            * FLIGHT.SPEED
            * speed_multiplier,
        Z = vertical_input
            * FLIGHT.VERTICAL_SPEED
            * speed_multiplier
    }
    local has_flight_input = math.abs(input_x)
            + math.abs(input_y)
            + math.abs(vertical_input)
        > 0.01
    local response_rate = FLIGHT.BRAKE_RESPONSE
    if has_flight_input then
        response_rate = FLIGHT.ACCEL_RESPONSE
    end
    local velocity_alpha = math.min(
        1.0,
        response_rate * FLIGHT.MOTION_DELTA
    )
    local velocity = state.helicopter_velocity
        or {X = 0.0, Y = 0.0, Z = 0.0}
    velocity = {
        X = velocity.X
            + (desired_velocity.X - velocity.X) * velocity_alpha,
        Y = velocity.Y
            + (desired_velocity.Y - velocity.Y) * velocity_alpha,
        Z = velocity.Z
            + (desired_velocity.Z - velocity.Z) * velocity_alpha
    }
    if not has_flight_input and vector_length(velocity) < 3.0 then
        velocity = {X = 0.0, Y = 0.0, Z = 0.0}
    end
    state.helicopter_velocity = velocity
    local next_location = add_vector(
        helicopter_location,
        scale_vector(velocity, FLIGHT.MOTION_DELTA)
    )

    local current_yaw = state.helicopter_smoothed_yaw
        or (get_rotation(helicopter) or {Yaw = yaw}).Yaw
    local yaw_delta = ((yaw - current_yaw + 180.0) % 360.0)
        - 180.0
    local yaw_alpha = math.min(
        1.0,
        FLIGHT.TURN_RESPONSE * FLIGHT.MOTION_DELTA
    )
    local smoothed_yaw = current_yaw + yaw_delta * yaw_alpha
    state.helicopter_smoothed_yaw = smoothed_yaw

    local body_radians = math.rad(smoothed_yaw)
    local body_forward_x = math.cos(body_radians)
    local body_forward_y = math.sin(body_radians)
    local body_right_x = -body_forward_y
    local body_right_y = body_forward_x
    local local_forward_speed = velocity.X * body_forward_x
        + velocity.Y * body_forward_y
    local local_right_speed = velocity.X * body_right_x
        + velocity.Y * body_right_y
    local tilt_reference_speed = math.max(
        1.0,
        FLIGHT.SPEED * speed_multiplier
    )
    local target_pitch = -math.max(
        -1.0,
        math.min(1.0, local_forward_speed / tilt_reference_speed)
    ) * FLIGHT.MAX_FORWARD_TILT
    local target_roll = math.max(
        -1.0,
        math.min(1.0, local_right_speed / tilt_reference_speed)
    ) * FLIGHT.MAX_SIDE_TILT
    local tilt_alpha = math.min(
        1.0,
        FLIGHT.TILT_RESPONSE * FLIGHT.MOTION_DELTA
    )
    local visual_pitch = state.helicopter_visual_pitch or 0.0
    local visual_roll = state.helicopter_visual_roll or 0.0
    visual_pitch = visual_pitch
        + (target_pitch - visual_pitch) * tilt_alpha
    visual_roll = visual_roll
        + (target_roll - visual_roll) * tilt_alpha
    state.helicopter_visual_pitch = visual_pitch
    state.helicopter_visual_roll = visual_roll
    set_actor_transform(
        helicopter,
        next_location,
        {
            Pitch = visual_pitch,
            Yaw = smoothed_yaw,
            Roll = visual_roll
        }
    )

    local passenger_location = add_vector(
        next_location,
        rotate_local_offset(FLIGHT.PASSENGER_OFFSET, smoothed_yaw)
    )
    if passenger_location ~= nil then
        set_actor_transform(
            player,
            passenger_location,
            {Pitch = 0.0, Yaw = smoothed_yaw, Roll = 0.0}
        )
    end
    if is_valid(movement) then
        pcall(function()
            movement:StopMovementImmediately()
        end)
    end

    -- A native human-partner mesh refresh can ignore a previous hidden flag.
    -- Park Zoe far below the mounted helicopter as a second safeguard while
    -- preserving the live actor; dismounting restores her beside the player.
    local mounted_zoe = generation_actor(state, state.generation)

    -- Native companion/weapon refreshes can recreate a visible component
    -- after boarding.  Reassert passenger invisibility at a low frequency so
    -- neither Zoe nor an attached visual hangs below the helicopter.
    local now = get_time_seconds()
    local target = refresh_mounted_aim_target(state, now)
    state.helicopter_target = target
    if state.passenger_hidden_refreshed_at == nil
        or now - state.passenger_hidden_refreshed_at >= 0.5
    then
        if is_valid(movement) then
            pcall(function()
                movement:SetMovementMode(
                    FLIGHT.PLAYER_MOVEMENT_MODE,
                    FLIGHT.PLAYER_CUSTOM_MOVEMENT_MODE
                )
            end)
        end
        persistent_callbacks.set_character_hidden(player, true)
        if is_valid(mounted_zoe) then
            set_actor_transform(
                mounted_zoe,
                {
                    X = next_location.X,
                    Y = next_location.Y,
                    Z = next_location.Z - 100000.0
                },
                {Pitch = 0.0, Yaw = smoothed_yaw, Roll = 0.0}
            )
            persistent_callbacks.set_character_hidden(mounted_zoe, true)
        end
        state.passenger_hidden_refreshed_at = now
    end

    persistent_callbacks.update_mounted_camera(
        state,
        yaw,
        view_pitch,
        aiming
    )

    if persistent_callbacks.was_input_key_just_pressed(controller, "E")
        and persistent_callbacks.fire_mounted_helicopter_missile
            ~= nil
    then
        persistent_callbacks.fire_mounted_helicopter_missile()
    end

    state.mounted_primary_fire = persistent_callbacks.is_input_key_down(
        controller,
        "LeftMouseButton"
    )
    local front_gun = get_cached_helicopter_weapon(
        state,
        HELICOPTER_FRONT_GUN_PROPERTY,
        "helicopter_front_gun"
    )
    if state.mounted_primary_fire
        and is_valid(front_gun)
        and is_live_target_reference(state, target)
    then
        pcall(function()
            if not front_gun.IsShooting then
                front_gun:PullTrigger()
            end
        end)
    elseif is_valid(front_gun) then
        pcall(function()
            front_gun:ReleaseTrigger()
        end)
    end

    return true
end

local function update_helicopter_weapon_aim(state)
    local helicopter = state and state.helicopter or nil
    if not is_valid(helicopter) then
        return
    end

    local mode = state.helicopter_mode
    local target = state.helicopter_target
    if (mode ~= "support" and mode ~= "arriving" and mode ~= "mounted")
        or not is_live_target_reference(state, target)
    then
        if state.helicopter_aim_target_address ~= nil then
            release_helicopter_weapons(helicopter)
            state.helicopter_aim_target_address = nil
        end
        pcall(function()
            helicopter.TargetActor = nil
        end)
        return
    end

    -- FrontMG's native ReceiveTick reads TargetActor and calls GunAim with the
    -- real DeltaSeconds.  Let that component own minigun tracking; only the
    -- wing launcher needs a manual 20 Hz aim update.
    local target_address = get_actor_address(target)
    if target_address ~= state.helicopter_aim_target_address then
        pcall(function()
            helicopter.TargetActor = target
        end)
        state.helicopter_aim_target_address = target_address
    end
    if state.helicopter_safe_rockets then
        local wing_missiles = get_cached_helicopter_weapon(
            state,
            HELICOPTER_WING_MISSILE_PROPERTY,
            "helicopter_wing_missiles"
        )
        if is_valid(wing_missiles) then
            pcall(function()
                wing_missiles:GunAim(FLIGHT.MOTION_DELTA, target)
            end)
        end
    end
end

local function update_helicopter_motion_state(state)
    if state == nil
        or state.helicopter_clearing
        or not is_valid(state.helicopter)
    then
        return
    end

    local mode = state.helicopter_mode
    if mode == "mounted" then
        if update_mounted_helicopter(state) then
            update_helicopter_weapon_aim(state)
        else
            clear_helicopter_state(
                state,
                true,
                "mounted flight state lost"
            )
        end
        return
    end

    if mode == "boarding_approach" then
        update_helicopter_weapon_aim(state)
        local destination = get_helicopter_boarding_location(
            state.trainer
        )
        local distance = persistent_callbacks.move_helicopter_smooth(
            state,
            destination,
            FLIGHT.BOARDING_SPEED,
            true
        )
        release_helicopter_weapons(state.helicopter)
        if distance ~= nil and distance <= 180.0 then
            state.helicopter_mode = "zoe_boarding"
            state.helicopter_boarding_progress = 0.0
            state.helicopter_boarding_anchor = get_location(
                state.helicopter
            ) or destination
            prepare_zoe_for_boarding(state)
            persistent_callbacks.prepare_player_for_boarding(state)
            persistent_callbacks.start_passenger_absorption(state)
            log(
                "Helicopter reached the passengers; return-light "
                    .. "absorption started"
            )
        end
        return
    end

    if mode == "zoe_boarding" then
        update_helicopter_weapon_aim(state)
        local destination = state.helicopter_boarding_anchor
            or get_helicopter_boarding_location(state.trainer)
        persistent_callbacks.move_helicopter_smooth(
            state,
            destination,
            FLIGHT.SUPPORT_SPEED,
            false
        )
        local zoe = generation_actor(state, state.generation)
        local helicopter_location = get_location(state.helicopter)
        local zoe_distance = nil
        local player_distance = nil
        if is_valid(zoe) and helicopter_location ~= nil then
            local zoe_destination = {
                X = helicopter_location.X,
                Y = helicopter_location.Y - 55.0,
                Z = helicopter_location.Z - 80.0
            }
            zoe_distance = move_actor_toward(
                zoe,
                zoe_destination,
                1550.0,
                FLIGHT.MOTION_DELTA,
                false
            )
        end
        if is_valid(state.trainer) and helicopter_location ~= nil then
            local player_destination = {
                X = helicopter_location.X,
                Y = helicopter_location.Y + 55.0,
                Z = helicopter_location.Z - 80.0
            }
            player_distance = move_actor_toward(
                state.trainer,
                player_destination,
                1550.0,
                FLIGHT.MOTION_DELTA,
                false
            )
        end
        state.helicopter_boarding_progress =
            (state.helicopter_boarding_progress or 0.0)
                + FLIGHT.MOTION_DELTA
        if not state.boarding_flash_started
            and state.helicopter_boarding_progress
                >= FLIGHT.BOARDING_FLASH_AT
        then
            state.boarding_flash_started = true
            persistent_callbacks.fade_player_camera(
                get_controller(state.trainer),
                0.0,
                1.0,
                0.18,
                true
            )
        end
        local passengers_arrived = zoe_distance ~= nil
            and player_distance ~= nil
            and zoe_distance <= 90.0
            and player_distance <= 90.0
        if passengers_arrived
            or state.helicopter_boarding_progress
                >= FLIGHT.BOARDING_FINISH_AT
        then
            begin_helicopter_mount(state)
        end
        return
    end

    if mode == "departing" then
        update_helicopter_weapon_aim(state)
        local distance = persistent_callbacks.move_helicopter_smooth(
            state,
            state.helicopter_departure_target,
            FLIGHT.ENTRY_SPEED,
            true
        )
        local trainer_distance = distance_between(
            state.helicopter,
            state.trainer
        ) or 0.0
        local recently_rendered = true
        pcall(function()
            recently_rendered = state.helicopter:WasRecentlyRendered(
                0.6
            )
        end)
        local now = get_time_seconds()
        local departure_age = now
            - (state.helicopter_departure_started_at or now)
        if departure_age >= 1
            and trainer_distance >= 3200.0
            and (
                not recently_rendered
                or trainer_distance
                    >= FLIGHT.DEPARTURE_DISTANCE
                or (distance ~= nil and distance <= 120.0)
            )
        then
            clear_helicopter_state(
                state,
                true,
                "outside the player's view"
            )
        end
        return
    end

    local destination = get_helicopter_station_location(
        state.trainer,
        state.helicopter_target
    )
    local speed = mode == "arriving"
        and FLIGHT.ENTRY_SPEED
        or FLIGHT.SUPPORT_SPEED
    local distance = persistent_callbacks.move_helicopter_smooth(
        state,
        destination,
        speed,
        true
    )
    if mode == "arriving"
        and distance ~= nil
        and distance <= 220.0
    then
        state.helicopter_mode = "support"
        log("Armed helicopter arrived on station")
    end
    update_helicopter_weapon_aim(state)
end

local function maintain_all_helicopter_motion()
    for _, state in pairs(installed_zoes) do
        if not state.helicopter_clearing
            and is_valid(state.helicopter)
        then
            update_helicopter_motion_state(state)
        end
    end
end

local function is_helicopter_rocket_safe(state, target)
    if not is_safe_enemy_target(state, target) then
        return false
    end

    local function too_close(actor, minimum_distance)
        if not is_valid(actor) then
            return false
        end
        local distance = distance_between(actor, target)
        return distance ~= nil and distance < minimum_distance
    end

    if too_close(state.trainer, HELICOPTER_ROCKET_SAFE_DISTANCE)
        or too_close(
            generation_actor(state, state.generation),
            HELICOPTER_ROCKET_SAFE_DISTANCE
        )
        or too_close(state.helicopter, 700.0)
    then
        return false
    end

    for _, party_state in pairs(installed_zoes) do
        if too_close(
            generation_actor(party_state, party_state.generation),
            HELICOPTER_ROCKET_SAFE_DISTANCE
        ) then
            return false
        end
    end

    local active_pal = nil
    if is_valid(state.holder) then
        pcall(function()
            active_pal = state.holder:TryGetSpawnedOtomo()
        end)
    end
    if too_close(active_pal, HELICOPTER_ROCKET_SAFE_DISTANCE) then
        return false
    end

    local utility = get_pal_utility()
    if is_valid(utility) and is_valid(state.helicopter) then
        local trace_ok, clear_shot = pcall(function()
            return utility:LineTraceToTarget_ForAIAttack(
                state.helicopter,
                target,
                80.0
            )
        end)
        if trace_ok and clear_shot == false then
            return false
        end
    end
    return true
end

local function maintain_support_helicopter(state, target, now)
    local valid_target = is_safe_enemy_target(state, target)
    local helicopter = state.helicopter
    if helicopter == nil then
        if valid_target and state.support_ready then
            return summon_support_helicopter(
                state,
                target,
                now,
                "arriving"
            )
        end
        return false
    end
    if not is_valid(helicopter)
        or get_actor_address(helicopter)
            ~= state.helicopter_address
    then
        clear_helicopter_state(state, false, nil)
        return false
    end
    if not state.support_ready then
        clear_helicopter_state(
            state,
            true,
            "Zoe support ended"
        )
        return false
    end

    if valid_target then
        state.helicopter_target = target
        state.helicopter_last_combat_at = now
        if state.helicopter_mode == "departing" then
            state.helicopter_mode = "arriving"
            state.helicopter_departure_target = nil
            state.helicopter_departure_started_at = nil
            log("Combat resumed; armed helicopter is returning")
        end
    else
        state.helicopter_target = nil
        if state.helicopter_mode ~= "mounted"
            and state.helicopter_mode ~= "boarding_approach"
            and state.helicopter_mode ~= "zoe_boarding"
            and state.helicopter_mode ~= "departing"
            and state.helicopter_last_combat_at ~= nil
            and now - state.helicopter_last_combat_at
                >= FLIGHT.COMBAT_END_GRACE
        then
            begin_helicopter_departure(state, now)
        end
    end

    if not state.helicopter_stabilized then
        local hard_stabilize =
            state.helicopter_stabilize_at == nil
                or now >= state.helicopter_stabilize_at
        if hard_stabilize then
            keep_support_helicopter_visible(helicopter)
        end
        stabilize_support_helicopter(
            helicopter,
            hard_stabilize
        )
        if hard_stabilize then
            persistent_callbacks.enforce_helicopter_posture(state)
            state.helicopter_stabilized = true
        end
    end
    suppress_helicopter_status_ui(state, helicopter)

    if type(state.helicopter_level) == "number"
        and not state.helicopter_level_synced
    then
        local parameter_component =
            get_character_parameter_component(helicopter)
        local level_synced, reported_level =
            try_apply_helicopter_actor_level(
                parameter_component,
                state.helicopter_level,
                helicopter
            )
        state.helicopter_level_synced =
            level_synced == true
        state.helicopter_reported_level =
            reported_level
    end

    if state.helicopter_mode ~= "support" then
        release_helicopter_weapons(helicopter)
        return true
    end

    if not valid_target then
        release_helicopter_weapons(helicopter)
        return true
    end

    local front_gun = get_cached_helicopter_weapon(
        state,
        HELICOPTER_FRONT_GUN_PROPERTY,
        "helicopter_front_gun"
    )
    if is_valid(front_gun) then
        pcall(function()
            if not front_gun.IsShooting then
                front_gun:PullTrigger()
            end
        end)
    end

    local wing_missiles = get_cached_helicopter_weapon(
        state,
        HELICOPTER_WING_MISSILE_PROPERTY,
        "helicopter_wing_missiles"
    )
    if is_valid(wing_missiles) then
        if not state.helicopter_safe_rockets then
            pcall(function()
                wing_missiles:ReleaseTrigger()
            end)
        end
    end

    local last_missile = state.last_helicopter_missile
        or (now - HELICOPTER_MISSILE_INTERVAL)
    if now - last_missile
        >= HELICOPTER_MISSILE_INTERVAL
        and is_valid(wing_missiles)
        and state.helicopter_safe_rockets
        and is_helicopter_rocket_safe(state, target)
    then
        local fired = pcall(function()
            wing_missiles:ReleaseTrigger()
            wing_missiles:PullTrigger()
        end)
        if fired then
            state.last_helicopter_missile = now
            state.helicopter_missile_burst_id =
                (state.helicopter_missile_burst_id or 0) + 1
            schedule_helicopter_missile_release(
                state,
                state.helicopter_missile_burst_id
            )
            log(
                "Helicopter launched a non-homing rocket salvo"
            )
        end
    end
    return true
end

local function clear_idle_combat_state(state, actor, shooter)
    if state.idle_combat_cleared then
        return
    end

    if is_valid(shooter) then
        pcall(function()
            shooter:SetShootingHold(false)
            shooter:ReleaseTrigger()
        end)
    end

    local controller = state.controller
    if not is_valid(controller) then
        controller = get_controller(actor)
        state.controller = controller
    end
    if is_valid(controller) then
        pcall(function()
            controller.R1AttackTarget = nil
        end)
        call_controller_event(
            controller,
            "SetHateEnemiesToOtomo",
            false
        )
    end

    state.fire_in_progress = false
    state.reload_in_progress = false
    state.dodge_in_progress = false
    state.last_target_address = nil
    state.remembered_target = nil
    state.remembered_target_address = nil
    state.remembered_target_module = nil
    state.remembered_target_shared = nil
    state.remembered_target_at = nil
    state.idle_combat_cleared = true
    log("No party combat target; Zoe is holding neutral-safe fire")
end

local function command_native_attack(
    state,
    target,
    force_attack,
    known_distance
)
    if not is_valid(target) then
        return
    end

    local now = get_time_seconds()
    local target_address = get_actor_address(target)
    local target_changed =
        target_address ~= nil
        and target_address ~= state.last_target_address
    if not target_changed
        and now - state.last_attack_command < AI_COMMAND_INTERVAL
    then
        return
    end

    local actor =
        generation_actor(state, state.generation)
    local controller = state.controller
    if not is_valid(controller) then
        controller = get_controller(actor)
        state.controller = controller
    end
    if not is_valid(controller) then
        return
    end

    -- Keep the enemy in the controller's native attack slot and explicitly
    -- cancel the far-return flag.  This prevents the support Zoe from dropping
    -- a valid fight just to run back to her trainer.
    pcall(function()
        controller.R1AttackTarget = target
    end)
    call_controller_event(controller, "SetIsReturningFromFar", false)
    call_controller_event(controller, "SetHateEnemiesToOtomo", true)

    local should_reengage =
        target_changed
        or (
            force_attack
            and not is_battle_mode(actor)
            and now - state.last_forced_attack
                >= AI_REENGAGE_INTERVAL
        )
    if should_reengage then
        call_controller_event(
            controller,
            "AttackForEnemy",
            target
        )
        state.last_forced_attack = now
    end

    local distance = known_distance
        or distance_between(actor, target)
    if distance ~= nil
        and distance >= AI_APPROACH_DISTANCE
        and now - state.last_approach_command >= AI_APPROACH_INTERVAL
    then
        local _, combat_module = get_combat_context(actor)
        local moved = false
        if is_valid(combat_module) then
            local move_ok, move_result = pcall(function()
                return combat_module:AIMoveToTargetActor(target)
            end)
            moved = move_ok and move_result == true
        end
        if not moved then
            local utility = get_pal_utility()
            if is_valid(utility) then
                pcall(function()
                    utility:PalAIMoveToTargetActor(controller, target)
                end)
            end
        end
        state.last_approach_command = now
    end

    if target_changed then
        state.last_target_address = target_address
        state.idle_combat_cleared = false
        log(
            "Validated party combat target acquired; native pathing "
                .. "and tactical fire enabled"
        )
    end
    state.last_attack_command = now
end

local function weapon_type_name(weapon_type)
    if weapon_type == WEAPON_THROW_OBJECT then
        return "frag grenade"
    elseif weapon_type == WEAPON_SHOTGUN then
        return "shotgun"
    elseif weapon_type == WEAPON_SNIPER_RIFLE then
        return "sniper rifle"
    elseif weapon_type == WEAPON_ROCKET_LAUNCHER then
        return "rocket launcher"
    end
    return "assault rifle"
end

local function configure_weapon_accuracy(
    shooter,
    weapon,
    weapon_type
)
    if weapon_type ~= WEAPON_ASSAULT_RIFLE
        or not is_valid(shooter)
        or not is_valid(weapon)
    then
        return
    end

    pcall(function()
        shooter.IsUseBlurUpdate = false
        shooter.CurrentBulletBlurRate = 0.0
        shooter.RapidFireBlur = 0.0
        shooter:SetOverrideRotationFlags(true, false)

        weapon.RecoilYawRange = 0.0
        weapon.RecoilPitchTotalMax = 0.0
        weapon.RecoilPowerRate = 0.0
        weapon.IsOverrideTargetRayCastMaxDegree = true
        weapon.OverrideTargetRayCastMaxDegree = 15.0
    end)
end

local function equip_weapon_type(
    state,
    weapon_type,
    on_equipped,
    on_failed
)
    if state.weapon_switch_pending then
        return false
    end

    local generation = state.generation
    local actor, shooter, generator =
        get_runtime_components(state, generation)
    if not is_valid(actor) or not is_valid(generator) then
        if on_failed ~= nil then
            pcall(on_failed)
        end
        return false
    end

    local current_weapon =
        get_current_generated_weapon(generator)
    if state.current_weapon_type == weapon_type
        and is_valid(current_weapon)
    then
        configure_weapon_accuracy(
            shooter,
            current_weapon,
            weapon_type
        )
        if on_equipped ~= nil then
            pcall(on_equipped, generation)
        end
        return true
    end

    state.weapon_switch_pending = true
    local generated_ok, generated_error = pcall(function()
        generator:GenerateWeapn(weapon_type, true)
    end)
    if not generated_ok then
        state.weapon_switch_pending = false
        log(
            "Could not generate "
                .. weapon_type_name(weapon_type)
                .. ": "
                .. tostring(generated_error)
        )
        if on_failed ~= nil then
            pcall(on_failed)
        end
        return false
    end

    ExecuteWithDelay(900, function()
        ExecuteInGameThread(function()
            if state.generation ~= generation then
                return
            end
            state.weapon_switch_pending = false

            local current_actor, shooter, current_generator =
                get_runtime_components(state, generation)
            if not is_valid(current_actor)
                or not is_valid(shooter)
                or not is_valid(current_generator)
            then
                if on_failed ~= nil then
                    pcall(on_failed)
                end
                return
            end

            local weapon =
                get_current_generated_weapon(current_generator)
            if not is_valid(weapon) then
                log(
                    "Generated "
                        .. weapon_type_name(weapon_type)
                        .. " actor was not available"
                )
                if on_failed ~= nil then
                    pcall(on_failed)
                end
                return
            end

            local equipped_ok, equipped_error = pcall(function()
                shooter:ChangeWeapon(weapon, true)
                current_generator:EquipWeapon()
            end)
            if not equipped_ok then
                log(
                    "Could not equip "
                        .. weapon_type_name(weapon_type)
                        .. ": "
                        .. tostring(equipped_error)
                )
                if on_failed ~= nil then
                    pcall(on_failed)
                end
                return
            end

            state.current_weapon_type = weapon_type
            state.last_weapon_change = get_time_seconds()
            configure_weapon_accuracy(
                shooter,
                weapon,
                weapon_type
            )
            log("Equipped " .. weapon_type_name(weapon_type))

            if on_equipped ~= nil then
                local callback_ok, callback_error =
                    pcall(on_equipped, generation)
                if not callback_ok then
                    log(
                        "Weapon callback failed: "
                            .. tostring(callback_error)
                    )
                end
            end
        end)
    end)
    return true
end

local function choose_firearm(distance, current_weapon_type)
    if current_weapon_type == WEAPON_SHOTGUN
        and distance <= 1350.0
    then
        return WEAPON_SHOTGUN
    elseif current_weapon_type == WEAPON_SNIPER_RIFLE
        and distance >= 3800.0
    then
        return WEAPON_SNIPER_RIFLE
    elseif current_weapon_type == WEAPON_ASSAULT_RIFLE
        and distance >= 900.0
        and distance <= 4500.0
    then
        return WEAPON_ASSAULT_RIFLE
    end
    if distance <= SHOTGUN_MAX_DISTANCE then
        return WEAPON_SHOTGUN
    elseif distance >= SNIPER_MIN_DISTANCE then
        return WEAPON_SNIPER_RIFLE
    end
    return WEAPON_ASSAULT_RIFLE
end

local function aim_at_target(actor, shooter, target)
    local zoe_location = get_location(actor)
    local target_location = nil
    local utility = get_pal_utility()
    if is_valid(utility) then
        pcall(function()
            target_location = copy_vector(
                utility:GetTargetActorAimSocketLocation(target)
            )
        end)
    end
    if target_location == nil then
        target_location = get_location(target)
        if target_location ~= nil then
            target_location.Z = target_location.Z + 90.0
        end
    end
    if zoe_location == nil or target_location == nil then
        return false
    end
    local direction =
        normalized_direction(zoe_location, target_location)
    if direction == nil then
        return false
    end

    local horizontal = math.sqrt(
        direction.X * direction.X
            + direction.Y * direction.Y
    )
    local yaw = math.deg(math.atan(direction.Y, direction.X))
    local pitch = math.deg(math.atan(direction.Z, horizontal))
    local control_rotation = {
        Pitch = pitch,
        Yaw = yaw,
        Roll = 0.0,
    }
    local body_rotation = {
        Pitch = 0.0,
        Yaw = yaw,
        Roll = 0.0,
    }
    local controller = get_controller(actor)

    local ok = pcall(function()
        if is_valid(controller) then
            controller:SetControlRotation(control_rotation)
        end
        actor:K2_SetActorRotation(body_rotation, false)
        shooter:SetOverrideRotationFlags(true, false)
        shooter:SetTargetDirection(direction)
        shooter:SetRequestAiming(0, true)
        shooter:SetAiming(0, true)
        shooter:StartAim()
    end)
    return ok
end

local function is_explosive_position_safe(
    state,
    actor,
    target,
    minimum_distance
)
    if not is_safe_enemy_target(state, target) then
        return false
    end
    local target_to_zoe = distance_between(target, actor)
    local target_to_trainer =
        distance_between(target, state.trainer)
    if target_to_zoe == nil
        or target_to_trainer == nil
        or target_to_zoe < minimum_distance
        or target_to_trainer < minimum_distance
    then
        return false
    end

    for _, party_state in pairs(installed_zoes) do
        local party_actor = generation_actor(
            party_state,
            party_state.generation
        )
        if is_valid(party_actor) then
            local party_distance = distance_between(target, party_actor)
            if party_distance ~= nil
                and party_distance < minimum_distance
            then
                return false
            end
        end
    end

    local utility = get_pal_utility()
    if is_valid(utility) then
        local trace_ok, clear_shot = pcall(function()
            return utility:LineTraceToTarget_ForAIAttack(
                actor,
                target,
                60.0
            )
        end)
        if trace_ok and clear_shot == false then
            return false
        end
    end
    return true
end

local function schedule_release_trigger(
    state,
    generation,
    delay_ms,
    on_released
)
    ExecuteWithDelay(delay_ms, function()
        ExecuteInGameThread(function()
            local _, shooter =
                get_runtime_components(state, generation)
            if is_valid(shooter) then
                pcall(function()
                    shooter:ReleaseTrigger()
                end)
            end
            if state.generation == generation
                and on_released ~= nil
            then
                pcall(on_released)
            end
        end)
    end)
end

local function finish_assault_burst(
    state,
    generation
)
    if state.generation ~= generation then
        return
    end

    local _, shooter =
        get_runtime_components(state, generation)
    if is_valid(shooter) then
        pcall(function()
            shooter:SetShootingHold(false)
            shooter:ReleaseTrigger()
        end)
    end

    state.fire_in_progress = false
    state.reload_in_progress = true
    state.last_fire = get_time_seconds()
    log(
        tostring(ASSAULT_BURST_ROUNDS)
            .. "-round assault timing window completed; native "
            .. "reload requested"
    )

    if is_valid(shooter) then
        pcall(function()
            shooter:ReloadWeapon()
        end)
    end

    ExecuteWithDelay(ASSAULT_RELOAD_MS, function()
        ExecuteInGameThread(function()
            if state.generation ~= generation then
                return
            end

            local _, current_shooter =
                get_runtime_components(state, generation)
            if is_valid(current_shooter) then
                pcall(function()
                    current_shooter:SetShootingHold(false)
                end)
            end
            state.reload_in_progress = false
            log("Assault rifle reload completed")
        end)
    end)
end

local function start_assault_burst(state, target)
    local generation = state.generation
    local actor, shooter, generator =
        get_runtime_components(state, generation)
    if not is_valid(actor)
        or not is_valid(shooter)
        or not is_valid(generator)
        or not aim_at_target(actor, shooter, target)
    then
        return false
    end

    local ok = pcall(function()
        shooter:SetShootingHold(true)
        shooter:PullTrigger()
    end)
    if not ok then
        return false
    end

    state.fire_in_progress = true
    state.last_fire = get_time_seconds()
    log("Assault rifle 17-round continuous burst started")
    ExecuteWithDelay(ASSAULT_BURST_FALLBACK_MS, function()
        ExecuteInGameThread(function()
            if state.generation == generation
                and state.fire_in_progress
            then
                finish_assault_burst(state, generation)
            end
        end)
    end)
    return true
end

local function try_evasive_reposition(
    state,
    actor,
    target,
    distance
)
    local now = get_time_seconds()
    if state.dodge_in_progress
        or state.fire_in_progress
        or state.reload_in_progress
        or state.weapon_switch_pending
        or state.grenade_in_progress
        or state.missile_in_progress
        or distance < DODGE_MIN_DISTANCE
        or distance > DODGE_MAX_DISTANCE
        or now - state.last_dodge < DODGE_COOLDOWN
    then
        return false
    end

    local actor_location = get_location(actor)
    local target_location = get_location(target)
    local controller = get_controller(actor)
    if actor_location == nil
        or target_location == nil
        or not is_valid(controller)
    then
        return false
    end
    local toward =
        normalized_direction(actor_location, target_location)
    if toward == nil then
        return false
    end

    local side = state.dodge_side or 1
    local destination = {
        X = actor_location.X
            + (-toward.Y * DODGE_DISTANCE * side)
            - (toward.X * 120.0),
        Y = actor_location.Y
            + (toward.X * DODGE_DISTANCE * side)
            - (toward.Y * 120.0),
        Z = actor_location.Z,
    }
    local moved = pcall(function()
        controller:MoveToLocation(
            destination,
            80.0,
            false,
            true,
            true,
            true,
            nil,
            true
        )
    end)
    if not moved then
        return false
    end

    state.dodge_side = -side
    state.dodge_in_progress = true
    state.last_dodge = now
    state.last_attack_command = now
    state.last_approach_command = now
    log("Evasive side-step initiated while tracking the enemy")

    local generation = state.generation
    ExecuteWithDelay(DODGE_DURATION_MS, function()
        ExecuteInGameThread(function()
            if state.generation == generation then
                state.dodge_in_progress = false
            end
        end)
    end)
    return true
end

local function return_to_firearm(state)
    if state == nil then
        return
    end

    state.grenade_in_progress = false
    state.missile_in_progress = false
    state.fire_in_progress = false
    state.reload_in_progress = false
    state.dodge_in_progress = false

    local target = get_shared_combat_context(state)
    local actor =
        generation_actor(state, state.generation)
    local distance = distance_between(actor, target)
    local firearm = WEAPON_ASSAULT_RIFLE
    if distance ~= nil and is_valid(target) then
        firearm = choose_firearm(distance, state.current_weapon_type)
    end
    equip_weapon_type(state, firearm)
end

local function throw_grenade(state)
    if state.grenade_in_progress
        or state.missile_in_progress
    then
        return false
    end

    state.grenade_in_progress = true
    state.last_grenade = get_time_seconds()
    local started = equip_weapon_type(
        state,
        WEAPON_THROW_OBJECT,
        function(generation)
            local actor, shooter =
                get_runtime_components(state, generation)
            local target =
                get_shared_combat_context(state)
            if not is_valid(actor)
                or not is_valid(shooter)
                or not is_safe_enemy_target(state, target)
                or not is_explosive_position_safe(
                    state,
                    actor,
                    target,
                    GRENADE_SAFE_DISTANCE
                )
                or not aim_at_target(actor, shooter, target)
            then
                return_to_firearm(state)
                return
            end

            local pull_ok, pull_error = pcall(function()
                shooter:PullTrigger()
            end)
            if pull_ok then
                log("Threw a tactical frag grenade")
            else
                log(
                    "Grenade trigger failed: "
                        .. tostring(pull_error)
                )
            end

            schedule_release_trigger(
                state,
                generation,
                650
            )
            ExecuteWithDelay(2300, function()
                ExecuteInGameThread(function()
                    if state.generation == generation then
                        return_to_firearm(state)
                    end
                end)
            end)
        end,
        function()
            state.grenade_in_progress = false
        end
    )
    if not started then
        state.grenade_in_progress = false
    end
    return started
end

local function launch_missile_barrage(state)
    if state.missile_in_progress
        or state.grenade_in_progress
    then
        return false
    end

    state.missile_in_progress = true
    state.last_missile = get_time_seconds()
    local started = equip_weapon_type(
        state,
        WEAPON_ROCKET_LAUNCHER,
        function(generation)
            local actor, shooter =
                get_runtime_components(state, generation)
            local target =
                get_shared_combat_context(state)
            if not is_valid(actor)
                or not is_valid(shooter)
                or not is_safe_enemy_target(state, target)
                or not is_explosive_position_safe(
                    state,
                    actor,
                    target,
                    MISSILE_SAFE_DISTANCE
                )
                or not aim_at_target(actor, shooter, target)
            then
                return_to_firearm(state)
                return
            end

            local pull_ok, pull_error = pcall(function()
                shooter:PullTrigger()
            end)
            if pull_ok then
                log("Fired a safe single rocket")
            else
                log(
                    "Missile trigger failed: "
                        .. tostring(pull_error)
                )
            end

            schedule_release_trigger(
                state,
                generation,
                350
            )
            ExecuteWithDelay(2400, function()
                ExecuteInGameThread(function()
                    if state.generation == generation then
                        return_to_firearm(state)
                    end
                end)
            end)
        end,
        function()
            state.missile_in_progress = false
        end
    )
    if not started then
        state.missile_in_progress = false
    end
    return started
end

local function fire_current_weapon(state, target)
    if state.fire_in_progress
        or state.reload_in_progress
        or state.dodge_in_progress
        or state.weapon_switch_pending
        or state.grenade_in_progress
        or state.missile_in_progress
        or not is_valid(target)
    then
        return false
    end

    if state.current_weapon_type == WEAPON_ASSAULT_RIFLE then
        return start_assault_burst(state, target)
    end

    local interval = 1
    local hold_time = 500
    if state.current_weapon_type == WEAPON_SHOTGUN then
        interval = 2
        hold_time = 180
    elseif state.current_weapon_type == WEAPON_SNIPER_RIFLE then
        interval = 3
        hold_time = 180
    end
    if get_time_seconds() - state.last_fire < interval then
        return false
    end

    local generation = state.generation
    local actor, shooter =
        get_runtime_components(state, generation)
    if not is_valid(actor)
        or not is_valid(shooter)
        or not aim_at_target(actor, shooter, target)
    then
        return false
    end

    local ok = pcall(function()
        shooter:PullTrigger()
    end)
    if not ok then
        return false
    end

    state.fire_in_progress = true
    state.last_fire = get_time_seconds()
    schedule_release_trigger(
        state,
        generation,
        hold_time,
        function()
            state.fire_in_progress = false
        end
    )
    return true
end

local function maintain_tactical_combat(state, tick_time)
    if state == nil then
        return
    end

    local now = tick_time or get_time_seconds()
    local actor =
        generation_actor(state, state.generation)
    if not is_valid(actor) then
        return
    end

    local _, shooter, generator =
        get_runtime_components(state, state.generation)
    if not state.tactical_initialized
        or state.last_attack_command == nil
        or state.last_forced_attack == nil
        or state.last_approach_command == nil
    then
        state.tactical_initialized =
            initialize_tactical_state(state)
        if not state.tactical_initialized then
            return
        end
    elseif not is_valid(shooter) or not is_valid(generator) then
        state.tactical_initialized =
            initialize_tactical_state(state)
        return
    end

    local target, combat_module, shared_target =
        get_shared_combat_context(state)
    maintain_support_helicopter(state, target, now)
    if state.helicopter_mode == "boarding_approach"
        or state.helicopter_mode == "zoe_boarding"
        or state.helicopter_mode == "mounted"
    then
        return
    end
    if not is_valid(target) then
        if now - state.last_attack_command
            >= AI_COMMAND_INTERVAL
        then
            clear_idle_combat_state(state, actor, shooter)
            state.last_attack_command = now
        end
    end
    if not is_valid(target) then
        if not state.weapon_switch_pending
            and not state.grenade_in_progress
            and not state.missile_in_progress
            and not state.reload_in_progress
            and not state.dodge_in_progress
            and state.current_weapon_type
                ~= WEAPON_ASSAULT_RIFLE
            and now - state.last_weapon_change >= 3
        then
            equip_weapon_type(state, WEAPON_ASSAULT_RIFLE)
        end
        return
    end
    if not is_safe_enemy_target(state, target) then
        return
    end

    local distance = distance_between(actor, target)
    command_native_attack(
        state,
        target,
        shared_target
            or not is_battle_mode(actor)
            or now - state.last_fire >= 2.4,
        distance
    )

    if distance == nil then
        return
    end

    if state.fire_in_progress
        and state.current_weapon_type == WEAPON_ASSAULT_RIFLE
    then
        aim_at_target(actor, shooter, target)
        return
    end
    if state.reload_in_progress or state.dodge_in_progress then
        aim_at_target(actor, shooter, target)
        return
    end
    if try_evasive_reposition(state, actor, target, distance) then
        aim_at_target(actor, shooter, target)
        return
    end

    if not state.weapon_switch_pending
        and not state.grenade_in_progress
        and not state.missile_in_progress
        and distance >= MISSILE_MIN_DISTANCE
        and distance <= MISSILE_MAX_DISTANCE
        and now - state.last_missile
            >= MISSILE_COOLDOWN
        and is_explosive_position_safe(
            state,
            actor,
            target,
            MISSILE_SAFE_DISTANCE
        )
        and launch_missile_barrage(state)
    then
        return
    end

    if not state.weapon_switch_pending
        and not state.grenade_in_progress
        and not state.missile_in_progress
        and distance >= GRENADE_MIN_DISTANCE
        and distance <= GRENADE_MAX_DISTANCE
        and now - state.last_grenade >= 16
    then
        local target_count = count_valid_targets(combat_module)
        local grenade_cooldown = target_count >= 2 and 16 or 28
        if now - state.last_grenade >= grenade_cooldown
            and is_explosive_position_safe(
                state,
                actor,
                target,
                GRENADE_SAFE_DISTANCE
            )
            and throw_grenade(state)
        then
            return
        end
    end

    if state.weapon_switch_pending
        or state.grenade_in_progress
        or state.missile_in_progress
    then
        return
    end

    local desired_weapon = choose_firearm(
        distance,
        state.current_weapon_type
    )
    if desired_weapon ~= state.current_weapon_type
        and now - state.last_weapon_change >= 3
    then
        equip_weapon_type(state, desired_weapon)
        return
    end
    fire_current_weapon(state, target)
end

-- Key installations by the stable individual handle instead of by the
-- current actor address.  A Pal can receive several actor instances during a
-- single play session; actor-address keys caused duplicate state machines to
-- control the same Zoe after a defeat or native respawn.

local function pause_manual_support(state, force_teardown, reason)
    if state == nil
        or (not state.support_ready and force_teardown ~= true)
    then
        return
    end

    local was_support_ready = state.support_ready == true
    local runtime_actor = generation_actor(state, state.generation)

    if is_valid(runtime_actor) and is_valid(state.runtime_shooter) then
        pcall(function()
            state.runtime_shooter:SetShootingHold(false)
            state.runtime_shooter:ReleaseTrigger()
        end)
    end

    if is_valid(runtime_actor) and is_valid(state.controller) then
        pcall(function()
            state.controller.R1AttackTarget = nil
            state.controller:StopMovement()
        end)
    end

    clear_helicopter_state(
        state,
        true,
        reason or "Zoe recalled"
    )

    state.generation = (state.generation or 0) + 1
    state.support_ready = false
    state.tactical_initialized = false
    state.runtime_generation = nil
    state.runtime_shooter = nil
    state.runtime_generator = nil
    state.controller = nil
    state.current_weapon_type = nil
    state.weapon_switch_pending = false
    state.grenade_in_progress = false
    state.missile_in_progress = false
    state.fire_in_progress = false
    state.reload_in_progress = false
    state.dodge_in_progress = false
    state.last_visible_refresh = nil
    state.remembered_target = nil
    state.remembered_target_address = nil
    state.remembered_target_module = nil
    state.remembered_target_shared = nil
    state.remembered_target_at = nil
    state.mounted_aim_target = nil
    state.mounted_aim_target_refreshed_at = nil
    if was_support_ready then
        log(
            reason
                or "Manual Zoe recall detected; tactical support paused"
        )
    end
end

runtime_state.teardown_all = function()
    if not runtime_is_active() then
        return
    end
    for _, state in pairs(installed_zoes) do
        pause_manual_support(
            state,
            true,
            "ZoeSupportFire runtime reloaded; old support state cleared"
        )
    end
end

local function maintain_installed_zoes()
    for state_key, state in pairs(installed_zoes) do
        if not is_valid(state.handle) then
            pause_manual_support(
                state,
                true,
                "Party Zoe handle invalidated; support state cleared"
            )
            installed_zoes[state_key] = nil
        else
            local actor = get_state_actor(state)
            if not is_valid(state.trainer) and is_valid(actor) then
                state.trainer = get_trainer(actor)
            end
            if not is_valid(state.holder)
                and is_valid(state.trainer)
            then
                state.holder = get_otomo_holder(state.trainer)
            end

            if not is_valid(state.trainer)
                or not is_valid(state.holder)
            then
                pause_manual_support(state)
                installed_zoes[state_key] = nil
            elseif not is_valid(actor) then
                pause_manual_support(state)
                state.actor = nil
                state.actor_address = nil
                state.was_active = false
                state.has_seen_inactive = true
            else
                local active = false
                pcall(function()
                    active = actor:GetActiveActorFlag()
                end)

                if not active then
                    pause_manual_support(state)
                    state.actor = actor
                    state.actor_address = get_actor_address(actor)
                    state.was_active = false
                    state.has_seen_inactive = true
                else
                    local now = get_time_seconds()
                    local current_address = get_actor_address(actor)
                    local previous_address = state.actor_address
                    local actor_replaced = state.was_active == true
                        and state.support_ready == true
                        and current_address ~= nil
                        and previous_address ~= current_address
                    if actor_replaced then
                        pause_manual_support(
                            state,
                            true,
                            "Zoe actor instance changed; stale runtime "
                                .. "objects cleared"
                        )
                        state.actor = nil
                        state.actor_address = nil
                        state.was_active = false
                        state.has_seen_inactive = true
                    end
                    local newly_summoned =
                        actor_replaced
                        or (
                            state.has_seen_inactive
                            and not state.was_active
                        )

                    state.actor = actor
                    state.actor_address = current_address
                    state.was_active = true
                    if newly_summoned then
                        apply_visible_native_state(
                            actor,
                            state.trainer,
                            false
                        )
                        ensure_zoe_partner_skill_component(
                            state,
                            actor
                        )
                        refresh_zoe_partner_skill_ui(actor)
                        state.last_visible_refresh = now
                        state.tactical_initialized =
                            initialize_tactical_state(state)
                        state.support_ready = true
                        log(
                            "Manual Zoe summon detected; tactical "
                                .. "support enabled"
                        )
                    elseif state.support_ready
                        and state.helicopter_mode
                            ~= "boarding_approach"
                        and state.helicopter_mode
                            ~= "zoe_boarding"
                        and state.helicopter_mode ~= "mounted"
                        and (
                            state.last_visible_refresh == nil
                        or now - state.last_visible_refresh
                            >= VISIBLE_STATE_REFRESH_INTERVAL
                        )
                    then
                        apply_visible_native_state(
                            actor,
                            state.trainer,
                            false
                        )
                        state.last_visible_refresh = now
                    end

                    if state.support_ready then
                        local zoe_level = get_zoe_level(state)
                        if is_valid(state.helicopter)
                            and type(zoe_level) == "number"
                            and (
                                state.helicopter_level ~= zoe_level
                                or not state.helicopter_level_synced
                            )
                        then
                            local previous_level = state.helicopter_level
                            local parameter_component =
                                get_character_parameter_component(
                                    state.helicopter
                                )
                            local level_synced, reported_level =
                                try_apply_helicopter_actor_level(
                                    parameter_component,
                                    zoe_level,
                                    state.helicopter
                                )
                            state.helicopter_level = zoe_level
                            state.helicopter_level_synced =
                                level_synced == true
                            state.helicopter_reported_level =
                                reported_level
                            if previous_level ~= zoe_level then
                                local weapon_power_applied,
                                    safe_rockets_applied =
                                    configure_helicopter_weapon_power(
                                        state.helicopter,
                                        zoe_level
                                    )
                                state.helicopter_safe_rockets =
                                    safe_rockets_applied == true
                                log(
                                    "Helicopter level followed Zoe: "
                                        .. tostring(zoe_level)
                                        .. ", weapon power synced="
                                        .. tostring(
                                            weapon_power_applied == true
                                        )
                                )
                            end
                        end
                        maintain_tactical_combat(state, now)
                    end
                end
            end
        end
    end
end

local function get_active_manual_zoe_state()
    for _, state in pairs(installed_zoes) do
        if state.support_ready then
            local actor =
                generation_actor(state, state.generation)
            if is_valid(actor) then
                local active = false
                pcall(function()
                    active = actor:GetActiveActorFlag()
                end)
                if active then
                    return state
                end
            end
        end
    end
    return nil
end

local function toggle_helicopter_boarding(input_source)
    local state = get_active_manual_zoe_state()
    if state == nil then
        return
    end

    local now = get_time_seconds()
    local last_toggle = state.last_partner_skill_toggle_at
    if type(last_toggle) == "number"
        and now - last_toggle < FLIGHT.F_HOLD_DEDUP_SECONDS
    then
        return
    end
    state.last_partner_skill_toggle_at = now

    if state.helicopter_mode == "mounted"
        or state.helicopter_mode == "zoe_boarding"
        or state.helicopter_mode == "boarding_approach"
    then
        restore_player_from_helicopter_mount(state, true)
        local target = get_shared_combat_context(state)
        if is_valid(target) then
            state.helicopter_target = target
            state.helicopter_last_combat_at = now
            state.helicopter_mode = "support"
        else
            begin_helicopter_departure(state, now)
        end
        log(
            "Partner-skill hold released the helicopter mount via "
                .. tostring(input_source or "native event")
        )
        return
    end

    if is_valid(state.helicopter) then
        state.helicopter_mode = "boarding_approach"
        state.helicopter_departure_target = nil
        state.helicopter_departure_started_at = nil
        release_helicopter_weapons(state.helicopter)
        log(
            "Partner-skill hold called the helicopter to the player via "
                .. tostring(input_source or "native event")
        )
        return
    end

    local target = get_shared_combat_context(state)
    if not summon_support_helicopter(
        state,
        target,
        now,
        "boarding_approach"
    ) then
        log(
            "Partner skill failed to call the armed helicopter; "
                .. "hold F to retry"
        )
    else
        log(
            "Partner-skill hold spawned a boarding helicopter outside "
                .. "the camera via "
                .. tostring(input_source or "native event")
        )
    end
end

local function register_partner_skill_hold_hook()
    if partner_skill_hold_hook_registered then
        return true
    end

    local ok, pre_hook_id, post_hook_id = pcall(function()
        return RegisterHook(
            "/Script/Pal.PalPlayerController:OnLongPressedCoopButton",
            function()
            end,
            function(context)
                if not runtime_is_active() then
                    return
                end
                local state = get_active_manual_zoe_state()
                if state == nil then
                    return
                end
                local hook_controller = unwrap_parameter(context)
                local player_controller = get_controller(state.trainer)
                if is_valid(hook_controller)
                    and is_valid(player_controller)
                    and get_actor_address(hook_controller)
                        ~= get_actor_address(player_controller)
                then
                    return
                end
                ExecuteWithDelay(1, function()
                    if not runtime_is_active() then
                        return
                    end
                    ExecuteInGameThread(function()
                        if not runtime_is_active() then
                            return
                        end
                        toggle_helicopter_boarding("native event")
                    end)
                end)
            end
        )
    end)
    if ok then
        partner_skill_hold_hook_registered = true
        table.insert(runtime_state.hooks, {
            path = "/Script/Pal.PalPlayerController:OnLongPressedCoopButton",
            pre = pre_hook_id,
            post = post_hook_id
        })
        log(
            "Native long-hold partner-skill input registered (hooks "
                .. tostring(pre_hook_id)
                .. ", "
                .. tostring(post_hook_id)
                .. ")"
        )
        return true
    end

    log(
        "Could not register native partner-skill hold input: "
            .. tostring(pre_hook_id)
    )
    return false
end

persistent_callbacks.direct_f_hold_confirmation = function()
    if not runtime_is_active() then
        return
    end
    partner_skill_hold_fallback_pending = false
    local state = get_active_manual_zoe_state()
    if state == nil then
        return
    end

    local player_controller = get_controller(state.trainer)
    if not is_valid(player_controller) then
        return
    end

    local held_time = nil
    pcall(function()
        held_time = player_controller:GetInputKeyTimeDown({
            KeyName = FName("F")
        })
    end)
    if type(held_time) == "number"
        and held_time >= FLIGHT.F_HOLD_MIN_SECONDS
    then
        toggle_helicopter_boarding("direct F-hold fallback")
    end
end

persistent_callbacks.direct_f_hold_dispatch = function()
    if not runtime_is_active() then
        return
    end
    ExecuteInGameThread(
        persistent_callbacks.direct_f_hold_confirmation
    )
end

persistent_callbacks.direct_f_hold_key = function()
    if not runtime_is_active() then
        return
    end
    if partner_skill_hold_fallback_pending then
        return
    end
    partner_skill_hold_fallback_pending = true
    ExecuteWithDelay(
        FLIGHT.F_HOLD_CONFIRM_MS,
        persistent_callbacks.direct_f_hold_dispatch
    )
end

local function register_partner_skill_hold_fallback()
    if partner_skill_hold_fallback_registered then
        return true
    end

    local ok, error_message = pcall(function()
        RegisterKeyBindAsync(
            Key.F,
            {},
            persistent_callbacks.direct_f_hold_key
        )
    end)
    if ok then
        partner_skill_hold_fallback_registered = true
        log("Direct F-hold boarding fallback registered")
        return true
    end

    log(
        "Could not register direct F-hold boarding fallback: "
            .. tostring(error_message)
    )
    return false
end

persistent_callbacks.fire_mounted_helicopter_missile = function()
    local state = get_active_manual_zoe_state()
    if state == nil
        or state.helicopter_mode ~= "mounted"
        or not is_valid(state.helicopter)
    then
        return
    end

    local now = get_time_seconds()
    local last_missile = state.mounted_last_missile
        or (now - FLIGHT.MISSILE_COOLDOWN)
    if now - last_missile < FLIGHT.MISSILE_COOLDOWN then
        return
    end

    local target = state.helicopter_target
    if not is_safe_enemy_target(state, target) then
        target = get_shared_combat_context(state)
    end
    if not is_safe_enemy_target(state, target)
        or not is_helicopter_rocket_safe(state, target)
    then
        return
    end
    state.helicopter_target = target

    local wing_missiles = get_cached_helicopter_weapon(
        state,
        HELICOPTER_WING_MISSILE_PROPERTY,
        "helicopter_wing_missiles"
    )
    if not is_valid(wing_missiles)
        or not state.helicopter_safe_rockets
    then
        return
    end

    local fired = pcall(function()
        wing_missiles:ReleaseTrigger()
        wing_missiles:PullTrigger()
    end)
    if fired then
        state.mounted_last_missile = now
        state.helicopter_missile_burst_id =
            (state.helicopter_missile_burst_id or 0) + 1
        schedule_helicopter_missile_release(
            state,
            state.helicopter_missile_burst_id
        )
        log("E fired a player-commanded non-homing rocket salvo")
    end
end

persistent_callbacks.mounted_missile_key = function()
    ExecuteInGameThread(
        persistent_callbacks.fire_mounted_helicopter_missile
    )
end

local function register_mounted_missile_key()
    if mounted_missile_key_registered then
        return true
    end

    local ok, error_message = pcall(function()
        RegisterKeyBindAsync(
            Key.E,
            {},
            persistent_callbacks.mounted_missile_key
        )
    end)
    if ok then
        mounted_missile_key_registered = true
        log("Mounted E missile input registered")
        return true
    end
    log(
        "Could not register mounted E missile input: "
            .. tostring(error_message)
    )
    return false
end

local function register_mounted_primary_fire_hook()
    if mounted_primary_fire_hook_registered then
        return true
    end

    local ok, pre_hook_id, post_hook_id = pcall(function()
        return RegisterHook(
            "/Script/Pal.PalPlayerController:"
                .. "ShooterComponent_ChangeIsShooting_ToServer",
            function(
                _,
                shooter_parameter,
                _,
                is_shooting_parameter
            )
                local shooter = unwrap_parameter(shooter_parameter)
                local is_shooting =
                    unwrap_parameter(is_shooting_parameter) == true
                for _, state in pairs(installed_zoes) do
                    if state.helicopter_mode == "mounted"
                        and is_valid(shooter)
                        and is_valid(state.mounted_player_shooter)
                        and get_actor_address(shooter)
                            == get_actor_address(
                                state.mounted_player_shooter
                            )
                    then
                        if is_shooting and not is_player_aiming(state) then
                            state.mounted_primary_fire = true
                            state.mounted_player_release_pending = true
                            pcall(function()
                                is_shooting_parameter:set(false)
                            end)
                        elseif not is_shooting
                            and not state.mounted_player_release_guard
                        then
                            state.mounted_primary_fire = false
                        end
                    end
                end
            end,
            function()
            end
        )
    end)
    if ok then
        mounted_primary_fire_hook_registered = true
        log(
            "Mounted primary-fire routing registered (hooks "
                .. tostring(pre_hook_id)
                .. ", "
                .. tostring(post_hook_id)
                .. ")"
        )
        return true
    end
    log(
        "Could not register mounted primary-fire routing: "
            .. tostring(pre_hook_id)
    )
    return false
end

local function register_mounted_gliding_query_hooks()
    if mounted_gliding_query_hooks_registered then
        return true
    end

    persistent_callbacks.empty_native_hook =
        persistent_callbacks.empty_native_hook or function()
        end
    persistent_callbacks.force_mounted_gliding_query = function(
        context,
        return_value
    )
        local queried_object = unwrap_parameter(context)
        if not is_valid(queried_object) then
            return
        end

        local queried_address = get_actor_address(queried_object)
        for _, state in pairs(installed_zoes) do
            if state.helicopter_mode == "mounted"
                and is_valid(state.trainer)
            then
                local matches = queried_address
                    == get_actor_address(state.trainer)
                if not matches then
                    local movement =
                        get_character_movement(state.trainer)
                    matches = is_valid(movement)
                        and queried_address
                            == get_actor_address(movement)
                end
                if matches then
                    pcall(function()
                        return_value:set(true)
                    end)
                    return
                end
            end
        end
    end

    local ok, player_pre, player_post, movement_pre, movement_post =
        pcall(function()
            local first_pre, first_post = RegisterHook(
                "/Script/Pal.PalPlayerCharacter:IsGliding",
                persistent_callbacks.empty_native_hook,
                persistent_callbacks.force_mounted_gliding_query
            )
            local second_pre, second_post = RegisterHook(
                "/Script/Pal.PalCharacterMovementComponent:IsGliding",
                persistent_callbacks.empty_native_hook,
                persistent_callbacks.force_mounted_gliding_query
            )
            return first_pre, first_post, second_pre, second_post
        end)
    if ok then
        mounted_gliding_query_hooks_registered = true
        log(
            "Mounted native gliding animation state registered (hooks "
                .. tostring(player_pre)
                .. ", "
                .. tostring(player_post)
                .. ", "
                .. tostring(movement_pre)
                .. ", "
                .. tostring(movement_post)
                .. ")"
        )
        return true
    end
    log(
        "Could not register mounted gliding animation state: "
            .. tostring(player_pre)
    )
    return false
end

local function register_mounted_animation_update_hook()
    if mounted_animation_update_hook_registered then
        return true
    end

    persistent_callbacks.force_mounted_gliding_animation = function(
        context
    )
        local animation_instance = unwrap_parameter(context)
        if not is_valid(animation_instance) then
            return
        end

        local animation_address = get_actor_address(animation_instance)
        local owner = get_anim_instance_owner(animation_instance)
        local owner_address = get_actor_address(owner)
        for _, state in pairs(installed_zoes) do
            local trainer_address = get_actor_address(state.trainer)
            local pose_address =
                get_actor_address(state.mounted_pose_instance)
            local address_matches = animation_address ~= nil
                and animation_address == pose_address
            local owner_matches = owner_address ~= nil
                and owner_address == trainer_address
            -- This hook belongs exclusively to ABP_Player.  Modular player
            -- bodies can expose a different linked AnimInstance than
            -- GetMainMesh(), and TryGetPawnOwner may be empty on that linked
            -- instance.  While our one local player is mounted, every context
            -- reaching this player-only graph is therefore a valid target.
            if state.helicopter_mode == "mounted" then
                state.mounted_hook_instances =
                    state.mounted_hook_instances or {}
                local saved = state.mounted_hook_instances[
                    tostring(animation_address)
                ]
                if saved == nil then
                    local previous_is_gliding = false
                    local previous_gliding_sequence = nil
                    pcall(function()
                        previous_is_gliding =
                            animation_instance.IsGliding == true
                        previous_gliding_sequence =
                            animation_instance.GlidingAS
                    end)
                    state.mounted_hook_instances[
                        tostring(animation_address)
                    ] = {
                        instance = animation_instance,
                        previous_is_gliding = previous_is_gliding,
                        previous_gliding_sequence =
                            previous_gliding_sequence
                    }
                end
                persistent_callbacks.force_hanging_graph_values(
                    animation_instance,
                    state.mounted_pose_sequence
                )
                if not state.mounted_animation_hook_seen then
                    state.mounted_animation_hook_seen = true
                    log(
                        "Mounted animation graph matched (instance="
                            .. tostring(animation_address)
                            .. ", owner="
                            .. tostring(owner_address)
                            .. ", direct="
                            .. tostring(address_matches)
                            .. ", owner-match="
                            .. tostring(owner_matches)
                            .. ")"
                    )
                end
                return
            end
        end
    end

    local update_ok, update_pre_hook_id, update_post_hook_id =
        pcall(function()
            return RegisterHook(
                "/Game/Pal/Blueprint/Character/Player/"
                    .. "ABP_Player.ABP_Player_C:UpdateAnimationParameter",
                persistent_callbacks.force_mounted_gliding_animation
            )
        end)
    local game_thread_ok, game_thread_pre_hook_id,
        game_thread_post_hook_id = pcall(function()
        return RegisterHook(
            "/Game/Pal/Blueprint/Character/Player/"
                .. "ABP_Player.ABP_Player_C:GameThreadUpdate",
            persistent_callbacks.force_mounted_gliding_animation
        )
    end)
    local ok, pre_hook_id, post_hook_id = pcall(function()
        return RegisterHook(
            "/Game/Pal/Blueprint/Character/Player/"
                .. "ABP_Player.ABP_Player_C:BlueprintUpdateAnimation",
            persistent_callbacks.force_mounted_gliding_animation
        )
    end)
    if ok or update_ok or game_thread_ok then
        mounted_animation_update_hook_registered = true
        log(
            "Mounted player animation update registered (parameter hooks "
                .. tostring(update_pre_hook_id)
                .. ", "
                .. tostring(update_post_hook_id)
                .. "; game-thread hooks "
                .. tostring(game_thread_pre_hook_id)
                .. ", "
                .. tostring(game_thread_post_hook_id)
                .. "; blueprint hooks "
                .. tostring(pre_hook_id)
                .. ", "
                .. tostring(post_hook_id)
                .. ")"
        )
        return true
    end
    return false
end

local function register_partner_skill_name_override()
    if partner_skill_name_hook_registered then
        return true
    end

    local ok, pre_hook_id, post_hook_id = pcall(function()
        return RegisterHook(
            PARTNER_SKILL_NAME_FUNCTION,
            function()
            end,
            function(
                _,
                _,
                character_id_parameter,
                out_text_parameter
            )
                if not runtime_is_active() then
                    return
                end
                local character_id =
                    unwrap_parameter(character_id_parameter)
                if not is_grass_boss_character_id(character_id) then
                    return
                end

                local changed, error_message = pcall(function()
                    out_text_parameter:set(
                        FText(PARTNER_SKILL_DISPLAY_NAME)
                    )
                end)
                if changed then
                    if not partner_skill_name_override_logged then
                        partner_skill_name_override_logged = true
                        log(
                            "GrassBoss partner-skill name displayed as "
                                .. PARTNER_SKILL_DISPLAY_NAME
                        )
                    end
                else
                    log(
                        "Could not override GrassBoss partner-skill "
                            .. "name: "
                            .. tostring(error_message)
                    )
                end
            end
        )
    end)

    if ok then
        partner_skill_name_hook_registered = true
        table.insert(runtime_state.hooks, {
            path = PARTNER_SKILL_NAME_FUNCTION,
            pre = pre_hook_id,
            post = post_hook_id
        })
        log(
            "GrassBoss-only partner-skill name override registered "
                .. "(hooks "
                .. tostring(pre_hook_id)
                .. ", "
                .. tostring(post_hook_id)
                .. ")"
        )
        return true
    end

    log(
        "Could not register GrassBoss partner-skill name override: "
            .. tostring(pre_hook_id)
    )
    return false
end

local function maintain_zoe_auto_revive(state, parameter, actor, now)
    if state == nil or not is_valid(parameter) then
        return
    end

    local is_dead = false
    local read_ok = pcall(function()
        is_dead = parameter:IsDead()
    end)
    if not read_ok then
        return
    end

    if not is_dead then
        state.auto_revive_seen_at = nil
        state.auto_revive_last_attempt = nil
        return
    end

    if state.auto_revive_seen_at == nil then
        state.auto_revive_seen_at = now
        return
    end
    if now - state.auto_revive_seen_at < ZOE_AUTO_REVIVE_DELAY then
        return
    end
    if state.auto_revive_last_attempt ~= nil
        and now - state.auto_revive_last_attempt < ZOE_AUTO_REVIVE_DELAY
    then
        return
    end
    state.auto_revive_last_attempt = now

    if is_valid(actor) then
        local character_parameter = get_character_parameter_component(actor)
        if is_valid(character_parameter) then
            pcall(function()
                character_parameter:ReviveFromDying()
            end)
        end
    end
    pcall(function()
        parameter:FullRecoveryHP()
    end)

    local still_dead = true
    pcall(function()
        still_dead = parameter:IsDead()
    end)
    if not still_dead then
        state.auto_revive_seen_at = nil
        state.auto_revive_last_attempt = nil
        log("Zoe automatically revived at full health")
    end
end

local function register_party_zoe_handles()
    local trainer = cached_trainer
    if not is_valid(trainer) then
        trainer = FindFirstOf("PalPlayerCharacter")
        if is_valid(trainer) then
            cached_trainer = trainer
            cached_holder = nil
        end
    end
    if not is_valid(trainer) then
        return
    end

    local holder = cached_holder
    if not is_valid(holder) then
        holder = get_otomo_holder(trainer)
    end
    if not is_valid(holder) then
        return
    end

    for slot_index = 0, 4 do
        local handle = nil
        pcall(function()
            handle = holder:GetOtomoIndividualHandle(slot_index)
        end)

        if is_valid(handle) then
            local parameter = nil
            local character_id = nil
            pcall(function()
                parameter = handle:TryGetIndividualParameter()
            end)
            if is_valid(parameter) then
                pcall(function()
                    character_id = parameter:GetCharacterID()
                end)
            end

            local is_zoe_handle =
                is_grass_boss_character_id(character_id)

            if is_zoe_handle then
                local state_key = handle:GetAddress()
                local state = installed_zoes[state_key]
                local actor = nil
                pcall(function()
                    actor = handle:TryGetIndividualActor()
                end)

                if state == nil then
                    state = {
                        actor = is_valid(actor) and actor or nil,
                        actor_address =
                            is_valid(actor)
                                and get_actor_address(actor)
                                or nil,
                        trainer = trainer,
                        holder = holder,
                        handle = handle,
                        state_key = state_key,
                        generation = 0,
                        support_ready = false,
                        last_visible_refresh = nil,
                        tactical_initialized = false,
                        -- A save can restore Zoe already deployed.  Treat the
                        -- first visible actor as a summon so the native
                        -- partner-skill component and support state are
                        -- initialized without an event hook.
                        was_active = false,
                        has_seen_inactive = true
                    }
                    installed_zoes[state_key] = state
                    log(
                        "Party Zoe handle discovered in slot "
                            .. tostring(slot_index)
                    )
                else
                    state.trainer = trainer
                    state.holder = holder
                    state.handle = handle
                end

                maintain_zoe_auto_revive(
                    state,
                    parameter,
                    actor,
                    get_time_seconds()
                )
            end
        end
    end
end

local function scan_for_party_zoe()
    local now = get_time_seconds()
    if now - last_party_scan >= PARTY_SCAN_INTERVAL then
        register_party_zoe_handles()
        maintain_installed_zoes()
        last_party_scan = now
    end
    maintain_all_helicopter_motion()
end

persistent_callbacks.party_zoe_scan = function()
    runtime_state.scan_handle = nil
    if not runtime_is_active() then
        return
    end
    local ok, scan_error = pcall(scan_for_party_zoe)
    if not ok then
        log(
            "Unified Zoe/helicopter tick recovered after error: "
                .. tostring(scan_error)
        )
    end
    persistent_callbacks.schedule_party_zoe_scan()
end

persistent_callbacks.party_zoe_scan_dispatch = function()
    if not runtime_is_active() then
        return
    end
    ExecuteInGameThread(persistent_callbacks.party_zoe_scan)
end

persistent_callbacks.schedule_party_zoe_scan = function(delay_override)
    if not runtime_is_active() then
        return
    end

    local delay_ms = delay_override
    if type(delay_ms) ~= "number" then
        delay_ms = DORMANT_SCAN_INTERVAL_MS
        for _, state in pairs(installed_zoes) do
            if is_valid(state.helicopter) then
                delay_ms = FLIGHT.MOTION_INTERVAL_MS
                break
            end
            delay_ms = INSTALLED_IDLE_SCAN_INTERVAL_MS
        end
    end

    if type(ExecuteInGameThreadWithDelay) == "function" then
        runtime_state.scan_handle = ExecuteInGameThreadWithDelay(
            delay_ms,
            persistent_callbacks.party_zoe_scan
        )
    else
        ExecuteWithDelay(
            delay_ms,
            persistent_callbacks.party_zoe_scan_dispatch
        )
    end
end

local function start_scanner()
    if scanner_started then
        return
    end

    local trainer = FindFirstOf("PalPlayerCharacter")
    if not is_valid(trainer) then
        return
    end

    cached_trainer = trainer
    cached_holder = nil
    register_partner_skill_name_override()
    register_partner_skill_hold_hook()
    register_partner_skill_hold_fallback()
    scanner_started = true
    log("Smooth helicopter flight loop started")
    log(
        "Playable world detected; monitoring manual Zoe summons"
    )

    persistent_callbacks.schedule_party_zoe_scan(1800)
end

register_partner_skill_name_override()
register_partner_skill_hold_hook()
register_partner_skill_hold_fallback()

persistent_callbacks.try_start_scanner_in_game = function()
    runtime_state.retry_handle = nil
    if not runtime_is_active() then
        return
    end
    start_scanner()
    if not scanner_started then
        if type(ExecuteInGameThreadWithDelay) == "function" then
            runtime_state.retry_handle = ExecuteInGameThreadWithDelay(
                STARTUP_RETRY_INTERVAL_MS,
                persistent_callbacks.try_start_scanner_in_game
            )
        else
            ExecuteWithDelay(
                STARTUP_RETRY_INTERVAL_MS,
                persistent_callbacks.retry_start_scanner
            )
        end
    end
end

persistent_callbacks.retry_start_scanner = function()
    if not runtime_is_active() then
        return
    end
    ExecuteInGameThread(
        persistent_callbacks.try_start_scanner_in_game
    )
end

if type(ExecuteInGameThreadWithDelay) == "function" then
    runtime_state.retry_handle = ExecuteInGameThreadWithDelay(
        STARTUP_RETRY_INTERVAL_MS,
        persistent_callbacks.try_start_scanner_in_game
    )
else
    ExecuteWithDelay(
        STARTUP_RETRY_INTERVAL_MS,
        persistent_callbacks.retry_start_scanner
    )
end

log(
    "Ready: tactical support starts only after a manual Zoe summon "
        .. "and combat automatically calls helicopter support; hold F "
        .. "to mount"
)
