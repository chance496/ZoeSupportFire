local TacticalMock =
    require("tests.mocks.tactical_weapon_director_runtime_mock")

local IntegratedWeaponRuntimeMock = {}

local APPLICABILITY_PATH =
    "/Script/Pal.PalUtility:IsApplicableDamage"
local ADD_HP_PATH =
    "/Script/Pal.PalCharacterParameterComponent:AddHP"
local SHOT_PATH = "/Script/Pal.PalShooterComponent:OnShootBullet"
local BULLET_CREATOR_CLASS =
    "/Game/Pal/Blueprint/System/BP_PalBulletCreator."
    .. "BP_PalBulletCreator_C"
local GAMEPLAY_STATICS_CLASS = "/Script/Engine.GameplayStatics"
local GAMEPLAY_STATICS_DEFAULT = "/Script/Engine.Default__GameplayStatics"
local GRENADE_WEAPON_ASSET =
    "/Game/Mods/ZoeSupportFire/Weapons/ZoePinkFragGrenade/Blueprints/"
    .. "BP_ZoePinkFragGrenadeWeapon_NPC"
local GRENADE_WEAPON_CLASS = GRENADE_WEAPON_ASSET
    .. ".BP_ZoePinkFragGrenadeWeapon_NPC_C"
local GRENADE_PROJECTILE_ASSET =
    "/Game/Mods/ZoeSupportFire/Weapons/ZoePinkFragGrenade/Blueprints/"
    .. "BP_ZoePinkFragGrenade_NPC"
local GRENADE_PROJECTILE_CLASS = GRENADE_PROJECTILE_ASSET
    .. ".BP_ZoePinkFragGrenade_NPC_C"
local GRENADE_MESH_ASSET =
    "/Game/Mods/ZoeSupportFire/Weapons/ZoePinkFragGrenade/Meshes/"
    .. "SM_ZoePinkFragGrenade"
local GRENADE_MESH_OBJECT = GRENADE_MESH_ASSET .. ".SM_ZoePinkFragGrenade"
local GRENADE_MATERIAL_ASSET =
    "/Game/Mods/ZoeSupportFire/Weapons/ZoePinkFragGrenade/Materials/"
    .. "MI_ZoePinkFragGrenade"
local GRENADE_MATERIAL_OBJECT = GRENADE_MATERIAL_ASSET
    .. ".MI_ZoePinkFragGrenade"
local GRENADE_EXPLOSION_ASSET =
    "/Game/Mods/ZoeSupportFire/Weapons/ZoeExplosions/Blueprints/"
    .. "BP_ZoeWazaExplosion"
local GRENADE_EXPLOSION_CLASS = GRENADE_EXPLOSION_ASSET
    .. ".BP_ZoeWazaExplosion_C"
local GRENADE_BEGIN_PLAY_PATH = GRENADE_PROJECTILE_CLASS
    .. ":ReceiveBeginPlay"
local GRENADE_FUSE_PATH = GRENADE_PROJECTILE_CLASS
    .. ":GetExplosionClass"
local DODGE_ACTION_LEFT = 71
local DODGE_ACTION_RIGHT = 72
local PRIMITIVE_COMPONENT_CLASS = "/Script/Engine.PrimitiveComponent"
local ASSET_REGISTRY_HELPERS =
    "/Script/AssetRegistry.Default__AssetRegistryHelpers"
local PAL_UTILITY_CDO = "/Script/Pal.Default__PalUtility"
local CUSTOM_MISSILE_ASSET =
    "/Game/Mods/ZoeSupportFire/Weapons/ZoeMultiGuidedMissileLauncher/"
    .. "Blueprints/BP_ZoeMultiGuidedMissileLauncher_Salvo_NPC"
local CUSTOM_MISSILE_CLASS = CUSTOM_MISSILE_ASSET
    .. ".BP_ZoeMultiGuidedMissileLauncher_Salvo_NPC_C"
local CUSTOM_MISSILE_MATERIAL_ASSET =
    "/Game/Mods/ZoeSupportFire/Weapons/ZoeMultiGuidedMissileLauncher/"
    .. "Materials/MI_ZoeMultiGuidedMissileLauncher"
local CUSTOM_MISSILE_MATERIAL_OBJECT = CUSTOM_MISSILE_MATERIAL_ASSET
    .. ".MI_ZoeMultiGuidedMissileLauncher"
local CUSTOM_MISSILE_TEXTURE_ASSET =
    "/Game/Mods/ZoeSupportFire/Weapons/ZoeMultiGuidedMissileLauncher/"
    .. "Textures/T_ZoeMultiGuidedMissileLauncher_B"
local CUSTOM_MISSILE_TEXTURE_OBJECT = CUSTOM_MISSILE_TEXTURE_ASSET
    .. ".T_ZoeMultiGuidedMissileLauncher_B"
local SKELETAL_MESH_COMPONENT_CLASS = "/Script/Engine.SkeletalMeshComponent"
local MISSILE_PROJECTILE_ASSET =
    "/Game/Mods/ZoeSupportFire/Weapons/ZoeMultiGuidedMissileLauncher/"
    .. "Blueprints/BP_ZoeMultiGuidedMissileProjectile"
local MISSILE_PROJECTILE_CLASS = MISSILE_PROJECTILE_ASSET
    .. ".BP_ZoeMultiGuidedMissileProjectile_C"
local LAUNCHER_MESH_OBJECT =
    "/Game/Pal/Model/Weapon/RocketLauncher/SK_Weapon_RocketLauncher_003"
    .. "/SK_Weapon_RocketLauncher_003.SK_Weapon_RocketLauncher_003"
local FIRE_MONTAGE_OBJECT =
    "/Game/Mods/ZoeSupportFire/Animation/AM_ZoeSalvoFire.AM_ZoeSalvoFire"
local DRAW_MONTAGE_OBJECT =
    "/Game/Mods/ZoeSupportFire/Animation/AM_ZoeSalvoDraw.AM_ZoeSalvoDraw"
local STOW_MONTAGE_OBJECT =
    "/Game/Mods/ZoeSupportFire/Animation/AM_ZoeSalvoStow.AM_ZoeSalvoStow"
local HOLD_MONTAGE_OBJECT =
    "/Game/Mods/ZoeSupportFire/Animation/AM_ZoeSalvoHold.AM_ZoeSalvoHold"
local HOLD_FULL_MONTAGE_OBJECT =
    "/Game/Mods/ZoeSupportFire/Animation/AM_ZoeSalvoHoldFull"
    .. ".AM_ZoeSalvoHoldFull"
local PUMP_MONTAGE_OBJECT =
    "/Game/Mods/ZoeSupportFire/Animation/AM_ZoeSalvoPump.AM_ZoeSalvoPump"
local FIRE_FULL_MONTAGE_OBJECT =
    "/Game/Mods/ZoeSupportFire/Animation/AM_ZoeSalvoFireFull"
    .. ".AM_ZoeSalvoFireFull"
local MUZZLE_SMOKE_OBJECT =
    "/Game/Pal/Effect/Weapon/RocketLauncher/NS_RocketLauncher_Smoke"
    .. ".NS_RocketLauncher_Smoke"
local NIAGARA_LIBRARY_CDO = "/Script/Niagara.Default__NiagaraFunctionLibrary"

local function object(fields)
    local value = fields or {}
    value.valid = true
    function value:IsValid()
        return self.valid == true
    end
    function value:GetAddress()
        return self.address
    end
    return value
end

-- Same contract as mock_ue4ss.lua: never compare a parameter wrapper with ==.
local PARAMETER_WRAPPER = {
    __eq = function()
        error("native equality reached a parameter wrapper", 0)
    end,
}

local function parameter(value)
    local wrapper = setmetatable(object({ current = value }), PARAMETER_WRAPPER)
    function wrapper:get()
        return self.current
    end
    function wrapper:set(next_value)
        self.current = next_value
        return true
    end
    return wrapper
end

function IntegratedWeaponRuntimeMock.new(overrides)
    local settings = overrides or {}
    local api, state = TacticalMock.new(settings)
    local original_register_hook = api.RegisterHook
    function api.RegisterHook(path, before, after)
        assert(
            type(before) == "function",
            "current UE4SS requires a pre-callback Lua function"
        )
        return original_register_hook(path, before, after)
    end
    local old_static_find = api.StaticFindObject
    local damage_boundary = object({ address = 9901 })
    local grenade_projectile_class = object({ address = 9902 })
    local grenade_explosion_class = object({ address = 9917 })
    local grenade_weapon_class = object({ address = 9905 })
    local grenade_weapon_cdo = object({ address = 9906 })
    local bullet_creator_class = object({ address = 9903 })
    local bullet_creator = object({ address = 9904 })
    local gameplay_statics_class = object({ address = 9907 })
    local gameplay_statics = object({ address = 9908 })
    local primitive_component_class = object({ address = 9918 })
    local asset_registry_helpers = object({ address = 9919 })
    local custom_missile_class = object({ address = 9920 })
    local custom_missile_material = object({ address = 9928 })
    local custom_missile_texture = object({ address = 9929 })
    local skeletal_mesh_component_class = object({
        address = 9930,
        zsf_skeletal_mesh_component = true,
    })
    local pal_utility_cdo = object({ address = 9921 })
    local item_id_manager = object({ address = 9922 })
    local custom_static_item = object({ address = 9923 })
    local grenade_mesh = object({ address = 9924 })
    local grenade_material = object({ address = 9925 })
    local stock_grenade_mesh = object({ address = 9926 })
    local stock_grenade_material = object({ address = 9927 })
    function grenade_mesh:GetFullName()
        return "StaticMesh " .. GRENADE_MESH_OBJECT
    end
    function grenade_material:GetFullName()
        return "MaterialInstanceConstant " .. GRENADE_MATERIAL_OBJECT
    end
    function stock_grenade_mesh:GetFullName()
        return "StaticMesh /Game/Pal/Weapon/Grenade/SM_FragGrenade"
    end
    function stock_grenade_material:GetFullName()
        return "MaterialInstanceConstant /Game/Pal/Weapon/Grenade/MI_Gray"
    end
    function custom_missile_material:GetFullName()
        return "MaterialInstanceConstant " .. CUSTOM_MISSILE_MATERIAL_OBJECT
    end
    function custom_missile_texture:GetFullName()
        return "Texture2D " .. CUSTOM_MISSILE_TEXTURE_OBJECT
    end
    state.objects.grenade_weapon_cdo = grenade_weapon_cdo
    state.objects.bullet_creator = bullet_creator
    state.objects.grenade_explosion_class = grenade_explosion_class
    state.objects.grenade_mesh = grenade_mesh
    state.objects.grenade_material = grenade_material
    state.objects.stock_grenade_mesh = stock_grenade_mesh
    state.objects.stock_grenade_material = stock_grenade_material
    state.objects.custom_missile_material = custom_missile_material
    state.objects.custom_missile_texture = custom_missile_texture
    state.objects.skeletal_mesh_component_class = skeletal_mesh_component_class
    -- E1' 비장착 직접 생성 경로의 표면: 투사체 클래스와, 피해 스칼라만
    -- 읽히는 살보 런처 CDO. 장착·무기 시스템 시뮬레이션과 무관하다.
    local missile_projectile_class = object({ address = 9931 })
    local custom_missile_cdo = object({ address = 9932 })
    state.missile_defaults_damage_reads = 0
    function custom_missile_cdo:GetWeaponDamage()
        state.missile_defaults_damage_reads =
            state.missile_defaults_damage_reads + 1
        return settings.missile_damage or 780
    end
    function custom_missile_class:GetCDO()
        return custom_missile_cdo
    end
    state.objects.missile_projectile_class = missile_projectile_class
    state.objects.custom_missile_cdo = custom_missile_cdo
    -- 런처 시각 부착 표면: 스톡 런처 메시 + 모드 재질. 컴포넌트 팩토리는
    -- zoe 정의 이후에 설치된다.
    local launcher_mesh_asset = object({ address = 9934 })
    local launcher_material_asset = object({ address = 9935 })
    state.objects.launcher_mesh_asset = launcher_mesh_asset
    state.objects.launcher_material_asset = launcher_material_asset
    state.launcher_visual_components = {}
    state.spawned_launcher_actors = {}
    state.launcher_mesh_loaded = settings.launcher_mesh_loaded ~= false
    function grenade_weapon_class:GetCDO()
        return grenade_weapon_cdo
    end
    function grenade_weapon_cdo:GetThrowObjectClass()
        return grenade_projectile_class
    end
    function bullet_creator_class:GetCDO()
        return bullet_creator
    end
    function gameplay_statics_class:GetCDO()
        return gameplay_statics
    end
    function asset_registry_helpers:GetAsset(asset_data)
        local package_name = asset_data and asset_data.PackageName
        local text = package_name and package_name.text
            or tostring(package_name or "")
        if text == GRENADE_WEAPON_ASSET then
            state.grenade_asset_loaded = true
            return grenade_weapon_class
        end
        if text == GRENADE_PROJECTILE_ASSET then
            state.grenade_asset_loaded = true
            return grenade_projectile_class
        end
        if text == GRENADE_EXPLOSION_ASSET then
            state.grenade_asset_loaded = true
            return grenade_explosion_class
        end
        if text == CUSTOM_MISSILE_ASSET then
            state.custom_missile_asset_loaded = true
            return custom_missile_class
        end
        return nil
    end
    function custom_static_item:HasActorClass()
        state.custom_static_item_probe_calls.has_actor_class =
            state.custom_static_item_probe_calls.has_actor_class + 1
        return true
    end
    function custom_static_item:GetMaxMagazineSize()
        state.custom_static_item_probe_calls.max_magazine_size =
            state.custom_static_item_probe_calls.max_magazine_size + 1
        return 4
    end
    function item_id_manager:GetStaticItemData()
        state.custom_static_item_probe_calls.get_static_item_data =
            state.custom_static_item_probe_calls.get_static_item_data + 1
        return custom_static_item
    end
    function pal_utility_cdo:GetItemIDManager()
        state.custom_static_item_probe_calls.get_item_id_manager =
            state.custom_static_item_probe_calls.get_item_id_manager + 1
        return item_id_manager
    end
    state.weapon_map_add_calls = 0
    state.weapon_map_find_calls = 0
    local map_settings = settings.weapon or {}
    local function weapon_map()
        local values = {}
        -- weapon_map_value_shape: 라이브 UE4SS 계열별 Find 반환 형태.
        --   nil(기본)          -> ToString 을 가진 FName 유저데이터
        --   "plain_string"     -> 평문 문자열(2026-08-22 라이브 실증)
        --   "no_tostring_userdata" -> ToString 없는 불투명 값(문자열
        --                             복원 불가 - 관용 통과 경로 검증)
        local function stored_value(value)
            if map_settings.weapon_map_value_shape == "plain_string" then
                if type(value) == "table" and value.text ~= nil then
                    return value.text
                end
                return tostring(value)
            end
            if map_settings.weapon_map_value_shape
                == "no_tostring_userdata"
            then
                return { opaque = true }
            end
            return value
        end
        if map_settings.weapon_map_prepatched == true then
            -- 쿡드 생성기 CDO 오버라이드 모사: 맵이 이미 14 -> 런처
            -- 아이템을 담은 채 태어난다(verify-first 통과 경로).
            local prepatched = object({
                text = "ZoeMultiGuidedMissileLauncher_NPC",
            })
            function prepatched:ToString()
                return self.text
            end
            values[14] = stored_value(prepatched)
            -- 0.8.21: 소총 아이템(3 -> 2배 계수)도 선등록 상태를 모사해
            -- "선패치 맵 무기입" 계약이 두 키 모두에 성립하게 한다.
            local prepatched_rifle = object({
                text = "ZoeAssaultRifle_NPC",
            })
            function prepatched_rifle:ToString()
                return self.text
            end
            values[3] = stored_value(prepatched_rifle)
        end
        local map = object()
        function map:Add(key, value)
            state.weapon_map_add_calls = state.weapon_map_add_calls + 1
            if map_settings.weapon_map_add_throws == true then
                error("mock TMap Add rejected: unsupported key type")
            end
            values[key] = stored_value(value)
        end
        function map:Find(key)
            state.weapon_map_find_calls = state.weapon_map_find_calls + 1
            if map_settings.weapon_map_find_throws_on_absent == true
                and values[key] == nil
            then
                error("Map key not found.")
            end
            return values[key]
        end
        return map
    end
    state.objects.generator.WeaponIDMap = weapon_map()
    state.objects.generator.WeaponIDMap_Otomo = weapon_map()
    function api.FindOrAddFName(value)
        local fname = object({ text = tostring(value) })
        function fname:ToString()
            return self.text
        end
        return fname
    end
    -- Runtime tests model the world-ready async warmup by default. Individual
    -- cache-miss tests can explicitly opt out with `..._preloaded = false`.
    state.grenade_asset_loaded = settings.grenade_asset_preloaded ~= false
    state.grenade_visual_assets_loaded =
        settings.grenade_visual_assets_preloaded ~= false
    state.custom_missile_asset_loaded =
        settings.custom_missile_asset_preloaded ~= false
    state.custom_missile_visual_assets_loaded =
        settings.custom_missile_visual_assets_preloaded ~= false
    state.load_asset_requests = 0
    state.next_bullet_address = 10000
    state.spawned_bullets = {}
    state.spawned_explosions = {}
    state.next_explosion_address = 12000
    state.create_bullet_requests = 0
    state.spawn_bullet_requests = 0
    state.begin_deferred_actor_requests = 0
    state.finish_spawning_requests = 0
    state.roll_active = false
    state.roll_active_sequence = settings.roll_active_sequence or {}
    state.roll_active_sequence_index = 0
    state.roll_cancel_requests = 0
    state.current_roll_action = nil
    state.owner_action_busy = settings.owner_action_busy == true
    state.owner_action_preempt_requests = 0
    state.roll_direct_play_requests = 0
    state.roll_play_requests = 0
    state.last_dodge_action_type = nil
    state.damage_invocations = 0
    state.applicability_invocations = 0
    state.add_hp_invocations = 0
    state.damage_popup_events = 0
    state.hit_reaction_events = 0
    state.status_effect_events = 0
    state.damage_set_calls = 0
    state.hp_delta_set_calls = 0
    state.static_find_counts = {}
    state.custom_static_item_probe_calls = {
        get_item_id_manager = 0,
        get_static_item_data = 0,
        has_actor_class = 0,
        max_magazine_size = 0,
    }
    function api.StaticFindObject(path)
        state.static_find_counts[path] =
            (state.static_find_counts[path] or 0) + 1
        if path == APPLICABILITY_PATH then
            return damage_boundary
        end
        if path == BULLET_CREATOR_CLASS then
            return bullet_creator_class
        end
        if path == GAMEPLAY_STATICS_CLASS then
            return gameplay_statics_class
        end
        if path == GAMEPLAY_STATICS_DEFAULT then
            return gameplay_statics
        end
        if path == GRENADE_WEAPON_CLASS
            and state.grenade_asset_loaded == true
        then
            return grenade_weapon_class
        end
        if path == GRENADE_PROJECTILE_CLASS
            and state.grenade_asset_loaded == true
        then
            return grenade_projectile_class
        end
        if path == GRENADE_EXPLOSION_CLASS
            and state.grenade_asset_loaded == true
        then
            return grenade_explosion_class
        end
        if path == GRENADE_MESH_OBJECT
            and state.grenade_visual_assets_loaded == true
        then
            return grenade_mesh
        end
        if path == GRENADE_MATERIAL_OBJECT
            and state.grenade_visual_assets_loaded == true
        then
            return grenade_material
        end
        if path == PRIMITIVE_COMPONENT_CLASS then
            return primitive_component_class
        end
        if path == ASSET_REGISTRY_HELPERS then
            return asset_registry_helpers
        end
        if path == PAL_UTILITY_CDO then
            return pal_utility_cdo
        end
        if path == CUSTOM_MISSILE_CLASS
            and state.custom_missile_asset_loaded == true
        then
            return custom_missile_class
        end
        if path == MISSILE_PROJECTILE_CLASS
            and state.custom_missile_asset_loaded == true
        then
            return missile_projectile_class
        end
        if path == LAUNCHER_MESH_OBJECT
            and state.launcher_mesh_loaded == true
        then
            return launcher_mesh_asset
        end
        if path == FIRE_MONTAGE_OBJECT then
            return state.objects.fire_montage_asset
        end
        if path == DRAW_MONTAGE_OBJECT then
            return state.objects.draw_montage_asset
        end
        if path == STOW_MONTAGE_OBJECT then
            return state.objects.stow_montage_asset
        end
        if path == HOLD_MONTAGE_OBJECT then
            return state.objects.hold_montage_asset
        end
        if path == HOLD_FULL_MONTAGE_OBJECT then
            return state.objects.hold_full_montage_asset
        end
        if path == PUMP_MONTAGE_OBJECT then
            return state.objects.pump_montage_asset
        end
        if path == FIRE_FULL_MONTAGE_OBJECT then
            return state.objects.fire_full_montage_asset
        end
        if path == MUZZLE_SMOKE_OBJECT then
            return state.objects.muzzle_smoke_asset
        end
        if path == NIAGARA_LIBRARY_CDO then
            return state.objects.niagara_library
        end
        if path == "/Script/Pal.PalDamageReactionComponent" then
            return state.objects.damage_reaction_class
        end
        if path == "/Script/Pal.PalAIDamageReactionComponent" then
            return state.objects.ai_damage_reaction_class
        end
        if path == CUSTOM_MISSILE_MATERIAL_OBJECT
            and state.custom_missile_visual_assets_loaded == true
        then
            return custom_missile_material
        end
        if path == CUSTOM_MISSILE_TEXTURE_OBJECT
            and state.custom_missile_visual_assets_loaded == true
        then
            return custom_missile_texture
        end
        if path == SKELETAL_MESH_COMPONENT_CLASS then
            return skeletal_mesh_component_class
        end
        return old_static_find(path)
    end
    function api.LoadAsset(path)
        state.load_asset_requests = state.load_asset_requests + 1
        if path == GRENADE_WEAPON_ASSET then
            state.grenade_asset_loaded = true
        end
        if path == GRENADE_PROJECTILE_ASSET then
            state.grenade_asset_loaded = true
        end
        if path == GRENADE_EXPLOSION_ASSET then
            state.grenade_asset_loaded = true
        end
        if path == GRENADE_MESH_ASSET
            or path == GRENADE_MATERIAL_ASSET
        then
            state.grenade_visual_assets_loaded = true
        end
        if path == CUSTOM_MISSILE_ASSET
            or path == MISSILE_PROJECTILE_ASSET
        then
            state.custom_missile_asset_loaded = true
        end
        if path == CUSTOM_MISSILE_MATERIAL_ASSET
            or path == CUSTOM_MISSILE_TEXTURE_ASSET
        then
            state.custom_missile_visual_assets_loaded = true
        end
        return true
    end

    local action_component = object({ address = 9910 })
    local owner_action = object({ address = 9909, ended = false })
    function owner_action:IsEndAction()
        return self.ended == true
    end
    -- 사격 소유자 양보 검증용: 소유 액션의 클래스 전체 이름을 주입한다.
    if settings.owner_action_full_name ~= nil then
        function owner_action:GetFullName()
            return settings.owner_action_full_name
        end
    end
    local function rolling_action(address, started, action_type)
        local action = object({
            address = address,
            action_type = action_type,
            ended = started ~= true,
        })
        function action:IsEndAction()
            return self.ended == true
        end
        function action:GetFullName()
            local side = self.action_type == DODGE_ACTION_LEFT
                and "Left" or "Right"
            return "BP_NPCActionStep_" .. side .. "_C /Mock/DodgeAction"
        end
        return action
    end
    function action_component:HasAction(action_type)
        return (action_type == DODGE_ACTION_LEFT
                or action_type == DODGE_ACTION_RIGHT)
            and settings.roll_action_available ~= false
    end
    function action_component:IsActiveActionType(action_type)
        if (action_type ~= DODGE_ACTION_LEFT
                and action_type ~= DODGE_ACTION_RIGHT)
            or state.roll_active ~= true
        then
            return false
        end
        if settings.roll_type_reports_active == false then
            return false
        end
        if #state.roll_active_sequence > 0 then
            state.roll_active_sequence_index =
                state.roll_active_sequence_index + 1
            local sequence_index = math.min(
                state.roll_active_sequence_index,
                #state.roll_active_sequence
            )
            return state.roll_active_sequence[sequence_index] == true
        end
        return true
    end
    function action_component:PlayActionByType(_, action_type)
        assert(
            action_type == DODGE_ACTION_LEFT
                or action_type == DODGE_ACTION_RIGHT,
            "unexpected NPC dodge action type"
        )
        state.roll_play_requests = state.roll_play_requests + 1
        state.last_dodge_action_type = action_type
        local started = settings.roll_play_starts ~= false
        local action = rolling_action(
            action_type == DODGE_ACTION_LEFT and 9911 or 9916,
            started,
            action_type
        )
        if started then
            state.roll_active = true
            state.owner_action_busy = false
            state.current_roll_action = action
        end
        return action
    end
    function action_component:GetCurrentAction()
        if state.forced_current_action ~= nil then
            return state.forced_current_action
        end
        if state.roll_active == true
            and state.current_roll_action ~= nil
            and state.current_roll_action.ended ~= true
        then
            return state.current_roll_action
        end
        if state.owner_action_busy == true and owner_action.ended ~= true then
            return owner_action
        end
        return nil
    end
    function action_component:ActionIsEmpty()
        return state.owner_action_busy ~= true
            and state.roll_active ~= true
    end
    function action_component:CancelAllAction()
        state.owner_action_preempt_requests =
            state.owner_action_preempt_requests + 1
        state.forced_current_action = nil
        owner_action.ended = true
        state.owner_action_busy = false
        if state.current_roll_action ~= nil then
            state.current_roll_action.ended = true
            state.current_roll_action = nil
        end
        state.roll_active = false
        return true
    end
    -- 근접 억제 감시견 테스트용: 임의 클래스명을 가진 현재 액션 주입.
    -- 0.8.31: 유령 게이트의 액션 표적 사다리 검증용으로 TargetActor
    -- 주입(선택 인자)을 추가한다.
    function state:force_current_action(class_full_name, target_actor)
        if class_full_name == nil then
            self.forced_current_action = nil
            return
        end
        local action_class = { name = class_full_name }
        function action_class:GetFullName()
            return self.name
        end
        local forced = { class = action_class, TargetActor = target_actor }
        function forced:GetClass()
            return self.class
        end
        function forced:IsValid()
            return true
        end
        function forced:GetAddress()
            return 9901
        end
        self.forced_current_action = forced
    end
    function action_component:CancelAction(action)
        state.roll_cancel_requests = state.roll_cancel_requests + 1
        if action ~= nil then
            action.ended = true
        end
        if state.current_roll_action == action then
            state.current_roll_action = nil
        end
        if action == owner_action then
            state.owner_action_busy = false
        end
        state.roll_active = false
        return true
    end
    function action_component:CancelActionByType(action_type)
        assert(
            action_type == DODGE_ACTION_LEFT
                or action_type == DODGE_ACTION_RIGHT,
            "unexpected NPC dodge cancel type"
        )
        state.roll_cancel_requests = state.roll_cancel_requests + 1
        if state.current_roll_action ~= nil then
            state.current_roll_action.ended = true
            state.current_roll_action = nil
        end
        state.roll_active = false
        return true
    end
    local zoe = state.objects.actor
    local zoe_primitives = {
        object({ address = 99181, collision_response = 2 }),
        object({ address = 99182, collision_response = 2 }),
    }
    for _, component in ipairs(zoe_primitives) do
        function component:GetCollisionResponseToChannel(channel)
            assert(channel == 15, "unexpected Bullet collision channel")
            return self.collision_response
        end
        function component:SetCollisionResponseToChannel(channel, response)
            assert(channel == 15, "unexpected Bullet collision channel")
            self.collision_response = response
            state.zoe_bullet_collision_changes =
                (state.zoe_bullet_collision_changes or 0) + 1
        end
    end
    local primitive_array = object()
    function primitive_array:ForEach(callback)
        if settings.component_query_empty == true then
            return
        end
        for index, component in ipairs(zoe_primitives) do
            callback(index - 1, parameter(component))
        end
    end
    function zoe:K2_GetComponentsByClass(class_value)
        assert(class_value == primitive_component_class,
            "unexpected component class")
        return primitive_array
    end
    zoe.Mesh = zoe_primitives[1]
    zoe.CapsuleComponent = zoe_primitives[2]
    zoe.RootComponent = zoe_primitives[2]
    local inherited_get_component_by_class = zoe.GetComponentByClass
    function zoe:GetComponentByClass(class_value)
        if class_value == primitive_component_class then
            return zoe_primitives[2]
        end
        if type(inherited_get_component_by_class) == "function" then
            return inherited_get_component_by_class(self, class_value)
        end
        return nil
    end
    state.objects.zoe_primitives = zoe_primitives
    local parameter_component = object({
        address = 9912,
        AdditionalEnemyReceiveDamageRate = 1.0,
        hp_value = settings.zoe_hp_value or 4900000,
        owner = settings.parameter_component_owner or zoe,
    })
    function parameter_component:GetOwner()
        return self.owner
    end
    function parameter_component:GetHP()
        return { Value = self.hp_value }
    end
    function parameter_component:IsDead()
        return self.hp_value <= 0
    end
    -- Where her missiles look for a target and fly to at first.
    function parameter_component:SetOverrideTargetLocation(location)
        self.OverrideTargetLocation = {
            X = location.X, Y = location.Y, Z = location.Z,
        }
    end
    if settings.lifecycle_hook_loaded == true then
        function parameter_component:GetIndividualParameter()
            return state.objects.parameter
        end
    end
    state.objects.parameter_component = parameter_component
    local foreign_parameter_component = object({
        address = 9913,
        hp_value = 4900000,
        owner = state.objects.target,
    })
    function foreign_parameter_component:GetOwner()
        return self.owner
    end
    function foreign_parameter_component:GetHP()
        return { Value = self.hp_value }
    end
    function foreign_parameter_component:IsDead()
        return state.target_dead == true
    end
    function state.objects.target:GetCharacterParameterComponent()
        return foreign_parameter_component
    end
    state.objects.foreign_parameter_component = foreign_parameter_component
    state.objects.received_component = object({ address = 9914 })
    state.aim_requests = 0
    state.last_actor_rotation = nil
    state.last_control_rotation = nil
    state.last_target_direction = nil
    function zoe:GetActionComponent()
        return action_component
    end
    function zoe:GetCharacterParameterComponent()
        return parameter_component
    end
    function zoe:K2_GetActorLocation()
        return { X = 100.0, Y = 200.0, Z = 300.0 }
    end
    local zoe_main_mesh = object({ address = 9933 })
    -- 스켈레톤 공유 소켓: 견착 부착이 왼손(에그런처 규격) 소켓을
    -- 우선 선택하는 계약을 검증한다.
    function zoe_main_mesh:DoesSocketExist(socket)
        local name = socket and (socket.text or tostring(socket)) or ""
        return name == "Socket_Weapon_L" or name == "Socket_Weapon_R"
    end
    -- 몸 반동 lease 표면: 상대 트랜스폼 판독과 젖힘/복원 기록.
    function zoe_main_mesh:GetRelativeTransform()
        return {
            Rotation = { X = 0.0, Y = 0.0, Z = -0.7071, W = 0.7071 },
            Translation = { X = 0.0, Y = 0.0, Z = -86.0 },
            Scale3D = { X = 1.0, Y = 1.0, Z = 1.0 },
        }
    end
    function zoe_main_mesh:K2_SetRelativeTransform(transform)
        self.relative_transform_writes =
            (self.relative_transform_writes or 0) + 1
        self.last_relative_transform = transform
    end
    state.socket_transform_reads = 0
    function zoe_main_mesh:GetSocketTransform(_socket_name, _space)
        state.socket_transform_reads = state.socket_transform_reads + 1
        return {
            Rotation = { X = 0.0, Y = 0.0, Z = 0.0, W = 1.0 },
            Scale3D = { X = 1.0, Y = 1.0, Z = 1.0 },
            Translation = { X = 110.0, Y = 210.0, Z = 350.0 },
        }
    end
    function zoe:GetMainMesh()
        return zoe_main_mesh
    end
    function zoe:GetActorForwardVector()
        return { X = 1.0, Y = 0.0, Z = 0.0 }
    end
    state.objects.zoe_main_mesh = zoe_main_mesh
    local zoe_anim_instance = object({ address = 9937 })
    state.objects.zoe_anim_instance = zoe_anim_instance
    state.montage_plays = {}
    -- 재생 규칙 검증용: 몽타주와 stop-all 플래그, 재생 중 상태를 함께
    -- 기록한다(홀드는 stop-all 재생에 밟히면 안 된다는 계약).
    state.montage_play_records = {}
    state.playing_montages = {}
    function zoe_anim_instance:Montage_Play(
        montage,
        _rate,
        _return_type,
        _start_time,
        stop_all
    )
        if stop_all == true then
            state.playing_montages = {}
        end
        state.montage_plays[#state.montage_plays + 1] = montage
        state.montage_play_records[#state.montage_play_records + 1] = {
            montage = montage,
            stop_all = stop_all == true,
        }
        state.playing_montages[montage] = true
        return 1.0
    end
    function zoe_anim_instance:Montage_IsPlaying(montage)
        return state.playing_montages[montage] == true
    end
    function zoe_anim_instance:Montage_Stop(_blend_out, montage)
        if montage ~= nil then
            state.playing_montages[montage] = nil
        else
            state.playing_montages = {}
        end
    end
    function zoe_main_mesh:GetAnimInstance()
        return zoe_anim_instance
    end
    local fire_montage_asset = object({ address = 9938 })
    local draw_montage_asset = object({ address = 9939 })
    local stow_montage_asset = object({ address = 9946 })
    local hold_montage_asset = object({ address = 9949 })
    local hold_full_montage_asset = object({ address = 9952 })
    local pump_montage_asset = object({ address = 9953 })
    local fire_full_montage_asset = object({ address = 9954 })
    state.objects.fire_full_montage_asset = fire_full_montage_asset
    local muzzle_smoke_asset = object({ address = 9955 })
    state.objects.muzzle_smoke_asset = muzzle_smoke_asset
    local niagara_library = object({ address = 9956 })
    state.objects.niagara_library = niagara_library
    state.muzzle_smoke_spawns = 0
    function niagara_library:SpawnSystemAtLocation()
        state.muzzle_smoke_spawns = state.muzzle_smoke_spawns + 1
        return object({ address = 9960 + state.muzzle_smoke_spawns })
    end
    state.objects.fire_montage_asset = fire_montage_asset
    state.objects.draw_montage_asset = draw_montage_asset
    state.objects.stow_montage_asset = stow_montage_asset
    state.objects.hold_montage_asset = hold_montage_asset
    state.objects.hold_full_montage_asset = hold_full_montage_asset
    state.objects.pump_montage_asset = pump_montage_asset
    -- 살보 보호 창 표면: 이동 컴포넌트 플래그 3종 + 피격 반응 2종 +
    -- 피해율. 전부 원상 추적 대상이라 초기값은 스톡 상태다.
    local zoe_movement = object({ address = 9941 })
    state.objects.zoe_movement = zoe_movement
    state.salvo_movement_flags = {}
    function zoe_movement:SetMoveDisableFlag(flag, value)
        local name = flag and (flag.text or tostring(flag)) or "unknown"
        state.salvo_movement_flags["move:" .. name] = value
    end
    function zoe_movement:IsMoveDisabled()
        for flag, disabled in pairs(state.salvo_movement_flags) do
            if flag:sub(1, 5) == "move:" and disabled == true then
                return true
            end
        end
        return false
    end
    function zoe_movement:SetBlowVelocityDisableFlag(flag, value)
        local name = flag and (flag.text or tostring(flag)) or "unknown"
        state.salvo_movement_flags["blow:" .. name] = value
    end
    function zoe_movement:SetLeanBackDisableFlag(flag, value)
        local name = flag and (flag.text or tostring(flag)) or "unknown"
        state.salvo_movement_flags["lean:" .. name] = value
    end
    function zoe:GetCharacterMovement()
        return zoe_movement
    end
    local zoe_damage_reaction = object({
        address = 9942,
        DisableLargeDown = false,
    })
    state.objects.zoe_damage_reaction = zoe_damage_reaction
    function zoe_damage_reaction:SetAddDamageDisableFlag(flag, value)
        local name = flag and (flag.text or tostring(flag)) or "unknown"
        state.salvo_movement_flags["small_hit:" .. name] = value
    end
    local ai_damage_reaction = object({
        address = 9943,
        IsIgnoreDamageRolling = false,
    })
    state.objects.ai_damage_reaction = ai_damage_reaction
    local damage_reaction_class = object({ address = 9944 })
    local ai_damage_reaction_class = object({ address = 9945 })
    state.objects.damage_reaction_class = damage_reaction_class
    state.objects.ai_damage_reaction_class = ai_damage_reaction_class
    local previous_zoe_component_lookup = zoe.GetComponentByClass
    function zoe:GetComponentByClass(class_value)
        if class_value == damage_reaction_class then
            return zoe_damage_reaction
        end
        if type(previous_zoe_component_lookup) == "function" then
            return previous_zoe_component_lookup(self, class_value)
        end
        return nil
    end
    function zoe:GetController()
        return state.zoe_controller
    end
    -- 헤이트 판독 표면(0.8.31): 유령 게이트의 헤이트 의미론(hate_
    -- elsewhere·engaged_by_action)을 오프라인으로 검증한다. 현재 액션
    -- 사다리(GetAIActionComponent/GetCurrentAction_BP/TargetActor)는
    -- 베이스 목(mock_ue4ss)이 이미 제공한다 - 여기서 덮으면 AllCancel
    -- 계약이 사라져 복원 꼬리가 죽는다. 기본값은 전부 헤이트 없음이라
    -- 기존 테스트의 fail-open(hate_unreadable) 경로를 바꾸지 않는다.
    state.zoe_most_hate = nil
    state.zoe_hate_readable = false
    local zoe_hate_system = object({ address = 9960 })
    function zoe_hate_system:FindMostHateTarget()
        return state.zoe_most_hate
    end
    function state.zoe_controller:GetHateSystem()
        if state.zoe_hate_readable ~= true then
            return nil
        end
        return zoe_hate_system
    end
    state.target_most_hate = nil
    state.target_hate_readable = false
    local target_hate_system = object({ address = 9961 })
    function target_hate_system:FindMostHateTarget()
        return state.target_most_hate
    end
    local target_controller = object({ address = 9962 })
    function target_controller:GetHateSystem()
        if state.target_hate_readable ~= true then
            return nil
        end
        return target_hate_system
    end
    function state.objects.target:GetController()
        return target_controller
    end
    local previous_controller_lookup = state.zoe_controller.GetComponentByClass
    function state.zoe_controller:GetComponentByClass(class_value)
        if class_value == ai_damage_reaction_class then
            return ai_damage_reaction
        end
        if type(previous_controller_lookup) == "function" then
            return previous_controller_lookup(self, class_value)
        end
        return nil
    end
    local function make_launcher_visual_component()
        local component = object({
            address = 9950 + #state.launcher_visual_components,
            attached_socket = nil,
            destroyed = false,
            hidden = nil,
            materials = {},
            skeletal_mesh = nil,
            visible = nil,
            world_rotation = nil,
        })
        function component:SetSkeletalMeshAsset(mesh)
            self.skeletal_mesh = mesh
        end
        function component:SetCollisionEnabled(value)
            self.collision_enabled = value
        end
        function component:SetGenerateOverlapEvents(value)
            self.generate_overlap = value
        end
        function component:SetMaterial(slot, material)
            self.materials[slot + 1] = material
        end
        function component:K2_AttachToComponent(parent, socket)
            self.attached_parent = parent
            self.attached_socket = socket
                and (socket.text or tostring(socket)) or nil
            return true
        end
        function component:K2_SetRelativeTransform()
            self.relative_transform_set = true
            self.relative_transform_writes =
                (self.relative_transform_writes or 0) + 1
        end
        function component:K2_SetWorldRotation(rotation)
            self.world_rotation = rotation
        end
        function component:K2_SetWorldLocation(location)
            self.world_locations = self.world_locations or {}
            self.world_locations[#self.world_locations + 1] = location
        end
        function component:K2_AddWorldOffset(delta)
            self.world_offsets = self.world_offsets or {}
            self.world_offsets[#self.world_offsets + 1] = delta
        end
        function component:SetHiddenInGame(hidden)
            self.hidden = hidden
        end
        function component:SetVisibility(visible)
            self.visible = visible
        end
        function component:DoesSocketExist(socket)
            local name = socket and (socket.text or tostring(socket)) or ""
            return name == "Muzzle"
        end
        function component:GetSocketTransform(_socket, _space)
            return {
                Rotation = { X = 0.0, Y = 0.0, Z = 0.0, W = 1.0 },
                Scale3D = { X = 1.0, Y = 1.0, Z = 1.0 },
                Translation = { X = 120.0, Y = 220.0, Z = 360.0 },
            }
        end
        function component:K2_GetComponentLocation()
            return { X = 118.0, Y = 218.0, Z = 340.0 }
        end
        function component:K2_DestroyComponent()
            self.destroyed = true
            self.valid = false
        end
        state.launcher_visual_components[#state.launcher_visual_components + 1] =
            component
        return component
    end
    local previous_add_component = zoe.AddComponentByClass
    function zoe:AddComponentByClass(class_value, manual, transform, deferred)
        if class_value == skeletal_mesh_component_class then
            return make_launcher_visual_component()
        end
        if type(previous_add_component) == "function" then
            return previous_add_component(
                self,
                class_value,
                manual,
                transform,
                deferred
            )
        end
        return nil
    end
    function zoe:K2_GetActorRotation()
        return state.last_actor_rotation or { Pitch = 0, Yaw = 0, Roll = 0 }
    end
    function zoe:K2_SetActorRotation(rotation, teleport_physics)
        state.last_actor_rotation = rotation
        state.last_actor_rotation_teleport_physics = teleport_physics
        state.actor_rotation_writes = (state.actor_rotation_writes or 0) + 1
        return true
    end
    function state.zoe_controller:SetControlRotation(rotation)
        state.last_control_rotation = rotation
    end
    function zoe:GetTransform()
        return {
            Rotation = { X = 0.0, Y = 0.0, Z = 0.0, W = 1.0 },
            Scale3D = { X = 1.0, Y = 1.0, Z = 1.0 },
            Translation = self:K2_GetActorLocation(),
        }
    end
    function state.objects.target:K2_GetActorLocation()
        return { X = 2100.0, Y = 1200.0, Z = 500.0 }
    end
    local target_root_component = object({ address = 9936 })
    state.objects.target_root_component = target_root_component
    function state.objects.target:K2_GetRootComponent()
        return target_root_component
    end
    function state.objects.target:GetActorBounds(_, origin)
        local location = self:K2_GetActorLocation()
        origin.X = location.X
        origin.Y = location.Y
        origin.Z = location.Z + 80.0
    end
    function state.objects.target:GetVelocity()
        return settings.target_velocity
            or { X = 0.0, Y = 0.0, Z = 0.0 }
    end

    local function make_bullet(
        initialization_weapon,
        bullet_class_value,
        transform,
        collision,
        owner,
        instigator
    )
        assert(
            bullet_class_value == grenade_projectile_class
                or bullet_class_value == missile_projectile_class,
            "unexpected projectile class"
        )
        state.next_bullet_address = state.next_bullet_address + 1
        local movement = object({
            address = state.next_bullet_address + 1000,
            MaxSpeed = 1500.0,
            Velocity = { X = 0.0, Y = 0.0, Z = 0.0 },
        })
        function movement:SetVelocityInLocalSpace(velocity)
            self.Velocity = {
                X = velocity.X,
                Y = velocity.Y,
                Z = velocity.Z,
            }
        end
        function movement:Activate()
            self.activated = true
        end
        function movement:StopMovementImmediately()
            self.stop_movement_requests =
                (self.stop_movement_requests or 0) + 1
            self.Velocity = { X = 0.0, Y = 0.0, Z = 0.0 }
            self.stopped = true
        end
        function movement:Deactivate()
            self.deactivate_requests =
                (self.deactivate_requests or 0) + 1
            self.activated = false
            self.deactivated = true
        end
        local mesh = object({
            address = state.next_bullet_address + 2000,
            materials = { stock_grenade_material },
            StaticMesh = stock_grenade_mesh,
            static_mesh = stock_grenade_mesh,
            visible = false,
        })
        function mesh:SetStaticMesh(value)
            self.static_mesh_set_requests =
                (self.static_mesh_set_requests or 0) + 1
            if settings.grenade_mesh_binding_fails ~= true then
                self.static_mesh = value
                self.StaticMesh = value
            end
            return self.static_mesh == value
        end
        if settings.grenade_mesh_getter_unavailable ~= true then
            function mesh:GetStaticMesh()
                return self.static_mesh
            end
        end
        function mesh:SetMaterial(index, value)
            self.material_set_requests = (self.material_set_requests or 0) + 1
            if settings.grenade_material_binding_fails ~= true then
                self.materials[index + 1] = value
            end
        end
        function mesh:GetMaterial(index)
            return self.materials[index + 1]
        end
        function mesh:SetVisibility(visible)
            self.visible = visible == true
        end
        function mesh:SetHiddenInGame(hidden)
            self.hidden = hidden == true
        end
        function mesh:IsVisible()
            return self.visible == true and self.hidden ~= true
        end
        local effect = object({
            address = state.next_bullet_address + 3000,
            activated = true,
            visible = true,
        })
        function effect:SetVisibility(visible)
            self.visible = visible == true
        end
        function effect:Activate()
            self.activated = true
        end
        function effect:Deactivate()
            self.deactivate_requests = (self.deactivate_requests or 0) + 1
            self.activated = false
        end
        function effect:IsVisible()
            return self.visible == true
        end
        local sphere = object({
            address = state.next_bullet_address + 4000,
            collision_enabled = 0,
        })
        function sphere:SetCollisionEnabled(value)
            self.collision_enabled = value
        end
        local bullet = object({
            address = state.next_bullet_address,
            bHidden = false,
            -- 풀링 시뮬레이션: SpawnBullet 이 돌려주는 객체는 이전 폭발
            -- 상태(IsExploded=true, 충돌 꺼짐)일 수 있다. 살보 경로는
            -- 반드시 스톡 상태를 복원해야 한다.
            IsExploded = true,
            actor_collision = false,
            ProjectileMovement = movement,
            ProjectileComp = movement,
            SphereComp = sphere,
            StaticMesh = mesh,
            NS_SkillSign02 = effect,
            RootComponent = sphere,
            collision = collision,
            instigator = instigator,
            owner = owner,
            spawn_transform = transform,
            initialization_weapon = initialization_weapon,
        })
        function bullet:K2_GetRootComponent()
            return self.RootComponent
        end
        function bullet:ResetLifeTimer()
            self.life_resets = (self.life_resets or 0) + 1
        end
        function bullet:SetActorEnableCollision(value)
            self.actor_collision = value
        end
        function bullet:SetActorHiddenInGame(hidden)
            self.bHidden = hidden
        end
        function sphere:SetGenerateOverlapEvents(value)
            self.generate_overlap = value
        end
        function sphere:Activate(reset)
            self.activated = reset == true or reset == nil
        end
        function movement:SetUpdatedComponent(component)
            self.updated_component = component
        end
        state.post_destroy_projectile_accesses =
            state.post_destroy_projectile_accesses or 0
        function bullet:IsValid()
            if self.destroyed == true then
                state.post_destroy_projectile_accesses =
                    state.post_destroy_projectile_accesses + 1
            end
            return self.valid == true
        end
        function bullet:RegisterIgnoreActor(actor)
            self.ignored_actor = actor
            self.ignored_actors = self.ignored_actors or {}
            self.ignored_actors[#self.ignored_actors + 1] = actor
        end
        function bullet:SetWeaponDamage(value)
            self.weapon_damage = value
        end
        function bullet:K2_SetActorRotation(rotation)
            self.rotation = rotation
            return true
        end
        function bullet:K2_TeleportTo(location, rotation)
            self.spawn_transform.Translation = {
                X = location.X,
                Y = location.Y,
                Z = location.Z,
            }
            self.simulated_location = {
                X = location.X,
                Y = location.Y,
                Z = location.Z,
            }
            self.elapsed = 0.0
            self.rotation = rotation
            self.teleported_to_launch_origin = true
            return true
        end
        function bullet:IsActorBeingDestroyed()
            if self.destroyed == true then
                state.post_destroy_projectile_accesses =
                    state.post_destroy_projectile_accesses + 1
            end
            return self.destroyed == true
        end
        function bullet:GetActorEnableCollision()
            if self.destroyed == true then
                state.post_destroy_projectile_accesses =
                    state.post_destroy_projectile_accesses + 1
            end
            return self.actor_collision == true
        end
        function bullet:SetActorEnableCollision(enabled)
            if self.destroyed == true then
                state.post_destroy_projectile_accesses =
                    state.post_destroy_projectile_accesses + 1
            end
            self.collision_enable_requests =
                (self.collision_enable_requests or 0) + 1
            self.actor_collision = enabled == true
        end
        function bullet:SetActorHiddenInGame(hidden)
            if self.destroyed == true then
                state.post_destroy_projectile_accesses =
                    state.post_destroy_projectile_accesses + 1
            end
            self.hidden_in_game_requests =
                (self.hidden_in_game_requests or 0) + 1
            self.bHidden = hidden == true
        end
        function bullet:ReceiveBeginPlay()
            self.receive_begin_play_calls =
                (self.receive_begin_play_calls or 0) + 1
            self.runtime_initialized = true
            state:invoke_hook(GRENADE_BEGIN_PLAY_PATH, "after", self)
        end
        function bullet:ExecuteUbergraph_BP_ThrowObject_GrenadeBase(entry)
            assert(entry == 328,
                "unexpected parent grenade BeginPlay graph entry")
            self.runtime_initializer_entry = entry
            self.runtime_initializer_calls =
                (self.runtime_initializer_calls or 0) + 1
            self.runtime_initialized = true
        end
        function bullet:K2_GetActorLocation()
            local start = self.spawn_transform.Translation
            local velocity = self.ProjectileMovement.Velocity
            self.simulated_location = self.simulated_location or {
                X = start.X,
                Y = start.Y,
                Z = start.Z,
            }
            if self.ProjectileMovement.activated == true then
                local delta = 0.05
                self.elapsed = (self.elapsed or 0.0) + delta
                self.simulated_location.X = self.simulated_location.X
                    + velocity.X * delta
                self.simulated_location.Y = self.simulated_location.Y
                    + velocity.Y * delta
                self.simulated_location.Z = self.simulated_location.Z
                    + velocity.Z * delta
                self.ProjectileMovement.Velocity.Z = velocity.Z
                    - 1470.0 * delta
            end
            return {
                X = self.simulated_location.X,
                Y = self.simulated_location.Y,
                Z = self.simulated_location.Z,
            }
        end
        function bullet:GetTransform()
            return self.spawn_transform
        end
        function bullet:K2_DestroyActor()
            self.destroy_requests = (self.destroy_requests or 0) + 1
            self.destroyed = true
            self.actor_collision = false
            self.bHidden = true
            self.valid = false
        end
        state.spawned_bullets[#state.spawned_bullets + 1] = bullet
        return bullet
    end
    function bullet_creator:CreateBullet(
        _,
        initialization_weapon,
        bullet_class_value,
        transform,
        collision,
        owner,
        instigator
    )
        state.create_bullet_requests = state.create_bullet_requests + 1
        local bullet = make_bullet(
            initialization_weapon,
            bullet_class_value,
            transform,
            collision,
            owner,
            instigator
        )
        bullet.finished_spawning = true
        bullet.weapon_initialized = true
        return bullet
    end
    function bullet_creator:SpawnBullet(
        _,
        bullet_class_value,
        transform,
        collision,
        owner,
        instigator
    )
        state.spawn_bullet_requests = state.spawn_bullet_requests + 1
        return make_bullet(
            nil,
            bullet_class_value,
            transform,
            collision,
            owner,
            instigator
        )
    end
    function gameplay_statics:BeginDeferredActorSpawnFromClass(
        _,
        actor_class_value,
        transform,
        collision,
        owner
    )
        state.begin_deferred_actor_requests =
            state.begin_deferred_actor_requests + 1
        if actor_class_value == custom_missile_class then
            local launcher_mesh_component = object({
                address = 9960 + #state.spawned_launcher_actors * 10,
            })
            function launcher_mesh_component:DoesSocketExist(socket)
                local name = socket
                    and (socket.text or tostring(socket)) or ""
                return name == "Muzzle"
            end
            function launcher_mesh_component:GetSocketTransform(_s, _space)
                return {
                    Rotation = { X = 0.0, Y = 0.0, Z = 0.0, W = 1.0 },
                    Scale3D = { X = 1.0, Y = 1.0, Z = 1.0 },
                    Translation = { X = 130.0, Y = 230.0, Z = 355.0 },
                }
            end
            local launcher_root = object({
                address = 9961 + #state.spawned_launcher_actors * 10,
            })
            local launcher = object({
                address = 9962 + #state.spawned_launcher_actors * 10,
                deferred_spawn = true,
                kind = "held_launcher",
                owner = owner,
                spawn_transform = transform,
            })
            function launcher_root:K2_AttachToComponent(parent, socket)
                launcher.attached_parent = parent
                launcher.attached_socket = socket
                    and (socket.text or tostring(socket)) or nil
                return true
            end
            function launcher:K2_GetRootComponent()
                return launcher_root
            end
            function launcher:GetComponentByClass(class_value)
                if type(class_value) == "table"
                    and class_value.zsf_skeletal_mesh_component == true
                then
                    return launcher_mesh_component
                end
                return nil
            end
            function launcher:SetActorEnableCollision(value)
                self.collision_enabled = value
            end
            function launcher:SetActorHiddenInGame(hidden)
                self.hidden = hidden
            end
            function launcher:K2_GetActorLocation()
                return { X = 130.0, Y = 228.0, Z = 340.0 }
            end
            function launcher:K2_DestroyActor()
                self.destroyed = true
                self.valid = false
            end
            state.spawned_launcher_actors[#state.spawned_launcher_actors + 1] =
                launcher
            return launcher
        end
        if actor_class_value == grenade_explosion_class then
            state.next_explosion_address = state.next_explosion_address + 1
            local explosion = object({
                address = state.next_explosion_address,
                collision = collision,
                deferred_spawn = true,
                kind = "grenade_explosion",
                owner = owner,
                spawn_transform = transform,
            })
            function explosion:SetPower(
                damage,
                rate,
                pvp_weapon_damage,
                pvp_building_damage,
                pvp_guild_pal_damage,
                unknown_flag
            )
                self.power = {
                    damage = damage,
                    rate = rate,
                    pvp_weapon_damage = pvp_weapon_damage,
                    pvp_building_damage = pvp_building_damage,
                    pvp_guild_pal_damage = pvp_guild_pal_damage,
                    unknown_flag = unknown_flag,
                }
            end
            function explosion:K2_DestroyActor()
                self.destroyed = true
                self.valid = false
            end
            return explosion
        end
        local bullet = make_bullet(
            nil,
            actor_class_value,
            transform,
            collision,
            owner,
            nil
        )
        bullet.deferred_spawn = true
        return bullet
    end
    function gameplay_statics:FinishSpawningActor(actor, transform)
        state.finish_spawning_requests = state.finish_spawning_requests + 1
        assert(
            actor.deferred_spawn == true
                and actor.finished_spawning ~= true,
            "a deferred actor must be finished exactly once"
        )
        actor.finished_spawning = true
        actor.spawn_transform = transform
        if actor.kind == "grenade_explosion" then
            state.spawned_explosions[#state.spawned_explosions + 1] = actor
            if settings.grenade_damage_applies ~= false
                and actor.power ~= nil
            then
                foreign_parameter_component.hp_value =
                    foreign_parameter_component.hp_value
                        - actor.power.damage * 1000
            end
        elseif actor.kind ~= "held_launcher" then
            state:invoke_hook(GRENADE_BEGIN_PLAY_PATH, "after", actor)
        end
        return actor
    end
    state.auto_shot = settings.auto_shot ~= false
    state.can_shoot = settings.can_shoot ~= false
    state.can_shoot_by_weapon_serial =
        settings.can_shoot_by_weapon_serial or {}
    state.can_shoot_sequence = settings.can_shoot_sequence or {}
    state.can_shoot_sequence_index = 0
    state.can_shoot_requests = 0
    state.can_shoot_values = {}
    state.can_shoot_infinite_values = {}
    state.fire_animation_samples_remaining = 0
    state.reload_active = false
    state.reload_sequence = nil
    state.reload_sequence_index = 0
    state.reload_sequences = settings.reload_sequences or {}
    state.reload_samples_remaining = 0
    state.weapon_reload_stop_requests = 0
    state.pull_requests = 0
    state.pull_while_reload_active = 0
    state.pull_infinite_values = {}
    state.release_requests = 0
    state.change_is_shooting_requests = 0
    state.trigger_held = false
    state.native_attack_requests = 0
    function state.zoe_controller:AttackForEnemy(target)
        state.native_attack_requests = state.native_attack_requests + 1
        state.last_native_attack_target = target
        if state.auto_shot == true then
            state:invoke_hook(SHOT_PATH, "after", state.objects.shooter)
        end
    end
    local shooter = state.objects.shooter
    shooter.bIsDisableShootingTemporarily =
        settings.shooter_temporarily_disabled == true
    state.shoot_disable_flags = {}
    function shooter:SetDisableShootFlag(flag, blocked)
        local name = flag and (flag.text or tostring(flag)) or "unknown"
        state.shoot_disable_flags[name] = blocked
    end
    state.aim_disable_flags = {}
    function shooter:SetDisableAimFlag(flag, blocked)
        local name = flag and (flag.text or tostring(flag)) or "unknown"
        state.aim_disable_flags[name] = blocked
    end
    state.attach_hide_flags = {}
    function shooter:SetHiddenAttachWeapon(flag, hidden)
        local name = flag and (flag.text or tostring(flag)) or "unknown"
        state.attach_hide_flags[name] = hidden
    end
    -- 포즈 오버라이드 프로브 표면: 무기 타입 오버라이드와, 오버라이드에
    -- 따라 신원이 바뀌는 현재 무기 애니메이션 세트.
    shooter.OverrideWeaponType = 0
    state.override_weapon_type_sets = 0
    state.override_weapon_type_resets = 0
    state.last_override_weapon_type = nil
    function shooter:SetOverrideWeaponType(weapon_type)
        state.override_weapon_type_sets =
            state.override_weapon_type_sets + 1
        state.last_override_weapon_type = weapon_type
        self.OverrideWeaponType = weapon_type
    end
    function shooter:ResetOverrideWeaponType()
        state.override_weapon_type_resets =
            state.override_weapon_type_resets + 1
        self.OverrideWeaponType = 0
    end
    local rifle_move_blend = object({ address = 9950 })
    local launcher_move_blend = object({ address = 9951 })
    state.objects.rifle_move_blend = rifle_move_blend
    state.objects.launcher_move_blend = launcher_move_blend
    function shooter:GetCurrentWeaponAnimationInfo()
        return {
            NormalMoveBlendSpace = self.OverrideWeaponType == 14
                and launcher_move_blend or rifle_move_blend,
        }
    end
    function shooter:CanShoot()
        state.can_shoot_requests = state.can_shoot_requests + 1
        local weapon = state.shooter_weapon
        state.can_shoot_infinite_values[
            #state.can_shoot_infinite_values + 1
        ] = weapon ~= nil and weapon.IsInfinityMagazine == true
        local serial_value = state.can_shoot_by_weapon_serial[
            state.generated_weapon_serial
        ]
        if serial_value ~= nil then
            local value = serial_value == true
            state.can_shoot_values[#state.can_shoot_values + 1] = value
            return value
        end
        if #state.can_shoot_sequence > 0 then
            state.can_shoot_sequence_index =
                state.can_shoot_sequence_index + 1
            local sequence_index = math.min(
                state.can_shoot_sequence_index,
                #state.can_shoot_sequence
            )
            local value = state.can_shoot_sequence[sequence_index] == true
            state.can_shoot_values[#state.can_shoot_values + 1] = value
            return value
        end
        if state.can_shoot ~= true then
            state.can_shoot_values[#state.can_shoot_values + 1] = false
            return false
        end
        if self.bIsShooting == true then
            state.can_shoot_values[#state.can_shoot_values + 1] = false
            return false
        end
        if state.reload_active == true
            or weapon == nil
            or (weapon.IsInfinityMagazine ~= true
                and type(weapon.remaining_bullets) == "number"
                and weapon.remaining_bullets <= 0)
        then
            state.can_shoot_values[#state.can_shoot_values + 1] = false
            return false
        end
        state.can_shoot_values[#state.can_shoot_values + 1] = true
        return true
    end
    function shooter:SetOverrideRotationFlags(override, update)
        state.override_rotation = override
        state.update_rotation = update
    end
    function shooter:SetTargetDirection(direction)
        state.last_target_direction = direction
    end
    function shooter:SetRequestAiming(index, aiming)
        state.request_aim_index = index
        state.request_aiming = aiming
    end
    function shooter:SetAiming(index, aiming)
        state.aim_index = index
        state.aiming = aiming
    end
    function shooter:IsAiming()
        if settings.aim_evidence_throws == true then
            error("mock IsAiming failure")
        end
        return settings.aim_never_ready ~= true and state.aiming == true
    end
    function shooter:GetTargetDirection()
        if settings.aim_evidence_throws == true then
            error("mock GetTargetDirection failure")
        end
        local direction = state.last_target_direction
        if direction == nil then
            return nil
        end
        if settings.aim_direction_mismatch == true then
            return { X = -direction.X, Y = -direction.Y, Z = -direction.Z }
        end
        return {
            X = direction.X,
            Y = direction.Y,
            Z = direction.Z,
        }
    end
    function shooter:StartAim()
        state.aim_requests = state.aim_requests + 1
    end
    function shooter:IsPlayShootingAnimation()
        if settings.fire_animation_throws == true then
            error("mock IsPlayShootingAnimation failure")
        end
        if settings.fire_animation_never_starts == true then
            return false
        end
        if state.fire_animation_samples_remaining > 0 then
            state.fire_animation_samples_remaining =
                state.fire_animation_samples_remaining - 1
            return true
        end
        return false
    end
    function shooter:IsShooting()
        return self.bIsShooting == true
    end
    function shooter:IsReloading()
        if settings.shooter_reloading == true then
            return true
        end
        if type(state.reload_sequence) == "table" then
            state.reload_sequence_index = state.reload_sequence_index + 1
            local step = state.reload_sequence[state.reload_sequence_index]
            if step == "ACTIVE" then
                state.reload_active = true
                return true
            end
            if step == "FALSE_FLICKER" then
                return false
            end
            if step == "COMPLETE" then
                local was_active = state.reload_active == true
                state.reload_active = false
                if was_active then
                    local weapon = state.shooter_weapon
                    if weapon ~= nil
                        and type(weapon.remaining_bullets) == "number"
                    then
                        weapon.remaining_bullets = settings.reload_bullets or 1
                    end
                    state.weapon_reload_completions =
                        state.weapon_reload_completions + 1
                end
                return false
            end
        end
        if state.reload_active ~= true then
            return false
        end
        if settings.reload_never_completes == true then
            return true
        end
        if state.reload_samples_remaining > 0 then
            state.reload_samples_remaining =
                state.reload_samples_remaining - 1
            return true
        end
        state.reload_active = false
        local weapon = state.shooter_weapon
        if weapon ~= nil and type(weapon.remaining_bullets) == "number" then
            weapon.remaining_bullets = settings.reload_bullets or 1
        end
        state.weapon_reload_completions =
            state.weapon_reload_completions + 1
        return false
    end
    function shooter:CanReload()
        if settings.shooter_can_reload == false or state.reload_active == true then
            return false
        end
        local weapon = state.shooter_weapon
        return weapon ~= nil
            and type(weapon.remaining_bullets) == "number"
            and weapon.remaining_bullets < 1
    end
    function shooter:ReloadWeapon()
        state.weapon_reload_requests = state.weapon_reload_requests + 1
        if settings.shooter_reload_throws == true then
            error("mock ReloadWeapon failure")
        end
        local noops = settings.reload_noop_request_numbers or {}
        if noops[state.weapon_reload_requests] == true then
            return
        end
        if settings.reload_never_starts == true then
            return
        end
        state.reload_active = true
        state.reload_sequence =
            state.reload_sequences[state.weapon_reload_requests]
        state.reload_sequence_index = 0
        state.reload_samples_remaining = settings.reload_samples or 2
    end
    function shooter:StopReload()
        state.weapon_reload_stop_requests =
            state.weapon_reload_stop_requests + 1
        state.reload_active = false
        state.reload_sequence = nil
        state.reload_sequence_index = 0
        state.reload_samples_remaining = 0
    end
    function shooter:PullTrigger()
        state.pull_requests = state.pull_requests + 1
        if state.reload_active == true then
            state.pull_while_reload_active =
                state.pull_while_reload_active + 1
        end
        state.pull_infinite_values[#state.pull_infinite_values + 1] =
            state.shooter_weapon ~= nil
            and state.shooter_weapon.IsInfinityMagazine == true
        if settings.pull_throws == true then
            error("mock PullTrigger failure")
        end
        state.trigger_held = true
        self.bIsRequestPullTrigger = true
        self.bIsHoldTrigger = true
        self.bIsShootingHold = true
        self.bIsShooting = true
        if state.auto_shot == true then
            local maximum = settings.auto_shots_per_pull
            if maximum == nil then
                local weapon = state.shooter_weapon
                maximum = weapon ~= nil
                        and type(weapon.remaining_bullets) == "number"
                        and weapon.remaining_bullets
                    or 1
            end
            for _ = 1, maximum do
                if state.trigger_held ~= true then
                    break
                end
                state:invoke_shot(self)
            end
        end
    end
    function shooter:ReleaseTrigger()
        if settings.release_throws == true then
            error("mock ReleaseTrigger failure")
        end
        state.release_requests = state.release_requests + 1
        state.trigger_held = false
        state.director_shooting = false
        if settings.release_flags_stay_true ~= true then
            self.bIsRequestPullTrigger = false
            self.bIsHoldTrigger = false
            self.bIsShootingHold = false
            if settings.release_trigger_leaves_shooting ~= true then
                self.bIsShooting = false
            end
        end
    end
    function shooter:ChangeIsShooting(is_shooting)
        state.release_requests = state.release_requests + 1
        state.change_is_shooting_requests =
            state.change_is_shooting_requests + 1
        state.trigger_held = false
        state.director_shooting = false
        if settings.release_flags_stay_true ~= true then
            self.bIsRequestPullTrigger = false
            self.bIsHoldTrigger = false
            self.bIsShootingHold = false
            self.bIsShooting = is_shooting == true
        end
    end

    function state:invoke_shot(shooter_value)
        local current_weapon = self.shooter_weapon
        if current_weapon ~= nil
            and current_weapon.IsInfinityMagazine ~= true
            and type(current_weapon.remaining_bullets) == "number"
        then
            current_weapon.remaining_bullets = math.max(
                0,
                current_weapon.remaining_bullets - 1
            )
        end
        self.fire_animation_samples_remaining =
            settings.fire_animation_samples or 2
        return self:invoke_hook(
            SHOT_PATH,
            "after",
            shooter_value or self.objects.shooter
        )
    end

    function state:invoke_applicability(options)
        local damage = type(options) == "table" and options or {}
        local defender = damage.defender or self.objects.actor
        local causer = damage.causer
        if causer == nil and damage.environment ~= true then
            causer = self.objects.target
        end
        local component = damage.component
        if component == nil and damage.component_missing ~= true then
            component = self.objects.received_component
        end
        local original_return = damage.original_return
        if original_return == nil then
            original_return = true
        end
        local hook = self.hooks[APPLICABILITY_PATH]
        assert(
            hook ~= nil and hook.after ~= nil,
            "applicability hook unavailable"
        )
        self.applicability_invocations = self.applicability_invocations + 1
        local override = hook.after(
            parameter(damage_boundary),
            parameter(original_return),
            parameter(causer),
            parameter(defender),
            parameter(component)
        )
        local effective = original_return
        if override ~= nil then
            effective = override
        end
        return effective, override, defender
    end

    function state:invoke_damage(options)
        local damage = type(options) == "table" and options or {}
        self.damage_invocations = self.damage_invocations + 1
        local defender = damage.defender or self.objects.actor
        local effective, override = self:invoke_applicability(damage)
        local scale = damage.scale or settings.probe_damage_scale or 1000
        local plus_hp = damage.plus_hp
            or -(damage.native_damage or 240) * scale
        local hp_before = self.objects.parameter_component.hp_value
        if effective == true and defender == self.objects.actor then
            self.add_hp_invocations = self.add_hp_invocations + 1
            self.damage_popup_events = self.damage_popup_events + 1
            self.hit_reaction_events = self.hit_reaction_events + 1
            self.status_effect_events = self.status_effect_events + 1
            self.objects.parameter_component.hp_value =
                self.objects.parameter_component.hp_value + plus_hp
        elseif effective == true and defender == self.objects.target then
            self.objects.foreign_parameter_component.hp_value =
                self.objects.foreign_parameter_component.hp_value + plus_hp
        end
        return {
            applicable = effective,
            hp_after = self.objects.parameter_component.hp_value,
            hp_before = hp_before,
            hp_delta = self.objects.parameter_component.hp_value - hp_before,
            override = override,
            plus_hp = plus_hp,
        }, defender
    end

    function state:invoke_non_collision_damage(options)
        local damage = type(options) == "table" and options or {}
        local plus_hp = damage.plus_hp or -240000
        local hp_before = self.objects.parameter_component.hp_value
        self.add_hp_invocations = self.add_hp_invocations + 1
        self.objects.parameter_component.hp_value = hp_before + plus_hp
        return {
            applicable = "BYPASSED",
            hp_after = self.objects.parameter_component.hp_value,
            hp_before = hp_before,
            hp_delta = plus_hp,
            override = nil,
            plus_hp = plus_hp,
        }
    end

    function state:invoke_functional_damage(service, options)
        assert(type(service) == "table", "dodge service is required")
        local damage = type(options) == "table" and options or {}
        return self:invoke_damage(damage)
    end

    function state:finish_roll()
        if self.current_roll_action ~= nil then
            self.current_roll_action.ended = true
            self.current_roll_action = nil
        end
        self.roll_active = false
    end

    function state:detonate_grenade(bullet)
        local projectile = bullet or self.spawned_bullets[1]
        assert(projectile ~= nil, "mock grenade is unavailable")
        self:invoke_hook(GRENADE_FUSE_PATH, "after", projectile)
        projectile.valid = false
    end

    -- 결정화(0.9.0): pairs 해시 순회는 무관한 코드의 할당 변화만으로
    -- 같은 지연값의 액션 선택이 뒤집혔다(150ms 파티 웨이크 vs 수류탄
    -- 수명 검사 실측). 테스트의 의도는 항상 "방금 예약된 것"이므로
    -- 핸들 내림차순(최신 우선)으로 고정한다.
    function state:find_delayed_by_delay(delay_ms)
        local handles = {}
        for handle in pairs(self.delayed) do
            handles[#handles + 1] = handle
        end
        table.sort(handles, function(a, b) return a > b end)
        for _, handle in ipairs(handles) do
            local action = self.delayed[handle]
            if action ~= nil and action.delay_ms == delay_ms then
                return handle, action
            end
        end
        return nil, nil
    end

    return api, state
end

IntegratedWeaponRuntimeMock.SHOT_PATH = SHOT_PATH
IntegratedWeaponRuntimeMock.DAMAGE_PATH = APPLICABILITY_PATH
IntegratedWeaponRuntimeMock.APPLICABILITY_PATH = APPLICABILITY_PATH
IntegratedWeaponRuntimeMock.ADD_HP_PATH = ADD_HP_PATH
IntegratedWeaponRuntimeMock.GRENADE_WEAPON_CLASS = GRENADE_WEAPON_CLASS
IntegratedWeaponRuntimeMock.GRENADE_PROJECTILE_CLASS = GRENADE_PROJECTILE_CLASS

return IntegratedWeaponRuntimeMock
